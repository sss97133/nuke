-- test_replay_reader_gaps has a minimal events table. Install the exact
-- preceding selector, then run its installed query over temporary projections.
CREATE FUNCTION public.vehicle_sold_event_source(p_vehicle_id uuid, p_amount numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN (
SELECT jsonb_build_object(
           'url', e.source_url,
           'label', CASE lower(e.source_platform) WHEN 'bat' THEN 'Bring a Trailer' WHEN 'cars_and_bids' THEN 'Cars & Bids'
                      ELSE initcap(replace(e.source_platform, '_', ' ')) END,
           'sold_at', e.sold_at)
  FROM public.vehicle_events e
  WHERE e.vehicle_id = p_vehicle_id AND e.event_status = 'sold'
    AND e.duplicate_of_event_id IS NULL
    AND nullif(btrim(e.source_url), '') IS NOT NULL AND e.source_url ~* '^https://'
    AND lower(coalesce(e.source_platform, '')) NOT IN ('user-submission', 'user_submission', 'manual', '')
    AND coalesce(e.final_price, e.current_price) = p_amount
  ORDER BY e.sold_at DESC NULLS LAST, e.created_at DESC
  LIMIT 1
  );
END;
$function$;
CREATE FUNCTION pg_temp.source_meta() RETURNS text LANGUAGE sql AS
  $$SELECT concat_ws('|', oid,proconfig,provolatile,proisstrict,prosecdef,proowner,proacl)
    FROM pg_proc WHERE oid='public.vehicle_sold_event_source(uuid,numeric)'::regprocedure$$;
CREATE TEMP TABLE original_source AS SELECT prosrc,pg_temp.source_meta() AS attrs
 FROM pg_proc WHERE oid='public.vehicle_sold_event_source(uuid,numeric)'::regprocedure;
-- Run from test_replay_reader_gaps on the installed profile. Exercise the
-- exact price projection with synthetic responses from both citation paths.
CREATE TEMP TABLE before_lot_day AS SELECT prosrc AS body
  FROM pg_proc WHERE oid='public.vehicle_profile_read(uuid)'::regprocedure;
\ir ../../migrations/20261230085917_profile_lot_day.sql
SELECT pg_temp.ok('event day keeps the reader and its privileges', state=pg_temp.profile_meta())
  FROM kept WHERE label='profile meta';
SELECT pg_temp.ok('event day keeps selector and privileges', attrs=pg_temp.source_meta()) FROM original_source;
SELECT pg_temp.state() AS lot_day_state \gset
\ir ../../migrations/20261230085917_profile_lot_day.sql
SELECT pg_temp.ok('event day replay is a no-op', :'lot_day_state'=pg_temp.state());

BEGIN;
SET LOCAL TIME ZONE 'America/Puerto_Rico';

-- Build each input through a view. No writes to event, vehicle or testimony rows.
CREATE TYPE pg_temp.sale_outcome_t AS ENUM ('sold','bid_to','withdrawn','no_sale');
CREATE TEMP VIEW sale_inputs AS
WITH specimen AS (SELECT current_setting('fixture.sale') AS test)
SELECT md5('car')::uuid AS vehicle_id, 'sold'::text AS event_status,
       'demo'::text AS source_platform, 'https://other.example/lot/1'::text AS source_url,
       NULL::uuid AS duplicate_of_event_id, 70000::numeric AS final_price, NULL::numeric AS current_price,
       '2020-01-01'::timestamptz AS created_at,
       CASE test WHEN 'undated' THEN NULL WHEN 'nonfinite' THEN 'infinity'::timestamptz
                 WHEN 'future' THEN now()+interval '1 day' ELSE '2015-08-15 01:00+02'::timestamptz END AS sold_at,
       CASE test WHEN 'unmarked' THEN NULL WHEN 'month' THEN 'month_placeholder' WHEN 'window' THEN 'event_window'
                 WHEN 'auction' THEN 'auction_level' WHEN 'uncertain' THEN 'unknown' WHEN 'other' THEN 'year'
                 WHEN 'correct day' THEN 'auction_level' ELSE 'day' END AS sold_at_precision,
       CASE test WHEN 'correct day' THEN '{"sold_at_method":"lot","sold_at_precision":"date"}'::jsonb
                 WHEN 'correction' THEN '{"sold_at_method":"changed"}'::jsonb
                 WHEN 'first only' THEN '{"sold_at_precision":"auction_first_day"}'::jsonb
                 WHEN 'cleared' THEN '{"sold_at_precision":null}'::jsonb
                 WHEN 'withdrawn' THEN '{"withdrawn_at":"2015-09-10"}'::jsonb
                 WHEN 'timestamp' THEN '{"sold_at_precision":"timestamp"}'::jsonb END AS metadata,
       CASE test WHEN 'suspect' THEN ARRAY['sold_at'] WHEN 'wrong link' THEN ARRAY['source_url'] END AS source_suspect,
       CASE test WHEN 'held' THEN 'hammer_unverified' END AS sale_truth_role,
       CASE test WHEN 'wrong vehicle' THEN 'mismatch' END AS identity_check,
       CASE test WHEN 'no sale' THEN 'no_sale'::pg_temp.sale_outcome_t WHEN 'day' THEN 'sold'::pg_temp.sale_outcome_t END AS sale_outcome, test='different basis' AS price_basis_conflict
FROM specimen;
DO $sources$
DECLARE
  old_body text := (SELECT prosrc FROM original_source);
  new_body text := (SELECT prosrc FROM pg_proc WHERE oid='public.vehicle_sold_event_source(uuid,numeric)'::regprocedure);
  source text;
  label text;
  past jsonb;
  actual jsonb;
  expected jsonb;
BEGIN
  FOREACH source IN ARRAY ARRAY[old_body,new_body] LOOP
    EXECUTE format('CREATE OR REPLACE FUNCTION pg_temp.selected(p_vehicle_id uuid, p_amount numeric)
       RETURNS jsonb LANGUAGE plpgsql AS %L',replace(source,'public.vehicle_events','pg_temp.sale_inputs'));
    FOREACH label IN ARRAY ARRAY['unmarked','day','correct day','timestamp','month','window','auction','uncertain',
        'other','undated','nonfinite','future','correction','first only','cleared','withdrawn','suspect','wrong link',
        'held','wrong vehicle','no sale','different basis'] LOOP
      PERFORM set_config('fixture.sale',label,true);
      actual:=pg_temp.selected(md5('car')::uuid,70000);
      PERFORM pg_temp.ok('original link and label '||label, actual->>'url'='https://other.example/lot/1'
        AND actual->>'label'='Demo' AND actual ? 'sold_at');
      IF source=old_body THEN
        PERFORM pg_temp.ok('original source has no event date',NOT (actual ? 'event_date'));
      ELSE
        past:=jsonb_build_object('url','https://other.example/lot/1','label','Demo',
          'sold_at',(SELECT sold_at FROM pg_temp.sale_inputs));
        expected:=CASE WHEN label='unmarked' THEN '{"on":"2015-08-14","precision":"unrecorded"}'::jsonb
                       WHEN label IN ('day','correct day','timestamp') THEN '{"on":"2015-08-14","precision":"day"}'::jsonb
                       ELSE 'null'::jsonb END;
        PERFORM pg_temp.ok('recorded or qualified date '||label,actual=past||jsonb_build_object('event_date',expected));
        PERFORM pg_temp.ok('other amount stays separate',pg_temp.selected(md5('car')::uuid,69000) IS NULL);
      END IF;
    END LOOP;
  END LOOP;
END
$sources$;

SET LOCAL TIME ZONE 'UTC';
CREATE FUNCTION pg_temp.price_receipt(body text, kind text, stamp timestamptz, sale jsonb, citation jsonb)
RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
  part text := split_part(split_part(body, 'price_claim AS (', 2), E'\n),\nshown AS (', 1);
  statement text;
  result jsonb;
BEGIN
  part := replace(part, 'public.vehicle_sold_event_source(p_vehicle_id, p.price_amount)', '$1::jsonb');
  part := replace(part, 'public.vehicle_sale_citation(p_vehicle_id, p.price_amount)', '$2::jsonb');
  statement := $sql$
    WITH price_unit AS (
      SELECT $3::text price_kind, 70000::numeric price_amount, $4::timestamptz price_as_of,
             false price_live, 'USD'::text price_unit, 'other'::text platform, 'https://other.example/lot'::text source_url
    ), v AS (SELECT NULL::text discovery_url), got AS (
  $sql$ || part || ') SELECT to_jsonb(got) FROM got';
  EXECUTE statement INTO STRICT result USING sale, citation, kind, stamp;
  RETURN result;
END $$;
DO $check$
DECLARE
  old_body text := (SELECT body FROM before_lot_day);
  new_body text := (SELECT prosrc FROM pg_proc WHERE oid='public.vehicle_profile_read(uuid)'::regprocedure);
  lot text := 'https://www.bonhams.com/auction/22792/lot/45A/example';
  time_of_sale text := '2015-08-14T20:00:00+00:00';
  example record;
  event jsonb;
  cite jsonb;
  old_doc jsonb;
  new_doc jsonb;
  stamp timestamptz;
BEGIN
  FOR example IN SELECT * FROM (VALUES
    ('separate days', 'sold', 'Bonhams', lot, time_of_sale, true, '2015-08-14'),
    ('same day', 'sold', 'Bonhams', lot||'/', '2015-01-15T00:00:00+00:00', true, '2015-01-15'),
    ('unknown event day', 'sold', 'Bonhams', lot, NULL, true, NULL),
    ('unknown vehicle day', 'sold', 'Bonhams', lot, time_of_sale, true, '2015-08-14'),
    ('nonfinite', 'sold', 'Bonhams', lot, 'infinity', true, NULL),
    ('other venue', 'sold', 'Bring a Trailer', 'https://bringatrailer.com/listing/example/', time_of_sale, true, '2015-08-14'),
    ('unknown venue', 'sold', NULL, 'https://other.example/lot/17', time_of_sale, true, '2015-08-14'),
    ('previous UTC day', 'sold', 'Collecting Cars', 'https://collectingcars.com/for-sale/test', '2015-08-15T01:00:00+02:00', true, '2015-08-14'),
    ('different platform', 'sold', 'Cars & Bids', 'https://carsandbids.com/auctions/abcd/car', time_of_sale, true, '2015-08-14'),
    ('bid', 'bid', 'Bonhams', lot, time_of_sale, false, NULL),
    ('ask', 'ask', 'Bonhams', lot, time_of_sale, false, NULL),
    ('document', 'sold', NULL, NULL, NULL, false, NULL),
    ('no citation', 'sold', NULL, NULL, NULL, false, NULL)
  ) AS s(name, kind, venue, url, sale_at, has_day, expected) LOOP
    stamp := CASE WHEN example.name<>'unknown vehicle day' THEN '2015-01-15 00:00:00+00'::timestamptz END;
    event := CASE WHEN example.url IS NOT NULL THEN
      jsonb_build_object('label',example.venue,'url',example.url,'sold_at',example.sale_at::timestamptz,
        'event_date',CASE WHEN example.expected IS NOT NULL THEN
          jsonb_build_object('on',example.expected,'precision','day') END) END;
    cite := CASE WHEN example.name='document' THEN '{"label":"Sale record"}'::jsonb END;
    old_doc := pg_temp.price_receipt(old_body, example.kind, stamp, event, cite);
    new_doc := pg_temp.price_receipt(new_body, example.kind, stamp, event, cite);
    PERFORM pg_temp.ok(example.name||' keeps every prior field',
      (new_doc #- '{claim,source,eventDate}')=old_doc);
    PERFORM pg_temp.ok(example.name||' event day stays with its own source',
      ((new_doc#>'{claim,source}') ? 'eventDate')=example.has_day
      AND (new_doc#>>'{claim,source,eventDate,on}') IS NOT DISTINCT FROM example.expected);
  END LOOP;
END
$check$;
ROLLBACK;

\ir profile_result_time_contract.sql

\ir ../../rollbacks/20261230085917_profile_lot_day_down.sql
\ir ../../rollbacks/20261230085917_profile_lot_day_down.sql
SELECT pg_temp.ok('event day rollback restores the original body and attributes',
  (SELECT prosrc FROM pg_proc WHERE oid='public.vehicle_profile_read(uuid)'::regprocedure)=(SELECT body FROM before_lot_day)
  AND state=pg_temp.profile_meta()) FROM kept WHERE label='profile meta';
SELECT pg_temp.ok('source rollback restores body and attributes',
  attrs=pg_temp.source_meta() AND prosrc=(SELECT prosrc FROM pg_proc
    WHERE oid='public.vehicle_sold_event_source(uuid,numeric)'::regprocedure)) FROM original_source;
DROP TABLE before_lot_day, original_source;
DROP FUNCTION public.vehicle_sold_event_source(uuid,numeric);

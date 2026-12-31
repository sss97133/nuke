-- Empty PG17, run from root with scripts/ci/run-db-contracts.sh test_profile_read_opening_plans_fast.sql
-- 20261225074100 only changes how three conditions and one read are written. This runs both parts before and after the
-- edit and compares the answers: the Cars & Bids repeat sale on every episode of test_cab_profile_appearance.sql (and the
-- same episodes with a Bring a Trailer first sale), the timeline on production's own text under a row policy.
-- The migration itself, its undo and its refusals run on production's body in test_replay_reader_gaps.sql.
\set ON_ERROR_STOP on
\set part `sed -n '4,/^SELECT set_config/p' supabase/sql/test_cab_profile_appearance.sql`
:part
\ir ../migrations/20261222210633_cab_profile_appearance.sql

-- Production's timeline text, beside the price in the stand-in profile.
SET timezone = 'UTC';
-- guardrail-allow(center-key-fk): timeline_events.vehicle_id: disposable fixture; there is no vehicles table here
CREATE TABLE timeline_events(vehicle_id uuid, event_date date, event_type text, created_at timestamptz, source text);
ALTER TABLE timeline_events ENABLE ROW LEVEL SECURITY;
CREATE POLICY viewer_rows ON timeline_events FOR SELECT TO anon USING (source IS DISTINCT FROM 'call_history');
GRANT SELECT ON timeline_events TO anon;
\set timeline `sed -n '/^timeline_days AS (/,/ FROM timeline_days) AS days$/p' supabase/sql/helpers/replay_reader_gaps_fixture_20261224.sql`
SELECT set_config('test.timeline', :'timeline', false) <> '' AS timeline_found;
DO $$
DECLARE v_def text := pg_get_functiondef('vehicle_profile_read(uuid)'::regprocedure);
BEGIN
  v_def := replace(v_def, 'WITH header_form AS (', 'WITH ' || current_setting('test.timeline') || E'\n),\nheader_form AS (');
  EXECUTE replace(v_def, $t$SELECT jsonb_build_object('price', $t$,
    $t$SELECT jsonb_build_object('timeline', (SELECT to_jsonb(t) FROM timeline t), 'price', $t$);
END $$;
-- Dated, undated, blank and private rows; more than 1000 days on one car, none on another.
INSERT INTO timeline_events
  SELECT md5('long')::uuid, date '2020-01-01' + n, CASE n % 4 WHEN 0 THEN 'pending_analysis' WHEN 1 THEN ' ' WHEN 2 THEN NULL ELSE 'service' END,
         timestamptz '2025-01-01' + n * interval '1 hour', NULL FROM generate_series(1, 1100) n
  UNION ALL SELECT md5('mixed')::uuid, d, k, c, s FROM (VALUES
    (date '2025-01-02', 'sale', timestamptz '2025-02-01', NULL), ('2025-01-02', 'sale', '2025-02-02', 'bat'),
    ('2025-01-02', 'photo_upload', '2025-02-03', NULL), ('2025-01-03', NULL, '2025-02-04', NULL),
    (NULL, 'service', '2025-03-01', NULL), ('2025-05-05', 'note', '2025-06-01', 'call_history')) x(d, k, c, s)
  UNION ALL SELECT md5('undated')::uuid, NULL, 'service', timestamptz '2025-02-01', NULL;

-- Keep every episode that contract reads, with its assertions, then the same ones with the first sale on Bring a Trailer.
CREATE TABLE episodes(n int GENERATED ALWAYS AS IDENTITY, doc jsonb);
CREATE FUNCTION keep(p_doc text) RETURNS void LANGUAGE sql AS $$
  INSERT INTO episodes(doc) VALUES (p_doc::jsonb); SELECT set_config('test.episode', p_doc, false) $$;
GRANT SELECT, INSERT ON episodes TO anon;
\set contract `sed -n '/^DO .test/,/^.test.;/p' supabase/sql/test_cab_profile_appearance.sql | sed -E "s/PERFORM set_config\('test\.episode',(.*),false\);/PERFORM keep(\1);/"`
SET ROLE anon;
:contract
RESET ROLE;
INSERT INTO episodes(doc)
  SELECT jsonb_set(jsonb_set(jsonb_set(b.doc, '{events,1,source_platform}', '"bat"'), '{auctions,1,source}', '"bat"'), '{price,platform}', '"bat"')
    FROM episodes e, LATERAL (SELECT replace(replace(e.doc::text, 'https://carsandbids.com/auctions/3aBCdeFg/year-make-model',
      'https://bringatrailer.com/listing/year-make-model'), '"3aBCdeFg"', '"bringatrailer.com/listing/year-make-model"')::jsonb) b(doc)
   WHERE e.doc #>> '{events,1,source_platform}' = 'cars_and_bids' AND e.doc #>> '{auctions,1,source}' = 'cars_and_bids'
     AND e.doc ? 'price';
-- And with a first sale neither arm of the platform condition accepts: another house, or another lot number.
INSERT INTO episodes(doc)
  SELECT jsonb_set(jsonb_set(doc, '{events,1,source_platform}', '"mecum"'), '{auctions,1,source}', '"mecum"') FROM episodes
   WHERE doc #>> '{events,1,source_platform}' = 'cars_and_bids' AND doc #>> '{auctions,1,source}' = 'cars_and_bids'
  UNION ALL SELECT jsonb_set(doc, '{events,1,source_listing_id}', '"another"') FROM episodes
   WHERE doc #>> '{events,1,source_platform}' IN ('cars_and_bids', 'bat');

CREATE TABLE seen(run text, n int, car text, doc jsonb, PRIMARY KEY (run, n, car));
GRANT SELECT, INSERT ON seen TO anon;
CREATE FUNCTION read_all(p_run text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE e record;
BEGIN
  FOR e IN SELECT * FROM episodes LOOP
    PERFORM set_config('test.episode', e.doc::text, false);
    INSERT INTO seen SELECT p_run, e.n, '', vehicle_profile_read('12341234-0000-4000-8000-000000000001');
  END LOOP;
  INSERT INTO seen SELECT p_run, 0, c, vehicle_profile_read(md5(c)::uuid) FROM unnest(ARRAY['long', 'mixed', 'undated', 'none']) c;
END $$;
SET ROLE anon;
SELECT read_all('before');
RESET ROLE;

-- The migration's own edit, without its md5 checks: the fixture's profile is a short stand-in for the real one.
\set edit `sed -n '/^DO .profile/,/^.profile.;/p' supabase/migrations/20261225074100_profile_read_opening_plans_fast.sql | sed -e '/^  IF .*md5/,/END IF;/d'`
SELECT md5(prosrc) AS was FROM pg_proc WHERE oid = 'vehicle_profile_read(uuid)'::regprocedure \gset
:edit
SELECT count(*) = 1 AS edited FROM pg_proc WHERE oid = 'vehicle_profile_read(uuid)'::regprocedure AND md5(prosrc) <> :'was'
  AND position('cab_sale_or_opaque_v1' IN prosrc) > 0 AND position('timeline_read_once_v1' IN prosrc) > 0 \gset
\if :edited
\else
  DO $$ BEGIN RAISE EXCEPTION 'the edit did not reach the function'; END $$;
\endif

SET ROLE anon;
SELECT read_all('after');
RESET ROLE;
DO $$
DECLARE v record;
BEGIN
  SELECT count(*) FILTER (WHERE b.doc IS DISTINCT FROM a.doc) AS differ, count(*) AS total,
         count(*) FILTER (WHERE b.doc #>> '{price,value}' = '3700' AND e.doc #>> '{events,1,source_platform}' = 'cars_and_bids'
           AND e.doc #>> '{events,1,event_status}' = 'sold') AS cab_sold,
         count(*) FILTER (WHERE b.doc #>> '{price,value}' = '3700' AND e.doc #>> '{events,1,source_platform}' = 'cars_and_bids'
           AND e.doc #>> '{events,1,event_status}' = 'ended') AS cab_unsold,
         count(*) FILTER (WHERE b.doc #>> '{price,value}' = '3700' AND e.doc #>> '{events,1,source_platform}' = 'bat'
           AND e.doc #>> '{events,1,event_status}' = 'sold') AS bat_sold,
         count(*) FILTER (WHERE b.doc #>> '{price,value}' = '3700' AND e.doc #>> '{events,1,source_platform}' = 'bat'
           AND e.doc #>> '{events,1,event_status}' = 'ended') AS bat_unsold,
         count(*) FILTER (WHERE b.doc #>> '{price,value}' = '4400') AS turned_down
    INTO v FROM seen b JOIN seen a USING (n, car) LEFT JOIN episodes e USING (n) WHERE b.run = 'before' AND a.run = 'after';
  ASSERT v.differ = 0, format('%s of %s profiles differ', v.differ, v.total);
  ASSERT v.total >= 90 AND v.turned_down >= 60, v::text;
  ASSERT least(v.cab_sold, v.cab_unsold, v.bat_sold, v.bat_unsold) >= 1, 'an arm of the two conditions was not taken: ' || v::text;
  ASSERT (SELECT doc->'timeline' @> '{"total": 5, "dated": 4, "as_of": "2025-03-01T00:00:00+00:00"}' FROM seen WHERE run = 'after' AND car = 'mixed');
  ASSERT (SELECT (doc #>> '{timeline,total}')::int = 1100 AND jsonb_array_length(doc #> '{timeline,days}') = 1000 FROM seen WHERE run = 'after' AND car = 'long');
  RAISE NOTICE '% profiles are the same before and after: %', v.total, v;
END $$;

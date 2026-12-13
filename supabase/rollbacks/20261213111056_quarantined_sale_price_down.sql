-- One quarantined duplicate can carry the only copy of a price. Withhold
-- it when the dates conflict and there is no independent sale witness.
-- A vehicle-derived backfill cannot corroborate the vehicle. Retain the
-- original records. No new grants, queues, marks, schedules or rebuilds.
-- Test: scripts/ci/run-db-contracts.sh test_sale_price_untrusted_ids_equivalence.sql
BEGIN;
SET LOCAL search_path = public, pg_temp;
SELECT set_config(name,least(nullif(setting::int,0),
       CASE name WHEN 'statement_timeout' THEN 5000 ELSE 650 END)::text,true)
FROM pg_settings WHERE name IN ('statement_timeout','lock_timeout');

DO $trust$
DECLARE
  f regprocedure := 'public.vehicle_sale_price_untrusted(uuid,numeric)'::regprocedure;
  v regclass := 'public.vehicle_sale_price_untrusted_ids'::regclass;
  src text;
  next_src text;
  prior text := md5(pg_get_viewdef(v));
  prior_f constant text := 'e9e6c8645100ca5a89173a317d62e9ea';
  prior_v constant text := '949f78c112174eea0154d57e4fc9f1e9';
  after_f constant text := 'd22b5adfbfe1e9092aa0c091f8d716cc';
  after_v constant text := '35eb8f3e718db6b374b57657998e9a10';
BEGIN
  SELECT prosrc INTO STRICT src FROM pg_proc WHERE oid=f
    AND NOT prosecdef AND provolatile='s' AND proparallel='s';
  IF md5(src)=prior_f AND prior=prior_v THEN RETURN; END IF;
  IF md5(src)<>after_f OR prior<>after_v THEN
    RAISE EXCEPTION 'Review price trust drift before rollback';
  END IF;
  next_src := split_part(src, E'    or\n    -- wrong_vehicle_price_v1', 1) || right(src,4);
  IF md5(next_src)<>prior_f THEN RAISE EXCEPTION 'Unexpected price function'; END IF;
  EXECUTE replace(pg_get_functiondef(f),src,next_src);
END
$trust$;

CREATE OR REPLACE VIEW public.vehicle_sale_price_untrusted_ids AS
 WITH low AS MATERIALIZED (
   SELECT DISTINCT t.event_id FROM public.vehicle_event_trust t WHERE t.retired_at IS NULL AND t.trust = 'low'
 )
 SELECT v.id AS vehicle_id
   FROM public.vehicle_events ev
   JOIN public.vehicles v ON v.id = ev.vehicle_id
   LEFT JOIN low ON low.event_id = ev.id
  WHERE v.sale_price IS NOT NULL AND ev.final_price IS NOT NULL
  GROUP BY v.id, v.sale_price
 HAVING (coalesce(bool_or((ev.price_verification = ANY (ARRAY['unverified', 'contradicted']) OR 'vehicle_id' = ANY (coalesce(ev.source_suspect, '{}')))
                          AND ev.final_price = v.sale_price::numeric), false)
         AND NOT coalesce(bool_or(ev.final_price = v.sale_price::numeric
                          AND (ev.price_verification IS NULL OR ev.price_verification = 'verified')
                          AND ev.sale_truth_role IS DISTINCT FROM 'duplicate'
                          AND NOT ('vehicle_id' = ANY (coalesce(ev.source_suspect, '{}')))), false))
     OR (coalesce(bool_or(ev.price_verification = 'verified' AND ev.final_price <> v.sale_price::numeric
                          AND NOT ('vehicle_id' = ANY (coalesce(ev.source_suspect, '{}')))), false)
         AND NOT coalesce(bool_or(ev.price_verification = 'verified' AND ev.final_price = v.sale_price::numeric
                          AND NOT ('vehicle_id' = ANY (coalesce(ev.source_suspect, '{}')))), false))
     -- low-trust writer: the only events carrying this price are low trust (vehicle_event_trust)
     OR (coalesce(bool_or(low.event_id IS NOT NULL AND ev.final_price = v.sale_price::numeric), false)
         AND NOT coalesce(bool_or(ev.final_price = v.sale_price::numeric AND low.event_id IS NULL
                          AND ev.sale_truth_role IS DISTINCT FROM 'duplicate'), false))
     -- the price is a bid on an auction that did not sell, and no sold event carries it
     OR (coalesce(bool_or(ev.sale_outcome IN ('bid_to', 'no_sale', 'withdrawn') AND ev.final_price = v.sale_price::numeric), false)
         AND NOT coalesce(bool_or(ev.final_price = v.sale_price::numeric AND ev.sale_outcome = 'sold'), false))
 UNION
 SELECT v.id AS vehicle_id
   FROM public.vehicle_sale_price_untrusted_marks mk
   JOIN public.vehicles v ON v.id = mk.vehicle_id AND v.sale_price::numeric = mk.sale_price
  WHERE mk.retired_at IS NULL;

DO $$ BEGIN
 IF md5(pg_get_viewdef('public.vehicle_sale_price_untrusted_ids'::regclass)) <> '949f78c112174eea0154d57e4fc9f1e9'
    OR md5((SELECT prosrc FROM pg_proc WHERE oid='public.vehicle_sale_price_untrusted(uuid,numeric)'::regprocedure)) <> 'e9e6c8645100ca5a89173a317d62e9ea' THEN
   RAISE EXCEPTION 'Price reader rollback mismatch';
 END IF;
END $$;
COMMIT;

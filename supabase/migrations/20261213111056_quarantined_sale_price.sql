-- One quarantined duplicate can carry the only copy of a price. Withhold
-- it when the dates conflict and there is no independent sale witness.
-- A vehicle-derived backfill cannot corroborate the vehicle. Retain the
-- original records. No new grants, queues, marks, schedules or rebuilds.
-- Test: scripts/ci/run-db-contracts.sh test_sale_price_untrusted_ids_equivalence.sql
-- Revert: supabase/rollbacks/20261213111056_quarantined_sale_price_down.sql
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
  IF md5(src)=after_f AND prior=after_v THEN RETURN; END IF;
  IF md5(src)<>prior_f OR prior<>prior_v THEN
    RAISE EXCEPTION 'Review price trust drift before applying wrong-vehicle check (%, %)', md5(src),prior;
  END IF;

  -- The public comp exclusions view already publishes quarantine membership.
  -- Keep the existence probe on this event's key (OFFSET 0), so a point
  -- lookup cannot materialize the full set of exclusions.
  DECLARE
    rejected constant text := $held$SELECT e.vehicle_id
FROM public.vehicle_events e
JOIN public.vehicles v ON v.id = e.vehicle_id AND v.sale_price = e.final_price
WHERE v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
  AND v.sale_date <> (e.sold_at AT TIME ZONE 'UTC')::date
  AND EXISTS (SELECT FROM public.vehicle_event_comp_exclusions q
              WHERE q.reason = 'quarantined' AND q.event_id = e.id OFFSET 0)
  AND e.sale_truth_role = 'duplicate' AND e.final_price > 0
  AND NOT EXISTS (SELECT FROM public.vehicle_events ok
                  WHERE ok.vehicle_id = e.vehicle_id AND (ok.sale_truth_role IS DISTINCT FROM 'duplicate'
                    OR (ok.id <> e.id AND ok.final_price = e.final_price)))
  AND NOT EXISTS (SELECT FROM public.vehicle_observations a
                  WHERE a.vehicle_id = e.vehicle_id AND a.kind = 'sale_result'
                    AND a.is_superseded IS NOT TRUE AND a.superseded_by IS NULL AND a.superseded_at IS NULL
                    AND a.extraction_method IS DISTINCT FROM 'backfill-sale-results')$held$;
  BEGIN
    next_src := left(src,-4) || $part$    or
    -- wrong_vehicle_price_v1
    exists ($part$ || replace(rejected,E'\n',E'\n            ') || $end$
              AND e.vehicle_id = p_vehicle_id AND e.final_price = p_sale_price)$end$ || right(src,4);
    EXECUTE replace(pg_get_functiondef(f),src,next_src);
  END;
  IF md5((SELECT prosrc FROM pg_proc WHERE oid=f))<>after_f THEN
    RAISE EXCEPTION 'Unexpected price function after apply (%)',md5(next_src);
  END IF;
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
     -- Keep the one-pass aggregate. Only groups with a matching
     -- duplicate and contradictory date can pass this new rule.
     -- The scalar rechecks every event, including unpriced ones.
     OR CASE WHEN bool_and(ev.sale_truth_role IS NOT DISTINCT FROM 'duplicate')
                  AND bool_or(ev.final_price = v.sale_price::numeric AND ev.final_price > 0
                      AND v.sale_date <> (ev.sold_at AT TIME ZONE 'UTC')::date)
             THEN public.vehicle_sale_price_untrusted(v.id, v.sale_price::numeric)
             ELSE false END
 UNION
 SELECT v.id AS vehicle_id
   FROM public.vehicle_sale_price_untrusted_marks mk
   JOIN public.vehicles v ON v.id = mk.vehicle_id AND v.sale_price::numeric = mk.sale_price
  WHERE mk.retired_at IS NULL;

DO $read$ DECLARE actual text := md5(pg_get_viewdef('public.vehicle_sale_price_untrusted_ids'::regclass));
BEGIN
 IF actual <> '35eb8f3e718db6b374b57657998e9a10' THEN RAISE EXCEPTION 'Unexpected price view after apply (%)',actual; END IF;
END $read$;
COMMIT;

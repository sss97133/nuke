-- Follow 20261218021500_vehicle_hold_reader. Revert by restoring its
-- vehicle_resale_spans definition. No event, transfer or ownership writes.
-- Preserve the existing invoker and service-only grants on replacement.
SET lock_timeout = '4s';
DO $guard$
BEGIN
  IF to_regprocedure('public.vehicle_hold(uuid)') IS NULL OR
     position('coalesce(e.happened_at, ve.sold_at)' in pg_get_functiondef('public.vehicle_resale_spans(uuid)'::regprocedure)) = 0 THEN
    RAISE EXCEPTION 'Apply the vehicle_hold reader and its resale clock first';
  END IF;
END
$guard$;

CREATE OR REPLACE FUNCTION public.vehicle_resale_spans(p_vehicle_id uuid)
RETURNS TABLE (vehicle_id uuid, buy_event_id uuid, sell_event_id uuid, buy_usd numeric, sell_usd numeric,
               bought_on date, sold_on date, days_held integer, usable boolean, unusable_reason text)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog, public AS $fn$
  WITH relisted AS MATERIALIZED (
    -- Read only this vehicle's current fold decisions. The flag points at the
    -- failed lot, not the subsequent listing cited as evidence.
    SELECT a.canonical_listing_url AS url
      FROM public.ownership_fold_flags f
      -- The exact flagged row can later be marked duplicate_of and hidden by the canonical view.
      JOIN public.auction_events a ON a.id = f.auction_event_id AND a.vehicle_id = f.vehicle_id
     WHERE f.vehicle_id = p_vehicle_id AND f.resolved_at IS NULL
       AND f.reason = 'relist_same_seller' AND a.canonical_listing_url IS NOT NULL
  ), ev AS (
    SELECT DISTINCT ON (coalesce(e.happened_at, ve.sold_at)::date, e.sold_price)
           e.event_id, e.vehicle_id, e.sold_price, coalesce(e.happened_at, ve.sold_at)::date AS d, ve.source_url,
           (ve.duplicate_of_event_id IS NOT NULL) AS dup, (coalesce(cardinality(ve.source_suspect), 0) > 0) AS suspect,
           -- Keep the flag even if DISTINCT ON picks another report of the same sale.
           bool_or(EXISTS (SELECT 1 FROM relisted r WHERE r.url = public.canonical_listing_url(ve.source_url)))
             OVER (PARTITION BY coalesce(e.happened_at, ve.sold_at)::date, e.sold_price) AS relisted
      FROM public.mv_source_episodes e JOIN public.vehicle_events ve ON ve.id = e.event_id
     WHERE e.vehicle_id = p_vehicle_id AND e.status = 'sold' AND e.sold_price > 0
       AND coalesce(e.happened_at, ve.sold_at) IS NOT NULL
     ORDER BY coalesce(e.happened_at, ve.sold_at)::date, e.sold_price, e.event_id
  ), s AS (
    SELECT ev.*, lag(event_id) OVER w AS p_event, lag(sold_price) OVER w AS p_price, lag(d) OVER w AS p_d,
           lag(source_url) OVER w AS p_url, lag(dup) OVER w AS p_dup, lag(suspect) OVER w AS p_suspect,
           lag(relisted) OVER w AS p_relisted
      FROM ev WINDOW w AS (ORDER BY d, event_id)
  )
  SELECT s.vehicle_id, s.p_event, s.event_id, s.p_price, s.sold_price, s.p_d, s.d, (s.d - s.p_d),
         r.reason IS NULL, r.reason
    FROM s CROSS JOIN LATERAL (SELECT CASE
           WHEN s.dup OR s.p_dup THEN 'duplicate_event'
           WHEN s.suspect OR s.p_suspect THEN 'source_suspect'
           -- Keep both adjacent pairs visible. Filtering before lag would
           -- manufacture a holding period across the failed transfer.
           WHEN s.relisted OR s.p_relisted THEN 'relist_same_seller'
           WHEN regexp_replace(lower(coalesce(s.source_url, '')), '/+$', '') = regexp_replace(lower(coalesce(s.p_url, '')), '/+$', '') THEN 'same_listing'
           WHEN s.d - s.p_d < 60 THEN 'under_60_days'
         END AS reason) r
   WHERE s.p_event IS NOT NULL
   ORDER BY s.d;
$fn$;
COMMENT ON FUNCTION public.vehicle_resale_spans(uuid) IS
  'Adjacent sale reports for one vehicle. Exclude duplicates, suspect events, relist_same_seller on either leg, same listing and spans under 60 days. Usable does not establish a completed transfer.';

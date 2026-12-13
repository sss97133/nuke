-- The 200-URL queue lookup silently lost its answer. The first 21 candidates
-- were already held on each observed run. Keep the queue check inside Postgres.
-- Owner, Dec 13: all Cars & Bids years and history. Change the existing request
-- body only. Do not enable a paused job or alter its schedule, floor or limits.
-- Reverse with supabase/rollbacks/20261213175100_cars_bids_all_ended_down.sql.
BEGIN;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '1s';

-- One lot per exact case-sensitive auction ID. Screened closes first. Keep
-- the existing eight-day rule for undated sitemap discoveries. A target is
-- only a candidate, never proof that a car sold or its auction ended.
-- Order first, then probe queue and event keys up to 3x the 7-lot budget.
CREATE OR REPLACE FUNCTION public.cars_bids_unqueued_targets()
RETURNS TABLE (id bigint, listing_url text)
LANGUAGE sql STABLE SECURITY INVOKER
SET search_path = pg_catalog, public
AS $fn$
  WITH targets AS MATERIALIZED (
    SELECT t.id, rtrim(t.listing_url, '/') AS url, t.sale_at, t.first_discovered_at,
           split_part(t.listing_url, '/', 5) AS lot
    FROM public.source_targets t
    WHERE t.source_slug = 'cars-and-bids'
      AND t.listing_url ~ '^https://carsandbids[.]com/auctions/[a-zA-Z0-9]+(/[^/?#]+)?/?$'
  ), ranked AS (
    SELECT DISTINCT ON (p.lot) p.*
    FROM targets p
    ORDER BY p.lot, p.sale_at DESC NULLS LAST, p.first_discovered_at DESC, p.id
  )
  SELECT r.id::bigint, r.url AS listing_url
  FROM (
    SELECT * FROM ranked
    WHERE sale_at < date_trunc('day', now(), 'UTC')
       OR (sale_at IS NULL AND first_discovered_at < now() - interval '8 days')
    ORDER BY sale_at DESC NULLS LAST, first_discovered_at DESC, id OFFSET 0
  ) r
  WHERE (
    -- Queue rows can predate a title change, even when the previous slug
    -- is no longer among the source targets. Preserve the case of the ID.
    SELECT 1 FROM public.import_queue i
    WHERE i.listing_url >= 'https://carsandbids.com/auctions/' || r.lot
      AND i.listing_url < 'https://carsandbids.com/auctions/' || r.lot || 'zzzz'
      AND split_part(split_part(split_part(i.listing_url, '/', 5), '?', 1), '#', 1) = r.lot
    LIMIT 1
  ) IS NULL AND (
    SELECT 1 FROM public.vehicle_events e
    WHERE e.source_platform IN ('cars_and_bids','carsandbids','cars-and-bids')
      AND e.source_listing_id = r.lot AND e.event_status IN ('sold','ended','no_sale','reserve_not_met','unsold')
    LIMIT 1
  ) IS NULL AND (
    -- API archives have separate replay rules. Do not spend on them even
    -- when the URL slug has changed or an event association is missing.
    SELECT 1 FROM public.listing_page_snapshots s
    -- Bound the lookup by the native ID and keep the exact split below.
    -- en_US orders /2005 after 0. Incrementing slash as a byte would miss
    -- every retained year-prefixed slug under that database collation.
    WHERE s.listing_url >= 'https://carsandbids.com/auctions/' || r.lot
      AND s.listing_url < 'https://carsandbids.com/auctions/' || r.lot || 'zzzz'
      AND s.platform = 'carsandbids' AND s.fetch_method = 'cab_v2_api'
      AND s.success AND split_part(s.listing_url, '/', 5) = r.lot
    LIMIT 1
  ) IS NULL
  ORDER BY r.sale_at DESC NULLS LAST, r.first_discovered_at DESC, r.id
  LIMIT 21;
$fn$;
REVOKE ALL ON FUNCTION public.cars_bids_unqueued_targets() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.cars_bids_unqueued_targets() TO service_role;

DO $guard$
DECLARE
  target cron.job%ROWTYPE;
  replacement text;
BEGIN
  SELECT * INTO STRICT target FROM cron.job WHERE jobname = 'cars-and-bids-targets-landing';
  IF md5(target.command) = 'c6531a9668428932e0016465b979a1cf' THEN RETURN; END IF;
  IF md5(target.command) <> '84d094178f6e293ae3488aebd50cd551' THEN
    RAISE EXCEPTION 'Cars and Bids job drifted. Review the current limits and handler.';
  END IF;
  replacement := replace(target.command, '{"action": "batch_from_targets", "limit": 7, "delay_ms": 2000, "max_total": 20000, "min_balance": 100, "ended_only": true, "sale_since": "2026-10-19T00:00:00Z", "after_id": 1, "year_min": 1964, "year_max": 1991}', '{"action": "batch_all_ended", "limit": 7, "delay_ms": 2000, "max_total": 20000, "min_balance": 100, "ended_only": true}');
  IF md5(replacement) <> 'c6531a9668428932e0016465b979a1cf' THEN
    RAISE EXCEPTION 'Unexpected Cars and Bids command replacement';
  END IF;
  PERFORM cron.alter_job(target.jobid, command := replacement);
END
$guard$;
COMMIT;

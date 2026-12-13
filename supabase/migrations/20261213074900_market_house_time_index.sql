-- A rolling count needs one day of parent checks. For a quiet house,
-- only the newest visible close in the preceding 44 days is needed.
-- Keep raw source names so future venue mappings need no index rebuild.
-- Concurrent build on the sold subset. Defer while a monitored lot is closing.
-- Retry an interrupted build only when no other build is active on this table.
-- Reverse by restoring the reader from 20261210203300 and then running
-- DROP INDEX CONCURRENTLY IF EXISTS public.idx_vehicle_events_platform_sold_close;
DO $guard$
BEGIN
  IF md5((SELECT prosrc FROM pg_proc WHERE oid='public.market_house_capture()'::regprocedure))
    NOT IN ('8437f73f8cf8e8fe53877b957f1c6424','f48393c601d8b4525cff00d6e525040c') THEN
    RAISE EXCEPTION 'market_house_capture changed. Review the current house calculation.';
  END IF;
END
$guard$;

-- This file owns one deploy session. Cap each wait and keep any shorter
-- deadline inherited from the caller (zero in pg_settings means unlimited).
SELECT set_config(name, least(nullif(setting::int, 0),
       CASE name WHEN 'statement_timeout' THEN 60000 ELSE 20000 END)::text, false)
  FROM pg_settings WHERE name IN ('statement_timeout','lock_timeout');

-- An interrupted concurrent build may leave a ready, invalid index. Only
-- retry this specific definition. A different valid index is not evidence
-- that the coverage the reader depends on is available either.
DO $closing$
DECLARE
  deadline timestamptz;
  busy boolean;
BEGIN
  IF to_regclass('public.idx_vehicle_events_platform_sold_close') IS NOT NULL AND
     pg_get_indexdef(to_regclass('public.idx_vehicle_events_platform_sold_close')) IS DISTINCT FROM
       'CREATE INDEX idx_vehicle_events_platform_sold_close ON public.vehicle_events USING btree (source_platform, ended_at DESC NULLS LAST) INCLUDE (vehicle_id) WHERE ((event_status = ''sold''::text) AND (ended_at IS NOT NULL))' THEN
    RAISE EXCEPTION 'Conflicting market house index definition';
  END IF;
  IF EXISTS (SELECT FROM pg_index WHERE indrelid='public.vehicle_events'::regclass AND indexrelid = to_regclass('public.idx_vehicle_events_platform_sold_close') AND indisvalid) THEN
    RETURN;
  END IF;

  -- Both scans finished in about 31 seconds in a quiet window. Old snapshots
  -- still prevented validation. Avoid starting either DDL operation on a
  -- saturated disk or behind an already long-lived snapshot. Observe only.
  -- Poll before acquiring table locks, within the caller's shorter deadline.
  deadline := clock_timestamp() + (SELECT least(40000, greatest(0, setting::int - 1000))
                                    FROM pg_settings WHERE name='statement_timeout') * interval '1 ms';
  LOOP
    PERFORM pg_stat_clear_snapshot();
    SELECT count(*) FILTER (WHERE wait_event_type='IO') > 6
           OR count(*) FILTER (WHERE backend_xmin IS NOT NULL AND xact_start < clock_timestamp() - interval '12 seconds'
                                AND backend_type = 'client backend') > 0
      INTO busy FROM pg_stat_activity WHERE datname=current_database() AND pid<>pg_backend_pid();
    EXIT WHEN NOT busy;
    IF clock_timestamp() + interval '2 seconds' >= deadline THEN
      RAISE EXCEPTION 'I/O pressure or old reader snapshots persist. Retry the house index in a quieter window.';
    END IF;
    PERFORM pg_sleep(2);
  END LOOP;
  IF EXISTS (SELECT FROM pg_stat_progress_create_index WHERE relid='public.vehicle_events'::regclass)
     OR (SELECT count(*) FROM pg_stat_activity WHERE pid<>pg_backend_pid()
         AND state='active' AND query ILIKE '%vehicle_events%') > 2 THEN
    RAISE EXCEPTION 'vehicle_events is busy. Retry the concurrent index later.';
  END IF;
  IF EXISTS (SELECT 1 FROM public.monitored_auctions m WHERE m.is_live
      AND ((m.auction_end_time > clock_timestamp() - interval '15 minutes' AND m.auction_end_time <= clock_timestamp() + interval '30 minutes')
        OR (m.is_in_soft_close AND m.auction_end_time > clock_timestamp() - interval '60 minutes'))) THEN
    RAISE EXCEPTION 'a monitored lot is closing: build idx_vehicle_events_platform_sold_close after it ends';
  END IF;
END
$closing$;

SELECT format('DROP INDEX CONCURRENTLY %s', i.indexrelid::regclass)
  FROM pg_index i
 WHERE i.indrelid='public.vehicle_events'::regclass AND i.indexrelid = to_regclass('public.idx_vehicle_events_platform_sold_close') AND NOT i.indisvalid
   AND NOT EXISTS (SELECT FROM pg_stat_progress_create_index WHERE relid = 'public.vehicle_events'::regclass)
\gexec

CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_vehicle_events_platform_sold_close
  ON public.vehicle_events (source_platform, ended_at DESC NULLS LAST)
  INCLUDE (vehicle_id) WHERE event_status='sold' AND ended_at IS NOT NULL;

DO $done$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_index WHERE indrelid='public.vehicle_events'::regclass AND indexrelid = to_regclass('public.idx_vehicle_events_platform_sold_close') AND indisvalid) THEN
    RAISE EXCEPTION 'idx_vehicle_events_platform_sold_close is not valid after the build';
  END IF;
END
$done$;

BEGIN;
SELECT set_config(name, least(setting::int,
       CASE name WHEN 'statement_timeout' THEN 10000 ELSE 2000 END)::text, true)
  FROM pg_settings WHERE name IN ('statement_timeout','lock_timeout');
DO $guard$
BEGIN
  IF md5((SELECT prosrc FROM pg_proc WHERE oid='public.market_house_capture()'::regprocedure))
    NOT IN ('8437f73f8cf8e8fe53877b957f1c6424','f48393c601d8b4525cff00d6e525040c') THEN
    RAISE EXCEPTION 'market_house_capture changed. Review the current house calculation.';
  END IF;
END
$guard$;

CREATE OR REPLACE FUNCTION public.market_house_capture()
 RETURNS TABLE(house text, capture_basis text, series integer, series_passing integer, expected_12m bigint, captured_12m bigint, capture_12m numeric, expected_prior_12m bigint, captured_prior_12m bigint, capture_prior_12m numeric, sold_24h bigint, newest_sale_at timestamp with time zone, as_of timestamp with time zone, series_settling integer, next_sale_on date, next_sale text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  WITH RECURSIVE houses(house, slug, ord) AS (VALUES ('Bring a Trailer', 'bat', 1), ('Mecum', 'mecum', 2), ('Bonhams', 'bonhams', 3)),
  sc AS (
    SELECT house, min(capture_basis) AS capture_basis, count(*)::int AS series, count(*) FILTER (WHERE passes)::int AS passing,
           count(*) FILTER (WHERE status = 'not_settled')::int AS settling,
           sum(expected_12m)::bigint AS e12, sum(captured_12m)::bigint AS c12,
           sum(expected_prior_12m)::bigint AS ep, sum(captured_prior_12m)::bigint AS cp, max(as_of) AS as_of
    FROM public.v_sale_series_coverage
    GROUP BY house
  ), platforms(slug) AS (
    -- Enumerate actual spellings, including new aliases, with one ordered
    -- seek per platform. Never cache or index a mutable venue mapping.
    (SELECT e.source_platform FROM public.vehicle_events e
      WHERE e.event_status='sold' AND e.ended_at IS NOT NULL AND e.source_platform IS NOT NULL
      ORDER BY e.source_platform LIMIT 1)
    UNION ALL
    SELECT following.slug FROM platforms p CROSS JOIN LATERAL (
      SELECT e.source_platform FROM public.vehicle_events e
      WHERE e.event_status='sold' AND e.ended_at IS NOT NULL AND e.source_platform > p.slug
      ORDER BY e.source_platform LIMIT 1
    ) following(slug)
  ), names AS MATERIALIZED (
    SELECT p.slug, public.market_venue_label(p.slug) AS house FROM platforms p
  ), fresh AS (
    -- Preserve the event grain (not distinct vehicles). Only the rolling
    -- 24 hours need a count. With no visible sale, walk backwards in time
    -- until the first eligible parent or the old 45-day boundary.
    SELECT h.house, sum(a.n)::bigint AS sold_24h, max(coalesce(a.latest,b.latest)) AS newest
    FROM houses h JOIN names n ON n.house=h.house
    CROSS JOIN LATERAL (
      SELECT count(*) AS n, max(e.ended_at) AS latest
      FROM public.vehicle_events e JOIN public.vehicles v ON v.id=e.vehicle_id
      WHERE e.source_platform=n.slug AND e.event_status='sold' AND e.ended_at IS NOT NULL
        AND e.ended_at > now() - interval '24 hours' AND e.ended_at <= now()
        AND v.is_public IS TRUE AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
    ) a
    LEFT JOIN LATERAL (
      SELECT e.ended_at AS latest
      FROM public.vehicle_events e
      CROSS JOIN LATERAL (
        SELECT 1 FROM public.vehicles v WHERE v.id=e.vehicle_id
          AND v.is_public IS TRUE AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL OFFSET 0
      ) ok
      WHERE a.latest IS NULL AND e.source_platform=n.slug AND e.event_status='sold' AND e.ended_at IS NOT NULL
        AND e.ended_at > now() - interval '45 days' AND e.ended_at <= now() - interval '24 hours'
      ORDER BY e.ended_at DESC NULLS LAST LIMIT 1
    ) b ON true
    GROUP BY h.house
  ), nxt AS (
    -- The next sale on the house's own roster that holds a vehicle lot (sale_events with a roster lot of kind auto,
    -- motorcycle or tractor; a sale of models or memorabilia is not a sale of vehicles).
    SELECT DISTINCT ON (s.source_slug) s.source_slug, s.ends_on, s.name
    FROM public.sale_events s
    WHERE s.ends_on >= current_date
      AND EXISTS (SELECT 1 FROM public.source_targets t
                  WHERE t.source_slug = s.source_slug AND t.sale_event_key = s.sale_event_key
                    AND t.lot_kind = ANY (ARRAY['auto', 'motorcycle', 'tractor']))
    ORDER BY s.source_slug, s.ends_on, s.name
  )
  SELECT h.house, sc.capture_basis, coalesce(sc.series, 0), coalesce(sc.passing, 0),
         sc.e12, sc.c12, round(sc.c12::numeric / nullif(sc.e12, 0), 4),
         sc.ep, sc.cp, round(sc.cp::numeric / nullif(sc.ep, 0), 4),
         coalesce(f.sold_24h, 0), f.newest, sc.as_of,
         coalesce(sc.settling, 0), n.ends_on, n.name
  FROM houses h
  LEFT JOIN sc ON sc.house = h.house
  LEFT JOIN fresh f ON f.house = h.house
  LEFT JOIN nxt n ON n.source_slug = h.slug
  ORDER BY h.ord
$function$;
COMMIT;

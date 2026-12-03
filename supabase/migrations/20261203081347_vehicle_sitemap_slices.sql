-- vehicle_sitemap_slices: the public-vehicle sitemap, stored, so a crawler hit stops walking vehicles.
--
-- Measured 2026-12-02 20:05Z to 2026-12-03 07:40Z (pg_stat_statements): the sitemap's keyset walk of
-- vehicles (select=id,updated_at, is_public, deleted_at is null) ran 7,200 PostgREST pages at 2.3 s each and read
-- 38 GB from disk, about 4 GB/h, while total reads sat at the ~110 GB/h ceiling that preceded the 07:22Z outage.
-- Each page costs a heap read per vehicle. The CDN already caches each sitemap for a day, but every production
-- deploy empties that cache (60 deploys in the window), so crawlers re-ran the walk after each one.
--
-- One row per slice, the uuid's first byte (256 slices; a sitemap bucket is 4 of them), with the public ids and
-- their UTC updated_at day in id order. One slice costs about 5,900 buffers and 2.7 s (EXPLAIN ANALYZE, slice 1d,
-- 4,260 public ids). The job rebuilds a slice once it is 20 hours old, 4 slices every 5 minutes: the first fill
-- takes about 5.3 hours at about 1 GB/h, then the whole set is rebuilt once a day (about 5.6 GB a day, 0.25 GB/h).
-- The reader (nuke_frontend/src/lib/sitemaps.ts) walks vehicles live only for a slice not built yet.
--
-- Tables touched: vehicle_sitemap_slices (new), cron.job (one new job, vehicle-sitemap-slices).
SET lock_timeout = '5s';
SET statement_timeout = '60s';

CREATE TABLE IF NOT EXISTS public.vehicle_sitemap_slices (
  slice smallint PRIMARY KEY CHECK (slice BETWEEN 0 AND 255),
  ids uuid[] NOT NULL,
  lastmods date[] NOT NULL,
  url_count integer NOT NULL,
  built_at timestamptz NOT NULL DEFAULT now(),
  build_ms integer,
  CONSTRAINT vehicle_sitemap_slices_arrays_match CHECK (
    cardinality(ids) = url_count AND cardinality(lastmods) = url_count
  )
);

COMMENT ON TABLE public.vehicle_sitemap_slices IS
  'Fold (20261203081347): public vehicle ids (is_public, not deleted) and their UTC updated_at day, one row per '
  'first byte of the id. Written only by vehicle_sitemap_slices_run (cron vehicle-sitemap-slices); read by the '
  '/sitemap-vehicles/:n.xml routes. Ids here are the ones the public sitemap already publishes.';

ALTER TABLE public.vehicle_sitemap_slices ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS vehicle_sitemap_slices_read ON public.vehicle_sitemap_slices;
CREATE POLICY vehicle_sitemap_slices_read ON public.vehicle_sitemap_slices FOR SELECT TO anon, authenticated USING (true);
REVOKE ALL ON public.vehicle_sitemap_slices FROM anon, authenticated;
GRANT SELECT ON public.vehicle_sitemap_slices TO anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.vehicle_sitemap_slices_run(p_slices integer DEFAULT 4, p_budget interval DEFAULT '30 seconds')
RETURNS integer
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $fn$
DECLARE
  v_started timestamptz := clock_timestamp();
  v_t timestamptz;
  v_slice integer;
  v_lo uuid;
  v_hi uuid;
  v_ids uuid[];
  v_days date[];
  v_done integer := 0;
BEGIN
  FOR v_slice IN
    SELECT s.slice
      FROM generate_series(0, 255) AS s(slice)
      LEFT JOIN public.vehicle_sitemap_slices v ON v.slice = s.slice
     WHERE v.slice IS NULL OR v.built_at < now() - interval '20 hours'
     ORDER BY v.built_at NULLS FIRST, s.slice
     LIMIT greatest(p_slices, 0)
  LOOP
    EXIT WHEN clock_timestamp() - v_started > p_budget;
    v_t := clock_timestamp();
    v_lo := (lpad(to_hex(v_slice), 2, '0') || '000000-0000-0000-0000-000000000000')::uuid;
    v_hi := (lpad(to_hex(v_slice), 2, '0') || 'ffffff-ffff-ffff-ffff-ffffffffffff')::uuid;
    SELECT coalesce(array_agg(id ORDER BY id), '{}'),
           coalesce(array_agg((updated_at AT TIME ZONE 'UTC')::date ORDER BY id), '{}')
      INTO v_ids, v_days
      FROM public.vehicles
     WHERE id >= v_lo AND id <= v_hi
       AND is_public AND deleted_at IS NULL;
    INSERT INTO public.vehicle_sitemap_slices (slice, ids, lastmods, url_count, built_at, build_ms)
    VALUES (v_slice, v_ids, v_days, cardinality(v_ids), now(),
            (extract(epoch FROM clock_timestamp() - v_t) * 1000)::integer)
    ON CONFLICT (slice) DO UPDATE
      SET ids = EXCLUDED.ids, lastmods = EXCLUDED.lastmods, url_count = EXCLUDED.url_count,
          built_at = EXCLUDED.built_at, build_ms = EXCLUDED.build_ms;
    v_done := v_done + 1;
  END LOOP;
  RETURN v_done;
END
$fn$;

COMMENT ON FUNCTION public.vehicle_sitemap_slices_run(integer, interval) IS
  'Writer of vehicle_sitemap_slices (20261203081347): rebuilds up to p_slices slices that are missing or 20 hours '
  'old, oldest first, starting no new slice after p_budget. Returns the number rebuilt.';
REVOKE ALL ON FUNCTION public.vehicle_sitemap_slices_run(integer, interval) FROM PUBLIC, anon, authenticated;

DO $sched$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_namespace WHERE nspname = 'cron') THEN
    IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'vehicle-sitemap-slices') THEN
      PERFORM cron.schedule('vehicle-sitemap-slices', '2-59/5 * * * *',
        $job$SET client_min_messages = error; SET statement_timeout = '55s'; SET lock_timeout = '5s'; SELECT public.vehicle_sitemap_slices_run(4);$job$);
    END IF;
  END IF;
END
$sched$;

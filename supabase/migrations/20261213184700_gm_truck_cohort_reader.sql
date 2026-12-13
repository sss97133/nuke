-- gm_truck_cohort_reader (20261213184700): a collector's cohort with its own numbers, and the nine expectations as a check.
--
-- WHY. "1973-87 K10 short bed 4x4" is how a GM truck collector names a market. The family market cannot answer it:
-- generation is a model group (model_group_members, axis generation), series / bed / drive are per-vehicle facts
-- (vehicle_nomenclature, source gm_truck_decode_v1). This joins the two by vehicle_id and stores the answer.
--
-- WHAT.
--  gm_truck_cohort_snapshot       one row per (generation group, series, bed length, driven wheels); '*' = any.
--                                 sold count, median, the last-12-month median against the 12 months before, and the
--                                 newest live asks priced below the cohort median. Written only by the refresh.
--  gm_truck_cohort_refresh()      rebuilds every row from keyed rows; job gm-truck-cohort-refresh, hourly at :33.
--  gm_truck_cohort(generation, series, bed, drive)   the reader (anon): one primary-key read of the snapshot.
--  gm_truck_collector_acceptance() the nine collector expectations, each pass / fail with its number.
--  gm_truck_acceptance_runs       one row per day and item; job gm-truck-acceptance, daily at 09:41 UTC.
--
-- A truck counts in a cohort only when its fact is filled: a truck with no bed length read is in the '*' bed rows and
-- in no 'short' / 'long' row. Rows whose VIN disputes the stored year or make are left out. Prices: mv_family_sales.usd
-- (one sale per vehicle); asks: classified_asks_live (live_until > now(), current_price > 0), public vehicles only.
--
-- Tables written: gm_truck_cohort_snapshot (new), gm_truck_acceptance_runs (new). Everything else is read only.
-- Needs 20261213171300 (vehicle_nomenclature facts) and 20261213163700 (model_groups); the guard below refuses without them.

DO $guard$
BEGIN
  IF to_regclass('public.model_group_members') IS NULL OR to_regclass('public.model_groups') IS NULL THEN
    RAISE EXCEPTION 'gm_truck_cohort_reader: model_groups / model_group_members are not deployed yet (20261213163700)';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'vehicle_nomenclature' AND column_name = 'decode_scope') THEN
    RAISE EXCEPTION 'gm_truck_cohort_reader: vehicle_nomenclature.decode_scope is not deployed yet (20261213171300)';
  END IF;
END $guard$;

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

CREATE TABLE IF NOT EXISTS public.gm_truck_cohort_snapshot (
  generation_key text NOT NULL REFERENCES public.model_groups (group_key) ON DELETE CASCADE,
  series         text NOT NULL DEFAULT '*',
  bed_length     text NOT NULL DEFAULT '*',
  driven_wheels  text NOT NULL DEFAULT '*',
  vehicles       integer NOT NULL,
  sold           integer NOT NULL,
  median_usd     numeric,
  sold_12m       integer NOT NULL DEFAULT 0,
  median_12m     numeric,
  sold_prior_12m integer NOT NULL DEFAULT 0,
  median_prior_12m numeric,
  change_12m     numeric,
  newest_sale    date,
  live_asks      integer NOT NULL DEFAULT 0,
  asks_below     integer NOT NULL DEFAULT 0,
  asks_below_newest jsonb NOT NULL DEFAULT '[]'::jsonb,
  computed_at    timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (generation_key, series, bed_length, driven_wheels)
);
COMMENT ON TABLE public.gm_truck_cohort_snapshot IS
  'gm_truck_cohort_reader: one row per GM truck cohort (generation model group x series x bed length x driven wheels; * = any). sold / median_usd over mv_family_sales, change_12m = median of the last 365 days over the 365 before (NULL under 10 sales either side), asks_below_newest = up to 5 newest live classified asks under median_usd. Written only by gm_truck_cohort_refresh(); read through gm_truck_cohort().';
ALTER TABLE public.gm_truck_cohort_snapshot ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.gm_truck_cohort_snapshot FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.gm_truck_cohort_snapshot TO service_role;

CREATE TABLE IF NOT EXISTS public.gm_truck_acceptance_runs (
  run_date    date NOT NULL DEFAULT current_date,
  item        integer NOT NULL CHECK (item BETWEEN 1 AND 9),
  expectation text NOT NULL,
  pass        boolean NOT NULL,
  n           bigint,
  of_n        bigint,
  detail      text,
  measured_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (run_date, item)
);
COMMENT ON TABLE public.gm_truck_acceptance_runs IS
  'gm_truck_cohort_reader: the nine GM truck collector expectations (owner, 2026-12-13), one row per day and item: pass, the number n of of_n, and what is missing. Written only by gm_truck_acceptance_record().';
ALTER TABLE public.gm_truck_acceptance_runs ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.gm_truck_acceptance_runs FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.gm_truck_acceptance_runs TO service_role;

CREATE OR REPLACE FUNCTION public.gm_truck_cohort_refresh()
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $fn$
DECLARE t0 timestamptz := clock_timestamp(); n_rows int; n_gone int;
BEGIN
  IF NOT pg_try_advisory_xact_lock(hashtext('gm_truck_cohort_refresh')) THEN
    RETURN jsonb_build_object('skipped', 'another refresh holds the lock');
  END IF;
  DROP TABLE IF EXISTS pg_temp._gtc;
  CREATE TEMP TABLE _gtc ON COMMIT DROP AS
  WITH t AS (
    SELECT n.vehicle_id, g.group_key AS gen, n.series, n.bed_length, n.driven_wheels
      FROM public.vehicle_nomenclature n
      JOIN public.model_group_members m ON m.vehicle_id = n.vehicle_id AND m.axis = 'generation'
      JOIN public.model_groups g ON g.id = m.group_id
     WHERE n.decode_scope = 'in' AND n.source = 'gm_truck_decode_v1'
       AND NOT (coalesce(n.conflicts, '{}'::jsonb) ?| ARRAY['year', 'make'])),
  tv AS (
    SELECT t.*, fs.usd, fs.sale_date, a.current_price AS ask, a.listed_at, a.source_platform, a.year AS ask_year
      FROM t
      LEFT JOIN public.mv_family_sales fs ON fs.vehicle_id = t.vehicle_id AND fs.usd > 0
      LEFT JOIN LATERAL (
        SELECT l.current_price, l.listed_at, l.source_platform, l.year
          FROM public.classified_asks_live l
          JOIN public.vehicles v ON v.id = l.vehicle_id AND v.is_public = true AND v.deleted_at IS NULL
         WHERE l.vehicle_id = t.vehicle_id AND l.live_until > now() AND l.current_price > 0
         ORDER BY l.listed_at DESC NULLS LAST LIMIT 1) a ON true),
  c AS (
    SELECT gen, series, bed_length, driven_wheels,
           grouping(series) AS gs, grouping(bed_length) AS gb, grouping(driven_wheels) AS gd,
           count(*)::int AS vehicles, count(usd)::int AS sold,
           percentile_cont(0.5) WITHIN GROUP (ORDER BY usd) AS median_usd,
           (count(usd) FILTER (WHERE sale_date > current_date - 365))::int AS sold_12m,
           percentile_cont(0.5) WITHIN GROUP (ORDER BY usd) FILTER (WHERE sale_date > current_date - 365) AS median_12m,
           (count(usd) FILTER (WHERE sale_date > current_date - 730 AND sale_date <= current_date - 365))::int AS sold_prior_12m,
           percentile_cont(0.5) WITHIN GROUP (ORDER BY usd) FILTER (WHERE sale_date > current_date - 730 AND sale_date <= current_date - 365) AS median_prior_12m,
           max(sale_date) AS newest_sale, count(ask)::int AS live_asks,
           jsonb_agg(jsonb_build_object('vehicle_id', vehicle_id, 'ask_usd', ask, 'listed_at', listed_at, 'source', source_platform, 'year', ask_year)
                     ORDER BY listed_at DESC NULLS LAST) FILTER (WHERE ask IS NOT NULL) AS asks
      FROM tv
     GROUP BY gen, CUBE (series, bed_length, driven_wheels))
  SELECT c.gen, CASE WHEN c.gs = 1 THEN '*' ELSE c.series END AS series, CASE WHEN c.gb = 1 THEN '*' ELSE c.bed_length END AS bed_length,
         CASE WHEN c.gd = 1 THEN '*' ELSE c.driven_wheels END AS driven_wheels,
         c.vehicles, c.sold, round(c.median_usd::numeric) AS median_usd, c.sold_12m, round(c.median_12m::numeric) AS median_12m,
         c.sold_prior_12m, round(c.median_prior_12m::numeric) AS median_prior_12m,
         CASE WHEN c.sold_12m >= 10 AND c.sold_prior_12m >= 10 AND c.median_prior_12m > 0
              THEN round((c.median_12m / c.median_prior_12m - 1)::numeric, 4) END AS change_12m,
         c.newest_sale, c.live_asks,
         (SELECT count(*)::int FROM jsonb_array_elements(coalesce(c.asks, '[]'::jsonb)) e WHERE (e ->> 'ask_usd')::numeric < c.median_usd) AS asks_below,
         coalesce((SELECT jsonb_agg(x.e) FROM (SELECT e FROM jsonb_array_elements(coalesce(c.asks, '[]'::jsonb)) WITH ORDINALITY q(e, o)
                                               WHERE (e ->> 'ask_usd')::numeric < c.median_usd ORDER BY o LIMIT 5) x), '[]'::jsonb) AS asks_below_newest
    FROM c
   -- a truck whose fact was not read is in the '*' rows only
   WHERE (c.gs = 1 OR c.series IS NOT NULL) AND (c.gb = 1 OR c.bed_length IS NOT NULL) AND (c.gd = 1 OR c.driven_wheels IS NOT NULL);

  INSERT INTO public.gm_truck_cohort_snapshot AS s (generation_key, series, bed_length, driven_wheels, vehicles, sold, median_usd, sold_12m,
         median_12m, sold_prior_12m, median_prior_12m, change_12m, newest_sale, live_asks, asks_below, asks_below_newest, computed_at)
  SELECT gen, series, bed_length, driven_wheels, vehicles, sold, median_usd, sold_12m, median_12m, sold_prior_12m, median_prior_12m,
         change_12m, newest_sale, live_asks, asks_below, asks_below_newest, now() FROM _gtc
  ON CONFLICT (generation_key, series, bed_length, driven_wheels) DO UPDATE SET
         vehicles = EXCLUDED.vehicles, sold = EXCLUDED.sold, median_usd = EXCLUDED.median_usd, sold_12m = EXCLUDED.sold_12m,
         median_12m = EXCLUDED.median_12m, sold_prior_12m = EXCLUDED.sold_prior_12m, median_prior_12m = EXCLUDED.median_prior_12m,
         change_12m = EXCLUDED.change_12m, newest_sale = EXCLUDED.newest_sale, live_asks = EXCLUDED.live_asks,
         asks_below = EXCLUDED.asks_below, asks_below_newest = EXCLUDED.asks_below_newest, computed_at = EXCLUDED.computed_at;
  GET DIAGNOSTICS n_rows = ROW_COUNT;
  DELETE FROM public.gm_truck_cohort_snapshot s
   WHERE NOT EXISTS (SELECT 1 FROM _gtc x WHERE x.gen = s.generation_key AND x.series = s.series
                        AND x.bed_length = s.bed_length AND x.driven_wheels = s.driven_wheels);
  GET DIAGNOSTICS n_gone = ROW_COUNT;
  RETURN jsonb_build_object('cohorts', n_rows, 'removed', n_gone, 'ms', round(extract(epoch FROM clock_timestamp() - t0) * 1000));
END $fn$;
COMMENT ON FUNCTION public.gm_truck_cohort_refresh() IS
  'gm_truck_cohort_reader: rebuilds gm_truck_cohort_snapshot from vehicle_nomenclature x model_group_members (generation) x mv_family_sales x classified_asks_live. Job gm-truck-cohort-refresh.';
REVOKE ALL ON FUNCTION public.gm_truck_cohort_refresh() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.gm_truck_cohort_refresh() TO service_role;

CREATE OR REPLACE FUNCTION public.gm_truck_cohort(p_generation text, p_series text DEFAULT NULL, p_bed text DEFAULT NULL, p_drive text DEFAULT NULL)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $fn$
  SELECT coalesce(
    (SELECT jsonb_build_object(
        'found', true,
        'cohort', jsonb_build_object('generation', g.group_key, 'generation_label', g.label, 'year_from', g.year_from, 'year_to', g.year_to,
                                     'series', nullif(s.series, '*'), 'bed_length', nullif(s.bed_length, '*'), 'driven_wheels', nullif(s.driven_wheels, '*')),
        'vehicles', s.vehicles, 'sold', s.sold, 'median_usd', s.median_usd, 'newest_sale', s.newest_sale,
        'last_12_months', jsonb_build_object('sold', s.sold_12m, 'median_usd', s.median_12m),
        'prior_12_months', jsonb_build_object('sold', s.sold_prior_12m, 'median_usd', s.median_prior_12m),
        'change_12m', s.change_12m,
        'change_12m_basis', CASE WHEN s.change_12m IS NULL THEN 'under 10 sales in one of the two years' ELSE 'median of the last 365 days over the 365 before' END,
        'live_asks', s.live_asks, 'asks_below_median', s.asks_below, 'asks_below_median_newest', s.asks_below_newest,
        'sources', jsonb_build_object('facts', 'vehicle_nomenclature (gm_truck_decode_v1)', 'generation', 'model_group_members',
                                      'sales', 'mv_family_sales', 'asks', 'classified_asks_live'),
        'as_of', s.computed_at)
       FROM public.gm_truck_cohort_snapshot s JOIN public.model_groups g ON g.group_key = s.generation_key
      WHERE s.generation_key = p_generation AND s.series = coalesce(nullif(btrim(p_series), ''), '*')
        AND s.bed_length = coalesce(nullif(lower(btrim(p_bed)), ''), '*') AND s.driven_wheels = coalesce(nullif(upper(btrim(p_drive)), ''), '*')),
    jsonb_build_object('found', false, 'cohort', jsonb_build_object('generation', p_generation, 'series', p_series, 'bed_length', p_bed, 'driven_wheels', p_drive)))
$fn$;
COMMENT ON FUNCTION public.gm_truck_cohort(text, text, text, text) IS
  'gm_truck_cohort_reader: one GM truck cohort (generation group_key, e.g. gm_ck_gen3; series e.g. K10; bed short | long; drive 2WD | 4WD; NULL = any) with sold count, median, 12-month change and the newest live asks under the median, from the stored snapshot.';
REVOKE ALL ON FUNCTION public.gm_truck_cohort(text, text, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.gm_truck_cohort(text, text, text, text) TO anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.gm_truck_collector_acceptance()
RETURNS TABLE (item integer, expectation text, pass boolean, n bigint, of_n bigint, detail text)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $fn$
DECLARE
  v_in bigint; a bigint; b bigint; c bigint; v_txt text; v_plat uuid;
BEGIN
  SELECT count(*) INTO v_in FROM public.vehicle_nomenclature WHERE decode_scope = 'in' AND source = 'gm_truck_decode_v1';
  SELECT id INTO v_plat FROM public.model_groups WHERE group_key = 'gm_ck';

  -- 1 generations by their collector names, Chevrolet and GMC together and splittable
  SELECT count(*) FILTER (WHERE x.chev > 0 AND x.gmc > 0), count(*), string_agg(x.label || ' ' || x.chev || '+' || x.gmc, '; ' ORDER BY x.year_from)
    INTO a, b, v_txt
    FROM (SELECT g.label, g.year_from,
                 (SELECT count(*) FROM public.model_group_members m JOIN public.vehicle_nomenclature n ON n.vehicle_id = m.vehicle_id
                   WHERE m.group_id = g.id AND n.make = 'Chevrolet') AS chev,
                 (SELECT count(*) FROM public.model_group_members m JOIN public.vehicle_nomenclature n ON n.vehicle_id = m.vehicle_id
                   WHERE m.group_id = g.id AND n.make = 'GMC') AS gmc
            FROM public.model_groups g WHERE g.platform_id = v_plat AND g.axis = 'generation') x;
  RETURN QUERY SELECT 1, 'generations by collector name, Chevrolet and GMC together and splittable', coalesce(a = b AND b >= 7, false), a, b,
                      'generation groups holding decoded trucks of both makes (Chevrolet+GMC): ' || coalesce(v_txt, 'none');

  -- 2 series read correctly; a truck is never a C with four driven wheels
  SELECT count(*) FILTER (WHERE series IS NOT NULL),
         count(*) FILTER (WHERE (drive_type IN ('C', 'R') AND driven_wheels = '4WD') OR (drive_type IN ('K', 'V') AND driven_wheels = '2WD')),
         count(*) FILTER (WHERE conflicts ?| ARRAY['driven_wheels', 'weight_class'])
    INTO a, b, c FROM public.vehicle_nomenclature WHERE decode_scope = 'in' AND source = 'gm_truck_decode_v1';
  RETURN QUERY SELECT 2, 'series read correctly (C / K / R / V, weight), unknown when the evidence is absent', v_in > 0 AND b = 0 AND a >= 0.8 * v_in, a, v_in,
                      'series filled; ' || b || ' rows contradict their own letter; ' || c || ' held as VIN-against-title conflicts; ' || (v_in - a) || ' unknown';

  -- 3 trim is a ladder, never the model
  SELECT count(*) FILTER (WHERE trim IS NOT NULL),
         count(*) FILTER (WHERE lower(model) IN ('silverado', 'cheyenne', 'scottsdale', 'sierra', 'sierra classic', 'high sierra', 'custom deluxe'))
    INTO a, b FROM public.vehicle_nomenclature WHERE decode_scope = 'in' AND source = 'gm_truck_decode_v1';
  RETURN QUERY SELECT 3, 'trim as an era ladder, not a model', v_in > 0 AND b = 0 AND a > 0, a, v_in,
                      'trucks with a trim read; ' || b || ' rows carry a trim word as the model';

  -- 4 the price drivers are filterable facts: each one read on at least half the trucks
  SELECT least(count(bed_length), count(bed_style), count(cab_style), count(driven_wheels), count(coalesce(engine_factory, engine_current)), count(transmission_type)),
         'bed length ' || count(bed_length) || ', bed style ' || count(bed_style) || ', cab ' || count(cab_style) || ', driven wheels ' || count(driven_wheels)
         || ', engine ' || count(coalesce(engine_factory, engine_current)) || ', transmission ' || count(transmission_type)
         || ', dually ' || count(*) FILTER (WHERE is_dually) || ', factory A/C ' || count(*) FILTER (WHERE factory_ac)
    INTO a, v_txt FROM public.vehicle_nomenclature WHERE decode_scope = 'in' AND source = 'gm_truck_decode_v1';
  RETURN QUERY SELECT 4, 'price drivers as filterable facts (bed, cab, drive, engine, transmission, A/C)', v_in > 0 AND a >= 0.5 * v_in, a, v_in,
                      'least-read driver against trucks in scope; ' || coalesce(v_txt, '');

  -- 5 bodies on the platform distinct but related; other lines kept out
  SELECT count(*) FILTER (WHERE decode_scope = 'in' AND body_designation IS NOT NULL),
         count(*) FILTER (WHERE decode_scope = 'excluded'),
         count(*) FILTER (WHERE decode_scope = 'in' AND conflicts ? 'scope')
    INTO a, b, c FROM public.vehicle_nomenclature WHERE source = 'gm_truck_decode_v1';
  RETURN QUERY SELECT 5, 'bodies distinct but related (Blazer, Jimmy, Suburban, Panel); S-series, El Camino and others kept out', v_in > 0 AND a >= 0.8 * v_in, a, v_in,
                      'trucks with a body read; ' || b || ' kept out by rule; ' || c || ' in scope by VIN with a title that names another line';

  -- 6 special editions
  SELECT count(*) FILTER (WHERE is_special_edition), count(DISTINCT special_edition_name) INTO a, b
    FROM public.vehicle_nomenclature WHERE decode_scope = 'in' AND source = 'gm_truck_decode_v1';
  RETURN QUERY SELECT 6, 'special editions (454 SS, Big 10, Longhorn, Highlander ...)', false, a, v_in,
                      b || ' edition names read; no rule yet for Heavy Half years, Indy Hauler, Olympic, Spirit of ''76, Street Coupe (no page found that prints their years)';

  -- 7 VIN and SPID / RPO decode
  SELECT count(vin_format), count(package_code) INTO a, b FROM public.vehicle_nomenclature WHERE decode_scope = 'in' AND source = 'gm_truck_decode_v1';
  RETURN QUERY SELECT 7, 'VIN (13 and 17 characters) and SPID / RPO decode', false, a, v_in,
                      'trucks with a VIN layout read; ' || b || ' with an RPO code read from text; not decoded: pre-1960 serials, GMC 1960-71 VINs, RPO codes on SPID label photos';

  -- 8 restomod against stock
  SELECT count(*) FILTER (WHERE build_class = 'modified'), count(*) FILTER (WHERE build_class = 'stock_claimed') INTO a, b
    FROM public.vehicle_nomenclature WHERE decode_scope = 'in' AND source = 'gm_truck_decode_v1';
  RETURN QUERY SELECT 8, 'restomod against stock as facts', a > 0 AND b > 0, a + b, v_in,
                      a || ' modified (named changes in mods), ' || b || ' claimed stock; the rest state neither';

  -- 9 a cohort with its own numbers
  SELECT s.sold, 'gm_ck_gen3 K10 short 4WD: sold ' || s.sold || ', median ' || s.median_usd || ', 12-month change ' || coalesce(s.change_12m::text, 'unknown')
                 || ', live asks under the median ' || s.asks_below || ', as of ' || to_char(s.computed_at, 'YYYY-MM-DD HH24:MI')
    INTO a, v_txt FROM public.gm_truck_cohort_snapshot s
   WHERE s.generation_key = 'gm_ck_gen3' AND s.series = 'K10' AND s.bed_length = 'short' AND s.driven_wheels = '4WD' AND s.computed_at > now() - interval '26 hours';
  SELECT count(*) INTO b FROM public.gm_truck_cohort_snapshot;
  RETURN QUERY SELECT 9, 'comparable cohorts with their own numbers (1973-87 K10 short bed 4x4)', coalesce(a, 0) >= 5, coalesce(a, 0), b,
                      coalesce(v_txt, 'no fresh snapshot row for gm_ck_gen3 K10 short 4WD') || '; of = cohorts stored';
END $fn$;
COMMENT ON FUNCTION public.gm_truck_collector_acceptance() IS
  'gm_truck_cohort_reader: the nine GM truck collector expectations (owner, 2026-12-13) measured now: pass / fail, n of of_n, and what is missing.';
REVOKE ALL ON FUNCTION public.gm_truck_collector_acceptance() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.gm_truck_collector_acceptance() TO service_role;

CREATE OR REPLACE FUNCTION public.gm_truck_acceptance_record()
RETURNS integer LANGUAGE sql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $fn$
  WITH w AS (
    INSERT INTO public.gm_truck_acceptance_runs AS r (run_date, item, expectation, pass, n, of_n, detail, measured_at)
    SELECT current_date, a.item, a.expectation, a.pass, a.n, a.of_n, a.detail, now() FROM public.gm_truck_collector_acceptance() a
    ON CONFLICT (run_date, item) DO UPDATE SET expectation = EXCLUDED.expectation, pass = EXCLUDED.pass, n = EXCLUDED.n,
           of_n = EXCLUDED.of_n, detail = EXCLUDED.detail, measured_at = EXCLUDED.measured_at
    RETURNING 1)
  SELECT count(*)::int FROM w
$fn$;
REVOKE ALL ON FUNCTION public.gm_truck_acceptance_record() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.gm_truck_acceptance_record() TO service_role;

COMMIT;

SELECT cron.schedule('gm-truck-cohort-refresh', '33 * * * *',
  $c$SET client_min_messages = error; SET statement_timeout = '25s'; SET lock_timeout = '2s'; SELECT public.gm_truck_cohort_refresh();$c$);
SELECT cron.schedule('gm-truck-acceptance', '41 9 * * *',
  $c$SET client_min_messages = error; SET statement_timeout = '25s'; SET lock_timeout = '2s'; SELECT public.gm_truck_acceptance_record();$c$);

-- asset_lot_next_department reads a 30-minute coverage cache instead of recomputing asset_lot_coverage on every call.
--
-- WHY (measured 2026-12-01 00:20-00:40 AST, read-only, pg_stat_statements since the 2026-11-27 04:24 UTC restart):
--   * The RPC asset_lot_next_department (called once per run by extract-bonhams-typesense, land-art mode) ran 573 times,
--     8,983 s total, mean 15.7 s, and wrote 230 GB of temp files and read 463 GB from disk: about 400 MB of temp spill and
--     800 MB of reads per call. Every call runs asset_lot_coverage(), which re-aggregates every auction_lot observation
--     of the source with count(DISTINCT asset_id) just to choose one department.
--   * asset_lot_coverage('bonhams') alone took 11.2 s (2026-12-01 00:40 AST, warm).
-- WHAT:
--   * public.asset_lot_coverage_cache: one row per (source, department) from asset_lot_coverage(), with refreshed_at.
--   * public.asset_lot_coverage_cache_refresh(slug|null): rebuilds the rows for every source that has a
--     house_department_facet census (today bonhams and mecum). pg_cron job asset-lot-coverage-cache-refresh, :07 and :37.
--   * asset_lot_next_department: same signature, same ordering rule, same service_role gate. Reads the cache when the
--     source's rows were refreshed within 2 h; otherwise falls back to the live asset_lot_coverage() so the walk never
--     stops if the refresh job fails. A pick can be up to ~30 min stale; the walk keeps its own per-department page
--     cursor (asset_lot_walk_cursor), so repeating a department advances pages rather than re-reading them.
-- ROLLBACK: restore asset_lot_next_department from 20261108200000_asset_lot_walk.sql (LANGUAGE sql body), then
--   select cron.unschedule('asset-lot-coverage-cache-refresh'); drop function public.asset_lot_coverage_cache_refresh(text);
--   drop table public.asset_lot_coverage_cache;

SET lock_timeout = '5s';

CREATE TABLE IF NOT EXISTS public.asset_lot_coverage_cache (
  source_slug        text        NOT NULL,
  department_code    text        NOT NULL,
  department_name    text,
  house_lots         integer,
  house_priced_lots  integer,
  landed_lots        bigint      NOT NULL DEFAULT 0,
  landed_priced_lots bigint      NOT NULL DEFAULT 0,
  first_sale_year    integer,
  last_sale_year     integer,
  census_at          timestamptz,
  refreshed_at       timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (source_slug, department_code)
);
COMMENT ON TABLE public.asset_lot_coverage_cache IS
  'Cache of asset_lot_coverage(source) for asset_lot_next_department; rebuilt by cron asset-lot-coverage-cache-refresh every 30 min. Derived, safe to rebuild.';
ALTER TABLE public.asset_lot_coverage_cache ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.asset_lot_coverage_cache FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.asset_lot_coverage_cache_refresh(p_source_slug text DEFAULT NULL)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE
  s text;
  k integer;
  n integer := 0;
BEGIN
  FOR s IN
    SELECT DISTINCT os.slug
    FROM public.source_census c
    JOIN public.observation_sources os ON os.id = c.source_id
    WHERE c.census_method = 'house_department_facet'
      AND (p_source_slug IS NULL OR os.slug = p_source_slug)
    ORDER BY 1
  LOOP
    DELETE FROM public.asset_lot_coverage_cache WHERE source_slug = s;
    INSERT INTO public.asset_lot_coverage_cache
      (source_slug, department_code, department_name, house_lots, house_priced_lots, landed_lots, landed_priced_lots,
       first_sale_year, last_sale_year, census_at, refreshed_at)
    SELECT s, c.department_code, c.department_name, c.house_lots, c.house_priced_lots, c.landed_lots, c.landed_priced_lots,
           c.first_sale_year, c.last_sale_year, c.census_at, now()
    FROM public.asset_lot_coverage(s) c
    WHERE c.department_code IS NOT NULL
    ON CONFLICT (source_slug, department_code) DO NOTHING;
    GET DIAGNOSTICS k = ROW_COUNT;
    n := n + k;
  END LOOP;
  RETURN n;
END
$function$;
REVOKE ALL ON FUNCTION public.asset_lot_coverage_cache_refresh(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.asset_lot_coverage_cache_refresh(text) TO service_role;

CREATE OR REPLACE FUNCTION public.asset_lot_next_department(p_source_slug text, p_departments text[])
RETURNS text
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE
  v text;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN
    RETURN NULL;
  END IF;
  IF EXISTS (SELECT 1 FROM public.asset_lot_coverage_cache k
             WHERE k.source_slug = p_source_slug AND k.refreshed_at > now() - interval '2 hours') THEN
    SELECT k.department_code INTO v
    FROM public.asset_lot_coverage_cache k
    WHERE k.source_slug = p_source_slug
      AND k.department_code = ANY (p_departments) AND coalesce(k.house_lots, 0) > 0
    ORDER BY k.landed_lots::numeric / k.house_lots ASC, k.house_lots DESC, k.department_code
    LIMIT 1;
  ELSE
    SELECT c.department_code INTO v
    FROM public.asset_lot_coverage(p_source_slug) c
    WHERE c.department_code = ANY (p_departments) AND coalesce(c.house_lots, 0) > 0
    ORDER BY c.landed_lots::numeric / c.house_lots ASC, c.house_lots DESC, c.department_code
    LIMIT 1;
  END IF;
  RETURN v;
END
$function$;


-- Fill once now, then every 30 minutes.
SET statement_timeout = '120s';
SELECT public.asset_lot_coverage_cache_refresh(NULL);
SELECT cron.schedule('asset-lot-coverage-cache-refresh', '7,37 * * * *',
  $c$SET statement_timeout = '120s'; SET lock_timeout = '5s'; SELECT public.asset_lot_coverage_cache_refresh(NULL);$c$);

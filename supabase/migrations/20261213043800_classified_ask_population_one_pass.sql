-- classified-asks-live-fold has one 50 s budget for all stages. The population refresh
-- called population_of(h) three times per window after subquery flattening (PG17).
-- Group the required columns once, by disjoint time band and the three breakdown keys.
-- Only the summaries participate in more than one window. The independent single-window
-- reader stays the oracle and stale-window fallback. No refresh runs during deployment.
-- Revert by restoring classified_ask_board_population_refresh() from 20261203123700.
-- Contract: supabase/sql/test_classified_asks_live.sql.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '10s';

-- Preserve the existing definer's grants and refuse a different writer or reader contract.
DO $guard$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_proc
    WHERE oid = to_regprocedure('public.classified_ask_board_population_refresh()')
      AND md5(prosrc) IN ('ed12c827833e8a04a33b15aaab2debac', 'a2ed8bc63c3685303ca0ee189fe27fee')
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_proc
    WHERE oid = to_regprocedure('public.classified_ask_board_population_of(integer)')
      AND md5(prosrc) = '75662f0c4ce87e793768f6e45ec26015'
  ) THEN
    RAISE EXCEPTION 'Classified ask population functions changed or missing. Check the single-window contract before replacing the refresh.';
  END IF;
END
$guard$;

CREATE OR REPLACE FUNCTION public.classified_ask_board_population_refresh()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $fn$
DECLARE
  v_w integer[];
  v_since timestamptz[];
  v_n integer;
BEGIN
  SELECT array_agg(DISTINCT least(greatest(x::integer, 1), 2160)) INTO v_w
  FROM public.platform_config c, jsonb_array_elements_text(c.config_value->'population_windows') x
  WHERE c.config_key = 'classified_asks_live_fold' AND x ~ '^[0-9]{1,4}$';

  -- Widest window first makes the corresponding inclusive lower bounds ascending.
  SELECT array_agg(h ORDER BY h DESC), array_agg(now() - make_interval(hours => h) ORDER BY h DESC)
  INTO v_w, v_since
  FROM unnest(coalesce(v_w, '{24,72,168,336,720,2160}'::integer[])) h;

  WITH bands AS MATERIALIZED (
    SELECT width_bucket(f.seen_at, v_since) AS band, f.source_platform, f.tier, upper(f.region_code) AS region,
           max(f.listed_at) AS newest_at, max(f.seen_at) AS newest_seen_at,
           count(*) AS asks, count(f.tier) AS priced, count(f.latitude) AS with_point,
           count(*) FILTER (WHERE f.taste >= 60) AS in_band, count(f.family_id) AS keyed,
           count(*) FILTER (WHERE f.sold_positioned) AS sold,
           count(*) FILTER (WHERE f.asked_positioned) AS asked, count(f.exit7) AS merit
    FROM public.classified_asks_live f
    WHERE f.seen_at >= v_since[1] AND f.live_until > now()
    GROUP BY 1, 2, 3, 4
  ), up AS (
    INSERT INTO public.classified_ask_board_population AS p (window_hours, as_of, since, newest_at, newest_seen_at, population)
    SELECT v_w[i], now(), v_since[i], q.newest_at, q.newest_seen_at, q.population
    FROM generate_subscripts(v_w, 1) i
    CROSS JOIN LATERAL (
      -- An ask of age exactly h hours belongs to h and every wider window.
      WITH b AS MATERIALIZED (SELECT * FROM bands WHERE band >= i)
      SELECT max(newest_at) AS newest_at, max(newest_seen_at) AS newest_seen_at,
        jsonb_build_object(
          'asks', coalesce(sum(asks), 0), 'priced', coalesce(sum(priced), 0),
          'with_point', coalesce(sum(with_point), 0), 'in_band', coalesce(sum(in_band), 0),
          'keyed', coalesce(sum(keyed), 0), 'positioned_sold', coalesce(sum(sold), 0),
          'positioned_asked', coalesce(sum(asked), 0), 'with_merit', coalesce(sum(merit), 0),
          'by_source', coalesce((SELECT jsonb_object_agg(slug, n) FROM (
            SELECT coalesce(public.resolve_platform_slug(raw), raw) AS slug, sum(n) AS n
            FROM (SELECT source_platform AS raw, sum(asks) AS n FROM b GROUP BY 1) r GROUP BY 1) x), '{}'::jsonb),
          'by_tier', coalesce((SELECT jsonb_object_agg(coalesce(tier, 'unpriced'), n) FROM (
            SELECT tier, sum(asks) AS n FROM b GROUP BY 1) x), '{}'::jsonb),
          'by_region', coalesce((SELECT jsonb_object_agg(coalesce(region, 'unplaced'), n) FROM (
            SELECT region, sum(asks) AS n FROM b GROUP BY 1) x), '{}'::jsonb)
        ) AS population
      FROM b
    ) q
    ON CONFLICT (window_hours) DO UPDATE SET as_of = EXCLUDED.as_of, since = EXCLUDED.since, newest_at = EXCLUDED.newest_at,
      newest_seen_at = EXCLUDED.newest_seen_at, population = EXCLUDED.population
    RETURNING 1)
  SELECT count(*) INTO v_n FROM up;
  DELETE FROM public.classified_ask_board_population WHERE window_hours <> ALL (v_w);
  RETURN v_n;
END
$fn$;
COMMIT;

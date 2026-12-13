-- market_pace_series: the homepage's sales/day reader returns a stored answer for the large scopes.
--
-- WHY (prod, 2026-12-13). The homepage headline calls market_pace_series() as anon and shows "Sales pace
-- unavailable" when it is slow. pg_stat_statements: 430 calls, mean 2,566 ms, max 14,684 ms. EXPLAIN ANALYZE of
-- the all-makes scope: 24,437 ms cold (5,159 blocks read), 1,463 ms warm; ('Porsche', NULL) 205-516 ms;
-- ('Tatra', NULL) 63 ms; ('Ford', 'mustang') 6 ms. The cost is the size of the scope: all makes, 48 brands and
-- the few families with 1,000 or more sales rows in v_family_sales_by_venue.
-- WHAT. Same pattern as market_pulse_live (20261213040100).
--   1. market_pace_series_snapshot: one row per scope, the function's own answer and when it was assembled.
--   2. market_pace_series: after its argument check, returns the stored answer when the scope has one. Its body is
--      otherwise untouched, and the stored answer is that body's output for the same arguments. A scope with no
--      row (small brands, most families) is assembled inline as before. A stale row is served, never assembled
--      inline; the refresh below is what keeps it current.
--   3. market_pace_series_snapshot_refresh(min_sales, budget_s): all makes first, then every brand and family at
--      or over min_sales rows, least recently tried first, inside a time budget; a cancelled or failed scope is
--      written to its row and does not undo the others.
--   4. No new job: the refresh is appended to refresh-market-settling-days (hourly at :17, the settling fold the
--      answer reads) and refresh-family-market (09:50Z, the sales fold), each as its own statement after a COMMIT.
-- Freshness: SELECT scope_key, computed_at, compute_ms, last_error FROM market_pace_series_snapshot ORDER BY computed_at;
-- Reversal: TRUNCATE market_pace_series_snapshot (every scope is assembled inline again).

BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

CREATE TABLE IF NOT EXISTS public.market_pace_series_snapshot (
  scope_key    text PRIMARY KEY,
  brand        text,
  family_key   text,
  payload      jsonb,
  computed_at  timestamptz,
  compute_ms   integer,
  attempted_at timestamptz NOT NULL DEFAULT now(),
  last_error   text
);
COMMENT ON TABLE public.market_pace_series_snapshot IS
  'market_pace_series answers per scope (scope_key = brand, unit separator, family_key; both empty = all makes), written by market_pace_series_snapshot_refresh inside refresh-market-settling-days and refresh-family-market. 20261213103700.';
ALTER TABLE public.market_pace_series_snapshot ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.market_pace_series_snapshot FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.market_pace_series_snapshot TO service_role;

DO $patch$
DECLARE
  def text := pg_get_functiondef('public.market_pace_series(text,text)'::regprocedure);
  old_text text; new_text text; n int;
BEGIN
  IF position('pace_snapshot_v1' in def) > 0 THEN
    RETURN;
  END IF;
  old_text := $old$  IF p_family_key IS NOT NULL AND p_brand IS NULL THEN
    RETURN NULL;
  END IF;
$old$;
  new_text := old_text || $new$
  -- pace_snapshot_v1: a scope with a stored answer returns it; market_pace_series_snapshot_refresh assembles it
  IF coalesce(current_setting('app.pace_recompute', true), '') <> '1' THEN
    SELECT s.payload INTO v_out FROM public.market_pace_series_snapshot s
     WHERE s.scope_key = coalesce(p_brand, '') || chr(31) || coalesce(p_family_key, '') AND s.payload IS NOT NULL;
    IF v_out IS NOT NULL THEN
      RETURN v_out;
    END IF;
  END IF;
$new$;
  n := (length(def) - length(replace(def, old_text, ''))) / length(old_text);
  IF n <> 1 THEN
    RAISE EXCEPTION 'market_pace_series anchor drifted: the argument check (found % times)', n;
  END IF;
  EXECUTE replace(def, old_text, new_text);
END
$patch$;

CREATE OR REPLACE FUNCTION public.market_pace_series_snapshot_refresh(p_min_sales integer DEFAULT 1000, p_budget_s integer DEFAULT 80)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  r record; v jsonb; t0 timestamptz := clock_timestamp(); t1 timestamptz;
  n_ok int := 0; n_fail int := 0; n_left int := 0; v_err text;
BEGIN
  PERFORM set_config('app.pace_recompute', '1', true);
  FOR r IN
    WITH scopes AS (
      SELECT NULL::text AS brand, NULL::text AS family_key, 0 AS ord
      UNION ALL
      SELECT s.brand, NULL, 1 FROM public.v_family_sales_by_venue s
       WHERE s.brand IS NOT NULL GROUP BY s.brand HAVING count(*) >= p_min_sales
      UNION ALL
      SELECT s.brand, s.family_key, 2 FROM public.v_family_sales_by_venue s
       WHERE s.brand IS NOT NULL AND s.family_key IS NOT NULL GROUP BY s.brand, s.family_key HAVING count(*) >= p_min_sales
    )
    SELECT c.brand, c.family_key, coalesce(c.brand, '') || chr(31) || coalesce(c.family_key, '') AS scope_key
      FROM scopes c
      LEFT JOIN public.market_pace_series_snapshot k
        ON k.scope_key = coalesce(c.brand, '') || chr(31) || coalesce(c.family_key, '')
     ORDER BY (c.ord = 0) DESC, k.attempted_at NULLS FIRST, c.ord, c.brand, c.family_key
  LOOP
    IF clock_timestamp() - t0 > make_interval(secs => greatest(coalesce(p_budget_s, 0), 0)) THEN
      n_left := n_left + 1;
      CONTINUE;
    END IF;
    t1 := clock_timestamp();
    v_err := NULL;
    BEGIN
      v := public.market_pace_series(r.brand, r.family_key);
      IF v IS NULL THEN v_err := 'no answer'; END IF;
    EXCEPTION
      WHEN query_canceled THEN v_err := 'cancelled after ' || round(extract(epoch FROM clock_timestamp() - t1)) || ' s';
      WHEN OTHERS THEN v_err := left(SQLERRM, 300);
    END;
    IF v_err IS NULL THEN
      INSERT INTO public.market_pace_series_snapshot AS k (scope_key, brand, family_key, payload, computed_at, compute_ms, attempted_at, last_error)
      VALUES (r.scope_key, r.brand, r.family_key, v, clock_timestamp(),
              (extract(epoch FROM clock_timestamp() - t1) * 1000)::int, clock_timestamp(), NULL)
      ON CONFLICT (scope_key) DO UPDATE
        SET payload = EXCLUDED.payload, computed_at = EXCLUDED.computed_at, compute_ms = EXCLUDED.compute_ms,
            attempted_at = EXCLUDED.attempted_at, last_error = NULL;
      n_ok := n_ok + 1;
    ELSE
      INSERT INTO public.market_pace_series_snapshot AS k (scope_key, brand, family_key, attempted_at, last_error)
      VALUES (r.scope_key, r.brand, r.family_key, clock_timestamp(), v_err)
      ON CONFLICT (scope_key) DO UPDATE SET attempted_at = EXCLUDED.attempted_at, last_error = EXCLUDED.last_error;
      n_fail := n_fail + 1;
      -- a cancel has spent this statement's timer: stop here, the rows above are kept
      EXIT WHEN v_err LIKE 'cancelled%';
    END IF;
  END LOOP;
  RETURN jsonb_build_object('assembled', n_ok, 'failed', n_fail, 'not_reached', n_left,
                            'seconds', round(extract(epoch FROM clock_timestamp() - t0)::numeric, 1));
END
$fn$;

COMMENT ON FUNCTION public.market_pace_series_snapshot_refresh(integer, integer) IS
  'Stores market_pace_series answers: all makes first, then each brand and family with at least p_min_sales rows in v_family_sales_by_venue, least recently tried first, inside p_budget_s seconds. Runs inside refresh-market-settling-days and refresh-family-market. 20261213103700.';
REVOKE ALL ON FUNCTION public.market_pace_series_snapshot_refresh(integer, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.market_pace_series_snapshot_refresh(integer, integer) TO service_role;

DO $jobs$
DECLARE j record;
BEGIN
  FOR j IN SELECT jobid, command FROM cron.job
            WHERE jobname IN ('refresh-market-settling-days', 'refresh-family-market')
              AND command NOT LIKE '%market_pace_series_snapshot_refresh%'
  LOOP
    PERFORM cron.alter_job(j.jobid, command := rtrim(rtrim(j.command), ';')
      || '; COMMIT; SET statement_timeout = ''120s''; SELECT public.market_pace_series_snapshot_refresh(1000, 80);');
  END LOOP;
END
$jobs$;

COMMIT;

-- First fill, so the reader has its rows before the next :17. Its own transaction; a failure here is a notice,
-- the hourly refresh fills the table either way.
SET statement_timeout = '150s';
DO $fill$
BEGIN
  PERFORM public.market_pace_series_snapshot_refresh(1000, 100);
EXCEPTION
  WHEN query_canceled THEN RAISE NOTICE 'market_pace_series first fill cancelled';
  WHEN OTHERS THEN RAISE NOTICE 'market_pace_series first fill skipped: %', SQLERRM;
END
$fill$;
RESET statement_timeout;

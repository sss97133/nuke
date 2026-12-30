-- treemap_family_sales: the largest families answer from a stored copy, and none is cut at 12,000 sales.
--
-- WHY (prod, 2026-12-30, logged out, as the iPhone app calls it).
--   Porsche 911: 500 at 15.2 s cold, 4.7 s on the second call. Chevrolet Corvette: 9.2 s cold, 1.3 s second.
--   EXPLAIN (ANALYZE, BUFFERS) for the 911, 10.7 s, 133,574 blocks: one lookup per sale, 13,825 times each, into
--   vehicles (6.4 s, for series, trim, body, title, photo) and vehicle_model_text_decodes (0.9 s), after 2.3 s to read
--   the sales. The cost is the size of the family: 34 families have 1,000 or more dated sales in the five-year window.
--   The rows change once a day, when refresh-family-sales rebuilds mv_family_sales at 10:10Z.
--   The app sends no p_limit, so it got the default 12,000 of the 911's 13,716 sales; the web asks for 15,000.
-- WHAT. The market_pace_series pattern (20261213103700).
--   1. treemap_family_sales_snapshot: one row per family, the function's own answer at 15,000 rows and when it was made.
--   2. treemap_family_sales: returns the stored answer when there is one and its window is at most 3 days old, cut to
--      p_limit. Its body is otherwise untouched; a family with no row is assembled inline as before. The default limit
--      becomes the function's own ceiling, 15,000.
--   3. treemap_family_sales_snapshot_refresh: families at or over p_min_sales, never tried first (largest of them
--      first), then least recently tried, inside a time budget. A family the budget does not reach keeps its older
--      answer, which the reader stops using after 3 days. It assembles as anon, because the reader is SECURITY INVOKER: a stored answer must hold what a
--      logged-out visitor could already read and nothing more.
--   4. No new job: appended to refresh-family-sales after its last statement. That job ran 11 to 76 s over the last 8
--      days against a 306 s budget.
-- Freshness: SELECT brand, family_key, computed_at, compute_ms, last_error FROM treemap_family_sales_snapshot ORDER BY computed_at;
-- Reversal: TRUNCATE treemap_family_sales_snapshot (every family is assembled inline again).

BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

CREATE TABLE IF NOT EXISTS public.treemap_family_sales_snapshot (
  brand        text NOT NULL,
  family_key   text NOT NULL,
  payload      jsonb,
  computed_at  timestamptz,
  compute_ms   integer,
  attempted_at timestamptz NOT NULL DEFAULT now(),
  last_error   text,
  PRIMARY KEY (brand, family_key)
);
COMMENT ON TABLE public.treemap_family_sales_snapshot IS
  'treemap_family_sales answers for the largest families, assembled as anon by treemap_family_sales_snapshot_refresh inside refresh-family-sales. Public data: the reader is SECURITY INVOKER, so anon reads it here. 20261230231800.';
ALTER TABLE public.treemap_family_sales_snapshot ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.treemap_family_sales_snapshot FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.treemap_family_sales_snapshot TO anon, authenticated, service_role;
DROP POLICY IF EXISTS treemap_family_sales_snapshot_read ON public.treemap_family_sales_snapshot;
CREATE POLICY treemap_family_sales_snapshot_read ON public.treemap_family_sales_snapshot
  FOR SELECT TO anon, authenticated USING (true);

DO $patch$
DECLARE
  def text := pg_get_functiondef('public.treemap_family_sales(text,text,integer)'::regprocedure);
  old_begin text := E'BEGIN\n  SELECT _sub._val INTO _res FROM (';
  old_default text := 'p_limit integer DEFAULT 12000';
  new_begin text;
BEGIN
  IF position('family_sales_snapshot_v1' IN def) > 0 THEN
    RETURN;
  END IF;
  new_begin := $new$BEGIN
  -- family_sales_snapshot_v1: a family with a stored answer returns it, cut to p_limit;
  -- treemap_family_sales_snapshot_refresh assembles it
  IF coalesce(current_setting('app.family_sales_recompute', true), '') <> '1' THEN
    SELECT s.payload INTO _res FROM public.treemap_family_sales_snapshot s
     WHERE s.brand = p_brand AND s.family_key = p_family_key AND s.payload IS NOT NULL
       AND (s.payload ->> 'window_from')::date >= current_date - 1828;
    IF _res IS NOT NULL THEN
      IF greatest(p_limit, 1) < (_res ->> 'returned')::integer THEN
        _res := _res || jsonb_build_object(
          'returned', greatest(p_limit, 1),
          'truncated', true,
          'rows', jsonb_path_query_array(_res -> 'rows', '$[0 to $k]', jsonb_build_object('k', greatest(p_limit, 1) - 1)));
      END IF;
      RETURN _res;
    END IF;
  END IF;

  SELECT _sub._val INTO _res FROM ($new$;
  IF (length(def) - length(replace(def, old_begin, ''))) / length(old_begin) <> 1
     OR (length(def) - length(replace(def, old_default, ''))) / length(old_default) <> 1 THEN
    RAISE EXCEPTION 'treemap_family_sales anchors drifted; re-read the function before patching';
  END IF;
  EXECUTE replace(replace(def, old_default, 'p_limit integer DEFAULT 15000'), old_begin, new_begin);
END
$patch$;
COMMENT ON FUNCTION public.treemap_family_sales(text, text, integer) IS
  'One model family''s confirmed sales with a date in the last five years (mv_family_sales) as one jsonb: n in the window, returned (at most 15,000), truncated, window_from, and rows newest first as [vehicle_id, sale_date, usd, source, year, model, trim_badge, sub_model]. One value, so the API''s 1,000-row cap does not apply. The largest families answer from treemap_family_sales_snapshot. 2026-12-30.';

CREATE OR REPLACE FUNCTION public.treemap_family_sales_snapshot_refresh(p_min_sales integer DEFAULT 1000, p_budget_s integer DEFAULT 90)
RETURNS jsonb
LANGUAGE plpgsql
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  r record; v jsonb; v_err text; t0 timestamptz := clock_timestamp(); t1 timestamptz;
  n_ok integer := 0; n_fail integer := 0; n_left integer := 0;
BEGIN
  PERFORM set_config('app.family_sales_recompute', '1', true);
  FOR r IN
    SELECT f.brand, f.family_key
      FROM (SELECT s.brand, s.family_key, count(*) AS n FROM public.mv_family_sales s
             WHERE s.sale_date > current_date - 1826 AND s.sale_date <= current_date
               AND s.brand IS NOT NULL AND s.family_key IS NOT NULL
             GROUP BY 1, 2 HAVING count(*) >= p_min_sales) f
      LEFT JOIN public.treemap_family_sales_snapshot k USING (brand, family_key)
     ORDER BY k.attempted_at NULLS FIRST, f.n DESC, f.brand, f.family_key
  LOOP
    IF clock_timestamp() - t0 > make_interval(secs => greatest(p_budget_s, 0)) THEN
      n_left := n_left + 1;
      CONTINUE;
    END IF;
    t1 := clock_timestamp(); v := NULL; v_err := NULL;
    BEGIN
      PERFORM set_config('role', 'anon', true);
      v := public.treemap_family_sales(r.brand, r.family_key, 15000);
      PERFORM set_config('role', 'none', true);
      IF v IS NULL THEN v_err := 'no answer'; END IF;
    EXCEPTION   -- the subtransaction's rollback restores the role
      WHEN query_canceled THEN v_err := 'cancelled after ' || round(extract(epoch FROM clock_timestamp() - t1)) || ' s';
      WHEN OTHERS THEN v_err := left(SQLERRM, 300);
    END;
    INSERT INTO public.treemap_family_sales_snapshot AS k (brand, family_key, payload, computed_at, compute_ms, attempted_at, last_error)
    VALUES (r.brand, r.family_key, v, CASE WHEN v_err IS NULL THEN clock_timestamp() END,
            (extract(epoch FROM clock_timestamp() - t1) * 1000)::integer, clock_timestamp(), v_err)
    ON CONFLICT (brand, family_key) DO UPDATE
      SET payload = coalesce(EXCLUDED.payload, k.payload), computed_at = coalesce(EXCLUDED.computed_at, k.computed_at),
          compute_ms = EXCLUDED.compute_ms, attempted_at = EXCLUDED.attempted_at, last_error = EXCLUDED.last_error;
    IF v_err IS NULL THEN n_ok := n_ok + 1; ELSE n_fail := n_fail + 1; END IF;
    -- a cancel has spent this statement's timer: stop here, the rows above are kept
    EXIT WHEN v_err LIKE 'cancelled%';
  END LOOP;
  RETURN jsonb_build_object('assembled', n_ok, 'failed', n_fail, 'not_reached', n_left,
                            'seconds', round(extract(epoch FROM clock_timestamp() - t0)::numeric, 1));
END $function$;
COMMENT ON FUNCTION public.treemap_family_sales_snapshot_refresh(integer, integer) IS
  'Stores treemap_family_sales answers for families with at least p_min_sales dated five-year sales, least recently tried first, inside p_budget_s seconds. Runs in refresh-family-sales. 20261230231800.';
REVOKE ALL ON FUNCTION public.treemap_family_sales_snapshot_refresh(integer, integer) FROM PUBLIC, anon, authenticated;

DO $jobs$
DECLARE j record;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN RETURN; END IF;
  SELECT jobid, command INTO j FROM cron.job WHERE jobname = 'refresh-family-sales';
  IF j.jobid IS NULL THEN RAISE EXCEPTION 'refresh-family-sales is not scheduled'; END IF;
  IF position('treemap_family_sales_snapshot_refresh' IN j.command) = 0 THEN
    PERFORM cron.alter_job(j.jobid, command := rtrim(rtrim(j.command), ';')
      || '; COMMIT; SET statement_timeout = ''120s''; SELECT public.treemap_family_sales_snapshot_refresh(1000, 90);');
  END IF;
END
$jobs$;

COMMIT;

-- First fill, largest family first. A failure here is a notice; the daily job fills the table.
SET statement_timeout = '120s';
DO $fill$
BEGIN
  PERFORM public.treemap_family_sales_snapshot_refresh(1000, 60);
EXCEPTION WHEN OTHERS THEN
  RAISE NOTICE 'first fill of treemap_family_sales_snapshot: %', SQLERRM;
END
$fill$;

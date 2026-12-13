-- vehicle_sale_price_untrusted_ids is read from a stored set, rebuilt by its consumers' jobs before they run.
--
-- WHY (prod, 2026-12-13). refresh-feed-mv is the second largest reader of the disk: 1,758,831 blocks read a run,
-- 526 s at 08:20Z, cancelled at 600 s at 12:20Z (and at 04:20Z, 06:20Z). Its plan (index scans and nested loops
-- off, as the job sets them) seq-scans vehicle_events three times and vehicles three times; two of each are the
-- view vehicle_sale_price_untrusted_ids, expanded inline. (That was the plan at 08:07Z; 20261213 #4849 and #4883
-- rewrote the view since, and the plan at 12:55Z scans vehicles three times and vehicle_events once: about 1.34M
-- blocks.) On its own, with the default planner, the view is one pass: EXPLAIN ANALYZE 111 s, 431,789 blocks
-- read, 115,566 ids.
-- The view's readers are three materialized views and nothing else (pg_depend; no function names it):
-- vehicle_valuation_feed (refresh-feed-mv) and mv_treemap_outcomes / mv_treemap_outcomes_prev (treemap-refresh).
-- WHAT.
--   1. vehicle_sale_price_untrusted_ids_live: the view's definition, unchanged, under a new name.
--   2. vehicle_sale_price_untrusted_id_set (vehicle_id pk): its stored result.
--   3. sale_price_untrusted_id_set_refresh(): applies the difference between the live view and the set.
--   4. vehicle_sale_price_untrusted_ids becomes SELECT vehicle_id FROM the set (same name, column and grants, so
--      the three materialized views are untouched).
--   5. Both jobs rebuild the set as their first statement, then COMMIT, then do what they did. So each consumer
--      still reads ids computed minutes before it, by the same rule; the feed refresh no longer carries the
--      view's four scans inside its own plan. Expected: about 1.34M -> 0.95M blocks read per feed run (0.43M of
--      it the set rebuild), and the REFRESH statement itself well under its 600 s limit.
-- Not covered: refresh_vehicle_valuation_feed_safe() called by hand reads the set as last rebuilt (at most one
-- job interval old).
-- Reversal: CREATE OR REPLACE VIEW vehicle_sale_price_untrusted_ids AS SELECT vehicle_id FROM
-- vehicle_sale_price_untrusted_ids_live; and drop the first statement from the two job commands.

SET statement_timeout = '30s';
SET lock_timeout = '5s';

BEGIN;
DO $live$
DECLARE def text;
BEGIN
  IF to_regclass('public.vehicle_sale_price_untrusted_ids_live') IS NULL THEN
    def := pg_get_viewdef('public.vehicle_sale_price_untrusted_ids'::regclass);
    IF def ~ 'vehicle_sale_price_untrusted_id_set' THEN
      RAISE EXCEPTION 'vehicle_sale_price_untrusted_ids already reads the set but the live view is missing';
    END IF;
    EXECUTE 'CREATE VIEW public.vehicle_sale_price_untrusted_ids_live AS ' || def;
  END IF;
END
$live$;
COMMENT ON VIEW public.vehicle_sale_price_untrusted_ids_live IS
  'The rule: vehicles whose sale_price is not trusted (event verification, low-trust sources, outcomes, marks). Read by sale_price_untrusted_id_set_refresh; consumers read vehicle_sale_price_untrusted_ids (the stored set). 20261213124700.';
REVOKE ALL ON public.vehicle_sale_price_untrusted_ids_live FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.vehicle_sale_price_untrusted_ids_live TO service_role;

CREATE TABLE IF NOT EXISTS public.vehicle_sale_price_untrusted_id_set (
  vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles(id) ON DELETE CASCADE,
  added_at   timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE public.vehicle_sale_price_untrusted_id_set IS
  'Stored result of vehicle_sale_price_untrusted_ids_live, rebuilt by sale_price_untrusted_id_set_refresh() as the first statement of refresh-feed-mv and treemap-refresh. Read through the view vehicle_sale_price_untrusted_ids. 20261213124700.';
ALTER TABLE public.vehicle_sale_price_untrusted_id_set ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.vehicle_sale_price_untrusted_id_set FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.vehicle_sale_price_untrusted_id_set TO service_role;

CREATE OR REPLACE FUNCTION public.sale_price_untrusted_id_set_refresh()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE n_add int; n_del int; n_all int; t0 timestamptz := clock_timestamp();
BEGIN
  -- the rule lives in the _live view; a later CREATE OR REPLACE of the public view would bypass the set unseen
  IF pg_get_viewdef('public.vehicle_sale_price_untrusted_ids'::regclass) !~ 'vehicle_sale_price_untrusted_id_set'
     AND coalesce(current_setting('app.untrusted_set_first_fill', true), '') <> '1' THEN
    RAISE EXCEPTION 'vehicle_sale_price_untrusted_ids no longer reads vehicle_sale_price_untrusted_id_set: move the new rule into vehicle_sale_price_untrusted_ids_live and point the view back at the set';
  END IF;
  CREATE TEMP TABLE IF NOT EXISTS _untrusted_now (vehicle_id uuid PRIMARY KEY) ON COMMIT DROP;
  TRUNCATE _untrusted_now;
  INSERT INTO _untrusted_now SELECT DISTINCT l.vehicle_id FROM public.vehicle_sale_price_untrusted_ids_live l
   WHERE l.vehicle_id IS NOT NULL;
  SELECT count(*) INTO n_all FROM _untrusted_now;
  DELETE FROM public.vehicle_sale_price_untrusted_id_set s
   WHERE NOT EXISTS (SELECT FROM _untrusted_now n WHERE n.vehicle_id = s.vehicle_id);
  GET DIAGNOSTICS n_del = ROW_COUNT;
  INSERT INTO public.vehicle_sale_price_untrusted_id_set (vehicle_id)
  SELECT n.vehicle_id FROM _untrusted_now n ON CONFLICT (vehicle_id) DO NOTHING;
  GET DIAGNOSTICS n_add = ROW_COUNT;
  RETURN jsonb_build_object('ids', n_all, 'added', n_add, 'removed', n_del,
                            'seconds', round(extract(epoch FROM clock_timestamp() - t0)::numeric, 1));
END
$fn$;
COMMENT ON FUNCTION public.sale_price_untrusted_id_set_refresh() IS
  'Makes vehicle_sale_price_untrusted_id_set equal to vehicle_sale_price_untrusted_ids_live (adds and removes only the difference). First statement of refresh-feed-mv and treemap-refresh. 20261213124700.';
REVOKE ALL ON FUNCTION public.sale_price_untrusted_id_set_refresh() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.sale_price_untrusted_id_set_refresh() TO service_role;
COMMIT;

-- First fill, before the view reads the set: one pass of the live view (111 s measured). If it fails, the
-- migration stops here and the view still reads the live rule.
DO $closing$
BEGIN
  IF to_regclass('public.monitored_auctions') IS NOT NULL AND EXISTS (SELECT 1 FROM public.monitored_auctions m WHERE m.is_live
      AND ((m.auction_end_time > now() - interval '15 minutes' AND m.auction_end_time <= now() + interval '30 minutes')
        OR (m.is_in_soft_close AND m.auction_end_time > now() - interval '60 minutes'))) THEN
    RAISE EXCEPTION 'a monitored lot is closing: fill vehicle_sale_price_untrusted_id_set after it ends';
  END IF;
END
$closing$;
SET statement_timeout = '10min';
SET app.untrusted_set_first_fill = '1';
SELECT public.sale_price_untrusted_id_set_refresh();
RESET app.untrusted_set_first_fill;
ANALYZE public.vehicle_sale_price_untrusted_id_set;
SET statement_timeout = '30s';

BEGIN;
DO $swap$
BEGIN
  IF NOT EXISTS (SELECT FROM public.vehicle_sale_price_untrusted_id_set)
     AND EXISTS (SELECT FROM public.vehicle_sale_price_untrusted_ids_live) THEN
    RAISE EXCEPTION 'the set is empty while the live view is not: not switching the view';
  END IF;
END
$swap$;
CREATE OR REPLACE VIEW public.vehicle_sale_price_untrusted_ids AS
  SELECT s.vehicle_id FROM public.vehicle_sale_price_untrusted_id_set s;
COMMENT ON VIEW public.vehicle_sale_price_untrusted_ids IS
  'Vehicles whose sale_price is not trusted, as last stored by sale_price_untrusted_id_set_refresh() from vehicle_sale_price_untrusted_ids_live (the rule). 20261213124700.';

DO $jobs$
DECLARE j record; pre text := 'SELECT public.sale_price_untrusted_id_set_refresh(); COMMIT; ';
BEGIN
  -- refresh-feed-mv: the set is rebuilt under the default planner, before the job's planner switches
  SELECT jobid, command INTO j FROM cron.job WHERE jobname = 'refresh-feed-mv';
  IF j.jobid IS NULL THEN RAISE EXCEPTION 'refresh-feed-mv is not scheduled'; END IF;
  IF j.command NOT LIKE '%sale_price_untrusted_id_set_refresh%' THEN
    IF position('SET work_mem' in j.command) = 0 THEN RAISE EXCEPTION 'refresh-feed-mv command changed: %', j.command; END IF;
    PERFORM cron.alter_job(j.jobid, command := replace(j.command, 'SET work_mem', pre || 'SET work_mem'));
  END IF;
  SELECT jobid, command INTO j FROM cron.job WHERE jobname = 'treemap-refresh';
  IF j.jobid IS NULL THEN RAISE EXCEPTION 'treemap-refresh is not scheduled'; END IF;
  IF j.command NOT LIKE '%sale_price_untrusted_id_set_refresh%' THEN
    IF position('SELECT public.treemap_refresh_all()' in j.command) = 0 THEN RAISE EXCEPTION 'treemap-refresh command changed: %', j.command; END IF;
    PERFORM cron.alter_job(j.jobid, command := replace(j.command, 'SELECT public.treemap_refresh_all()', pre || 'SELECT public.treemap_refresh_all()'));
  END IF;
END
$jobs$;
COMMIT;
RESET statement_timeout;
RESET lock_timeout;

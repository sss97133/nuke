-- A watch on what the daily eBay revisit settles, not on whether its request was sent.
--
-- WHY. ebay-motors-revisit asks eBay about 150 stored ads a day and closes the ended ones. Since 2026-12-13 it refused every
-- answer (eBay gives the ad's address on api.ebay.com and the code did not know that host) and returned HTTP 500 each day,
-- while pg_cron showed "succeeded", because the job only sends the request. Ads two months past their end stayed 'active'.
--
-- WHAT. The function writes its counts to system_state 'ebay_revisit_last_run' (calls, ended, repriced, errors).
--   ebay_revisit_watch()  fails when no run has reported for 26 hours, or when half or more of the last run's calls failed,
--                         or when that run asked eBay for no ad at all (its question about the day's allowance is 1 call).
--   cron ebay-revisit-watch, every 6 hours. One row by primary key.
-- Until the first report the watch passes for 26 hours from this migration (the row is seeded with that clock).
-- Undo: supabase/rollbacks/20261231005849_ebay_revisit_watch_down.sql. Contract: supabase/sql/test_ebay_revisit_watch.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

INSERT INTO public.system_state (key, value, updated_at)
VALUES ('ebay_revisit_last_run', jsonb_build_object('at', now(), 'calls', 0, 'errors', 0, 'note', 'no run has reported yet'), now())
ON CONFLICT (key) DO NOTHING;

CREATE OR REPLACE FUNCTION public.ebay_revisit_watch()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $fn$
DECLARE v jsonb; v_at timestamptz; v_calls int; v_errors int;
BEGIN
  SELECT s.value INTO v FROM system_state s WHERE s.key = 'ebay_revisit_last_run';
  v_at := (v ->> 'at')::timestamptz; v_calls := coalesce((v ->> 'calls')::int, 0); v_errors := coalesce((v ->> 'errors')::int, 0);
  IF v_at IS NULL OR v_at < now() - interval '26 hours' THEN
    RAISE EXCEPTION 'ebay revisit silent: last report %', coalesce(to_char(v_at AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI"Z"'), 'none');
  END IF;
  IF v_errors > 0 AND v_errors * 2 >= v_calls THEN
    RAISE EXCEPTION 'ebay revisit: % of % calls failed at %, % ads ended. First: %', v_errors, v_calls,
      to_char(v_at AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI"Z"'), coalesce(v ->> 'ended', '0'), coalesce(v ->> 'first_error', 'no message');
  END IF;
  IF v_calls <= 1 AND NOT v ? 'note' THEN  -- the seeded row has a note; a run that stopped at once has not
    RAISE EXCEPTION 'ebay revisit asked for no ad at %, stopped: %', to_char(v_at AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI"Z"'), coalesce(v ->> 'stopped', 'no reason given');
  END IF;
  RETURN v;
END $fn$;
COMMENT ON FUNCTION public.ebay_revisit_watch() IS
  'Fails when the daily eBay revisit has not reported for 26 hours, when half or more of its last calls failed, or when its last run asked for no ad. Returns the last run''s counts (ended = ads closed). Reads one system_state row. Run by cron ebay-revisit-watch.';
REVOKE ALL ON FUNCTION public.ebay_revisit_watch() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.ebay_revisit_watch() TO service_role;

DO $job$
BEGIN
  IF to_regnamespace('cron') IS NULL THEN RETURN; END IF;
  PERFORM cron.schedule('ebay-revisit-watch', '47 */6 * * *',
    $cmd$SET statement_timeout = '10s'; SET lock_timeout = '3s'; SELECT public.ebay_revisit_watch();$cmd$);
  IF NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'ebay-revisit-watch') THEN
    PERFORM public.job_registry_register('ebay-revisit-watch', 'skylar',
      'Fails when the daily eBay revisit (ebay-motors-revisit), which closes ended ads, has not reported for 26 hours had half or more of its calls fail, or asked for no ad.',
      5000, 2, 0.5, interval '1 day', 0.001,
      'One row of system_state by primary key, every 6 hours; the runtime budget is its 10 s limit halved. A failure is the signal.',
      'migration 20261231005849_ebay_revisit_watch', true, 3, 'supabase/migrations/20261231005849_ebay_revisit_watch.sql');
  END IF;
END
$job$;
COMMIT;

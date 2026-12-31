-- The nightly BaT archive job on the owner's Mac reports every run to the database, and an hourly watch fails when the last
-- run failed or no run has reported a good result for 26 hours.
--
-- WHY. Every live car value is priced from that archive. The job stopped on 2026-11-21 and said so only in a log file on the
-- Mac: 18 days of closes were missing and nobody was told until 2026-12-30.
--
-- WHAT. The path of the subscription readers (20261112120000), with one more name.
--   record_reader_heartbeat()    admits 'bat-archive-append' (patched at its anchor). scripts/market/report-append-run.py posts
--                                {ok, message, last_good_at} at the end of every run, failed or not. The reading has no "status"
--                                key on purpose: with one, the failure fold would open a second alarm for the same failure.
--   bat_archive_append_watch()   raises with the job's own message and the last good run. One row read by primary key.
--   cron bat-archive-append-watch, 37 minutes past each hour. Its failed runs become an alarm through the '*' row of
--                                job_run_streak_rules: two in a row, reported after 2 hours.
-- Until the first report arrives the watch passes for 26 hours from this migration (the row is seeded with that clock).
-- REVERT: supabase/rollbacks/20261231084500_bat_archive_append_watch_down.sql. Contract: supabase/sql/test_bat_archive_append_watch.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

DO $patch$
DECLARE
  d text := pg_get_functiondef('public.record_reader_heartbeat(text, jsonb, integer)'::regprocedure);
  a constant text := $a$'answer-receipt-parts', 'subscription-frame-classifier-actions')$a$;
BEGIN
  IF position('''bat-archive-append''' IN d) > 0 THEN RETURN; END IF;
  IF cardinality(string_to_array(d, a)) <> 2 THEN
    RAISE EXCEPTION 'bat_archive_append_watch: record_reader_heartbeat() is not the 20261125171000 definition';
  END IF;
  EXECUTE replace(d, a, $r$'answer-receipt-parts', 'subscription-frame-classifier-actions', 'bat-archive-append')$r$);
END
$patch$;

INSERT INTO public.job_assay_readings (jobname, reading, assayed_at, elapsed_ms, refresh_every, fresh_for)
VALUES ('bat-archive-append', jsonb_build_object('ok', true, 'message', 'no run has reported yet', 'last_good_at', now()), now(), 0,
        interval '1 day', interval '26 hours')
ON CONFLICT (jobname) DO NOTHING;

CREATE OR REPLACE FUNCTION public.bat_archive_append_watch()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $fn$
DECLARE v_at timestamptz; v_reading jsonb; v_good timestamptz; v_where constant text := 'Mac job ag.nuke.bat-archive-append; log: ~/nuke-logs/auction-finish-20261015/archive-append.log';
BEGIN
  SELECT a.assayed_at, a.reading INTO v_at, v_reading FROM job_assay_readings a WHERE a.jobname = 'bat-archive-append';
  v_good := (v_reading ->> 'last_good_at')::timestamptz;
  IF (v_reading -> 'ok') IS DISTINCT FROM 'true'::jsonb THEN
    RAISE EXCEPTION 'bat archive append failed at %: %. Last good run: %. (%)', coalesce(to_char(v_at AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI"Z"'), 'unknown'),
      coalesce(v_reading ->> 'message', 'no message'), coalesce(to_char(v_good AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI"Z"'), 'none on record'), v_where;
  END IF;
  IF v_good IS NULL OR v_good < now() - interval '26 hours' THEN
    RAISE EXCEPTION 'bat archive append silent. Last good run: %. Is the job loaded and the Mac awake? (%)',
      coalesce(to_char(v_good AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI"Z"'), 'none on record'), v_where;
  END IF;
  RETURN jsonb_build_object('last_good_at', v_good, 'message', v_reading ->> 'message');
END $fn$;
COMMENT ON FUNCTION public.bat_archive_append_watch() IS
  'Fails when the last run of the Mac job ag.nuke.bat-archive-append failed, or when none has reported a good result for 26 hours. The archive prices every live car value. Reads one row. Run by cron bat-archive-append-watch.';
REVOKE ALL ON FUNCTION public.bat_archive_append_watch() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.bat_archive_append_watch() TO service_role;

DO $job$
BEGIN
  IF to_regnamespace('cron') IS NULL THEN RETURN; END IF;
  PERFORM cron.schedule('bat-archive-append-watch', '37 * * * *',
    $cmd$SET statement_timeout = '10s'; SET lock_timeout = '3s'; SELECT public.bat_archive_append_watch();$cmd$);
  IF NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'bat-archive-append-watch') THEN
    PERFORM public.job_registry_register('bat-archive-append-watch', 'skylar',
      'Fails when the nightly BaT archive job on the owner''s Mac (ag.nuke.bat-archive-append) failed or has not reported a good run for 26 hours. Every live car value is priced from that archive.',
      5000, 2, 0.5, interval '1 day', 0.001,
      'One row of job_assay_readings by primary key, once an hour; the runtime budget is its 10 s limit halved. A failure is the signal.',
      'migration 20261231084500_bat_archive_append_watch', true, 3, 'supabase/migrations/20261231084500_bat_archive_append_watch.sql');
  END IF;
END
$job$;
COMMIT;

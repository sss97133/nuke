-- 20261203074300_classified_asks_live_fold_gentle.sql
-- WHY: production went unhealthy 2026-12-03 ~07:22Z (restarted 07:28:44Z, healthy 07:31:50Z). Per-minute folds and a
--   deploy pg_dump saturated the disk together. The asks fold was one of those per-minute folds. With #4366's catch-up budget
--   (scan 20,000, fold 2,000) its runs 06:30-07:14Z took 8.6-50.1 s each, about 25 s a minute on average. Seven
--   of the 45 hit the 50 s budget (06:37, 06:39, 06:41, 06:42, 06:48, 06:50, 06:52; cron.job_run_details), and 07:15 failed with
--   "job startup timeout". Once caught up (07:18-07:28Z) a run took 3.4-10.4 s. The lead disabled it at 07:31:45Z by
--   platform_config classified_asks_live_fold.enabled = false.
-- WHAT: the job runs every 5 minutes at minute 3 (3-59/5, clear of the 7 */5 jobs at :00) instead of every minute.
--   Config: scan_events 20000 -> 10000, fold_vehicles 2000 -> 1000, reverify_vehicles 500 -> 200, enabled true. The fold
--   had caught up before it was disabled: 48,101 rows, cursor at 07:21:37Z.
-- Tables touched: platform_config (1 row), cron.job (1 job rescheduled). Nothing else.
-- REVERT: UPDATE platform_config SET config_value = config_value || '{"enabled": false}' WHERE config_key = 'classified_asks_live_fold';
BEGIN;
SET LOCAL statement_timeout = '15s';
SET LOCAL lock_timeout = '5s';

DO $guard$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.platform_config WHERE config_key = 'classified_asks_live_fold') THEN
    RAISE EXCEPTION '20261203051500 (classified_asks_live_fold config) is not live';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'classified-asks-live-fold') THEN
    RAISE EXCEPTION 'job classified-asks-live-fold is not scheduled';
  END IF;
END $guard$;

UPDATE public.platform_config
   SET config_value = config_value
         || '{"enabled": true, "scan_events": 10000, "fold_vehicles": 1000, "reverify_vehicles": 200, "pause_minutes_before_close": 0}'::jsonb,
       updated_at = now()
 WHERE config_key = 'classified_asks_live_fold';

DO $sched$
BEGIN
  PERFORM cron.schedule('classified-asks-live-fold', '3-59/5 * * * *',
    $c$SET client_min_messages = error; SET statement_timeout = '50s'; SET lock_timeout = '5s'; SELECT public.classified_asks_live_refold()$c$);
END $sched$;

COMMIT;

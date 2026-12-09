-- Rollback for 20261208220400_code_reading_retire_drain_v2_gb15.sql (GB-15 r3). Disables rather than deletes; drops no data columns.
-- Undo GB-15 r3 807: job back to v1 command (inactive). Readings retired by v2 can be reverted with the v1 revert path
-- via code_reading_retire_backup (run_id LIKE '%:drain2:%'). The candidates table is left (no data deletion).
SELECT cron.alter_job(j.jobid, active := false, command := $c$SET client_min_messages = error; SET statement_timeout = '60s'; SET lock_timeout = '5s'; SELECT public.code_reading_retire_drain_v1() WHERE NOT public.auction_close_yield('code-reading-retire-drain');$c$) FROM cron.job j WHERE j.jobname = 'code-reading-retire-drain';
DROP FUNCTION IF EXISTS public.code_reading_retire_drain_v2(integer, integer);

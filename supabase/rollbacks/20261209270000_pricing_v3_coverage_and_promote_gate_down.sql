-- undo 20261209270000: stop the promote gate, put v3 scoring back on the 30-minute active-asks cadence,
-- and (if it promoted) point the feed back at v2.
begin;
set local lock_timeout = '5s';
UPDATE public.pricing_config SET value = 'v2-fit-20261201', set_at = now(), set_by = 'rollback 20261209270000'
WHERE key = 'active_v2_run' AND value = 'v3-exp-20261209';
DO $c$ BEGIN IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
  PERFORM cron.unschedule(j.jobid) FROM cron.job j WHERE j.jobname IN ('pricing-v3-promote');
  PERFORM cron.alter_job(j.jobid, schedule := '24,54 * * * *') FROM cron.job j WHERE j.jobname = 'pricing-v3-score';
END IF; END $c$;
DROP FUNCTION IF EXISTS public.pricing_v3_promote_if_ready(text);
commit;

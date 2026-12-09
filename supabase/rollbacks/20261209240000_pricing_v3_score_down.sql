-- rollback of 20261209240000_pricing_v3_score.sql (shadow scoring; the feed never read these rows)
begin;
set local lock_timeout = '5s';
set local statement_timeout = '120s';
DO $c$ BEGIN IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
  PERFORM cron.unschedule(j.jobid) FROM cron.job j WHERE j.jobname = 'pricing-v3-score'; END IF; END $c$;
DELETE FROM public.nuke_estimates_v2 WHERE run_id = (SELECT value FROM public.pricing_config WHERE key = 'scoring_v3_run');
DELETE FROM public.pricing_config WHERE key IN ('scoring_v3_run', 'adverse_private_mult');
DROP FUNCTION IF EXISTS public.pricing_v3_score_next(int);
DROP FUNCTION IF EXISTS public.pricing_v3_score_vehicles(text, uuid[]);
DROP FUNCTION IF EXISTS public.pricing_v3_interval(text, text);
DROP FUNCTION IF EXISTS public.pricing_v3_segment(double precision, double precision, double precision, double precision, text);
-- pricing_v3_calibrate / pricing_v3_report: re-run 20261209230000's definitions to restore the previous bodies
commit;

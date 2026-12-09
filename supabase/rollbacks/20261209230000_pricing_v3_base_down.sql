-- rollback of 20261209230000_pricing_v3_base.sql (shadow only; live v2/v1 untouched)
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';
DO $c$ BEGIN IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
  PERFORM cron.unschedule(j.jobid) FROM cron.job j WHERE j.jobname = 'pricing-v3-backtest'; END IF; END $c$;
DELETE FROM public.pricing_v2_coefficients WHERE run_id LIKE 'v3-%';
DROP FUNCTION IF EXISTS public.pricing_v3_report(text);
DROP FUNCTION IF EXISTS public.pricing_v3_calibrate(text, double precision, int);
DROP FUNCTION IF EXISTS public.pricing_v3_backtest_next(text, int);
DROP FUNCTION IF EXISTS public.pricing_v3_evidence_class(int, int, boolean);
DROP FUNCTION IF EXISTS public.pricing_v3_base(text, uuid, text, text, int, text, double precision, timestamptz, uuid);
DROP FUNCTION IF EXISTS public.pricing_v3_text_features(text, text);
DROP TABLE IF EXISTS public.pricing_v3_intervals;
DROP TABLE IF EXISTS public.pricing_v3_backtest;
DELETE FROM public.pricing_runs WHERE run_id = 'v3-exp-20261209';
commit;

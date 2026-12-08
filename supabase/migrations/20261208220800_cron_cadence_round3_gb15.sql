-- GB-15 round 3 (2026-12-08). Cadence cuts after re-enabling the round-3 jobs (busy 1.4-1.9 cores 22:20-23:00 UTC, downstream catch-up from model-fold) and card-county-fold back off (a metro county alone ran > 25 s).
-- Applied to production by hand on 2026-12-08 (logged in the GB-15 audit log); recorded in recorded-applied-migrations.tsv.
-- GB-15 r3 cadence cuts after re-enabling (busy 1.4-1.9 cores 22:20-23:00 UTC; downstream catch-up from model-fold).
-- data-set-public-counts: was 6-59/15 (65-107 s per run since 748 came back)
SELECT cron.alter_job(j.jobid, schedule := '6 * * * *') FROM cron.job j WHERE j.jobname = 'data-set-public-counts';
-- retained-projection-grade: was */2
SELECT cron.alter_job(j.jobid, schedule := '*/6 * * * *') FROM cron.job j WHERE j.jobname = 'retained-projection-grade';
-- model-fold-slow: was */2
SELECT cron.alter_job(j.jobid, schedule := '*/4 * * * *') FROM cron.job j WHERE j.jobname = 'model-fold-slow';
-- vehicle-labor-appraisal-seed: was 1-56/5
SELECT cron.alter_job(j.jobid, schedule := '1-59/15 * * * *') FROM cron.job j WHERE j.jobname = 'vehicle-labor-appraisal-seed';
-- model-fold-tick: was * * * * *
SELECT cron.alter_job(j.jobid, schedule := '*/2 * * * *') FROM cron.job j WHERE j.jobname = 'model-fold-tick';
-- card-claims: was */2
SELECT cron.alter_job(j.jobid, schedule := '*/4 * * * *') FROM cron.job j WHERE j.jobname = 'card-claims';

SELECT cron.alter_job(j.jobid, active := false) FROM cron.job j WHERE j.jobname = 'card-county-fold';

-- model-fold-slow: SET client_min_messages = error first (a command that can emit notices can stall the pg_cron launcher; rule from 20261204213000, flagged by assay_cron_notice_risk).
SELECT cron.alter_job(j.jobid, command := $c$SET client_min_messages = error; SET statement_timeout = '40s'; SET lock_timeout = '5s'; SELECT public.model_fold_slow_begin(); COMMIT; SELECT public.model_fold_slow_run(); COMMIT; SELECT public.model_fold_slow_begin(); COMMIT; SELECT public.model_fold_slow_run(); COMMIT; SELECT public.model_fold_slow_begin(); COMMIT; SELECT public.model_fold_slow_run(); COMMIT; SELECT public.model_fold_slow_begin(); COMMIT; SELECT public.model_fold_slow_run();$c$) FROM cron.job j WHERE j.jobname = 'model-fold-slow';

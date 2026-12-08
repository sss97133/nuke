-- Rollback for 20261208220800_cron_cadence_round3_gb15.sql (GB-15 r3). card-county-fold stays off (re-enable only after its per-county cost is bounded).
SELECT cron.alter_job(j.jobid, schedule := '6-59/15 * * * *') FROM cron.job j WHERE j.jobname = 'data-set-public-counts';
SELECT cron.alter_job(j.jobid, schedule := '*/2 * * * *') FROM cron.job j WHERE j.jobname = 'retained-projection-grade';
SELECT cron.alter_job(j.jobid, schedule := '*/2 * * * *') FROM cron.job j WHERE j.jobname = 'model-fold-slow';
SELECT cron.alter_job(j.jobid, schedule := '1-56/5 * * * *') FROM cron.job j WHERE j.jobname = 'vehicle-labor-appraisal-seed';
SELECT cron.alter_job(j.jobid, schedule := '* * * * *') FROM cron.job j WHERE j.jobname = 'model-fold-tick';
SELECT cron.alter_job(j.jobid, schedule := '*/2 * * * *') FROM cron.job j WHERE j.jobname = 'card-claims';
SELECT cron.alter_job(j.jobid, command := $c$SET statement_timeout = '40s'; SET lock_timeout = '5s'; SELECT public.model_fold_slow_begin(); COMMIT; SELECT public.model_fold_slow_run(); COMMIT; SELECT public.model_fold_slow_begin(); COMMIT; SELECT public.model_fold_slow_run(); COMMIT; SELECT public.model_fold_slow_begin(); COMMIT; SELECT public.model_fold_slow_run(); COMMIT; SELECT public.model_fold_slow_begin(); COMMIT; SELECT public.model_fold_slow_run();$c$) FROM cron.job j WHERE j.jobname = 'model-fold-slow';

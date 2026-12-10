-- GB-15 round 4 (2026-12-08). card-county-fold is back on: it now costs a county's own cars, so a run folds up to 150
-- counties; it runs in the four quietest minutes of the hour (busy-seconds by minute-of-hour, last 3 h).
-- Applied to production by hand on 2026-12-08 (logged in the GB-15 audit log); recorded in recorded-applied-migrations.tsv.
SELECT cron.alter_job(j.jobid, schedule := '9,23,39,53 * * * *', active := true) FROM cron.job j WHERE j.jobname = 'card-county-fold';

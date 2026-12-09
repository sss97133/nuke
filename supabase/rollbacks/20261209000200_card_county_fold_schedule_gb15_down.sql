-- Rollback for 20261209000200_card_county_fold_schedule_gb15.sql: back to the round-3 state (job off, old schedule). Deletes nothing.
SELECT cron.alter_job(j.jobid, schedule := '41-59/15 * * * *', active := false) FROM cron.job j WHERE j.jobname = 'card-county-fold';

-- The board currently starts with pricing-v3-score and listing-obs-backfill.
-- In 66 finished windows, other jobs occupied 219 elapsed seconds per minute
-- at :x3 vs 118 at :x7, counting concurrent work. This is a timing change only.
-- Keep six refreshes an hour and the same command, timeouts, user and active state.
-- To reverse, restore schedule '3-59/10 * * * *' on this named job.
-- The scheduler owner can SELECT cron.job and use cron.alter_job, but
-- has no table UPDATE privilege. Refuse concurrent job edits at write time.
BEGIN ISOLATION LEVEL REPEATABLE READ;
SET LOCAL statement_timeout = '10s';
SET LOCAL lock_timeout = '2s';
DO $guard$
DECLARE
  target bigint;
  prior text;
  signature text;
BEGIN
  SELECT j.jobid, j.schedule, md5(j.command) INTO STRICT target, prior, signature
    FROM cron.job j WHERE j.jobname='classified-asks-live-fold';
  IF signature IS DISTINCT FROM '40178cc4bc2c34abe53fe7d5757e46e6'
     OR prior IS NULL OR prior NOT IN ('3-59/10 * * * *', '7-59/10 * * * *') THEN
    RAISE EXCEPTION 'Classified refresh changed. Recheck cadence and workload.';
  END IF;
  IF prior = '3-59/10 * * * *' THEN
    PERFORM cron.alter_job(target, schedule := '7-59/10 * * * *');
  END IF;
END
$guard$;
COMMIT;

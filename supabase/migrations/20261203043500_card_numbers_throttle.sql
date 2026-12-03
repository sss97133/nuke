-- card-numbers (20261202233000_card_frame_zones.sql, restated in #4351) ran every minute at 2,000 cars a run. Under the
-- night's disk load it hit its 45 s budget 11 times in the hour to 04:25Z, and with it running back to back the feed
-- reader classified_ask_board(72 h, 200 rows) took 4-28 s as postgres (1.35 s at 01:40Z, same probe), 7 of 11 active
-- backends waiting on IO:DataFileRead. The set number n/N is a slow-moving fold; the feed is what people wait on.
-- Every 5 minutes, 1,000 cars a run: about a tenth of the reads per hour. The walk resumes from its own cursor.
SET lock_timeout = '5s';
SET statement_timeout = '30s';

DO $$
DECLARE
  v_job bigint;
BEGIN
  SELECT jobid INTO v_job FROM cron.job WHERE jobname = 'card-numbers';
  IF v_job IS NULL THEN
    RAISE NOTICE 'card-numbers is not scheduled; nothing to throttle';
    RETURN;
  END IF;
  PERFORM cron.alter_job(
    job_id   := v_job,
    schedule := '*/5 * * * *',
    command  := $cmd$SET client_min_messages = error; SET statement_timeout = '45s'; SELECT public.card_numbers_run(1000)$cmd$
  );
END
$$;

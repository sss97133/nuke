-- photo-reading-flow-watch: off the :55 pile-up, with a budget that fits what the assay reads.
--
-- WHY. photo-reading-flow-watch failed 19 of 24 runs in 24 h to 2026-12-13 04:00Z. In 72 h: 28 real alarms
-- (deep_reading_stalled / keyed_values_stalled) and 18 runs cancelled at its 20 s statement_timeout, which hides
-- whether the alarm is still true. assay_photo_reading_flow() is STABLE and read-only; EXPLAIN (ANALYZE, BUFFERS)
-- on prod 2026-12-13: 118-123k buffers of which 30-41k are read from disk; 5.7 s when the OS cache has them, 77 s
-- cold. It ran at :55 with eleven */5 jobs, card-face-fold and photo-pipeline-reset-stuck starting the same second,
-- on an instance whose runs wait on IO:DataFileRead. Successful runs take 10.5-10.8 s; the budget was 20 s.
-- WHAT. Minute 58 (no */5 job starts there), statement_timeout 90 s, lock_timeout 5 s, and the notice prefix every
-- cron command carries. The assay, its thresholds and its alarm text are not changed: a stalled stage still fails
-- the run, now with its reason instead of a cancel.
-- Reversal: cron.alter_job back to '55 * * * *' and SET statement_timeout = '20s'; SELECT public.assay_photo_reading_flow();

BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

DO $job$
DECLARE j bigint;
BEGIN
  SELECT jobid INTO j FROM cron.job WHERE jobname = 'photo-reading-flow-watch';
  IF j IS NULL THEN RAISE EXCEPTION 'photo-reading-flow-watch is not scheduled'; END IF;
  PERFORM cron.alter_job(j, schedule := '58 * * * *',
    command := $cmd$SET client_min_messages = error; SET statement_timeout = '90s'; SET lock_timeout = '5s'; SELECT public.assay_photo_reading_flow();$cmd$);
END
$job$;

COMMIT;

-- card-face-fold runs at minutes 13 and 43 instead of 7 and 37; the watch allows live folds 36 hours and checks source
-- species before card folds.
--
-- card-cohort-fold also starts at :07 and takes 6-31 s, so the cars it adds commit after the face fold's :07 run has read
-- the cohort. They wait for :37, and cron-notice-risk-watch counts them at :23 in between. Measured 2026-12-30: 0 live
-- cards without a fold at 16:01 UTC, 154 at 16:18, every one with cohort as_of 16:07:00. The watch failed 16 of 16
-- hours on 2026-12-30 up to 16:23, on this count or the stale one. At :13 the fold follows the cohort by six minutes,
-- on an odd minute (every-2, -4 and -6 minute jobs start on even ones). Other jobs' run time at :13 and :43 was 30 and
-- 23 s an hour over the last four hours, against 62 and 40 s at :07 and :37. Same two runs an hour, same 25 s budget each.
--
-- The stale limit goes from 24 to 36 hours. A run refolds at most 300 stale live cards, so two runs an hour refold 14,400 a
-- day; 19,018 live cards take about 32 hours. On 2026-12-30 at 16:39 UTC 1,062 live folds were over 24 hours and 32 were
-- over 36 (allowed 500). Of 200 live folds over 20 hours old, recomputed, one differed, by a photo count.
--
-- The watch runs three checks in one command, so a card failure stopped assay_source_species_unlabelled() from running.
-- That one passes today; it now goes ahead of the card check.
-- Contract: supabase/sql/test_card_face_fold_after_cohort.sql. Undo: supabase/rollbacks/20261230232500_card_face_fold_after_cohort_down.sql
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '30s';
DO $move$
DECLARE
  j record;
  cards constant text := $a$SELECT public.assay_card_face_live_folds(50, interval '24 hours', 500)$a$;
  cards_36 constant text := $a$SELECT public.assay_card_face_live_folds(50, interval '36 hours', 500)$a$;
  species constant text := 'SELECT public.assay_source_species_unlabelled()';
BEGIN
  SELECT jobid, schedule INTO STRICT j FROM cron.job WHERE jobname = 'card-face-fold';
  IF j.schedule = '7,37 * * * *' THEN
    PERFORM cron.alter_job(job_id := j.jobid, schedule := '13,43 * * * *');
  ELSIF j.schedule <> '13,43 * * * *' THEN
    RAISE EXCEPTION 'card-face-fold runs at %, review it before moving it', j.schedule;
  END IF;

  SELECT jobid, command INTO STRICT j FROM cron.job WHERE jobname = 'cron-notice-risk-watch';
  IF position(cards || '; ' || species IN j.command) > 0 THEN
    PERFORM cron.alter_job(job_id := j.jobid, command := replace(j.command, cards || '; ' || species, species || '; ' || cards_36));
  ELSIF position(species || '; ' || cards_36 IN j.command) = 0 THEN
    RAISE EXCEPTION 'cron-notice-risk-watch runs %, review it before reordering it', j.command;
  END IF;
END
$move$;
COMMIT;

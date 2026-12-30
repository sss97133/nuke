-- Contract: 20261230232500 moves card-face-fold behind card-cohort-fold and puts the species check ahead of the card check, which allows 36 hours,
-- changes nothing else, repeats safely, refuses a schedule it does not know, and undoes itself.
\set ON_ERROR_STOP on
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigint PRIMARY KEY, jobname text, schedule text, command text, active boolean DEFAULT true);
CREATE FUNCTION cron.alter_job(job_id bigint, schedule text DEFAULT NULL, command text DEFAULT NULL) RETURNS void LANGUAGE sql AS $f$
  UPDATE cron.job j SET schedule = coalesce(alter_job.schedule, j.schedule), command = coalesce(alter_job.command, j.command)
   WHERE j.jobid = alter_job.job_id $f$;
-- the three live rows, read 2026-12-30
INSERT INTO cron.job (jobid, jobname, schedule, command) VALUES
 (829, 'card-face-fold', '7,37 * * * *', 'SET client_min_messages = error; SET statement_timeout = ''50s''; SELECT public.card_face_fold_run(1000, 300, 3000)'),
 (835, 'card-cohort-fold', '7 * * * *', 'SET client_min_messages = error; SET statement_timeout = ''50s''; SELECT public.card_cohort_fold_run(3000)'),
 (836, 'cron-notice-risk-watch', '23 * * * *', 'SET client_min_messages = error; SET statement_timeout = ''50s''; SET lock_timeout = ''5s''; SELECT public.assay_cron_notice_risk(); SELECT public.assay_card_face_live_folds(50, interval ''24 hours'', 500); SELECT public.assay_source_species_unlabelled()');
CREATE TEMP TABLE was AS SELECT * FROM cron.job;

\ir ../migrations/20261230232500_card_face_fold_after_cohort.sql
\ir ../migrations/20261230232500_card_face_fold_after_cohort.sql
DO $t$
DECLARE c text;
BEGIN
  IF (SELECT schedule FROM cron.job WHERE jobid = 829) <> '13,43 * * * *' THEN RAISE EXCEPTION 'the fold did not move'; END IF;
  IF EXISTS (SELECT 1 FROM cron.job j JOIN was w USING (jobid)
              WHERE (j.jobid <> 836 AND j.command <> w.command) OR (j.jobid <> 829 AND j.schedule <> w.schedule)) THEN
    RAISE EXCEPTION 'another command or schedule changed'; END IF;
  SELECT command INTO c FROM cron.job WHERE jobid = 836;
  IF c <> 'SET client_min_messages = error; SET statement_timeout = ''50s''; SET lock_timeout = ''5s''; SELECT public.assay_cron_notice_risk(); SELECT public.assay_source_species_unlabelled(); SELECT public.assay_card_face_live_folds(50, interval ''36 hours'', 500)' THEN
    RAISE EXCEPTION 'the watch runs %', c; END IF;
END
$t$;

\ir ../rollbacks/20261230232500_card_face_fold_after_cohort_down.sql
DO $t$ BEGIN
  IF EXISTS (TABLE was EXCEPT TABLE cron.job) THEN RAISE EXCEPTION 'the undo did not restore the jobs'; END IF;
END $t$;

UPDATE cron.job SET schedule = '3 * * * *' WHERE jobid = 829;
\set ON_ERROR_STOP off
\ir ../migrations/20261230232500_card_face_fold_after_cohort.sql
ROLLBACK;
\set ON_ERROR_STOP on
DO $t$ BEGIN
  IF (SELECT schedule FROM cron.job WHERE jobid = 829) <> '3 * * * *' THEN RAISE EXCEPTION 'an unknown schedule was overwritten'; END IF;
END $t$;
SELECT 'ok' AS card_face_fold_after_cohort;

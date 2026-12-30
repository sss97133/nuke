-- Undo 20261230232500: card-face-fold back to minutes 7 and 37, and the watch allows 24 hours again and checks card folds first.
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '30s';
SELECT cron.alter_job(job_id := jobid, schedule := '7,37 * * * *')
  FROM cron.job WHERE jobname = 'card-face-fold' AND schedule = '13,43 * * * *';
SELECT cron.alter_job(job_id := jobid, command := replace(command,
         $a$SELECT public.assay_source_species_unlabelled(); SELECT public.assay_card_face_live_folds(50, interval '36 hours', 500)$a$,
         $a$SELECT public.assay_card_face_live_folds(50, interval '24 hours', 500); SELECT public.assay_source_species_unlabelled()$a$))
  FROM cron.job WHERE jobname = 'cron-notice-risk-watch';
COMMIT;

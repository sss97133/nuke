-- card-face-fold: move from 4-59/10 to minutes 5, 15, 21, 33, 45, 55.
--
-- WHY. 4-59/10 starts at :04, :14, ... and :04 is the start of every-4-minute jobs (drain-sale-residual-fold,
-- vehicle-place-search-walk, bat-live-pull); the 12:04 UTC run took 31 s against about 5 s when it ran alone. Every-4/6-minute and
-- even-minute */2 jobs start on even minutes, so the fold takes odd minutes only; 5, 15, 21, 33, 45, 55 are clear of :00, :04, :08 and
-- of the 1-59/2 drains' overlap-heavy minutes, and spread so the 24 h overlap with other starts is the smallest found (86 s/h
-- against 318 s/h at 4-59/10). Six runs an hour, as before.
BEGIN;
SELECT cron.alter_job(job_id := jobid, schedule := '5,15,21,33,45,55 * * * *')
  FROM cron.job WHERE jobname = 'card-face-fold';
COMMIT;

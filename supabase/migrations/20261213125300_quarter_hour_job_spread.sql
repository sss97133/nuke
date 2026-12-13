-- Move five jobs off the quarter-hour start (:00, :15, :30, :45). Schedules only; commands, cadence and runs per hour unchanged.
--
-- WHY. On 2026-12-13 12:15:02Z twelve jobs started in the same second and all ran slow on a disk-bound instance:
-- make-resolve-sweep hit its 10 s statement timeout (12.8 s against a 2.6 s median), card-face-fold took 36 s,
-- model-name-decode 19 s, card-numbers 14 s, drain-listing-photo-summary-queue 18 s. Starts per minute in the hour before
-- (cron.job_run_details, 11:00-12:00Z): :00 38, :15 35, :30 38, :45 36 against a median of 28.
--
-- NOT MOVED, on purpose: bat-live-pull, bat-live-pull-check, bat-live-stream-check, owned-lot-comment-capture,
-- record-live-board-snapshot, post-auction-close-sweep (auction-timed or their readers key on the clock),
-- refresh-market-pulse-live and resolve-marketplace-listing-vehicle (owned elsewhere).
--
--   make-resolve-sweep                 */15                -> 8-59/15              (:08 :23 :38 :53)
--   card-face-fold                     5,15,21,33,45,55    -> 7,19,29,37,49,59     (odd minutes, as before; six runs an hour)
--   model-name-decode                  */3                 -> 1-59/3               (never lands on a quarter-hour)
--   card-numbers                       */5                 -> 3-59/5
--   drain-listing-photo-summary-queue  */5                 -> 4-59/5
--
-- Reversal: alter_job each back to the schedule on the left.
SET lock_timeout = '5s';
SET statement_timeout = '15s';

SELECT cron.alter_job(job_id := j.jobid, schedule := s.schedule)
  FROM cron.job j
  JOIN (VALUES
    ('make-resolve-sweep',                '8-59/15 * * * *'),
    ('card-face-fold',                    '7,19,29,37,49,59 * * * *'),
    ('model-name-decode',                 '1-59/3 * * * *'),
    ('card-numbers',                      '3-59/5 * * * *'),
    ('drain-listing-photo-summary-queue', '4-59/5 * * * *')
  ) AS s(jobname, schedule) ON s.jobname = j.jobname;

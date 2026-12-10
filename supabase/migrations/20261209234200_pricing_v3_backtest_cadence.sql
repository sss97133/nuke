-- pricing-v3-backtest: every 4 minutes -> every 10 (minutes 9, 19, 29, 39, 49, 59).
--
-- WHY. At 09:41-09:45 AST four jobs hit statement timeouts within a few minutes of each other: pricing-v2-score (55.0 s, 09:41),
-- photo-analysis-yield-hourly (55.1 s, 09:43), classified-asks-live-fold (50.2 s, 09:43), bat-live-pull (50.2 s, 09:43), then
-- card-face-fold (50.1 s, 09:45). The job created at 09:37, pricing-v3-backtest (jobid 877, `2-59/4`), ran for the first time at 09:38
-- and took 37 s, then 118.8 s, 110.0 s and 102.2 s at 09:42, 09:46 and 09:50: roughly 0.46 of a core of read-heavy work (20,000-row
-- experiment, 800 rows a run, each row a comp search; pg_stat_activity showed IO:DataFileRead waits) starting at the minute the
-- other jobs' sessions were mid-flight. It is the one new cron in that window and the largest rise in per-job busy time (0 -> ~92 s per
-- 5 min), but timeouts had also begun at 09:31, before its first run, and ad-hoc pooler queries (not cron) of 125-166 s were running,
-- so it is a contributor, not a proven sole cause.
-- It is finite (3,200 of 20,000 rows done; it unschedules itself when a run finds nothing left), so it is slowed, not stopped: at
-- six runs an hour it finishes in about 2 hours 20 minutes and costs about 0.18 of a core while it runs, in minutes clear of :00,
-- :04, :08 and of the starts of card-face-fold (5, 15, 21, 33, 45, 55). The function and its 170 s timeout are untouched.
BEGIN;
SELECT cron.alter_job(job_id := jobid, schedule := '9,19,29,39,49,59 * * * *')
  FROM cron.job WHERE jobname = 'pricing-v3-backtest';
COMMIT;

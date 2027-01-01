-- Puts the job's command back as 20270101023000 made it. The pool keeps its rows.
BEGIN;
SET LOCAL lock_timeout = '5s';
SELECT cron.alter_job(jobid, command => $c$SET client_min_messages = error; SELECT public.feed_pool_refresh();$c$) FROM cron.job WHERE jobname = 'feed-pool-refresh';
COMMIT;

-- Disposable PG17: 20261217093000 removes the stale untrusted-set refresh from cron refresh-feed-mv, twice is a no-op,
-- and the rollback restores the command exactly. Synthetic cron stub only.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('cron.job') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement_* database';
  END IF;
END $$;
CREATE FUNCTION public.assert_true(c boolean, msg text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF c IS NOT TRUE THEN RAISE EXCEPTION 'FAIL: %', msg; END IF; END $$;
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigserial PRIMARY KEY, jobname text UNIQUE, schedule text NOT NULL, command text NOT NULL,
  active boolean NOT NULL DEFAULT true);
CREATE FUNCTION cron.alter_job(job_id bigint, schedule text DEFAULT NULL, command text DEFAULT NULL, database text DEFAULT NULL,
  username text DEFAULT NULL, active boolean DEFAULT NULL) RETURNS void LANGUAGE sql AS
$$ UPDATE cron.job j SET command = coalesce(alter_job.command, j.command) WHERE j.jobid = alter_job.job_id $$;

-- The command as it reads on prod after the 05:02 AST switch.
INSERT INTO cron.job (jobid, jobname, schedule, command) VALUES (447, 'refresh-feed-mv', '20 */4 * * *',
  'SET client_min_messages = error; SET statement_timeout = ''600s''; SET lock_timeout = ''5s''; SELECT public.sale_price_untrusted_id_set_refresh(); COMMIT; SET work_mem = ''256MB''; SET max_parallel_workers_per_gather = 0; REFRESH MATERIALIZED VIEW CONCURRENTLY public.vehicle_valuation_feed;'),
  (1, 'other', '* * * * *', 'SELECT 1;');

\i supabase/migrations/20261217093000_feed_refresh_drop_untrusted_set_refresh.sql
SELECT public.assert_true((SELECT command FROM cron.job WHERE jobid = 447) =
  'SET client_min_messages = error; SET statement_timeout = ''600s''; SET lock_timeout = ''5s''; SET work_mem = ''256MB''; SET max_parallel_workers_per_gather = 0; REFRESH MATERIALIZED VIEW CONCURRENTLY public.vehicle_valuation_feed;',
  'refresh call removed, rest kept: ' || (SELECT command FROM cron.job WHERE jobid = 447));
\i supabase/migrations/20261217093000_feed_refresh_drop_untrusted_set_refresh.sql
SELECT public.assert_true((SELECT command FROM cron.job WHERE jobid = 447) NOT LIKE '%sale_price_untrusted_id_set_refresh%'
  AND (SELECT command FROM cron.job WHERE jobid = 447) LIKE '%REFRESH MATERIALIZED VIEW CONCURRENTLY%', 'second apply is a no-op');
SELECT public.assert_true((SELECT command FROM cron.job WHERE jobid = 1) = 'SELECT 1;', 'other jobs untouched');

\i supabase/rollbacks/20261217093000_feed_refresh_drop_untrusted_set_refresh_down.sql
SELECT public.assert_true((SELECT command FROM cron.job WHERE jobid = 447) =
  'SET client_min_messages = error; SET statement_timeout = ''600s''; SET lock_timeout = ''5s''; SELECT public.sale_price_untrusted_id_set_refresh(); COMMIT; SET work_mem = ''256MB''; SET max_parallel_workers_per_gather = 0; REFRESH MATERIALIZED VIEW CONCURRENTLY public.vehicle_valuation_feed;',
  'rollback restores the command: ' || (SELECT command FROM cron.job WHERE jobid = 447));
SELECT 'test_feed_refresh_drop_untrusted_set_refresh: ok' AS result;

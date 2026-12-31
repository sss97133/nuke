-- Disposable PG17: job_governor_v1 (migration 20261216203000_cron_governor_observe). Covers: the seed registers every cron job (inactive ones
-- paused_by_human) with an enforced budget_basis, settings start in observe mode, and the tick folds runs by runid
-- (open runs carried until they finish). Observe mode: would_pause rows for failure_rate (resource failures), runtime +
-- db_share, runs_per_hour and an unregistered job, none for a healthy job, a watcher whose RAISEs are its signal, infra
-- failures or an inactive job; no cron job changes; repeats are de-duplicated. The ledger is append-only, registry rows
-- cannot be deleted or resumed by UPDATE. Enforce mode pauses through cron.alter_job and logs to the ledger and
-- ops_cron_change_log; resume needs a budget set after the pause and forgives earlier hours; a re-enable outside the
-- governor is re-paused; an external disable is synced; job_cost_rollup writes the day; anon/authenticated get nothing.
-- Synthetic fixtures only. Run from the repo root in an empty database named dm_refinement_<name>.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.job_registry') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement_* database';
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated;

CREATE FUNCTION public.assert_true(c boolean, msg text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF c IS NOT TRUE THEN RAISE EXCEPTION 'FAIL: %', msg; END IF; END $$;
CREATE FUNCTION pg_temp.fails(p_sql text, p_state text) RETURNS boolean LANGUAGE plpgsql AS $$ BEGIN
  EXECUTE p_sql; RETURN false;
EXCEPTION WHEN OTHERS THEN RETURN SQLSTATE = p_state; END $$;

-- pg_cron, stubbed with its live columns and the two functions the governor calls.
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigserial PRIMARY KEY, jobname text UNIQUE, schedule text NOT NULL DEFAULT '*/5 * * * *',
  command text NOT NULL DEFAULT 'SELECT 1', active boolean NOT NULL DEFAULT true, username text DEFAULT 'postgres', database text DEFAULT 'postgres');
CREATE TABLE cron.job_run_details (runid bigserial PRIMARY KEY, jobid bigint, job_pid int, database text, username text,
  command text, status text, return_message text, start_time timestamptz, end_time timestamptz);
CREATE FUNCTION cron.schedule(n text, sch text, cmd text) RETURNS bigint LANGUAGE sql AS
$$ INSERT INTO cron.job (jobname, schedule, command) VALUES (n, sch, cmd)
   ON CONFLICT (jobname) DO UPDATE SET schedule = EXCLUDED.schedule, command = EXCLUDED.command RETURNING jobid $$;
CREATE FUNCTION cron.alter_job(job_id bigint, schedule text DEFAULT NULL, command text DEFAULT NULL, database text DEFAULT NULL,
  username text DEFAULT NULL, active boolean DEFAULT NULL) RETURNS void LANGUAGE sql AS
$$ UPDATE cron.job j SET active = coalesce(alter_job.active, j.active) WHERE j.jobid = alter_job.job_id $$;
-- Live shapes the migration writes or reads.
CREATE TABLE public.cron_run_digest (runid bigint PRIMARY KEY, jobid bigint, status text, start_time timestamptz,
  error_head text, first_seen_at timestamptz DEFAULT clock_timestamp());
CREATE TABLE public.ops_cron_change_log (id bigserial PRIMARY KEY, changed_at timestamptz DEFAULT now(), jobid bigint,
  jobname text, change text, reason text, revert_sql text);
CREATE TABLE public.ops_cron_job_snapshot (id bigserial PRIMARY KEY, taken_at timestamptz DEFAULT now(), label text,
  jobid bigint, jobname text, schedule text, active boolean, command text, note text);

INSERT INTO cron.job (jobname, command, active) VALUES
  ('job-a', 'SELECT public.some_fn()', true),
  ('job-fail', 'SET statement_timeout = ''55s''; SELECT public.slow_fn()', true),
  ('watch-x', 'SELECT public.assay_x()', true),
  ('job-flood', 'SELECT 1', true),
  ('job-slow', 'SELECT pg_sleep(1)', true),
  ('job-off', 'SELECT 1', false),
  ('edge-y', 'select net.http_post(url:=''https://x.supabase.co/functions/v1/extract-y'', body:=''{}''::jsonb)', true);

\i supabase/migrations/20261216203000_cron_governor_observe.sql

-- Seed: every cron job registered (7 fixtures + 2 governor crons), inactive one paused_by_human, edge job typed.
DO $$ BEGIN
  PERFORM public.assert_true((SELECT count(*) FROM public.job_registry) = 9, 'registry has every cron job');
  PERFORM public.assert_true(NOT EXISTS (SELECT 1 FROM cron.job j WHERE NOT EXISTS (SELECT 1 FROM public.job_registry g WHERE g.jobname = j.jobname)), 'no unregistered cron job after seed');
  PERFORM public.assert_true((SELECT status FROM public.job_registry WHERE jobname = 'job-off') = 'paused_by_human', 'inactive job seeded paused_by_human');
  PERFORM public.assert_true((SELECT invokes = 'edge_http' AND edge_function = 'extract-y' FROM public.job_registry WHERE jobname = 'edge-y'), 'edge job typed');
  PERFORM public.assert_true((SELECT failure_is_signal FROM public.job_registry WHERE jobname = 'watch-x'), 'watcher seeded as signal');
  PERFORM public.assert_true(NOT (SELECT failure_is_signal FROM public.job_registry WHERE jobname = 'job-fail'), 'worker not signal');
  PERFORM public.assert_true((SELECT NOT enforce FROM public.job_governor_settings), 'observe mode');
  PERFORM public.assert_true((SELECT count(*) FROM public.job_governor_ledger WHERE action = 'registered') = 9, 'registered ledgered');
  PERFORM public.assert_true((SELECT count(*) FROM public.job_governor_ledger WHERE action = 'mode_changed') = 1, 'mode ledgered');
  PERFORM public.assert_true((SELECT count(*) FROM public.ops_cron_job_snapshot WHERE label = 'gb32_job_governor_seed') = 7, 'cron snapshot taken');
  PERFORM public.assert_true(EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'job-governor-tick' AND command LIKE 'SET client_min_messages = error;%'), 'tick scheduled with notice prefix');
  PERFORM public.assert_true(to_regclass('pg_temp.gb32_seed') IS NULL, 'seed temp table dropped');
  PERFORM public.assert_true(pg_temp.fails($q$UPDATE public.job_registry SET budget_basis = ' ' WHERE jobname = 'job-a'$q$, '23514'), 'budget_basis must be cited');
END $$;

-- Runs. Default seeded budgets for these names: 60 s runtime, 2 runs/hour, 48 h window, 0.34 failure rate, 1% share.
SELECT public.job_registry_set_budget('job-flood', 60000, 2, 0.34, '6 hours', 0.5, 'test: tight runs/hour', 'test');
INSERT INTO cron.job_run_details (jobid, status, return_message, start_time, end_time)
SELECT j.jobid, x.st, x.msg, now() - x.ago, now() - x.ago + x.dur
  FROM cron.job j JOIN (VALUES
    ('job-a', 'succeeded', '1 row', interval '5 hours', interval '100 ms'),
    ('job-a', 'succeeded', '1 row', interval '4 hours', interval '100 ms'),
    ('job-a', 'succeeded', '1 row', interval '3 hours', interval '100 ms'),
    ('job-a', 'succeeded', '1 row', interval '150 minutes', interval '100 ms'),
    ('job-a', 'failed', 'server restarted', interval '6 hours', interval '1 ms'),
    ('job-a', 'failed', 'server restarted', interval '7 hours', interval '1 ms'),
    ('job-fail', 'failed', 'ERROR:  canceling statement due to statement timeout', interval '6 hours', interval '55 s'),
    ('job-fail', 'failed', 'ERROR:  canceling statement due to statement timeout', interval '5 hours', interval '55 s'),
    ('job-fail', 'failed', 'ERROR:  canceling statement due to statement timeout', interval '4 hours', interval '55 s'),
    ('job-fail', 'succeeded', '1 row', interval '3 hours', interval '20 s'),
    ('watch-x', 'failed', 'ERROR:  x is stale', interval '6 hours', interval '10 ms'),
    ('watch-x', 'failed', 'ERROR:  x is stale', interval '5 hours', interval '10 ms'),
    ('watch-x', 'failed', 'ERROR:  x is stale', interval '4 hours', interval '10 ms'),
    ('job-slow', 'succeeded', '1 row', interval '9 hours', interval '300 s'),
    ('job-slow', 'succeeded', '1 row', interval '8 hours', interval '300 s'),
    ('job-slow', 'succeeded', '1 row', interval '7 hours', interval '300 s'),
    ('job-slow', 'succeeded', '1 row', interval '6 hours', interval '300 s')
  ) x(jobname, st, msg, ago, dur) ON x.jobname = j.jobname;
INSERT INTO cron.job_run_details (jobid, status, return_message, start_time, end_time)
SELECT j.jobid, 'succeeded', '1', date_trunc('hour', now()) + make_interval(secs => g), date_trunc('hour', now()) + make_interval(secs => g + 1)
  FROM cron.job j, generate_series(0, 4) g WHERE j.jobname = 'job-flood';
-- An open run, and an unregistered job created after the seed.
INSERT INTO cron.job_run_details (jobid, status, start_time) SELECT jobid, 'running', now() - interval '1 minute' FROM cron.job WHERE jobname = 'job-a';
SELECT cron.schedule('rogue', '* * * * *', 'SELECT 1');
INSERT INTO cron.job_run_details (jobid, status, return_message, start_time, end_time)
SELECT jobid, 'succeeded', '1', now() - interval '30 minutes', now() - interval '30 minutes' + interval '1 s' FROM cron.job WHERE jobname = 'rogue';

-- Observe tick.
DO $$ DECLARE t jsonb; BEGIN
  t := public.job_governor_tick();
  PERFORM public.assert_true(t->>'mode' = 'observe' AND (t->>'lagging')::boolean = false, 'observe, not lagging: ' || t::text);
  PERFORM public.assert_true((t->>'open')::int = 1, 'open run carried: ' || t::text);
  PERFORM public.assert_true((SELECT breaches FROM public.job_governor_ledger WHERE jobname = 'job-fail' AND action = 'would_pause') = ARRAY['failure_rate'], 'job-fail failure_rate');
  PERFORM public.assert_true((SELECT breaches FROM public.job_governor_ledger WHERE jobname = 'job-slow' AND action = 'would_pause') = ARRAY['runtime', 'db_share'], 'job-slow runtime + db_share');
  PERFORM public.assert_true((SELECT breaches FROM public.job_governor_ledger WHERE jobname = 'job-flood' AND action = 'would_pause') = ARRAY['runs_per_hour'], 'job-flood runs_per_hour');
  PERFORM public.assert_true((SELECT breaches FROM public.job_governor_ledger WHERE jobname = 'rogue' AND action = 'would_pause') = ARRAY['unregistered'], 'rogue unregistered');
  PERFORM public.assert_true(NOT EXISTS (SELECT 1 FROM public.job_governor_ledger WHERE action = 'would_pause' AND jobname IN ('job-a', 'watch-x', 'job-off', 'edge-y')), 'no false flags');
  PERFORM public.assert_true((SELECT (evidence->>'failed_counted')::int = 3 AND (evidence->>'finished')::int = 4 FROM public.job_governor_ledger WHERE jobname = 'job-fail' AND action = 'would_pause'), 'evidence counts');
  PERFORM public.assert_true((SELECT sum(failed_infra) FROM public.job_run_hourly h JOIN cron.job j USING (jobid) WHERE j.jobname = 'job-a') = 2, 'infra counted apart');
  PERFORM public.assert_true((SELECT count(*) FROM cron.job WHERE active) = 9, 'observe mode changes no cron job');
  PERFORM public.assert_true(NOT EXISTS (SELECT 1 FROM public.ops_cron_change_log), 'observe mode logs no cron change');
  t := public.job_governor_tick();
  PERFORM public.assert_true((t->>'would_pause_logged')::int = 0 AND (t->>'flagged')::int = 4, 'repeat de-duplicated: ' || t::text);
END $$;

-- The open run finishes and is folded once.
UPDATE cron.job_run_details SET status = 'succeeded', end_time = now() WHERE status = 'running';
DO $$ DECLARE t jsonb; BEGIN
  t := public.job_governor_tick();
  PERFORM public.assert_true((t->>'folded')::int = 1 AND (t->>'open')::int = 0, 'open run folded: ' || t::text);
  PERFORM public.assert_true((SELECT sum(finished) FROM public.job_run_hourly h JOIN cron.job j USING (jobid) WHERE j.jobname = 'job-a') = 7, 'job-a runs folded once');
END $$;

-- Append-only ledger, undeletable registry, no resume by UPDATE.
DO $$ BEGIN
  PERFORM public.assert_true(pg_temp.fails('UPDATE public.job_governor_ledger SET reason = $r$x$r$', '42501'), 'ledger update refused');
  PERFORM public.assert_true(pg_temp.fails('DELETE FROM public.job_governor_ledger', '42501'), 'ledger delete refused');
  PERFORM public.assert_true(pg_temp.fails('TRUNCATE public.job_governor_ledger', '42501'), 'ledger truncate refused');
  PERFORM public.assert_true(pg_temp.fails($q$DELETE FROM public.job_registry WHERE jobname = 'job-a'$q$, '42501'), 'registry delete refused');
  PERFORM public.assert_true(pg_temp.fails($q$UPDATE public.job_registry SET status = 'active', paused_reason = NULL, paused_at = NULL, paused_by = NULL WHERE jobname = 'job-off'$q$, '42501'), 'resume by UPDATE refused');
END $$;

-- Enforce.
UPDATE public.job_governor_settings SET enforce = true, updated_by = 'test', reason = 'test: enforcement on';
DO $$ DECLARE t jsonb; BEGIN
  PERFORM public.assert_true((SELECT count(*) FROM public.job_governor_ledger WHERE action = 'mode_changed' AND mode = 'enforce') = 1, 'enforce ledgered');
  t := public.job_governor_tick();
  PERFORM public.assert_true((t->>'paused')::int = 4, 'four paused: ' || t::text || (SELECT string_agg(jobname || ':' || array_to_string(breaches, '+'), ' ') FROM public.job_governor_ledger WHERE action = 'paused'));
  PERFORM public.assert_true((SELECT array_agg(jobname ORDER BY jobname) FROM cron.job WHERE NOT active) = ARRAY['job-fail', 'job-flood', 'job-off', 'job-slow', 'rogue'], 'cron jobs paused');
  PERFORM public.assert_true((SELECT status = 'paused_by_governor' AND paused_reason = 'budget breach: failure_rate' FROM public.job_registry WHERE jobname = 'job-fail'), 'registry status');
  PERFORM public.assert_true((SELECT count(*) FROM public.ops_cron_change_log WHERE change = 'active=false (job governor)') = 4, 'ops_cron_change_log');
  PERFORM public.assert_true((SELECT count(*) FROM cron.job WHERE jobname IN ('job-governor-tick', 'job-cost-daily-rollup') AND active) = 2, 'governor never pauses itself');
  -- Resume needs a budget set after the pause.
  PERFORM public.assert_true(pg_temp.fails($q$SELECT public.job_governor_resume('job-fail', 'test', 'fixed the slow query')$q$, '55000'), 'resume before budget refused');
  PERFORM public.assert_true(pg_temp.fails($q$SELECT public.job_governor_resume('job-fail', 'test', 'short')$q$, '22023'), 'resume needs a reason');
  PERFORM public.job_registry_set_budget('job-fail', 60000, 2, 0.34, '6 hours', 0.05, 'test: reviewed after pause', 'test');
  PERFORM public.job_governor_resume('job-fail', 'test', 'fixed the slow query');
  PERFORM public.assert_true((SELECT active FROM cron.job WHERE jobname = 'job-fail'), 'resumed in cron');
  PERFORM public.assert_true((SELECT status = 'active' AND evaluate_from IS NOT NULL FROM public.job_registry WHERE jobname = 'job-fail'), 'resumed in registry');
  PERFORM public.assert_true((SELECT actor = 'test' FROM public.job_governor_ledger WHERE action = 'resumed' AND jobname = 'job-fail'), 'resume ledgered with actor');
  PERFORM public.assert_true((SELECT count(*) FROM public.job_governor_ledger WHERE action = 'budget_set' AND jobname = 'job-fail') = 1, 'budget_set ledgered');
  -- Re-enabled outside the governor, disabled outside the governor.
  PERFORM cron.alter_job(job_id := (SELECT jobid FROM cron.job WHERE jobname = 'job-flood'), active := true);
  PERFORM cron.alter_job(job_id := (SELECT jobid FROM cron.job WHERE jobname = 'job-a'), active := false);
END $$;
DO $$ DECLARE t jsonb; BEGIN
  t := public.job_governor_tick();
  PERFORM public.assert_true(NOT (SELECT active FROM cron.job WHERE jobname = 'job-flood'), 'outside re-enable re-paused');
  PERFORM public.assert_true((SELECT breaches FROM public.job_governor_ledger WHERE jobname = 'job-flood' AND action = 'paused' ORDER BY id DESC LIMIT 1) = ARRAY['resumed_outside_governor'], 'breach named');
  PERFORM public.assert_true((SELECT active FROM cron.job WHERE jobname = 'job-fail'), 'resumed job forgiven for earlier hours');
  PERFORM public.assert_true((SELECT status FROM public.job_registry WHERE jobname = 'job-a') = 'paused_by_human', 'external disable synced');
  PERFORM public.assert_true(EXISTS (SELECT 1 FROM public.job_governor_ledger WHERE jobname = 'job-a' AND action = 'synced_external_pause'), 'sync ledgered');
END $$;

-- Register the rogue job; human pause.
DO $$ BEGIN
  PERFORM public.job_registry_register('rogue', 'test', 'A test job registered after the governor paused it.', 5000, 70, 0.34, '6 hours', 0.05, 'test basis', 'test');
  PERFORM public.assert_true((SELECT status FROM public.job_registry WHERE jobname = 'rogue') = 'paused_by_human', 'paused rogue registers paused');
  PERFORM public.job_governor_resume('rogue', 'test', 'registered with a budget');
  PERFORM public.assert_true((SELECT active FROM cron.job WHERE jobname = 'rogue'), 'rogue resumed');
  PERFORM public.job_governor_pause('rogue', 'test', 'pausing by hand for the test');
  PERFORM public.assert_true((SELECT status = 'paused_by_human' AND NOT j.active FROM public.job_registry g JOIN cron.job j USING (jobname) WHERE jobname = 'rogue'), 'human pause');
END $$;

-- Daily cost ledger.
DO $$ DECLARE t jsonb; BEGIN
  t := public.job_cost_rollup((now() AT TIME ZONE 'UTC')::date);
  PERFORM public.assert_true((SELECT p95_ms = 300000 AND runs >= 1 FROM public.job_cost_daily c JOIN cron.job j USING (jobid) WHERE j.jobname = 'job-slow' AND c.day = (now() AT TIME ZONE 'UTC')::date)
    OR (now() AT TIME ZONE 'UTC')::time < time '09:05', 'rollup p95 for job-slow: ' || t::text);
  t := public.job_cost_rollup((now() AT TIME ZONE 'UTC')::date);
  PERFORM public.assert_true((SELECT count(*) FROM public.job_cost_daily) = (SELECT count(DISTINCT jobid) FROM public.job_cost_daily), 'rollup idempotent');
  PERFORM public.assert_true((SELECT abs(sum(db_share) - 1) < 0.001 FROM public.job_cost_daily WHERE day = (now() AT TIME ZONE 'UTC')::date), 'shares sum to 1');
END $$;

-- Privileges.
SET ROLE anon;
DO $$ BEGIN
  PERFORM public.assert_true(pg_temp.fails('SELECT public.job_governor_tick()', '42501'), 'anon cannot tick');
  PERFORM public.assert_true(pg_temp.fails('SELECT * FROM public.job_registry', '42501'), 'anon cannot read registry');
  PERFORM public.assert_true(pg_temp.fails($q$SELECT public.job_governor_resume('job-fail', 'x', 'xxxxxxxxxxxx')$q$, '42501'), 'anon cannot resume');
END $$;
RESET ROLE;
SET ROLE authenticated;
DO $$ BEGIN
  PERFORM public.assert_true(pg_temp.fails('SELECT * FROM public.job_governor_ledger', '42501'), 'authenticated cannot read ledger');
END $$;
RESET ROLE;

-- Rollback file applies cleanly.
\i supabase/rollbacks/20261216203000_cron_governor_observe_down.sql
DO $$ BEGIN
  PERFORM public.assert_true(to_regclass('public.job_registry') IS NULL AND to_regclass('public.job_governor_ledger') IS NULL, 'rollback dropped tables');
  PERFORM public.assert_true(NOT (SELECT active FROM cron.job WHERE jobname = 'job-governor-tick'), 'rollback disabled the tick (kept, not deleted)');
END $$;
\echo 'test_job_governor: all assertions passed'

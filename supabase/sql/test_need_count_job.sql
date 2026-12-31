-- Contract for 20261230080500_need_count_own_job.sql against the real governor (20261216203000), with pg_cron stubbed: the nightly count
-- of what the database needs is a job of its own, the expensive read runs weekly without it, and a costly read can no longer switch
-- the count off. Fixture rows only, in an empty disposable PG17 database named dm_refinement_*.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.job_registry') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 dm_refinement_* database';
  END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
  RAISE NOTICE 'PASS %', label;
END $$;

-- pg_cron, stubbed with its live columns; alter_job changes what it is given, as the real one does.
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigserial PRIMARY KEY, jobname text UNIQUE, schedule text NOT NULL, command text NOT NULL, active boolean NOT NULL DEFAULT true,
  username text DEFAULT 'postgres', database text DEFAULT 'postgres');
CREATE TABLE cron.job_run_details (runid bigserial PRIMARY KEY, jobid bigint, job_pid int, database text, username text, command text, status text,
  return_message text, start_time timestamptz, end_time timestamptz);
CREATE FUNCTION cron.schedule(n text, sch text, cmd text) RETURNS bigint LANGUAGE sql AS $$
  INSERT INTO cron.job (jobname, schedule, command) VALUES (n, sch, cmd)
  ON CONFLICT (jobname) DO UPDATE SET schedule = EXCLUDED.schedule, command = EXCLUDED.command RETURNING jobid $$;
CREATE FUNCTION cron.alter_job(job_id bigint, schedule text DEFAULT NULL, command text DEFAULT NULL, database text DEFAULT NULL,
  username text DEFAULT NULL, active boolean DEFAULT NULL) RETURNS void LANGUAGE sql AS $$
  UPDATE cron.job j SET schedule = coalesce(alter_job.schedule, j.schedule), command = coalesce(alter_job.command, j.command),
         active = coalesce(alter_job.active, j.active) WHERE j.jobid = alter_job.job_id $$;
CREATE TABLE public.cron_run_digest (runid bigint PRIMARY KEY, jobid bigint, status text, start_time timestamptz, error_head text, first_seen_at timestamptz DEFAULT clock_timestamp());
CREATE TABLE public.ops_cron_change_log (id bigserial PRIMARY KEY, changed_at timestamptz DEFAULT now(), jobid bigint, jobname text, change text, reason text, revert_sql text);
CREATE TABLE public.pipeline_registry (table_name text, column_name text, write_via text);
INSERT INTO public.pipeline_registry VALUES
  ('stack_cohort_depth', NULL, 'snapshot_stack_dominoes(text) only (one call per reading; write_receipts); cron job snapshot-stack-dominoes daily. Migration 20261015034500.'),
  ('stack_coverage_snapshots', NULL, 'snapshot_stack_coverage(text) only (write_receipts). No schedule yet (standing-runner ruling pending); the lead calls it after each registry change. Migration 20261007234000.'),
  ('some_other_table', NULL, 'a fold; cron job snapshot-stack-dominoes daily is only mentioned here');
CREATE TABLE public.ops_cron_job_snapshot (id bigserial PRIMARY KEY, taken_at timestamptz DEFAULT now(), label text, jobid bigint, jobname text, schedule text,
  active boolean, command text, note text);

-- The live command of job 526 on 2026-12-30, as the migrations that wrote it left it.
SELECT cron.schedule('snapshot-stack-dominoes', '25 4 * * *', $cmd$SET client_min_messages = error; SET statement_timeout = '120s'; SELECT public.snapshot_stack_coverage('cron:snapshot-stack-dominoes'); SELECT public.snapshot_stack_dominoes_begin('cron:snapshot-stack-dominoes'); SELECT public.snapshot_stack_dominoes_read('bat', '2025-01-01', NULL); SELECT public.snapshot_stack_dominoes_read('mecum'); SELECT public.snapshot_stack_dominoes_finish();$cmd$);
SELECT cron.schedule('another-job', '*/5 * * * *', 'SELECT 1');
\ir ../migrations/20261216203000_cron_governor_observe.sql
-- Replay the actual share rule, including the evidence a later operator reads.
CREATE TEMP TABLE before_share AS
SELECT p.oid AS fn, p.proowner, p.proacl, obj_description(p.oid,'pg_proc') AS prior,
       (SELECT jsonb_agg(j ORDER BY j.jobid) FROM cron.job j) AS jobs,
       (SELECT count(*) FROM public.job_governor_ledger) AS entries
  FROM pg_proc p WHERE p.oid = 'public.job_governor_tick()'::regprocedure;
\ir ../migrations/20261230121536_record_cron_governor_share.sql
\ir ../migrations/20261230121536_record_cron_governor_share.sql
SELECT pg_temp.ok('exact deployed body and same grants, jobs and ledger', (
  SELECT md5(p.prosrc) = '3520e84af79ea4b64caa63cfe2f7c692' -- gitleaks:allow
     AND p.proacl = b.proacl AND p.proowner = b.proowner AND p.prosecdef
     AND b.jobs = (SELECT jsonb_agg(j ORDER BY j.jobid) FROM cron.job j)
     AND b.entries = (SELECT count(*) FROM public.job_governor_ledger)
    FROM before_share b JOIN pg_proc p ON p.oid = b.fn));
SELECT pg_temp.ok('each field in the five budget and cost tables is described', (
  SELECT count(*) = 60 AND bool_and(col_description(a.attrelid,a.attnum) IS NOT NULL)
    FROM pg_attribute a WHERE a.attnum > 0 AND NOT a.attisdropped
     AND a.attrelid IN ('public.job_registry'::regclass,'public.job_run_hourly'::regclass,
         'public.job_cost_daily'::regclass,'public.job_governor_state'::regclass,'public.job_governor_settings'::regclass)));
\ir ../rollbacks/20261230121536_record_cron_governor_share_down.sql
\ir ../rollbacks/20261230121536_record_cron_governor_share_down.sql
SELECT pg_temp.ok('undo restores the earlier function only for a fresh rebuild', (
  SELECT md5(p.prosrc) = 'da472c58350b517aad3959480d9ad788' -- gitleaks:allow
     AND obj_description(p.oid,'pg_proc') = b.prior FROM before_share b JOIN pg_proc p ON p.oid = b.fn));
\ir ../migrations/20261230121536_record_cron_governor_share.sql
-- Start as on production, with the live body already installed independently.
SELECT format('COMMENT ON FUNCTION public.job_governor_tick() IS %L',prior) FROM before_share \gexec
CREATE TEMP TABLE deployed AS SELECT p.xmin AS revision FROM pg_proc p JOIN before_share b ON p.oid=b.fn;
COMMENT ON COLUMN public.job_cost_daily.db_share IS 'Separate writer';
\ir ../migrations/20261230121536_record_cron_governor_share.sql
\ir ../rollbacks/20261230121536_record_cron_governor_share_down.sql
SELECT pg_temp.ok('existing deployed function and independent column comment are untouched', (
  SELECT p.xmin = d.revision AND obj_description(p.oid,'pg_proc') = b.prior
     AND (SELECT col_description(attrelid,attnum) = 'Separate writer' FROM pg_attribute
          WHERE attrelid='public.job_cost_daily'::regclass AND attname='db_share')
    FROM before_share b JOIN pg_proc p ON p.oid=b.fn CROSS JOIN deployed d));
\ir ../migrations/20261230121536_record_cron_governor_share.sql
-- What the governor did that night.
SELECT public.job_registry_set_budget('snapshot-stack-dominoes', 900000, 2, 0.34, interval '48 hours', 0.011, 'seed', 'test');
SELECT public.job_governor_pause('snapshot-stack-dominoes', 'test', 'stands for the governor''s own pause');
UPDATE public.job_registry SET status = 'paused_by_governor', paused_by = 'job_governor', paused_reason = 'budget breach: db_share' WHERE jobname = 'snapshot-stack-dominoes';
SELECT pg_temp.ok('the start is that night''s: one job, switched off by the governor', (SELECT NOT j.active AND g.status = 'paused_by_governor' FROM cron.job j JOIN public.job_registry g USING (jobname) WHERE jobname = 'snapshot-stack-dominoes'));

\ir ../migrations/20261230080500_need_count_own_job.sql

SELECT pg_temp.ok('the count runs every night at the same minute, alone, and says who called it', (SELECT active AND schedule = '25 4 * * *'
    AND command = $$SET client_min_messages = error; SET statement_timeout = '120s'; SELECT public.snapshot_stack_coverage('cron:snapshot-stack-coverage');$$
  FROM cron.job WHERE jobname = 'snapshot-stack-coverage'));
SELECT pg_temp.ok('it is registered, active, with a stated purpose and a budget that allows one run as long as its own timeout', (SELECT status = 'active' AND purpose_source = 'stated'
    AND max_runtime_ms = 120000 AND max_daily_db_share * 86400000 >= max_runtime_ms FROM public.job_registry WHERE jobname = 'snapshot-stack-coverage'));
SELECT pg_temp.ok('the read is weekly, back on, and keeps every step but the count', (SELECT active AND schedule = '40 4 * * 0'
    AND command = $$SET client_min_messages = error; SET statement_timeout = '120s'; SELECT public.snapshot_stack_dominoes_begin('cron:snapshot-stack-dominoes'); SELECT public.snapshot_stack_dominoes_read('bat', '2025-01-01', NULL); SELECT public.snapshot_stack_dominoes_read('mecum'); SELECT public.snapshot_stack_dominoes_finish();$$
  FROM cron.job WHERE jobname = 'snapshot-stack-dominoes'));
SELECT pg_temp.ok('its budget holds the longest run seen, and its purpose is its own', (SELECT status = 'active' AND max_runtime_ms > 1048163 AND max_daily_db_share * 86400000 > 1048163
    AND purpose LIKE 'Every Sunday:%' AND max_runs_per_hour = 2 AND max_failure_rate = 0.34 FROM public.job_registry WHERE jobname = 'snapshot-stack-dominoes'));
SELECT pg_temp.ok('the return and the split are on the record, with a way back', (SELECT count(*) = 1 FROM public.job_governor_ledger WHERE jobname = 'snapshot-stack-dominoes' AND action = 'resumed')
  AND (SELECT count(*) = 1 FROM public.ops_cron_change_log WHERE jobname = 'snapshot-stack-dominoes' AND change LIKE 'weekly%' AND revert_sql LIKE '%snapshot_stack_coverage%'));
SELECT pg_temp.ok('the registry names the schedule each table is written on, and only for these tables', (SELECT array_agg(table_name || ' ' || (write_via LIKE '%Sundays at 04:40 UTC%') || ' ' || (write_via LIKE '%every night at 04:25 UTC%') || ' ' || (write_via ~ 'daily|No schedule yet') ORDER BY table_name)
  = '{some_other_table false false true,stack_cohort_depth true false false,stack_coverage_snapshots false true false}' FROM public.pipeline_registry));
SELECT pg_temp.ok('the other job is untouched', (SELECT active AND schedule = '*/5 * * * *' AND command = 'SELECT 1' FROM cron.job WHERE jobname = 'another-job'));

-- A second apply
CREATE TEMP TABLE after_one AS SELECT (SELECT jsonb_agg(to_jsonb(j) ORDER BY jobid) FROM cron.job j) jobs, (SELECT count(*) FROM public.job_governor_ledger) ledger, (SELECT count(*) FROM public.ops_cron_change_log) changes;
\ir ../migrations/20261230080500_need_count_own_job.sql
SELECT pg_temp.ok('a second apply changes nothing', (SELECT a.jobs = (SELECT jsonb_agg(to_jsonb(j) ORDER BY jobid) FROM cron.job j) AND a.ledger = (SELECT count(*) FROM public.job_governor_ledger)
  AND a.changes = (SELECT count(*) FROM public.ops_cron_change_log) FROM after_one a));

-- The point of it: that night again, with the governor enforcing.
UPDATE public.job_governor_settings SET enforce = true, updated_by = 'test', reason = 'test: enforcement on';
UPDATE public.job_registry SET evaluate_from = now() - interval '2 days';
INSERT INTO cron.job_run_details (jobid, status, start_time, end_time)
SELECT jobid, 'succeeded', now() - interval '3 hours', now() - interval '3 hours' + CASE jobname WHEN 'snapshot-stack-dominoes' THEN interval '1048.163 seconds' ELSE interval '5 seconds' END
  FROM cron.job WHERE jobname LIKE 'snapshot-stack-%';
SELECT public.job_governor_tick();
SELECT pg_temp.ok('a run as long as that night''s leaves both jobs on', (SELECT array_agg(jobname || ' ' || active ORDER BY jobname) = '{snapshot-stack-coverage true,snapshot-stack-dominoes true}'
  FROM cron.job WHERE jobname LIKE 'snapshot-stack-%'));
INSERT INTO cron.job_run_details (jobid, status, start_time, end_time)
SELECT jobid, 'succeeded', now() - interval '2 hours', now() - interval '80 minutes' FROM cron.job WHERE jobname = 'snapshot-stack-dominoes';
SELECT public.job_governor_tick();
SELECT pg_temp.ok('a read that costs far more is switched off alone; the count stays on', (SELECT array_agg(jobname || ' ' || active ORDER BY jobname) = '{snapshot-stack-coverage true,snapshot-stack-dominoes false}'
  FROM cron.job WHERE jobname LIKE 'snapshot-stack-%'));

SELECT pg_temp.ok('the pause records both denominators and both shares', (
  SELECT 'db_share' = ANY(breaches) AND (evidence->>'share_denom_ms')::numeric = 86400000
     AND (evidence->>'total_ms_24h')::numeric = 3453163
     AND (evidence->>'share_24h')::numeric = round(3448163::numeric/86400000,4)
     AND (evidence->>'raw_share_24h')::numeric = round(3448163::numeric/3453163,4)
    FROM public.job_governor_ledger WHERE jobname='snapshot-stack-dominoes' AND action='paused'
   ORDER BY id DESC LIMIT 1));

-- A command nobody has read is not cut up.
SELECT cron.alter_job(job_id := (SELECT jobid FROM cron.job WHERE jobname = 'snapshot-stack-dominoes'), schedule := '1 1 * * *',
  command := $$SELECT public.snapshot_stack_coverage('somebody else'); SELECT public.snapshot_stack_dominoes_begin('x');$$);
\set ON_ERROR_STOP off
\ir ../migrations/20261230080500_need_count_own_job.sql
\set ON_ERROR_STOP on
SELECT pg_temp.ok('an unknown command stops the migration and stays as it was', (SELECT schedule = '1 1 * * *'
    AND command = $$SELECT public.snapshot_stack_coverage('somebody else'); SELECT public.snapshot_stack_dominoes_begin('x');$$
  FROM cron.job WHERE jobname = 'snapshot-stack-dominoes'));

-- The rollback
SELECT cron.alter_job(job_id := (SELECT jobid FROM cron.job WHERE jobname = 'snapshot-stack-dominoes'), schedule := '40 4 * * 0',
  command := $$SET statement_timeout = '120s'; SELECT public.snapshot_stack_dominoes_begin('cron:snapshot-stack-dominoes'); SELECT public.snapshot_stack_dominoes_finish();$$);
\ir ../rollbacks/20261230080500_need_count_own_job_down.sql
SELECT pg_temp.ok('the rollback puts the count back in front of the nightly read and switches its own job off', (SELECT schedule = '25 4 * * *'
    AND command = $$SET statement_timeout = '120s'; SELECT public.snapshot_stack_coverage('cron:snapshot-stack-dominoes'); SELECT public.snapshot_stack_dominoes_begin('cron:snapshot-stack-dominoes'); SELECT public.snapshot_stack_dominoes_finish();$$
  FROM cron.job WHERE jobname = 'snapshot-stack-dominoes') AND (SELECT NOT active FROM cron.job WHERE jobname = 'snapshot-stack-coverage')
  AND (SELECT count(*) = 1 FROM public.pipeline_registry WHERE table_name = 'stack_cohort_depth' AND write_via LIKE '%snapshot-stack-dominoes daily. Migration%'));

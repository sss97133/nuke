-- The daily source writer can fail under its own cron ID yet commit under the
-- dispatcher repeatedly. Exercise the real caller against an isolated cron stub.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() !~ '^dm_refinement_[a-z0-9_]+$'
     OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regnamespace('cron') IS NOT NULL OR to_regclass('public.vehicles') IS NOT NULL
     OR to_regclass('public.ops_dashboard_catchup_log') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 dm_refinement_* database';
  END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigint PRIMARY KEY, jobname name UNIQUE, schedule text, command text, active boolean DEFAULT true);
CREATE TABLE cron.job_run_details (
  runid bigserial PRIMARY KEY, jobid bigint, status text, start_time timestamptz, end_time timestamptz);
CREATE FUNCTION cron.schedule(text,text,text) RETURNS bigint LANGUAGE sql AS $$
  INSERT INTO cron.job (jobid,jobname,schedule,command) VALUES (911,$1,$2,$3) RETURNING jobid
$$;
CREATE FUNCTION pg_temp.ok(pass boolean, label text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF pass IS DISTINCT FROM true THEN RAISE EXCEPTION 'Failed %', label; END IF;
END $$;
CREATE TABLE public.market_source_days (day date PRIMARY KEY, recorded_at timestamptz);
CREATE TABLE public.market_brand_days (day date, recorded_at timestamptz);
CREATE TABLE public.market_family_days (day date, recorded_at timestamptz);
CREATE TABLE public.treemap_refreshes (refreshed_at timestamptz PRIMARY KEY, note text, populations jsonb);
CREATE TABLE public.calls (action text);
CREATE FUNCTION public.record_market_source_day() RETURNS integer LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO public.calls VALUES ('sources');
  INSERT INTO public.market_source_days VALUES (current_date, now())
  ON CONFLICT (day) DO UPDATE SET recorded_at = excluded.recorded_at;
  RETURN 1;
END $$;
CREATE FUNCTION public.treemap_refresh_all() RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.calls VALUES ('map');
  INSERT INTO public.treemap_refreshes VALUES (now(), 'treemap_refresh_all: 10 concurrently, 4 plainly; synthetic', '{}')
$$;

\ir ../migrations/20261209161000_dashboard_refresh_catchup.sql
GRANT EXECUTE ON FUNCTION public.dashboard_refresh_catchup() TO service_role;
CREATE TEMP TABLE saved AS
  SELECT p.oid, p.proowner, p.proacl, p.proconfig, p.prosecdef, c.relacl, c.relrowsecurity
    FROM pg_proc p, pg_class c WHERE p.oid = 'public.dashboard_refresh_catchup()'::regprocedure
    AND c.oid = 'public.ops_dashboard_catchup_log'::regclass;
INSERT INTO cron.job (jobid,jobname,command) VALUES
  (597,'market-source-days',$q$SELECT set_config('app.writer','market-source-days',false); SELECT public.record_market_source_day()$q$);
INSERT INTO cron.job_run_details(jobid,status,start_time,end_time) VALUES
  (597,'succeeded',now()-interval '61 hours',now()-interval '60 hours'),
  (597,'failed',now()-interval '3 hours',now()-interval '2 hours');
SELECT public.dashboard_refresh_catchup();
SELECT public.dashboard_refresh_catchup();
SELECT pg_temp.ok((SELECT count(*) = 2 FROM public.calls), 'original repeats the successful recovery');
CREATE TEMP TABLE original_schedule AS TABLE cron.job;

\ir ../migrations/20261213091500_dashboard_catchup_receipts.sql
\ir ../migrations/20261213091500_dashboard_catchup_receipts.sql
SELECT pg_temp.ok(NOT EXISTS (TABLE saved EXCEPT
  SELECT p.oid, p.proowner, p.proacl, p.proconfig, p.prosecdef, c.relacl, c.relrowsecurity
    FROM pg_proc p, pg_class c WHERE p.oid = 'public.dashboard_refresh_catchup()'::regprocedure
    AND c.oid = 'public.ops_dashboard_catchup_log'::regclass), 'function identity, ACLs, RLS and settings');
SELECT pg_temp.ok(NOT EXISTS ((TABLE original_schedule EXCEPT ALL TABLE cron.job)
  UNION ALL (TABLE cron.job EXCEPT ALL TABLE original_schedule)) AND (SELECT count(*) = 2 FROM public.calls)
  AND (SELECT count(*) = 2 AND bool_and(command_md5 IS NULL) FROM public.ops_dashboard_catchup_log),
  'migration and replay neither dispatch nor change cron or historical receipts');

-- Both targets are overdue. Keep direct last_ok, one command per turn,
-- then let the next stale target through even without another direct run.
INSERT INTO cron.job (jobid,jobname,command) VALUES
  (572,'refresh-family-market',$q$INSERT INTO public.calls VALUES ('family')$q$);
INSERT INTO cron.job_run_details(jobid,status,start_time,end_time)
  VALUES (572,'succeeded',now()-interval '31 hours',now()-interval '30 hours');
SELECT pg_temp.ok(public.dashboard_refresh_catchup()->>'caught_up' = 'market-source-days', 'unfingerprinted receipt ignored');
SELECT pg_temp.ok((SELECT count(*) = 3 FROM public.calls) AND EXISTS (
  SELECT FROM public.ops_dashboard_catchup_log l JOIN cron.job j USING (jobid,jobname)
  JOIN public.market_source_days d ON d.recorded_at = l.ran_at
  WHERE l.command_md5 = md5(j.command) AND l.outcome = 'ran' AND l.jobid = 597
    AND l.last_ok = (SELECT max(end_time) FROM cron.job_run_details WHERE jobid = 597 AND status = 'succeeded')),
  'one committed writer call, exact command and direct success clock');
SELECT pg_temp.ok(public.dashboard_refresh_catchup()->>'caught_up' = 'refresh-family-market', 'other stale job gets its turn');
SELECT pg_temp.ok(public.dashboard_refresh_catchup() = '{"stale":0}', 'both recovered');
SELECT pg_temp.ok((SELECT count(*) = 4 FROM public.calls), 'no duplicate');
UPDATE cron.job SET command = command || '; SELECT 1' WHERE jobid = 597;
SELECT pg_temp.ok(public.dashboard_refresh_catchup()->>'caught_up' = 'market-source-days', 'changed command');
UPDATE cron.job SET jobid = 598 WHERE jobid = 597;
SELECT pg_temp.ok(public.dashboard_refresh_catchup()->>'caught_up' = 'market-source-days', 'replacement job');
UPDATE cron.job SET jobname = 'refresh-family-sales' WHERE jobid = 598;
SELECT pg_temp.ok(public.dashboard_refresh_catchup()->>'caught_up' = 'refresh-family-sales', 'different target name');
UPDATE cron.job SET jobname = 'market-source-days' WHERE jobid = 598;
SELECT pg_temp.ok(public.dashboard_refresh_catchup()->>'caught_up' = 'market-source-days', 'prior source output overwritten');
INSERT INTO cron.job_run_details(jobid,status,start_time,end_time) VALUES (598,'failed',now(),now());
SELECT pg_temp.ok(public.dashboard_refresh_catchup()->>'caught_up' = 'market-source-days', 'newer direct failure');
UPDATE cron.job SET command = 'SELECT 0' WHERE jobid = 598;
SELECT public.dashboard_refresh_catchup();
SELECT pg_temp.ok(public.dashboard_refresh_catchup()->>'caught_up' = 'market-source-days', 'zero rows cannot supply evidence');
UPDATE cron.job SET command = 'SELECT 1/0' WHERE jobid = 598;
SELECT public.dashboard_refresh_catchup();
SELECT public.dashboard_refresh_catchup();
SELECT pg_temp.ok((SELECT count(*) = 2 AND bool_and(outcome = 'failed' AND error IS NOT NULL)
  FROM public.ops_dashboard_catchup_log WHERE jobid = 598 AND command_md5 = md5('SELECT 1/0')),
  'failed dispatch is retryable even though the outer call returned');

-- The daily snapshot must have written both outputs in its own transaction.
UPDATE cron.job SET active = false;
INSERT INTO cron.job (jobid,jobname,command) VALUES
  (932,'record-market-day-snapshot', 'INSERT INTO public.market_brand_days VALUES (current_date,now());
   INSERT INTO public.market_family_days VALUES (current_date,now())');
SELECT public.dashboard_refresh_catchup();
SELECT pg_temp.ok(public.dashboard_refresh_catchup() = '{"stale":0}', 'both outputs supplied');
TRUNCATE public.market_family_days;
SELECT pg_temp.ok(public.dashboard_refresh_catchup()->>'caught_up' = 'record-market-day-snapshot', 'missing family output');
TRUNCATE public.market_brand_days;
SELECT pg_temp.ok(public.dashboard_refresh_catchup()->>'caught_up' = 'record-market-day-snapshot', 'missing brand output');
UPDATE public.market_brand_days SET day = current_date-1;
SELECT pg_temp.ok(public.dashboard_refresh_catchup()->>'caught_up' = 'record-market-day-snapshot', 'yesterday cannot fill today');

-- The daily worker can have a full manual receipt after a failed direct
-- refresh. A settings-only prefix still describes the same single action.
UPDATE cron.job SET active = false;
INSERT INTO cron.job (jobid,jobname,command) VALUES
  (175,'treemap-refresh',$q$SET statement_timeout = '20min'; SELECT public.treemap_refresh_all();$q$);
INSERT INTO cron.job_run_details(jobid,status,start_time,end_time) VALUES
  (175,'succeeded',now()-interval '28 hours',now()-interval '27 hours'),
  (175,'failed',now()-interval '3 hours',now()-interval '2 hours');
INSERT INTO public.treemap_refreshes VALUES
  (now()-interval '90 minutes','treemap_refresh_all: 10 concurrently, 4 plainly; synthetic','{}');
SELECT pg_temp.ok(public.dashboard_refresh_catchup() = '{"stale":0}', 'do not rebuild the manually completed map');
UPDATE cron.job SET command = $q$SET client_min_messages = error; SET statement_timeout = '40min'; SELECT public.treemap_refresh_all();$q$
  WHERE jobid = 175;
SELECT pg_temp.ok(public.dashboard_refresh_catchup() = '{"stale":0}', 'settings-only variant');
UPDATE cron.job SET command = $q$SET statement_timeout = '20min'; SELECT public.treemap_refresh_all(); INSERT INTO public.calls VALUES ('extra')$q$
  WHERE jobid = 175;
SELECT public.dashboard_refresh_catchup();
SELECT pg_temp.ok((SELECT count(*) = 1 FROM public.calls WHERE action = 'extra'), 'manual receipt cannot hide extra work');
SELECT pg_temp.ok(public.dashboard_refresh_catchup() = '{"stale":0}', 'exact compound recovery');
TRUNCATE public.treemap_refreshes;
SELECT pg_temp.ok(public.dashboard_refresh_catchup()->>'caught_up' = 'treemap-refresh', 'missing map receipt');

-- The 8-hour window, running/starting exclusion, future receipts and the
-- active roster.
UPDATE cron.job SET active = false;
INSERT INTO cron.job (jobid,jobname,command,active) VALUES
  (627,'refresh-family-share-movers','SELECT 1',true),
  (901,'outside-roster','SELECT 1',true);
INSERT INTO cron.job_run_details(jobid,status,start_time,end_time)
  VALUES (627,'succeeded',now()-interval '8 hours',now()-interval '7 hours');
SELECT pg_temp.ok(public.dashboard_refresh_catchup() = '{"stale":0}', 'recent direct success or inactive or unrelated');
UPDATE cron.job_run_details SET end_time = now()-interval '9 hours', start_time = now()-interval '10 hours' WHERE jobid = 627;
INSERT INTO cron.job_run_details(jobid,status,start_time) VALUES (627,'starting',now());
SELECT pg_temp.ok(public.dashboard_refresh_catchup() = '{"stale":0}', 'starting');
UPDATE cron.job_run_details SET status = 'running' WHERE status = 'starting';
SELECT pg_temp.ok(public.dashboard_refresh_catchup() = '{"stale":0}', 'running');
UPDATE cron.job_run_details SET start_time = now()-interval '2 hours' WHERE status = 'running';
INSERT INTO public.ops_dashboard_catchup_log(jobid,jobname,command_md5,ran_at,outcome)
  SELECT jobid,jobname,md5(command),now()+interval '1 hour','ran' FROM cron.job WHERE jobid = 627;
SELECT pg_temp.ok(public.dashboard_refresh_catchup()->>'caught_up' = 'refresh-family-share-movers', 'future ignored');
SELECT pg_temp.ok(public.dashboard_refresh_catchup() = '{"stale":0}', 'fresh mover receipt');
UPDATE public.ops_dashboard_catchup_log SET error = 'unexpected error' WHERE jobid = 627;
SELECT pg_temp.ok(public.dashboard_refresh_catchup()->>'caught_up' = 'refresh-family-share-movers', 'contradictory receipt ignored');
UPDATE public.ops_dashboard_catchup_log SET ran_at = now()-interval '9 hours' WHERE jobid = 627;
SELECT pg_temp.ok(public.dashboard_refresh_catchup()->>'caught_up' = 'refresh-family-share-movers', 'mover credit expires');
UPDATE cron.job SET active = (jobid = 572);
UPDATE public.ops_dashboard_catchup_log SET ran_at = now()-interval '25 hours' WHERE jobid = 572;
SELECT pg_temp.ok(public.dashboard_refresh_catchup() = '{"stale":0}', 'within 26 hours');
UPDATE public.ops_dashboard_catchup_log SET ran_at = now()-interval '27 hours' WHERE jobid = 572;
SELECT pg_temp.ok(public.dashboard_refresh_catchup()->>'caught_up' = 'refresh-family-market', 'daily credit expires');

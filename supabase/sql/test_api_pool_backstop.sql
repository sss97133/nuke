-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_api_pool_backstop -f this-file.sql
-- Contract for 20261231055500_api_pool_backstop.sql, on top of the recycle job's own contract. Real second connections through dblink, no data.
--   * nothing is closed while the API closes its own connections: not when only the listener is old, not when an old connection is still running a request;
--   * an old connection sitting idle says the API's setting is off: then every idle old one goes and the listener with them, as before; a running request, another program
--     and another user are never touched;
--   * it never waits; default age, floor and rights stay; the register says what it is for; applying twice changes nothing; the undo word for word.
\ir test_recycle_api_backends.sql
SET client_min_messages = notice;
CREATE EXTENSION IF NOT EXISTS dblink;
DO $$ BEGIN IF to_regrole('authenticator') IS NULL THEN CREATE ROLE authenticator LOGIN; END IF; END $$;
ALTER TABLE public.job_registry ADD COLUMN purpose text, ADD COLUMN purpose_source text;
UPDATE public.job_registry SET purpose = obj_description('public.recycle_api_backends(interval)'::regprocedure), purpose_source = 'function_comment';
CREATE FUNCTION pg_temp.ok(p_what text, p boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF p IS NOT TRUE THEN RAISE EXCEPTION 'FAIL %', p_what; END IF; RAISE NOTICE 'PASS %', p_what; END $$;
CREATE FUNCTION pg_temp.shape() RETURNS text LANGUAGE sql AS $$
  SELECT md5(pg_get_functiondef(p.oid) || p.proacl::text || obj_description(p.oid) || (SELECT string_agg(row_to_json(j)::text, '' ORDER BY j.jobname) FROM public.job_registry j) || (SELECT string_agg(row_to_json(c)::text, '' ORDER BY c.jobid) FROM cron.job c))
    FROM pg_proc p WHERE p.oid = 'public.recycle_api_backends(interval)'::regprocedure $$;
UPDATE public.job_registry SET budget_basis = '2026-12-24: looked at every minute; a run waits up to 12 s for one idle connection; 1,440 runs a day at 12 s is 20% of a day';
CREATE TEMP TABLE _was AS SELECT pg_temp.shape() AS s;
\ir ../migrations/20261231055500_api_pool_backstop.sql
CREATE TEMP TABLE _is AS SELECT pg_temp.shape() AS s;
\ir ../migrations/20261231055500_api_pool_backstop.sql
SELECT pg_temp.ok('applying twice changes nothing', (SELECT s = pg_temp.shape() FROM _is) AND (SELECT w.s <> i.s FROM _was w, _is i));
SELECT pg_temp.ok('default age, floor, schedule and rights stay; the register says what it is for', pg_get_function_arguments('public.recycle_api_backends(interval)'::regprocedure) ~ '00:01:30'
  AND (SELECT prosrc ~ 'greatest\(p_max_age, interval ''30 seconds''\)' FROM pg_proc WHERE proname = 'recycle_api_backends') AND (SELECT schedule = '* * * * *' FROM cron.job WHERE jobid = 735)
  AND NOT has_function_privilege('anon', 'public.recycle_api_backends(interval)', 'EXECUTE') AND NOT has_function_privilege('service_role', 'public.recycle_api_backends(interval)', 'EXECUTE')
  AND (SELECT purpose ~ '^Backstop' AND purpose_source = 'stated' AND max_runtime_ms = 5000 AND max_runs_per_hour = 75 FROM public.job_registry WHERE jobname = 'recycle-api-backends'));

-- The same body with its two waits shortened, so that a connection is old after half a second.
DO $$ DECLARE d text := pg_get_functiondef('public.recycle_api_backends(interval)'::regprocedure); BEGIN
  IF (length(d) - length(replace(d, '''2 seconds''', ''))) / length('''2 seconds''') <> 2 OR (length(d) - length(replace(d, '''30 seconds''', ''))) / length('''30 seconds''') <> 1 THEN RAISE EXCEPTION 'the waits are not where the test expects them'; END IF;
  EXECUTE replace(replace(d, '''30 seconds''', '''0 seconds'''), '''2 seconds''', '''100 milliseconds'''); END $$;
CREATE TEMP TABLE _conn (name text PRIMARY KEY, pid integer);
CREATE FUNCTION pg_temp.open(p_name text, p_user text, p_app text, p_first text) RETURNS void LANGUAGE plpgsql AS $$ DECLARE v_pid integer; BEGIN
  PERFORM dblink_connect(p_name, format('host=%s port=%s dbname=%s user=%s application_name=''%s''', current_setting('unix_socket_directories'), current_setting('port'), current_database(), p_user, p_app));
  SELECT pid INTO v_pid FROM dblink(p_name, 'SELECT pg_backend_pid()') AS t(pid integer);
  INSERT INTO _conn VALUES (p_name, v_pid);
  IF p_first LIKE 'SELECT pg_sleep%' THEN PERFORM dblink_send_query(p_name, p_first); ELSE PERFORM dblink_exec(p_name, p_first); END IF; END $$;
CREATE FUNCTION pg_temp.alive() RETURNS text LANGUAGE plpgsql AS $$ BEGIN PERFORM pg_stat_clear_snapshot();
  RETURN (SELECT coalesce(string_agg(c.name, ' ' ORDER BY c.name), '') FROM _conn c JOIN pg_stat_activity a ON a.pid = c.pid); END $$;
CREATE FUNCTION pg_temp.look(OUT closed integer, OUT quick boolean) LANGUAGE plpgsql AS $$ DECLARE t timestamptz := clock_timestamp(); BEGIN
  closed := public.recycle_api_backends(interval '500 milliseconds'); quick := clock_timestamp() - t < interval '400 milliseconds'; END $$;

SELECT pg_temp.open('ear', 'authenticator', 'PostgREST 14.5', 'LISTEN "pgrst"');
SELECT pg_temp.open('running', 'authenticator', 'PostgREST 14.5', 'SELECT pg_sleep(30)');
SELECT pg_temp.open('storage', 'authenticator', 'Supabase Storage', 'BEGIN; COMMIT');
SELECT pg_temp.open('other_user', current_user, 'PostgREST 14.5', 'BEGIN; COMMIT');
SELECT pg_sleep(0.7);
SELECT pg_temp.open('young', 'authenticator', 'PostgREST 14.5', 'BEGIN; COMMIT');
SELECT pg_sleep(0.15);
SELECT pg_temp.ok('the listener is old, a request is running, the rest of the pool is young: nothing is closed, at once', (SELECT closed = 0 AND quick FROM pg_temp.look())
  AND pg_temp.alive() = 'ear other_user running storage young');
SELECT pg_sleep(0.6);
SELECT pg_temp.open('late', 'authenticator', 'PostgREST 14.5', 'BEGIN; COMMIT');
SELECT pg_sleep(0.15);
SELECT pg_temp.ok('a pool connection sits idle past the age: it goes, and the listener with it', (SELECT closed = 2 AND quick FROM pg_temp.look()));
SELECT pg_sleep(0.2);
SELECT pg_temp.ok('a running request, a fresh connection, another program and another user stay', pg_temp.alive() = 'late other_user running storage');
SELECT pg_temp.ok('and there is nothing left to close', (SELECT closed = 0 AND quick FROM pg_temp.look()));
SELECT dblink_cancel_query('running');
SELECT count(dblink_disconnect(name)) FROM _conn;

\ir ../rollbacks/20261231055500_api_pool_backstop_down.sql
SELECT pg_temp.ok('the undo gives back the function, its comment, its rights and its budget', (SELECT s = pg_temp.shape() FROM _was));
\ir ../migrations/20261231055500_api_pool_backstop.sql
SELECT pg_temp.ok('done: the backstop', (SELECT s = pg_temp.shape() FROM _is));

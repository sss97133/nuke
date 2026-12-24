-- Contract for 20261224235870: main's last definition of ingest_bat_live_events ends as production's body, and production's
-- body is left alone. Bodies only: the function is never called here. What the bodies land is compared on captured frames in
-- test_bat_live_relisted_lot_fold.sql.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicle_events') IS NOT NULL THEN
    RAISE EXCEPTION 'Needs an empty contract database';
  END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role; END IF;
END $$;
SET check_function_bodies = off;
SET statement_timeout = '30s';
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF; RAISE NOTICE 'PASS %', label;
END $$;
CREATE FUNCTION pg_temp.body() RETURNS text LANGUAGE sql AS $$
  SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.ingest_bat_live_events(jsonb,jsonb)'::regprocedure $$;
-- Settings, owner, grants and the row version: a skipped run must not even rewrite the function.
CREATE FUNCTION pg_temp.fn() RETURNS text LANGUAGE sql AS $$
  SELECT concat_ws('|', xmin, ctid, prosrc, proconfig, prosecdef, proowner, proacl) FROM pg_proc
  WHERE oid = 'public.ingest_bat_live_events(jsonb,jsonb)'::regprocedure $$;

-- A refusal is the unchanged row plus the error text: each file ends in COMMIT, which clears psql's ERROR flag but not
-- LAST_ERROR_MESSAGE. The md5 in the text ties the error to its own case.

-- 1. Without the level step, a database built from main stops at 20261224235900.
\ir ../migrations/20261014060000_bat_live_fold_relisted_lot.sql
REVOKE ALL ON FUNCTION public.ingest_bat_live_events(jsonb, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.ingest_bat_live_events(jsonb, jsonb) TO service_role;
SELECT pg_temp.ok('main defines 982ba9f1', pg_temp.body() = '982ba9f16f9538e0e0dec379f21bcf97');
SELECT proacl::text AS acl, proconfig::text AS config FROM pg_proc
WHERE oid = 'public.ingest_bat_live_events(jsonb,jsonb)'::regprocedure \gset main_
\set ON_ERROR_STOP off
\ir ../migrations/20261224235900_bat_live_recovery_cursor.sql
\set ON_ERROR_STOP on
SELECT pg_temp.ok('20261224235900 refuses main''s body',
  :'LAST_ERROR_MESSAGE' LIKE '%not the body this change was written for%' AND pg_temp.body() = '982ba9f16f9538e0e0dec379f21bcf97');

-- 2. In file order the two migrations end at production's body. Grants stay; the plan setting is production's.
\ir ../migrations/20261224235870_bat_live_ingest_main_level.sql
SELECT pg_temp.ok('level gives 2984020e', pg_temp.body() = '2984020e4ddb4d72864a405d53c43bda');
SELECT pg_temp.ok('grants are main''s and the plan setting is added', proacl::text = :'main_acl'
  AND proconfig = :'main_config'::text[] || 'plan_cache_mode=force_generic_plan'::text)
FROM pg_proc WHERE oid = 'public.ingest_bat_live_events(jsonb,jsonb)'::regprocedure;
SELECT pg_temp.fn() AS leveled \gset
\ir ../migrations/20261224235870_bat_live_ingest_main_level.sql
SELECT pg_temp.ok('a second run changes nothing', pg_temp.fn() = :'leveled');

-- 3. The undo gives main's body and settings back, and the step can run again.
\ir revert_20261224235870_bat_live_ingest_main_level.sql
SELECT pg_temp.ok('undo gives main''s function back', pg_temp.body() = '982ba9f16f9538e0e0dec379f21bcf97'
  AND proacl::text = :'main_acl' AND proconfig::text = :'main_config')
FROM pg_proc WHERE oid = 'public.ingest_bat_live_events(jsonb,jsonb)'::regprocedure;
\ir ../migrations/20261224235870_bat_live_ingest_main_level.sql
\ir ../migrations/20261224235900_bat_live_recovery_cursor.sql
SELECT pg_temp.ok('a database built from main ends at 53c99699', pg_temp.body() = '53c996994733b2edeffff610be1d3bf6');

-- 4. Production's body: the step writes nothing, and the undo refuses it.
SELECT pg_temp.fn() AS live \gset
\ir ../migrations/20261224235870_bat_live_ingest_main_level.sql
SELECT pg_temp.ok('no-op on production''s body', pg_temp.fn() = :'live');
\set ON_ERROR_STOP off
\ir revert_20261224235870_bat_live_ingest_main_level.sql
\set ON_ERROR_STOP on
SELECT pg_temp.ok('the undo refuses production''s body',
  :'LAST_ERROR_MESSAGE' LIKE '%not a body this file knows (md5 ' || pg_temp.body() || ')%' AND pg_temp.fn() = :'live');

-- 5. Any other body is refused and kept.
DO $$ BEGIN
  EXECUTE replace(pg_get_functiondef('public.ingest_bat_live_events(jsonb,jsonb)'::regprocedure),
    'canonical vehicle auction event missing', 'canonical vehicle auction event absent');
END $$;
SELECT pg_temp.fn() AS other \gset
\set ON_ERROR_STOP off
\ir ../migrations/20261224235870_bat_live_ingest_main_level.sql
\set ON_ERROR_STOP on
SELECT pg_temp.ok('an unknown body is refused and kept',
  :'LAST_ERROR_MESSAGE' LIKE '%not a body this file knows (md5 ' || pg_temp.body() || ')%' AND pg_temp.fn() = :'other');

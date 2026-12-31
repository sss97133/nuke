-- Contract for 20261224235600: main's last definition of bat_live_pull_run ends as production's body, and production's body
-- is left alone. Bodies only, no rows: the function is never called here.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_class WHERE relnamespace = 'public'::regnamespace AND relkind IN ('r','p','v','m')) THEN
    RAISE EXCEPTION 'Refusing fixtures outside an empty database';
  END IF;
END $$;
SET statement_timeout = '30s';
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF; RAISE NOTICE 'PASS %', label;
END $$;
-- 1. Without the level step, a database built from main stops at 20261224235700.
\ir ../migrations/20261210040000_bat_due_price_gate.sql
CREATE FUNCTION pg_temp.body() RETURNS text LANGUAGE sql AS $$
  SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.bat_live_pull_run(integer,boolean)'::regprocedure $$;
-- Settings, owner, grants and the row version: a skipped run must not even rewrite the function.
CREATE FUNCTION pg_temp.fn() RETURNS text LANGUAGE sql AS $$
  SELECT concat_ws('|', xmin, ctid, prosrc, proconfig, prosecdef, proowner, proacl) FROM pg_proc
  WHERE oid = 'public.bat_live_pull_run(integer,boolean)'::regprocedure $$;
REVOKE ALL ON FUNCTION public.bat_live_pull_run(integer, boolean) FROM PUBLIC;
SELECT pg_temp.ok('main defines 89cfed77', pg_temp.body() = '89cfed772278da941b6869ef77adee99');
SELECT proacl::text AS acl, proconfig::text AS config FROM pg_proc
WHERE oid = 'public.bat_live_pull_run(integer,boolean)'::regprocedure \gset main_
\set ON_ERROR_STOP off
\ir ../migrations/20261224235700_bat_live_pull_skip_deleted.sql
\set blocked :ERROR
\set ON_ERROR_STOP on
SELECT pg_temp.ok('20261224235700 refuses main''s body', :'blocked' = 'true'
  AND pg_temp.body() = '89cfed772278da941b6869ef77adee99');

-- 2. In file order, the three migrations end at production's body. Grants and settings stay.
\ir ../migrations/20261224235600_bat_live_pull_main_level.sql
SELECT pg_temp.ok('level gives the body of 2026-12-24', pg_temp.body() = '6346be7e6371a3664ce0e4a552f8d83e');
SELECT pg_temp.fn() AS leveled \gset
\ir ../migrations/20261224235600_bat_live_pull_main_level.sql
SELECT pg_temp.ok('a second run changes nothing', pg_temp.fn() = :'leveled');
\ir ../migrations/20261224235700_bat_live_pull_skip_deleted.sql
SELECT pg_temp.fn() AS between \gset
\set ON_ERROR_STOP off
\ir ../migrations/20261224235600_bat_live_pull_main_level.sql
\set between_refused :ERROR
\set ON_ERROR_STOP on
SELECT pg_temp.ok('835a913d is refused and kept', :'between_refused' = 'true' AND pg_temp.fn() = :'between');
\ir ../migrations/20261225001500_bat_live_pull_close_elsewhere.sql
SELECT pg_temp.ok('a database built from main ends at 5c9aa8c2', pg_temp.body() = '5c9aa8c24816f2560b96f372c204521e');
SELECT pg_temp.ok('grants and settings are main''s', proacl::text = :'main_acl' AND proconfig::text = :'main_config')
FROM pg_proc WHERE oid = 'public.bat_live_pull_run(integer,boolean)'::regprocedure;

-- 3. Production: its body came the other way, and the level step does nothing there.
DROP FUNCTION public.bat_live_pull_run(integer, boolean);
\ir fixtures/bat_live_pull_run_live_20261224.sql
\ir ../migrations/20261224235700_bat_live_pull_skip_deleted.sql
\ir ../migrations/20261225001500_bat_live_pull_close_elsewhere.sql
SELECT pg_temp.fn() AS live \gset
\ir ../migrations/20261224235600_bat_live_pull_main_level.sql
SELECT pg_temp.ok('no-op on production''s body', pg_temp.fn() = :'live'
  AND pg_temp.body() = '5c9aa8c24816f2560b96f372c204521e');

-- 4. Any other body is refused and kept.
DO $$ BEGIN
  EXECUTE replace(pg_get_functiondef('public.bat_live_pull_run(integer,boolean)'::regprocedure),
    'bat_live_pull_close_elsewhere_v1', 'bat_live_pull_close_elsewhere_v9');
END $$;
SELECT pg_temp.fn() AS other \gset
\set ON_ERROR_STOP off
\ir ../migrations/20261224235600_bat_live_pull_main_level.sql
\set other_refused :ERROR
\set ON_ERROR_STOP on
SELECT pg_temp.ok('an unknown body is refused and kept', :'other_refused' = 'true' AND pg_temp.fn() = :'other');

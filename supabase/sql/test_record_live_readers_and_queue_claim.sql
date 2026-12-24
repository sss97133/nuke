-- Contract for 20261224235850_record_live_readers_and_queue_claim and its undo. Run by scripts/ci/run-db-contracts.sh.
--
-- The starting state is each function's last migrated definition, taken from the undo file. Checked: a changed function
-- stops the migration and nothing is written; the migration leaves exactly the recorded definitions and the same
-- grants; a second run, which is production's case, writes no catalog row; the undo restores the start.
-- Not run here: the bodies. They are created with check_function_bodies off, so this proves neither that their SQL runs
-- nor that old and new answer the same.
\set ON_ERROR_STOP on
SELECT current_database() LIKE 'dm_refinement_%' AS disposable \gset
\if :disposable
\else
  \echo 'refusing: not a disposable database'
  \quit 3
\endif
SET client_min_messages = warning;
SET check_function_bodies = off;

DO $roles$
DECLARE r text;
BEGIN
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated', 'service_role'] LOOP
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I NOLOGIN', r); END IF;
  END LOOP;
END $roles$;
CREATE TABLE public.analysis_queue (id uuid PRIMARY KEY);

\set migration_text `cat supabase/migrations/20261224235850_record_live_readers_and_queue_claim.sql`
\set undo_text `cat supabase/sql/revert_20261224235850_record_live_readers_and_queue_claim.sql`
CREATE TABLE public.t_live AS
  SELECT m[1] AS fn, m[2] AS def FROM regexp_matches(:'migration_text',
    'swap_definition\(''([^'']+?)'', [^$]*?\$live\$\n(.*?)\n\$live\$\);', 'g') m;
CREATE TABLE public.t_main AS
  SELECT m[1] AS fn, m[2] AS def FROM regexp_matches(:'undo_text',
    'swap_definition\(''([^'']+?)'', [^$]*?\$main\$\n(.*?)\n\$main\$\);', 'g') m;
DO $start$
DECLARE r record;
BEGIN
  IF (SELECT count(*) FROM public.t_live) <> 5 OR (SELECT count(*) FROM public.t_main) <> 5
     OR EXISTS (SELECT fn FROM public.t_live EXCEPT SELECT fn FROM public.t_main) THEN
    RAISE EXCEPTION 'expected 5 recorded and the same 5 earlier definitions, read % and %',
      (SELECT count(*) FROM public.t_live), (SELECT count(*) FROM public.t_main);
  END IF;
  FOR r IN SELECT def FROM public.t_main LOOP EXECUTE r.def; END LOOP;
END $start$;

CREATE VIEW public.t_now AS
  SELECT l.fn, rtrim(pg_get_functiondef(to_regprocedure(l.fn)), E'\n') AS def, p.xmin::text AS written_by, p.proacl::text AS acl
    FROM public.t_live l JOIN pg_proc p ON p.oid = to_regprocedure(l.fn);
CREATE TABLE public.t_start AS SELECT * FROM public.t_now;

-- 1. A function that is on neither definition stops the file, and nothing is written.
ALTER FUNCTION public.vehicle_part_installation_evidence(uuid) SET work_mem = '5MB';
\set ON_ERROR_STOP off
\ir ../migrations/20261224235850_record_live_readers_and_queue_claim.sql
\set ON_ERROR_STOP on
ROLLBACK;
DO $check$ BEGIN
  IF EXISTS (SELECT FROM public.t_now n JOIN public.t_start s USING (fn)
              WHERE n.def IS DISTINCT FROM s.def AND fn <> 'public.vehicle_part_installation_evidence(uuid)')
     OR (SELECT def FROM public.t_now WHERE fn = 'public.vehicle_part_installation_evidence(uuid)') NOT LIKE '%work_mem%' THEN
    RAISE EXCEPTION 'the migration wrote over a changed function, or wrote others before it stopped';
  END IF;
END $check$;
ALTER FUNCTION public.vehicle_part_installation_evidence(uuid) RESET work_mem;

-- 2. From the migrated definitions it reaches exactly the recorded ones and keeps the grants.
\ir ../migrations/20261224235850_record_live_readers_and_queue_claim.sql
DO $check$ BEGIN
  IF EXISTS (SELECT FROM public.t_now n JOIN public.t_live l USING (fn) WHERE n.def IS DISTINCT FROM l.def) THEN
    RAISE EXCEPTION 'a definition differs from the recorded text';
  END IF;
  IF EXISTS (SELECT FROM public.t_now n JOIN public.t_start s USING (fn) WHERE n.acl IS DISTINCT FROM s.acl) THEN
    RAISE EXCEPTION 'the grants of a replaced function changed';
  END IF;
END $check$;

-- 3. On the recorded definitions (production) it writes nothing.
CREATE TABLE public.t_recorded AS SELECT * FROM public.t_now;
\ir ../migrations/20261224235850_record_live_readers_and_queue_claim.sql
DO $check$ BEGIN
  IF EXISTS (SELECT FROM public.t_now n JOIN public.t_recorded r USING (fn)
              WHERE n.written_by IS DISTINCT FROM r.written_by OR n.def IS DISTINCT FROM r.def OR n.acl IS DISTINCT FROM r.acl) THEN
    RAISE EXCEPTION 'a second run wrote to pg_proc';
  END IF;
END $check$;

-- 4. The undo restores the start and keeps a later migration's patch.
\ir revert_20261224235850_record_live_readers_and_queue_claim.sql
DO $check$ BEGIN
  IF EXISTS (SELECT FROM public.t_now n JOIN public.t_start s USING (fn) WHERE n.def IS DISTINCT FROM s.def) THEN
    RAISE EXCEPTION 'the undo did not restore the migrated definitions';
  END IF;
  IF (SELECT def FROM public.t_now WHERE fn = 'public.vehicle_part_installation_evidence(uuid)') NOT LIKE '%receipt_work_current_judgments%' THEN
    RAISE EXCEPTION 'the undo dropped a later patch';
  END IF;
END $check$;
\echo 'record_live_readers_and_queue_claim: passed'

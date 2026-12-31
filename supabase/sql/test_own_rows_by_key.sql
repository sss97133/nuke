-- Empty disposable PG17 only: scripts/ci/run-db-contracts.sh test_own_rows_by_key.sql
-- Proves 20261231021500: in four tables a row that names a person is read by that person only, and in the one that also scores sources, a source's row stays open;
-- a page that asks while signed out gets no rows and no error;
-- writes work as before; the watch has a line for each; the file runs twice and its undo gives back what was there.
-- The tables carry the live policies of 2026-12-30 and the columns used here. Every name is invented.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000 <> 17 OR to_regclass('public.user_labor_rates') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
SET client_min_messages = warning;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO anon, authenticated;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO service_role;
CREATE SCHEMA auth;
GRANT USAGE ON SCHEMA public, auth TO anon, authenticated, service_role;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub')::uuid $$;

CREATE TABLE public.data_provider_trust (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid, note text);
CREATE TABLE public.build_activity_patterns (LIKE public.data_provider_trust INCLUDING ALL);
CREATE TABLE public.profile_completion (LIKE public.data_provider_trust INCLUDING ALL);
CREATE TABLE public.user_labor_rates (LIKE public.data_provider_trust INCLUDING ALL);
CREATE TABLE public.private_row_probes (rank integer, relation text, row_key text, subject_kind text, subject_column text, owner_lane text, note text CHECK (length(btrim(note)) >= 12), sample_size integer);
DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['data_provider_trust', 'build_activity_patterns', 'profile_completion', 'user_labor_rates'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
  END LOOP;
END $$;
CREATE POLICY "provider_trust_read" ON public.data_provider_trust FOR SELECT USING (true);
CREATE POLICY "build_activity_patterns_public_read" ON public.build_activity_patterns FOR SELECT USING (true);
CREATE POLICY "pc_select" ON public.profile_completion FOR SELECT USING (true);
CREATE POLICY "pc_insert" ON public.profile_completion FOR INSERT WITH CHECK ((SELECT auth.uid()) = user_id);
CREATE POLICY "Users can update own completion" ON public.profile_completion USING ((SELECT auth.uid()) = user_id);
CREATE POLICY "Users can view own completion" ON public.profile_completion FOR SELECT USING ((SELECT auth.uid()) = user_id);
CREATE POLICY "Public read user_labor_rates" ON public.user_labor_rates FOR SELECT USING (true);
CREATE POLICY "Service role write user_labor_rates" ON public.user_labor_rates USING (current_setting('role') = 'service_role') WITH CHECK (current_setting('role') = 'service_role');

-- Persons 1 and 2 have a row in each table; one row names nobody.
CREATE FUNCTION pg_temp.u(n integer) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('00000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
INSERT INTO public.data_provider_trust (user_id, note) VALUES (pg_temp.u(1), 'one'), (pg_temp.u(2), 'two'), (NULL, 'nobody');
INSERT INTO public.build_activity_patterns (user_id, note) SELECT user_id, note FROM public.data_provider_trust;
INSERT INTO public.profile_completion (user_id, note) SELECT user_id, note FROM public.data_provider_trust;
INSERT INTO public.user_labor_rates (user_id, note) SELECT user_id, note FROM public.data_provider_trust;

CREATE FUNCTION pg_temp.is(what text, got text, want text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF got IS DISTINCT FROM want THEN RAISE EXCEPTION E'Contract failed: %\n got: %\nwant: %', what, coalesce(got, '<NULL>'), coalesce(want, '<NULL>'); END IF; RAISE NOTICE 'PASS: %', what; END $$;
CREATE FUNCTION pg_temp.as_role(p_role text, p_user integer, p_sql text) RETURNS text LANGUAGE plpgsql AS $$ DECLARE v text; BEGIN
  PERFORM set_config('request.jwt.claims', jsonb_strip_nulls(jsonb_build_object('role', p_role, 'sub', pg_temp.u(p_user)))::text, true);
  EXECUTE format('SET LOCAL ROLE %I', p_role);
  BEGIN EXECUTE p_sql INTO v; EXCEPTION WHEN OTHERS THEN v := SQLSTATE; END;
  RESET ROLE; RETURN v; END $$;
-- What one caller reads of the four tables, in this order: trust, builds, completion, rate.
CREATE FUNCTION pg_temp.reads(p_role text, p_user integer) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(coalesce(pg_temp.as_role(p_role, p_user, format('SELECT string_agg(note, ''+'' ORDER BY note) FROM public.%I', t)), '-'), ' ' ORDER BY n)
    FROM unnest(ARRAY['data_provider_trust', 'build_activity_patterns', 'profile_completion', 'user_labor_rates']) WITH ORDINALITY x (t, n) $$;
CREATE FUNCTION pg_temp.rules() RETURNS text LANGUAGE sql AS $$
  SELECT (SELECT string_agg(concat_ws(' ', tablename, policyname, cmd, roles::text, qual, with_check), E'\n' ORDER BY tablename, policyname) FROM pg_policies WHERE schemaname = 'public')
    || (SELECT string_agg(concat_ws(' ', relname, (SELECT string_agg(a::text, ',' ORDER BY a::text) FROM unnest(relacl) a)), E'\n' ORDER BY relname) FROM pg_class WHERE relnamespace = 'public'::regnamespace AND relkind = 'r') $$;
CREATE TEMP TABLE before_all AS SELECT pg_temp.rules() AS rules;
SELECT pg_temp.is('before: anyone reads every row', pg_temp.reads('anon', NULL), 'nobody+one+two nobody+one+two nobody+one+two nobody+one+two');

\ir ../migrations/20261231021500_own_rows_by_key.sql
SET client_min_messages = notice;
SELECT pg_temp.is('a visitor reads the score of a source and no person''s row; build_activity_patterns refuses, the other two answer with no rows', pg_temp.reads('anon', NULL), 'nobody 42501 - -');
SELECT pg_temp.is('a person reads their own rows', pg_temp.reads('authenticated', 1), 'nobody+one one one one');
SELECT pg_temp.is('someone without a row reads the sources only', pg_temp.reads('authenticated', 3), 'nobody - - -');
SELECT pg_temp.is('another person reads theirs', pg_temp.reads('authenticated', 2), 'nobody+two two two two');
SELECT pg_temp.is('the service role reads everything', pg_temp.reads('service_role', NULL), 'nobody+one+two nobody+one+two nobody+one+two nobody+one+two');
SELECT pg_temp.is('a person still writes their own completion', pg_temp.as_role('authenticated', 2, 'UPDATE public.profile_completion SET note = ''two'' RETURNING note'), 'two');
SELECT pg_temp.is('and nobody else''s', pg_temp.as_role('authenticated', 2, 'UPDATE public.profile_completion SET note = ''x'' WHERE note = ''one'' RETURNING note'), NULL);
SELECT pg_temp.is('a visitor writes nothing', pg_temp.as_role('anon', NULL, 'INSERT INTO public.' || t || ' DEFAULT VALUES RETURNING 1'), '42501') FROM unnest(ARRAY['data_provider_trust', 'profile_completion', 'user_labor_rates']) t;
SELECT pg_temp.is('the watch has a line for each table', (SELECT string_agg(concat_ws(' ', rank, relation, subject_column), ', ' ORDER BY rank) FROM public.private_row_probes),
  '61 data_provider_trust user_id, 62 build_activity_patterns user_id, 63 profile_completion user_id, 64 user_labor_rates user_id');

CREATE TEMP TABLE after_all AS SELECT pg_temp.rules() AS rules;
\ir ../migrations/20261231021500_own_rows_by_key.sql
SELECT pg_temp.is('a second apply changes nothing', concat_ws(' ', (SELECT rules = pg_temp.rules() FROM after_all), (SELECT count(*) FROM public.private_row_probes)), 't 4');
\ir ../rollbacks/20261231021500_own_rows_by_key_down.sql
SELECT pg_temp.is('undone: the policies, the grants and the watch as they were', concat_ws(' ', (SELECT rules = pg_temp.rules() FROM before_all), (SELECT count(*) FROM public.private_row_probes)), 't 0');
\ir ../rollbacks/20261231021500_own_rows_by_key_down.sql
\ir ../migrations/20261231021500_own_rows_by_key.sql
SELECT pg_temp.is('applied after an undo', pg_temp.reads('authenticated', 1), 'nobody+one one one one');
SELECT 'own rows contract passed' AS result;

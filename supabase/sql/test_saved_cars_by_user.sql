-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_saved_cars -f this-file.sql (scripts/ci/run-db-contracts.sh test_saved_cars_by_user.sql)
-- Proves 20261230231500: a car a person saved, and what they have to do with it, is read and changed by that person only; the counts over those rows are
-- theirs too; the two functions that say what an account has to do with a car answer an account about itself only; the service role works as before; no row
-- changes; the file runs twice; its undo gives back what was there.
-- The tables, their policies and the views are the live shapes of 2026-12-30, cut to the columns used here. The two functions come from the undo, which holds
-- the live bodies: their md5 is compared with the one scripts/ci/function-drift-accepted.tsv has for live. Every name and note is invented.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000 <> 17 OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
SET statement_timeout = '30s';
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO anon, authenticated;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO service_role;
CREATE SCHEMA auth;
GRANT USAGE ON SCHEMA public, auth TO anon, authenticated, service_role;
CREATE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('request.jwt.claims', true), '')::jsonb $$;
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS $$ SELECT auth.jwt() ->> 'role' $$;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT (auth.jwt() ->> 'sub')::uuid $$;

CREATE TABLE public.vehicles (id uuid PRIMARY KEY, user_id uuid);
CREATE TABLE public.ownership_verifications (vehicle_id uuid REFERENCES public.vehicles (id), user_id uuid, status text);
CREATE TABLE public.vehicle_user_permissions (vehicle_id uuid REFERENCES public.vehicles (id), user_id uuid, role text, is_active boolean DEFAULT true, granted_at timestamptz DEFAULT now());
CREATE TABLE public.user_vehicle_discoveries (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid NOT NULL, vehicle_id uuid REFERENCES public.vehicles (id) ON DELETE CASCADE,
  source_platform text, source_url text, discovered_price numeric, interaction_status text DEFAULT 'discovered', notes text, discovered_at timestamptz DEFAULT now(),
  UNIQUE (user_id, vehicle_id, source_url));
CREATE TABLE public.discovered_vehicles (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid NOT NULL, vehicle_id uuid REFERENCES public.vehicles (id) ON DELETE CASCADE,
  relationship_type text, notes text, is_active boolean DEFAULT true, UNIQUE (vehicle_id, user_id));
ALTER TABLE public.user_vehicle_discoveries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.discovered_vehicles ENABLE ROW LEVEL SECURITY;
CREATE POLICY "Discoveries are publicly readable" ON public.user_vehicle_discoveries FOR SELECT USING (true);
CREATE POLICY "Service role full access on discoveries" ON public.user_vehicle_discoveries USING (auth.role() = 'service_role');
CREATE POLICY "Users can insert their own discoveries" ON public.user_vehicle_discoveries FOR INSERT WITH CHECK (auth.uid() = user_id);
CREATE POLICY "Users can update their own discoveries" ON public.user_vehicle_discoveries FOR UPDATE USING (auth.uid() = user_id);
CREATE POLICY delete_own_discoveries ON public.user_vehicle_discoveries FOR DELETE USING (user_id = auth.uid());
CREATE POLICY view_own_discoveries ON public.user_vehicle_discoveries FOR SELECT USING (user_id = auth.uid());
CREATE POLICY "Public read access to discovered vehicles" ON public.discovered_vehicles FOR SELECT USING (true);
CREATE POLICY discovered_vehicles_policy ON public.discovered_vehicles USING ((SELECT auth.uid()) = user_id);
CREATE VIEW public.user_discovery_stats AS
  SELECT user_id, count(*) AS total_discoveries, count(*) FILTER (WHERE interaction_status = 'saved') AS saved FROM public.user_vehicle_discoveries GROUP BY user_id;
CREATE TABLE public.private_row_probes (relation text NOT NULL, subject_kind text NOT NULL, subject_column text NOT NULL, row_key text NOT NULL, rank smallint NOT NULL,
  owner_lane text NOT NULL, note text NOT NULL, sample_size integer NOT NULL, reader text NOT NULL DEFAULT '', PRIMARY KEY (relation, subject_kind, subject_column, reader));

COMMENT ON TABLE public.user_vehicle_discoveries IS
  'Vehicles a user found on a listing platform (price, location, seller and title as discovered, interest) (grain: user x listing). Named by edge function ingest; rows 2026-02-28 .. 2026-07-02.';
COMMENT ON TABLE public.discovered_vehicles IS 'Tracks vehicles that users have discovered and are interested in';
INSERT INTO public.vehicles (id, user_id) VALUES ('10000000-0000-4000-8000-000000000001', NULL), ('10000000-0000-4000-8000-000000000002', 'bbbbbbbb-0000-4000-8000-000000000001');
INSERT INTO public.ownership_verifications VALUES ('10000000-0000-4000-8000-000000000002', 'bbbbbbbb-0000-4000-8000-000000000001', 'approved');
INSERT INTO public.user_vehicle_discoveries (user_id, vehicle_id, source_url, interaction_status, notes) VALUES
  ('aaaaaaaa-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', 'https://example.com/1', 'saved', 'for the shop'),
  ('aaaaaaaa-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000002', 'https://example.com/2', 'discovered', NULL),
  ('bbbbbbbb-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', 'https://example.com/1', 'saved', 'too much rust');
INSERT INTO public.discovered_vehicles (user_id, vehicle_id, relationship_type, notes) VALUES
  ('aaaaaaaa-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', 'previously_owned', 'sold it'),
  ('bbbbbbbb-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', 'interested', NULL);

CREATE FUNCTION pg_temp.is(p_what text, p_got text, p_want text) RETURNS text LANGUAGE plpgsql AS $$
BEGIN
  IF p_got IS DISTINCT FROM p_want THEN RAISE EXCEPTION E'Contract failed: %\n got: %\nwant: %', p_what, p_got, p_want; END IF;
  RAISE NOTICE 'PASS %', p_what; RETURN 'ok';
END $$;
-- Runs one statement as a visitor (NULL), an account ('a', 'b') or the service role, and gives its first value, the rows written, or the refusal.
CREATE FUNCTION pg_temp.as_who(p_who text, p_sql text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE v text; n bigint; v_role text := CASE p_who WHEN 'service' THEN 'service_role' WHEN 'visitor' THEN 'anon' ELSE 'authenticated' END;
BEGIN
  PERFORM set_config('request.jwt.claims', CASE WHEN v_role = 'authenticated' THEN jsonb_build_object('role', v_role, 'sub', repeat(p_who, 8) || '-0000-4000-8000-000000000001')
    ELSE jsonb_build_object('role', v_role) END::text, true);
  EXECUTE format('SET LOCAL ROLE %I', v_role);
  BEGIN
    IF p_sql ~* '^\s*SELECT' THEN EXECUTE p_sql INTO v; ELSE EXECUTE p_sql; GET DIAGNOSTICS n = ROW_COUNT; v := n || ' written'; END IF;
  EXCEPTION WHEN insufficient_privilege THEN v := SQLSTATE;
  END;
  RESET ROLE;
  PERFORM set_config('request.jwt.claims', '', true);
  RETURN v;
END $$;
CREATE FUNCTION pg_temp.shape() RETURNS text LANGUAGE sql AS $$
  SELECT md5(concat_ws('|',
    (SELECT string_agg(concat_ws(' ', c.relname, c.relrowsecurity, c.reloptions, obj_description(c.oid, 'pg_class'), (SELECT string_agg(a::text, ',' ORDER BY a::text) FROM unnest(c.relacl) a WHERE a::text ~ '^(anon|authenticated|service_role)?=')), ';' ORDER BY c.relname)
       FROM pg_class c WHERE c.relnamespace = 'public'::regnamespace AND c.relname IN ('user_vehicle_discoveries', 'discovered_vehicles', 'user_discovery_stats')),
    (SELECT string_agg(concat_ws(' ', polrelid::regclass, polname, polcmd, pg_get_expr(polqual, polrelid), pg_get_expr(polwithcheck, polrelid)), ';' ORDER BY polrelid::regclass::text, polname) FROM pg_policy),
    (SELECT string_agg(p::text, ';' ORDER BY p.rank) FROM public.private_row_probes p))) $$;
CREATE FUNCTION pg_temp.bodies() RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(concat_ws(' ', proname, left(md5(prosrc), 12), prosecdef, provolatile, proconfig, obj_description(oid, 'pg_proc'), proacl), '; ' ORDER BY proname) FROM pg_proc WHERE proname IN ('get_user_vehicle_relationship', 'get_user_vehicle_role') $$;
\set saves 'SELECT string_agg(source_url || coalesce('' '' || notes, ''''), '', '' ORDER BY source_url) FROM public.user_vehicle_discoveries'
\set ties 'SELECT string_agg(relationship_type, '', '' ORDER BY relationship_type) FROM public.discovered_vehicles'
\set mine 'SELECT string_agg(right(vehicle_id::text, 1) || '' '' || relationship_type || ''/'' || role, '', '' ORDER BY vehicle_id) FROM public.user_vehicle_relationships'
\set counts 'SELECT string_agg(total_discoveries || ''/'' || saved, '', '' ORDER BY total_discoveries) FROM public.user_discovery_stats'

SELECT pg_temp.shape() AS shape_before, md5((SELECT string_agg(d::text, '|' ORDER BY d.id) FROM public.user_vehicle_discoveries d) || (SELECT string_agg(d::text, '|' ORDER BY d.id) FROM public.discovered_vehicles d)) AS rows_before \gset

\ir ../rollbacks/20261230231500_saved_cars_by_user_down.sql
SET statement_timeout = '30s';
SELECT pg_temp.is('the undo changes nothing where the file never ran', pg_temp.shape(), :'shape_before');
REVOKE ALL ON FUNCTION public.get_user_vehicle_relationship(uuid, uuid), public.get_user_vehicle_role(uuid, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_user_vehicle_relationship(uuid, uuid), public.get_user_vehicle_role(uuid, uuid) TO authenticated, service_role;
CREATE VIEW public.user_vehicle_relationships AS
  SELECT v.id AS vehicle_id, public.get_user_vehicle_relationship(v.id, auth.uid()) AS relationship_type, public.get_user_vehicle_role(v.id, auth.uid()) AS role
    FROM public.vehicles v WHERE public.get_user_vehicle_relationship(v.id, auth.uid()) IS NOT NULL;

SELECT pg_temp.is('the two functions it holds are the live ones', (SELECT string_agg(left(md5(prosrc), 12), ', ' ORDER BY proname) FROM pg_proc WHERE proname LIKE 'get_user_vehicle_r%'), 'faeb26f229ba, 2f97bec3b9b0');
SELECT pg_temp.is('before: the counts', pg_temp.as_who('service', :'counts'), '1/1, 2/1');
SELECT pg_temp.is('before: an account asks about another', pg_temp.as_who('a', 'SELECT public.get_user_vehicle_role(''10000000-0000-4000-8000-000000000002'', ''bbbbbbbb-0000-4000-8000-000000000001'')'), 'Owner');
SELECT pg_temp.bodies() AS bodies_before \gset

\ir ../migrations/20261230231500_saved_cars_by_user.sql
\ir ../migrations/20261230231500_saved_cars_by_user.sql
SET statement_timeout = '30s';

SELECT pg_temp.is(what || ': ' || who, pg_temp.as_who(who, q), want) FROM (VALUES
  ('the cars a person saved', 'visitor', :'saves', '42501'), ('the cars a person saved', 'a', :'saves', 'https://example.com/1 for the shop, https://example.com/2'), ('the cars a person saved', 'b', :'saves', 'https://example.com/1 too much rust'),
  ('the cars a person saved', 'c', :'saves', NULL), ('what a person has to do with a car', 'visitor', :'ties', '42501'), ('what a person has to do with a car', 'a', :'ties', 'previously_owned'),
  ('what a person has to do with a car', 'b', :'ties', 'interested'), ('what a person has to do with a car', 'c', :'ties', NULL),
  ('the counts', 'visitor', :'counts', '42501'), ('the counts', 'a', :'counts', '2/1'), ('the counts', 'b', :'counts', '1/1'), ('the counts', 'c', :'counts', NULL),
  ('all of it', 'service', :'counts', '1/1, 2/1'),
  ('their cars', 'a', :'mine', '1 interested/Interested'), ('their cars', 'b', :'mine', '1 interested/Interested, 2 owned/Owner'), ('their cars', 'c', :'mine', NULL), ('their cars', 'visitor', :'mine', '42501')) x (what, who, q, want);
SELECT pg_temp.is(format('%s asks %s about %s on car %s', who, f, about, car), pg_temp.as_who(who, format('SELECT public.%I(''10000000-0000-4000-8000-00000000000%s'', ''%s-0000-4000-8000-000000000001'')', f, car, repeat(about, 8))), want) FROM (VALUES
  ('a', 'get_user_vehicle_relationship', 'a', 1, 'interested'), ('a', 'get_user_vehicle_relationship', 'b', 1, NULL), ('a', 'get_user_vehicle_relationship', 'b', 2, NULL), ('service', 'get_user_vehicle_relationship', 'b', 2, 'owned'),
  ('b', 'get_user_vehicle_role', 'b', 2, 'Owner'), ('b', 'get_user_vehicle_role', 'a', 1, NULL), ('service', 'get_user_vehicle_role', 'a', 1, 'Interested'), ('visitor', 'get_user_vehicle_role', 'a', 1, '42501')) x (who, f, about, car, want);
SELECT pg_temp.is(what, pg_temp.as_who(who, q), want) FROM (VALUES
  ('a person still marks their own save', 'a', 'UPDATE public.user_vehicle_discoveries SET interaction_status = ''watching'' WHERE source_url = ''https://example.com/2''', '1 written'),
  ('and still says what they have to do with a car', 'c', 'INSERT INTO public.discovered_vehicles (user_id, vehicle_id, relationship_type) VALUES (auth.uid(), ''10000000-0000-4000-8000-000000000002'', ''interested'')', '1 written'),
  ('another person''s save is not there to change', 'c', 'UPDATE public.user_vehicle_discoveries SET notes = ''changed''', '0 written'),
  ('nothing is saved in another name', 'c', 'INSERT INTO public.user_vehicle_discoveries (user_id, source_url) VALUES (''aaaaaaaa-0000-4000-8000-000000000001'', ''https://example.com/3'')', '42501'),
  ('a visitor writes nothing', 'visitor', 'INSERT INTO public.discovered_vehicles (user_id) VALUES (''aaaaaaaa-0000-4000-8000-000000000001'')', '42501'),
  ('the service role files a save for a person', 'service', 'INSERT INTO public.user_vehicle_discoveries (user_id, vehicle_id, source_url) VALUES (''cccccccc-0000-4000-8000-000000000001'', ''10000000-0000-4000-8000-000000000001'', ''https://example.com/4'')', '1 written')) x (what, who, q, want);
SELECT pg_temp.is('what a visitor and an account may do with the counts', (SELECT string_agg(concat_ws(' ', r, p), ', ' ORDER BY r, p) FROM unnest(ARRAY['anon', 'authenticated']) r, unnest(ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE']) p
  WHERE has_table_privilege(r, 'public.user_discovery_stats', p)), 'authenticated SELECT');
SELECT pg_temp.is('which that person then reads', pg_temp.as_who('c', :'saves'), 'https://example.com/4');
SELECT pg_temp.is('the watch opens both tables', (SELECT string_agg(concat_ws(' ', rank, relation, row_key, subject_kind, subject_column), ', ' ORDER BY rank) FROM public.private_row_probes),
  '59 user_vehicle_discoveries id user user_id, 60 discovered_vehicles id user user_id');

DELETE FROM public.user_vehicle_discoveries WHERE user_id = 'cccccccc-0000-4000-8000-000000000001'; DELETE FROM public.discovered_vehicles WHERE user_id = 'cccccccc-0000-4000-8000-000000000001';
UPDATE public.user_vehicle_discoveries SET interaction_status = 'discovered' WHERE interaction_status = 'watching';
\ir ../rollbacks/20261230231500_saved_cars_by_user_down.sql
\ir ../rollbacks/20261230231500_saved_cars_by_user_down.sql
SELECT pg_temp.is('the undo gives back what was there', pg_temp.shape(), :'shape_before');
SELECT pg_temp.is('and the two functions', pg_temp.bodies(), :'bodies_before');
SELECT pg_temp.is('and no row was changed', md5((SELECT string_agg(d::text, '|' ORDER BY d.id) FROM public.user_vehicle_discoveries d) || (SELECT string_agg(d::text, '|' ORDER BY d.id) FROM public.discovered_vehicles d)), :'rows_before');
DO $$ BEGIN RAISE NOTICE 'saved cars contract passed'; END $$;

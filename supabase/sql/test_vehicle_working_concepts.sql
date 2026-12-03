-- Disposable fixture; exercise the RPCs with the privileges of the actual callers.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' THEN RAISE EXCEPTION 'requires disposable contract database'; END IF;
END $$;
CREATE ROLE anon; CREATE ROLE authenticated; CREATE ROLE service_role BYPASSRLS;
CREATE SCHEMA auth;
CREATE TABLE auth.users(id uuid PRIMARY KEY);
CREATE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT coalesce(nullif(current_setting('request.jwt.claims',true),''),'{}')::jsonb
$$;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$
  SELECT (auth.jwt()->>'sub')::uuid
$$;
CREATE TABLE public.vehicles(id uuid PRIMARY KEY, is_public boolean, deleted_at timestamptz, merged_into_vehicle_id uuid REFERENCES public.vehicles(id), status text, listing_kind text);
CREATE TABLE public.profiles(id uuid PRIMARY KEY, username text, is_public boolean);
CREATE TABLE public.vehicle_contributors(vehicle_id uuid REFERENCES public.vehicles(id), user_id uuid, status text, role text, start_date date, end_date date);
CREATE TABLE public.ownership_verifications(user_id uuid REFERENCES auth.users(id), vehicle_id uuid REFERENCES public.vehicles(id), status text, expires_at timestamptz);
CREATE FUNCTION public.vehicle_verified_owner(p_user uuid, p_vehicle uuid) RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT p_user IS NOT NULL AND EXISTS (SELECT 1 FROM public.ownership_verifications ov
    WHERE ov.user_id = p_user AND ov.vehicle_id = p_vehicle AND ov.status = 'approved'
      AND (ov.expires_at IS NULL OR ov.expires_at > now()))
$$;
-- Supabase has broad default object privileges. Force a late DDL failure before the
-- writer grants, then prove the entire install disappeared before exercising success.
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO anon, authenticated, service_role;
CREATE TEMP SEQUENCE concept_failure_seen;
CREATE FUNCTION pg_temp.interrupt_concept_install() RETURNS event_trigger LANGUAGE plpgsql AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_event_trigger_ddl_commands() WHERE object_identity LIKE 'public.publish_vehicle_working_concept(%') THEN
    PERFORM nextval('pg_temp.concept_failure_seen');
    RAISE EXCEPTION 'Injected publish routine installation failure';
  END IF;
END $$;
CREATE EVENT TRIGGER concept_install_interrupt ON ddl_command_end WHEN TAG IN ('CREATE FUNCTION')
  EXECUTE FUNCTION pg_temp.interrupt_concept_install();
\set ON_ERROR_STOP off
\ir ../migrations/20261203001200_vehicle_working_concepts.sql
\set ON_ERROR_STOP on
DROP EVENT TRIGGER concept_install_interrupt;
DO $$ BEGIN
  IF NOT (SELECT is_called FROM pg_temp.concept_failure_seen)
    OR to_regclass('public.vehicle_working_concept_revisions') IS NOT NULL
    OR to_regprocedure('public.vehicle_working_concept_author(uuid,uuid)') IS NOT NULL
    OR to_regprocedure('public.vehicle_working_concepts(uuid,boolean)') IS NOT NULL
    OR to_regprocedure('public.publish_vehicle_working_concept(uuid,uuid,uuid,text,text,boolean)') IS NOT NULL
  THEN RAISE EXCEPTION 'Failed migration must leave no new objects'; END IF;
END $$;
\ir ../migrations/20261203001200_vehicle_working_concepts.sql
\set car '11111111-1111-4111-a111-111111111111'
\set other_car '11111111-1111-4111-a111-111111111112'
\set author '22222222-2222-4222-a222-222222222221'
\set other '22222222-2222-4222-a222-222222222222'
INSERT INTO vehicles(id,is_public) VALUES (:'car',true),(:'other_car',true);
INSERT INTO auth.users VALUES (:'author'),(:'other');
INSERT INTO profiles VALUES (:'author','synthetic-builder',true),(:'other','private-builder',false);
INSERT INTO vehicle_contributors VALUES (:'car',:'author','active','owner',NULL,NULL),
  (:'other_car',:'author','pending','owner',NULL,NULL),(:'car',:'other','active','photographer',NULL,NULL);
CREATE FUNCTION pg_temp.expect(ok boolean, what text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF ok IS DISTINCT FROM true THEN RAISE EXCEPTION 'Contract failed: %',what; END IF; END $$;
CREATE FUNCTION pg_temp.refused(query text, code text) RETURNS boolean LANGUAGE plpgsql AS $$
BEGIN EXECUTE query; RETURN false; EXCEPTION WHEN OTHERS THEN IF SQLSTATE=code THEN RETURN true; END IF; RAISE; END $$;
SET ROLE anon;
SELECT pg_temp.expect(public.vehicle_working_concepts(:'car')='{"can_publish":false,"own_head":null,"proposals":[]}'::jsonb,'empty public vehicle');
SELECT pg_temp.expect(NOT has_function_privilege(current_user,'public.publish_vehicle_working_concept(uuid,uuid,uuid,text,text,boolean)','execute'),'anon cannot publish');
SELECT pg_temp.expect(NOT has_table_privilege(current_user,'public.vehicle_working_concept_revisions','select'),'history is private');
RESET ROLE;
SET ROLE authenticated;
SELECT set_config('request.jwt.claims',jsonb_build_object('sub',:'author')::text,false);
SELECT pg_temp.expect((public.vehicle_working_concepts(:'car')->>'can_publish')::boolean,'active contributor owner can publish');
SELECT pg_temp.expect(pg_temp.refused(format('select public.publish_vehicle_working_concept(%L,%L,null,%L,%L,false)',:'car',:'other','Title','Text'),'42501'),'account switch refuses');
SELECT pg_temp.expect(pg_temp.refused(format('select public.publish_vehicle_working_concept(%L,%L,null,%L,%L,false)',:'other_car',:'author','Title','Text'),'42501'),'pending/wrong vehicle refuses');
SELECT public.publish_vehicle_working_concept(:'car',:'author',NULL,'Machined grille',E'# One\n','false') AS first \gset
SELECT pg_temp.expect(public.publish_vehicle_working_concept(:'car',:'author',NULL,'Machined grille',E'# One\n',false)=:'first','duplicate delivery returns same revision');
SELECT pg_temp.expect(NOT has_table_privilege(current_user,'public.vehicle_working_concept_revisions','update') AND NOT has_table_privilege(current_user,'public.vehicle_working_concept_revisions','insert'),'no direct authenticated edits');
SELECT pg_temp.expect(pg_temp.refused(format('select public.publish_vehicle_working_concept(%L,%L,null,%L,%L,false)',:'car',:'author','Other','Out of date'),'40001'),'stale replacement refuses');
SELECT pg_temp.expect(pg_temp.refused(format('select public.publish_vehicle_working_concept(%L,%L,%L,%L,%L,false)',:'car',:'author',:'first','Oversize',repeat('x',65537)),'22023'),'size limited');
SELECT public.publish_vehicle_working_concept(:'car',:'author',:'first','Revised grille','Revised public text',false) AS second \gset
SELECT set_config('request.jwt.claims','{}',false);
RESET ROLE; SET ROLE anon;
SELECT pg_temp.expect(public.vehicle_working_concepts(:'car')#>>'{proposals,0,id}'=:'second'
  AND public.vehicle_working_concepts(:'car')#>>'{proposals,0,brief}'='Revised public text'
  AND public.vehicle_working_concepts(:'car')#>>'{proposals,0,public_author_name}'='synthetic-builder'
  AND public.vehicle_working_concepts(:'car')#>>'{proposals,0,brief_sha256}'=encode(sha256(convert_to('Revised public text','UTF8')),'hex')
  AND jsonb_array_length(public.vehicle_working_concepts(:'car')->'proposals')=1
  AND public.vehicle_working_concepts(:'car')->>'own_head' IS NULL,'public sees exact successor and digest only');
SELECT pg_temp.expect(public.vehicle_working_concepts(:'car',true)#>>'{proposals,0,id}'=:'second'
  AND NOT (public.vehicle_working_concepts(:'car',true)#>'{proposals,0}') ? 'brief','native summary links the actual revision without fetching its text');
RESET ROLE; SET ROLE authenticated;
SELECT set_config('request.jwt.claims',jsonb_build_object('sub',:'other')::text,false);
SELECT pg_temp.expect(NOT (public.vehicle_working_concepts(:'car')->>'can_publish')::boolean,'photographer tie alone has no publish authority');
SELECT pg_temp.expect(pg_temp.refused(format('select public.publish_vehicle_working_concept(%L,%L,%L,null,null,true)',:'car',:'other',:'second'),'40001'),'another author cannot withdraw');
RESET ROLE;
INSERT INTO ownership_verifications VALUES (:'other',:'car','approved',NULL);
SET ROLE authenticated;
SELECT public.publish_vehicle_working_concept(:'car',:'other',NULL,'Second builder','Other public text',false);
SELECT set_config('request.jwt.claims',jsonb_build_object('sub',:'author','is_anonymous',true)::text,false);
SELECT pg_temp.expect(pg_temp.refused(format('select public.publish_vehicle_working_concept(%L,%L,%L,null,null,true)',:'car',:'author',:'second'),'42501'),'anonymous Auth accounts cannot act as a builder');
RESET ROLE; SELECT set_config('request.jwt.claims','{}',false);
SELECT pg_temp.expect(jsonb_array_length(public.vehicle_working_concepts(:'car')->'proposals')=2
  AND public.vehicle_working_concepts(:'car')::text NOT LIKE '%private-builder%','independent builders; private profile byline withheld');
UPDATE vehicles SET is_public=false WHERE id=:'car';
SET ROLE anon;
SELECT pg_temp.expect(public.vehicle_working_concepts(:'car')->'proposals'='[]'::jsonb,'private hides all revisions');
RESET ROLE; UPDATE vehicles SET is_public=true, deleted_at=now() WHERE id=:'car';
SET ROLE anon;
SELECT pg_temp.expect(public.vehicle_working_concepts(:'car')->'proposals'='[]'::jsonb,'deleted hides all revisions');
RESET ROLE; UPDATE vehicles SET deleted_at=NULL,merged_into_vehicle_id=:'other_car' WHERE id=:'car';
SET ROLE anon;
SELECT pg_temp.expect(public.vehicle_working_concepts(:'car')->'proposals'='[]'::jsonb,'merged vehicle cannot expose another record');
RESET ROLE; UPDATE vehicles SET merged_into_vehicle_id=NULL,status='rejected' WHERE id=:'car';
SET ROLE anon;
SELECT pg_temp.expect(public.vehicle_working_concepts(:'car')->'proposals'='[]'::jsonb,'status-only retirement hides the old permalink');
RESET ROLE; UPDATE vehicles SET status=NULL,listing_kind='non_vehicle_item' WHERE id=:'car';
SET ROLE authenticated;
SELECT set_config('request.jwt.claims',jsonb_build_object('sub',:'author')::text,false);
SELECT pg_temp.expect(NOT (public.vehicle_working_concepts(:'car')->>'can_publish')::boolean
  AND public.vehicle_working_concepts(:'car')->'proposals'='[]'::jsonb,'nonvehicle lot hides and disallows concepts');
SELECT pg_temp.expect(pg_temp.refused(format('select public.publish_vehicle_working_concept(%L,%L,%L,%L,%L,false)',:'car',:'author',:'second','Wrong lot','New text'),'42501'),'writer refuses nonvehicle lot');
RESET ROLE; UPDATE vehicles SET listing_kind=NULL WHERE id=:'car';
UPDATE vehicle_contributors SET end_date=CURRENT_DATE-1 WHERE user_id=:'author';
SELECT pg_temp.expect(jsonb_array_length(public.vehicle_working_concepts(:'car')->'proposals')=1,'ended contributor no longer publicly listed');
SET ROLE authenticated;
SELECT set_config('request.jwt.claims',jsonb_build_object('sub',:'author')::text,false);
SELECT public.publish_vehicle_working_concept(:'car',:'author',:'second',NULL,NULL,true) AS withdrawal \gset
SELECT pg_temp.expect(public.publish_vehicle_working_concept(:'car',:'author',:'second',NULL,NULL,true)=:'withdrawal','withdraw works and retries after authority ended');
RESET ROLE; UPDATE vehicle_contributors SET end_date=NULL WHERE user_id=:'author';
SELECT pg_temp.expect(jsonb_array_length(public.vehicle_working_concepts(:'car')->'proposals')=1,'restored tie cannot resurrect a withdrawal');
SELECT pg_temp.expect((SELECT count(*)=3 FROM public.vehicle_working_concept_revisions WHERE author_id=:'author'),'three immutable actions retained');
SET ROLE service_role;
SELECT pg_temp.expect(NOT has_function_privilege(current_user,'public.publish_vehicle_working_concept(uuid,uuid,uuid,text,text,boolean)','execute') AND NOT has_table_privilege(current_user,'public.vehicle_working_concept_revisions','insert'),'service cannot publish for a builder');
RESET ROLE;

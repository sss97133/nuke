-- Contract for 20261225070000_album_second_capture_installation_case.sql.
-- An iPhone writes its installation id in capitals. Its second capture of an album must be kept as the successor of the
-- first; a set that belongs to another installation must still be refused. Disposable database only.
\set ON_ERROR_STOP on
DO $roles$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' THEN RAISE EXCEPTION 'disposable database only'; END IF;
  IF to_regrole('anon') IS NULL THEN CREATE ROLE anon; END IF;
  IF to_regrole('authenticated') IS NULL THEN CREATE ROLE authenticated; END IF;
  IF to_regrole('service_role') IS NULL THEN CREATE ROLE service_role; END IF;
END $roles$;
CREATE SCHEMA auth;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$
 SELECT nullif(current_setting('fixture.user_id',true),'')::uuid $$;
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS $$
 SELECT current_setting('fixture.role',true) $$;
CREATE TABLE profiles(id uuid PRIMARY KEY);
CREATE TABLE vehicles(id uuid PRIMARY KEY,owner_id uuid REFERENCES profiles);
CREATE TABLE vehicle_images(id uuid PRIMARY KEY,vehicle_id uuid REFERENCES vehicles,user_id uuid REFERENCES profiles,
 image_url text,file_hash text,exif_data jsonb,is_document boolean,is_duplicate boolean,is_superseded boolean,vision_gate_status text);
CREATE TABLE image_sets(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),user_id uuid REFERENCES profiles,
 created_by uuid REFERENCES profiles,vehicle_id uuid REFERENCES vehicles,is_personal boolean DEFAULT false,
 name text NOT NULL,metadata jsonb DEFAULT '{}',created_at timestamptz DEFAULT now());
CREATE TABLE image_set_members(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),image_set_id uuid REFERENCES image_sets,
 image_id uuid REFERENCES vehicle_images,added_by uuid REFERENCES profiles,display_order integer,notes text,role text,
 UNIQUE(image_set_id,image_id));
CREATE TABLE album_sync_map(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),user_id uuid REFERENCES profiles,
 apple_album_id text,apple_album_name text,image_set_id uuid REFERENCES image_sets,vehicle_id uuid REFERENCES vehicles,
 photo_count_apple integer,photo_count_nuke integer,sync_direction text,last_synced_at timestamptz,
 UNIQUE(user_id,apple_album_id));
ALTER TABLE image_sets ENABLE ROW LEVEL SECURITY;
CREATE POLICY existing_source_read ON image_sets FOR SELECT TO authenticated,anon USING (true);
CREATE POLICY existing_source_insert ON image_sets FOR INSERT TO authenticated WITH CHECK (user_id=auth.uid());
ALTER TABLE image_set_members ENABLE ROW LEVEL SECURITY;
CREATE POLICY existing_member_read ON image_set_members FOR SELECT TO authenticated,anon
 USING (image_set_id IN (SELECT id FROM image_sets));
GRANT USAGE ON SCHEMA public,auth TO authenticated,anon,service_role;
GRANT SELECT ON ALL TABLES IN SCHEMA public TO authenticated,anon,service_role;
GRANT INSERT ON image_sets TO authenticated;
\ir ../migrations/20261008070000_native_album_source_capture.sql
-- The body production runs, read from the migration that last set it.
\set live_body `awk '/^CREATE OR REPLACE FUNCTION public.bulk_add_to_image_set\(p_native_album/{on=1} on{print} on&&/^\$function\$;/{exit}' supabase/migrations/20261018201500_org_chronology_session_confirm_functions.sql`
:live_body
CREATE FUNCTION fixture_assert(ok boolean,message text) RETURNS void LANGUAGE plpgsql AS $$
 BEGIN IF ok IS DISTINCT FROM true THEN RAISE EXCEPTION 'FAIL: %',message; END IF; END $$;
CREATE FUNCTION fixture_fails(statement text,expected_state text) RETURNS void LANGUAGE plpgsql AS $$
 BEGIN
  BEGIN EXECUTE statement;
  EXCEPTION WHEN OTHERS THEN
   IF SQLSTATE=expected_state THEN RETURN; END IF;
   RAISE EXCEPTION 'unexpected SQLSTATE %: %',SQLSTATE,SQLERRM;
  END;
  RAISE EXCEPTION 'expected failure did not occur: %',statement;
 END $$;
INSERT INTO profiles VALUES ('00000000-0000-4000-8000-000000000001'),('00000000-0000-4000-8000-000000000002');
INSERT INTO vehicles(id) VALUES ('00000000-0000-4000-8000-000000000010');
INSERT INTO vehicle_images VALUES
 ('00000000-0000-4000-8000-000000000030','00000000-0000-4000-8000-000000000010','00000000-0000-4000-8000-000000000001','fixture-original',repeat('a',64),'{"uuid":"photo-a"}',false,false,false,'approved'),
 ('00000000-0000-4000-8000-000000000031',NULL,'00000000-0000-4000-8000-000000000002','other-account-original',repeat('b',64),'{"uuid":"photo-b"}',false,false,false,'approved'),
 ('00000000-0000-4000-8000-000000000032',NULL,'00000000-0000-4000-8000-000000000001','',NULL,'{"uuid":"photo-c"}',false,false,false,'skipped'),
 ('00000000-0000-4000-8000-000000000033',NULL,'00000000-0000-4000-8000-000000000001','document',repeat('d',64),'{"uuid":"photo-d"}',true,false,false,'approved');
CREATE FUNCTION fixture_capture(request integer,previous integer DEFAULT NULL,album_name text DEFAULT 'Human album') RETURNS jsonb LANGUAGE sql AS $$
 SELECT jsonb_build_object('contract','photokit_album_v1','request_id','00000000-0000-4000-8000-'||lpad(request::text,12,'0'),
 'previous_capture_id',CASE WHEN previous IS NULL THEN NULL ELSE '00000000-0000-4000-8000-'||lpad(previous::text,12,'0') END,
 'installation_id','ABCDEF00-0000-4000-8000-000000000050','observed_at','2026-10-08T06:00:00Z','access_scope','full',
 'album',jsonb_build_object('local_id','album-source-a','name',album_name,'folder_path',jsonb_build_array('Projects'),
 'source_kind','user','present',true,'photos',jsonb_build_array(
 jsonb_build_object('local_id','photo-a','source_version','version-a'),
 jsonb_build_object('local_id','photo-b','source_version','version-b'),
 jsonb_build_object('local_id','photo-c','source_version',null),
 jsonb_build_object('local_id','photo-d','source_version','version-d')))) $$;
CREATE FUNCTION fixture_read(local_id text,version text,hash text) RETURNS jsonb LANGUAGE sql AS $$
 SELECT jsonb_build_array(jsonb_build_object('local_id',local_id,'source_version',version,'input_sha256',hash,
 'method_version','fixture-independent-read-v1','read_id','fixture-read-'||local_id)) $$;
SELECT set_config('fixture.user_id','00000000-0000-4000-8000-000000000001',false);
SELECT set_config('fixture.role','authenticated',false);

SELECT fixture_assert((SELECT md5(prosrc) FROM pg_proc WHERE oid='bulk_add_to_image_set(jsonb,jsonb)'::regprocedure)='127153da4d16a9bf087ab03f28ba2480','the test starts from the production body');
SELECT fixture_assert(bulk_add_to_image_set(fixture_capture(100))->>'status'='retained','the first capture lands');
SELECT fixture_fails($q$SELECT bulk_add_to_image_set(fixture_capture(101,100,'Second'))$q$,'23514');
CREATE TEMP TABLE before_fn AS SELECT proacl::text AS acl,proconfig,prosecdef FROM pg_proc WHERE oid='bulk_add_to_image_set(jsonb,jsonb)'::regprocedure;

\ir ../migrations/20261225070000_album_second_capture_installation_case.sql
\ir ../migrations/20261225070000_album_second_capture_installation_case.sql
SELECT fixture_assert((SELECT (p.proacl::text,p.proconfig,p.prosecdef) IS NOT DISTINCT FROM (b.acl,b.proconfig,b.prosecdef)
  FROM pg_proc p,before_fn b WHERE p.oid='bulk_add_to_image_set(jsonb,jsonb)'::regprocedure),'grants and settings are unchanged');
SET ROLE authenticated;
SELECT fixture_assert(bulk_add_to_image_set(fixture_capture(101,100,'Second'))->>'status'='retained','the second capture lands');
SELECT fixture_assert(bulk_add_to_image_set(fixture_capture(102,101,'Third'),fixture_read('photo-a','version-a',repeat('a',64)))->>'linked_count'='1','a third lands and links its photo');
SELECT fixture_assert(bulk_add_to_image_set(fixture_capture(103,101,'Stale'))->>'status'='predecessor_conflict','a stale predecessor is still a conflict');
RESET ROLE;
SELECT fixture_assert((SELECT count(*)=3 AND count(source_predecessor_id)=2 FROM image_sets),'three captures, one line');
SELECT fixture_assert((SELECT s.source_capture_id FROM album_sync_map m JOIN image_sets s ON s.id=m.image_set_id)='00000000-0000-4000-8000-000000000102','the map points at the newest');

-- Another installation of the same account: its own first capture lands beside the first line, and a map pointed at the
-- wrong installation's set is refused.
SELECT fixture_assert(bulk_add_to_image_set(fixture_capture(200)||'{"installation_id":"ABCDEF00-0000-4000-8000-000000000051"}')->>'status'='retained','a second installation starts its own line');
UPDATE album_sync_map SET image_set_id=(SELECT id FROM image_sets WHERE source_capture_id='00000000-0000-4000-8000-000000000102')
 WHERE apple_album_id LIKE 'ios-source:%051:%';
SELECT fixture_fails($q$SELECT bulk_add_to_image_set(fixture_capture(201,102)||'{"installation_id":"ABCDEF00-0000-4000-8000-000000000051"}')$q$,'23514');

\ir revert_20261225070000_album_second_capture_installation_case.sql
SELECT fixture_assert((SELECT md5(prosrc) FROM pg_proc WHERE oid='bulk_add_to_image_set(jsonb,jsonb)'::regprocedure)='127153da4d16a9bf087ab03f28ba2480','the undo restores the earlier body');
SELECT 'PASS: later captures of an album are kept whatever the case of the installation id';

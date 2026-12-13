-- Only synthetic keys. The harness creates a fresh database.
\set ON_ERROR_STOP on
DO $$ BEGIN
 IF current_database() NOT LIKE 'dm_refinement_library_photo_context%'
   OR to_regclass('public.vehicle_images') IS NOT NULL THEN
   RAISE EXCEPTION 'Requires empty dm_refinement_library_photo_context database';
 END IF;
 IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon; END IF;
 IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated; END IF;
 IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role; END IF;
END $$;
CREATE SCHEMA auth;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$
 SELECT nullif(current_setting('test.account',true),'')::uuid
$$;
CREATE FUNCTION k(i int) RETURNS uuid IMMUTABLE LANGUAGE sql AS $$ SELECT md5('image-'||i)::uuid $$;
CREATE TABLE vehicles AS SELECT k(i) id, 1967 AS year, 'Ford'::text make, 'Mustang'::text model,
 NULL::timestamptz deleted_at, CASE WHEN i=53 THEN k(51) END merged_into_vehicle_id
 FROM generate_series(51,53) i;
ALTER TABLE vehicles ADD PRIMARY KEY(id);
CREATE TABLE vehicle_images AS
 SELECT k(i) id, k(CASE WHEN i=20 THEN 102 ELSE 101 END) user_id,
   CASE WHEN i=9 THEN NULL WHEN i=3 THEN k(52) WHEN i=11 THEN k(53) ELSE k(51) END vehicle_id,
   jsonb_build_object('uuid',CASE WHEN i IN (1,2,20) THEN 'A' WHEN i IN (4,5) THEN 'B'
     WHEN i > 24 THEN 'overflow' ELSE i::text END) exif_data,
   CASE WHEN i=13 THEN 'pending' WHEN i=21 THEN 'rejected_personal' ELSE 'approved' END vision_gate_status,
   CASE i WHEN 19 THEN 'unrelated' END image_vehicle_match_status,
   i=6 is_sensitive, i=7 is_superseded, CASE WHEN i=8 THEN k(1) END superseded_by,
   i=2 is_duplicate, CASE WHEN i=2 THEN k(1) END duplicate_of, i=14 is_document, i=15 doc_flag,
   CASE WHEN i<>10 THEN 'fixture' END image_url,'file'::text file_hash,
   12.0 latitude,15.0 longitude,k(71) timeline_event_id,k(72) work_session_id
 FROM generate_series(1,38) i;
ALTER TABLE vehicle_images ADD PRIMARY KEY(id);
CREATE FUNCTION vehicle_image_gallery_eligible(vehicle_images) RETURNS boolean LANGUAGE sql AS $$ SELECT ($1).id<>k(23) $$;
CREATE FUNCTION vehicle_image_holds_wrong_bytes(uuid) RETURNS boolean LANGUAGE sql AS $$ SELECT $1=k(16) $$;

CREATE TABLE capture_upload_status AS
 SELECT k(i) image_id,k(101) user_id,i<>17 attached,k(CASE WHEN i=18 THEN 52 ELSE 51 END) vehicle_id FROM generate_series(17,18) i;
CREATE TABLE timeline_events AS SELECT k(71) id,k(51) vehicle_id,k(60) organization_id,'shoot'::text event_type;
CREATE TABLE work_sessions AS SELECT k(72) id,k(51) vehicle_id,k(101) user_id;
CREATE TABLE organizations AS SELECT k(i) id,'Shop'::text business_name FROM generate_series(60,66) i;
CREATE TABLE organization_vehicles AS
 SELECT k(51) vehicle_id,k(i) organization_id,'work_location'::text relationship_type,
   i=61 user_rejected,i=62 hidden_from_public, CASE WHEN i=63 THEN 'review' END quality_flag,
   CASE i WHEN 64 THEN 'pending' ELSE 'active' END status FROM generate_series(60,66) i
 UNION ALL SELECT k(51),k(60),'service_provider',false,false,NULL,'active';
CREATE TABLE image_set_members AS SELECT k(1) image_id,k(i) image_set_id FROM generate_series(90,92) i;
CREATE TABLE image_sets AS SELECT k(i) id,k(CASE WHEN i=91 THEN 52 ELSE 51 END) vehicle_id,
 'Client session'::text name, 'shoot'::text session_type_key, i=92 is_personal,k(102) user_id FROM generate_series(90,92) i;

GRANT USAGE ON SCHEMA public,auth TO authenticated;
GRANT SELECT ON ALL TABLES IN SCHEMA public TO authenticated;
ALTER TABLE vehicles ENABLE ROW LEVEL SECURITY;
CREATE POLICY visible_car ON vehicles FOR SELECT TO authenticated USING(id<>k(52));
ALTER TABLE organizations ENABLE ROW LEVEL SECURITY;
CREATE POLICY visible_org ON organizations FOR SELECT TO authenticated USING(id<>k(66));
\ir ../migrations/20261213080632_library_photo_context.sql
SET ROLE authenticated;
SELECT set_config('test.account',k(101)::text,false);
DO $$
DECLARE
 answer jsonb; rec record;
BEGIN
 ASSERT NOT has_function_privilege('anon','library_photo_context(uuid,text)','execute');
 ASSERT library_photo_context(k(102),'A') IS NULL;
 ASSERT library_photo_context(k(101),'') IS NULL;
 ASSERT library_photo_context(k(101),repeat('x',1025)) IS NULL;
 answer:=library_photo_context(k(101),'A');
 ASSERT answer->>'state'='filed' AND (answer->>'imageId')::uuid=k(1);
 ASSERT (answer#>>'{vehicle,id}')::uuid=k(51) AND answer#>>'{vehicle,model}'='Mustang';
 ASSERT jsonb_array_length(answer->'orgs')=2 AND answer->>'unavailableOrgs'='1';
 ASSERT answer#>>'{orgs,0,on_event}'='true' AND jsonb_array_length(answer#>'{orgs,0,roles}')=2;
 ASSERT answer#>>'{orgs,1,on_event}'='false' AND NOT answer::text LIKE '%'||k(66)::text||'%';
 ASSERT jsonb_array_length(answer->'sets')=1 AND answer#>>'{sets,0,id}'=k(90)::text;
 ASSERT (answer->>'workSessionId')::uuid=k(72);
 FOR rec IN SELECT * FROM (VALUES
 ('3','unavailable'),('B','ambiguous'),('6','withheld'),('7','retired'),('8','retired'),
 ('9','unfiled'),('10','metadata'),('11','unavailable'),('13','unverified'),('14','withheld'),
 ('15','withheld'),('16','withheld'),('17','unverified'),('18','unverified'),('19','withheld'),
 ('21','withheld'),('23','unverified'),('overflow','ambiguous'),('not-found','absent')
 ) x(asset,expected) LOOP
   answer:=library_photo_context(k(101),rec.asset);
   ASSERT answer->>'state'=rec.expected,rec.asset||' '||answer::text;
   ASSERT NOT (answer ?| array['vehicle','workSessionId']) AND answer->'orgs'='[]' AND answer->'sets'='[]';
   IF rec.expected NOT IN ('unfiled','unavailable') THEN
     ASSERT NOT (answer ?| array['latitude','longitude','imageId']);
   END IF;
 END LOOP;
END $$;
RESET ROLE;
UPDATE work_sessions SET user_id=k(102);
UPDATE timeline_events SET vehicle_id=k(52);
SET ROLE authenticated;
DO $$ DECLARE answer jsonb:=library_photo_context(k(101),'A'); BEGIN
 ASSERT NOT (answer ? 'workSessionId');
 ASSERT NOT EXISTS (SELECT FROM jsonb_array_elements(answer->'orgs') o WHERE (o->>'on_event')::boolean);
END $$;
RESET ROLE;

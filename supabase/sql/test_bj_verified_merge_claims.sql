-- Empty PG17 fixture only. Source and vehicle inputs are synthetic views.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm\_refinement\_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement database';
  END IF;
END $$;
CREATE SCHEMA cron;
CREATE TABLE cron.job AS SELECT 'project-retained-listing-properties' jobname, true active,
  '1-59/5 * * * *' schedule, 'retained_listing_property_drain_v1' command;
CREATE TABLE public.job_registry AS SELECT jobname,'active' status FROM cron.job;
CREATE TABLE public.retained_listing_property_replay AS SELECT true id,
  'retained_description_year_v1' projection_version, '{"existing":1,"listing_custody_retry_20261221":{}}'::jsonb previous_scan_receipt;
CREATE TYPE public.observation_kind AS ENUM('listing','specification');
CREATE TABLE public.observation_sources(id uuid PRIMARY KEY,slug text,species text,supported_observations public.observation_kind[]);
INSERT INTO public.observation_sources VALUES ('755185e3-3d21-4373-b806-ddcbf0d5e39c','barrett-jackson','block_house',ARRAY['listing','specification']::public.observation_kind[]),
('006f01c3-e5fb-44f5-ab40-e55b0654de1c','mccormicks','block_house',ARRAY['listing']::public.observation_kind[]);
CREATE VIEW public.vehicle_observations AS SELECT * FROM jsonb_to_recordset(coalesce(nullif(current_setting('test.observations',true),''),'[]')::jsonb)
 AS r(id uuid,vehicle_id uuid,source_id uuid,source_url text,kind text,is_superseded boolean,property_id uuid,subject_type text,subject_id uuid,
 extraction_method text,structured_data jsonb,extraction_metadata jsonb,raw_source_ref text,source_identifier text,observed_at timestamptz,
 ingested_at timestamptz,confidence_score numeric,agent_cost_cents numeric,agent_model text,content_hash text,source_observation_id uuid,merged_from_vehicle_id uuid);
CREATE VIEW public.vehicles AS SELECT * FROM jsonb_to_recordset(coalesce(nullif(current_setting('test.vehicles',true),''),'[]')::jsonb)
 AS r(id uuid,is_public boolean,deleted_at timestamptz,listing_kind text,listing_url text,discovery_url text,year integer,make text,model text,vin text,
      status text,merged_into_vehicle_id uuid,owner_id uuid,user_id uuid,uploaded_by uuid,created_by_user_id uuid,owner_shop_id uuid,ownership_verified boolean);
CREATE VIEW public.listing_page_snapshots AS SELECT * FROM jsonb_to_recordset(coalesce(nullif(current_setting('test.snapshots',true),''),'[]')::jsonb)
 AS r(id uuid,success boolean,http_status integer,platform text,listing_url text,html_sha256 text,fetched_at timestamptz,created_at timestamptz,metadata jsonb,html_storage_path text);
CREATE FUNCTION public.observation_is_public(text,jsonb) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$ SELECT true $$;
\ir fixtures/mccormick_keying_baseline.sql

\ir ../migrations/20261111032100_mccormick_retained_identity_keys.sql
\ir ../migrations/20261111034900_mccormick_capture_query_order.sql
-- The December profile branch is unrelated to these protected native sources.
CREATE FUNCTION public.retained_listing_profile_source(public.vehicle_observations) RETURNS boolean
LANGUAGE sql STABLE AS $$ SELECT false $$;
DO $do$
DECLARE d text := pg_get_functiondef('public.retained_native_listing_source(public.vehicle_observations)'::regprocedure);
        anchor text := E'BEGIN\n -- mccormick_retained_identity_v1.';
BEGIN
  IF position('retained_listing_profile_source' IN d) > 0 THEN RETURN; END IF;
  IF position(anchor IN d) = 0 THEN RAISE EXCEPTION 'retained_native_listing_source anchor not found'; END IF;
  d := replace(d, anchor, E'BEGIN\n -- retained_listing_source_profiles (2026-12-20): profile rows admit sources without their own custody path.\n IF public.retained_listing_profile_source(p) THEN RETURN true; END IF;\n -- mccormick_retained_identity_v1.');
  EXECUTE d;
END $do$;

CREATE FUNCTION public.retained_powertrain_value(text,jsonb) RETURNS jsonb
LANGUAGE sql IMMUTABLE AS $$ SELECT $2 $$;
CREATE VIEW public.vehicle_merge_proposals AS SELECT * FROM jsonb_to_recordset(coalesce(nullif(current_setting('test.merges',true),''),'[]')::jsonb)
 AS r(id uuid,primary_vehicle_id uuid,duplicate_vehicle_id uuid,status text,merged_at timestamptz,unmerged_at timestamptz,merge_journal jsonb);
CREATE VIEW public.vehicle_observation_private_shapes AS SELECT true AS active,
 '{"restricted":true}'::jsonb AS structured_match;

-- Synthetic observations use two reviewed reference keys. They contain no
-- actual car details, serials, listing pages or seller information.
CREATE TABLE cases(n int,s uuid,v uuid,proposal uuid,sha text,hash text,err text);
INSERT INTO cases VALUES
 (1,'099f687f-1fe2-4208-8d80-1683ab4defa7','b9fe6d12-3f72-4c6b-97b7-764b13e8106d','6e509680-9326-4235-b1e8-cae78da01b33',
  '2917194adf759d41a76b0df8a7749fe4dc186cb02df67973c1c6e7c18bcd9c47','d2f4c863a1c831e61230c34f7baf351376678765397823e630caf3c194e61a45','canonical_request_failed'),
 (2,'41f218c2-2fa7-4037-8860-dd4934e82435','6318c4dc-3964-45ed-9d3c-7fc82fa90d5f','a6728af4-e2a8-441c-9278-35fec1b4e039',
  'e8e0053688bd96fda2a0e4e1c09c7768248a05441173e6f69670bf66bd9e039d','1674f7596817fc411121601465b47f42fbf5e4a8932c205d2281ba9a63f327e1','lease_expired');
CREATE VIEW facts AS
SELECT c.*,('99999999-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid old_id,
 ('99999999-0001-4000-8000-'||lpad(n::text,12,'0'))::uuid snap,
 'https://barrett-jackson.com/test/docket/vehicle/fictional-lot-'||n url
FROM cases c;

CREATE FUNCTION test_case(change jsonb DEFAULT '{}'::jsonb) RETURNS void LANGUAGE plpgsql AS $$
DECLARE observations jsonb; cars jsonb; photos jsonb; merges jsonb;
BEGIN
 SELECT jsonb_agg(jsonb_build_object(
   'id',s,'vehicle_id',v,'source_id','755185e3-3d21-4373-b806-ddcbf0d5e39c',
   'merged_from_vehicle_id',old_id,'content_hash',hash,'source_url',url,'kind','listing',
   'is_superseded',false,'subject_type','vehicle','extraction_method','retained_native_fields_v1',
   'raw_source_ref','listing_page_snapshots:'||snap::text,
   'source_identifier','retained-native-fields:'||snap::text||':publisher-style-v2',
   'confidence_score',0.95,'agent_cost_cents',0,'observed_at','2026-03-10T00:00:00Z','ingested_at','2026-10-19T00:00:00Z',
   'structured_data',jsonb_build_object('source_profile','retained_native_fields_v1',
     'native_field_semantics_version','publisher_style_label_v2','extractor','batch-extract-snapshots',
     'publisher_style_label','Short Bed','publisher_style_source_field','barrett-jackson.native.style',
     'factory_configuration_status','unknown','current_configuration_status','unknown',
     'claim_role','extractor_claim','source_capture_sha256',sha,'source_captured_at','2026-03-10T00:00:00Z',
     'source_archive_ingested_at','2026-03-10T00:00:01Z','source_event_time_status','unknown',
     'year',1963,'make','Example','model','Pickup','vin','TESTABCDE111','color','Blue')||coalesce(change->'data','{}'))
     ||coalesce(change->'observation','{}')) INTO observations FROM facts;
 SELECT jsonb_agg(jsonb_build_object('id',CASE WHEN retired THEN old_id ELSE v END,
   'status',CASE WHEN retired THEN 'merged' ELSE 'active' END,'is_public',true,'listing_kind','vehicle',
   'merged_into_vehicle_id',CASE WHEN retired THEN v END,'deleted_at',CASE WHEN retired THEN '2026-11-10T01:00:00Z' END,
   'year',1963,'make','Example','model','Pickup Short Bed','vin','TESTABCDE111',
   'listing_url',CASE WHEN retired THEN url ELSE replace(url,'https://','https://www.')||'/?src=inventory' END)
   ||coalesce(change->(CASE WHEN retired THEN 'retired' ELSE 'survivor' END),'{}'))
 INTO cars FROM facts CROSS JOIN (VALUES (true),(false)) states(retired);
 SELECT jsonb_agg(jsonb_build_object('id',snap,'listing_url',url,'success',true,'http_status',200,
   'platform','barrett-jackson','html_sha256',sha,'fetched_at','2026-03-10T00:00:00Z','created_at','2026-03-10T00:00:01Z',
   'html_storage_path','barrett-jackson/2026/03/10/'||snap::text||'.html',
   'metadata',jsonb_build_object('vehicle_id',old_id,'vehicle_matched',true)||coalesce(change->'stamp','{}'))
   ||coalesce(change->'page','{}')) INTO photos FROM facts;
 SELECT jsonb_agg(jsonb_build_object('id',proposal,'primary_vehicle_id',v,'duplicate_vehicle_id',old_id,
   'status','merged','merged_at','2026-11-10T01:00:00Z',
   'merge_journal',jsonb_build_object('method','merge_into_primary_batch'))||coalesce(change->'merge','{}'))
 INTO merges FROM facts;
 PERFORM set_config('test.observations',observations::text,false);
 PERFORM set_config('test.vehicles',cars::text,false);
 PERFORM set_config('test.snapshots',photos::text,false);
 PERFORM set_config('test.merges',merges::text,false);
END $$;

CREATE TABLE public.observation_properties AS
SELECT gen_random_uuid() AS id, 'core' namespace, field property_key, now() ratified_at,
  null::timestamptz deprecated_at, ARRAY['specification']::public.observation_kind[] applies_to_kinds
FROM (VALUES ('exterior_color'),('year'),('mileage_miles')) f(field);
CREATE TABLE public.retained_listing_property_work AS
SELECT s source_observation_id,r.id property_id,old_id vehicle_id,err last_error,
 'failed' status,3::integer attempts,'2026-11-13T13:45:00Z'::timestamptz next_attempt_at,
 NULL::timestamptz locked_at,NULL::text locked_by,NULL::timestamptz completed_at,NULL::uuid observation_id
FROM facts f CROSS JOIN public.observation_properties r;
ALTER TABLE public.retained_listing_property_work ADD PRIMARY KEY(source_observation_id,property_id);

SELECT test_case('{"merge":{"unmerged_at":"2026-11-14T00:00:00Z"}}');
\ir ../migrations/20261223022500_bj_verified_merge_claims.sql
DO $$ BEGIN
 IF EXISTS(SELECT FROM public.retained_listing_property_work WHERE status<>'failed' OR attempts<>3) THEN
   RAISE EXCEPTION 'Undone merge admitted'; END IF;
END $$;
SELECT test_case();
\ir ../migrations/20261223022500_bj_verified_merge_claims.sql
\ir ../migrations/20261223022500_bj_verified_merge_claims.sql
DO $test$
DECLARE patch jsonb; o public.vehicle_observations; receipt jsonb;
BEGIN
 SELECT previous_scan_receipt INTO STRICT receipt FROM public.retained_listing_property_replay;
 IF (SELECT count(*) FROM public.vehicle_observations p WHERE public.retained_native_listing_source(p))<>2 OR
    NOT receipt ? 'existing' OR jsonb_array_length(receipt#>'{bj_merged_retry_20261223,work}')<>4 OR
    (SELECT count(*) FROM public.retained_listing_property_work w JOIN facts f ON f.s=w.source_observation_id
      JOIN public.observation_properties r ON r.id=w.property_id
      WHERE w.status='pending' AND w.attempts=2 AND w.vehicle_id=f.v AND w.last_error=f.err
        AND w.next_attempt_at='2026-11-13T13:45:00Z' AND r.property_key IN ('year','exterior_color'))<>4 OR
    (SELECT count(*) FROM public.retained_listing_property_work WHERE status='failed' AND attempts=3)<>2 THEN
    RAISE EXCEPTION 'Reviewed merge replay changed the wrong keys'; END IF;

 SELECT * INTO o FROM public.vehicle_observations LIMIT 1;
 o.merged_from_vehicle_id:=NULL;
 IF public.retained_native_listing_source(o) THEN RAISE EXCEPTION 'Unbound caller row'; END IF;
 FOR patch IN SELECT value FROM jsonb_array_elements($cases$[
   {"observation":{"merged_from_vehicle_id":null}},
   {"observation":{"is_superseded":true}},
   {"observation":{"source_identifier":"other"}},
   {"observation":{"content_hash":"other"}},
   {"observation":{"confidence_score":0.01}},
   {"observation":{"source_observation_id":"00000000-0000-4000-8000-000000000001"}},
   {"observation":{"agent_cost_cents":1}},
   {"stamp":{"redacted":true}},
   {"stamp":{"vehicle_matched":false}},
   {"stamp":{"vehicle_id":"00000000-0000-4000-8000-000000000001"}},
   {"page":{"html_sha256":"unknown"}},
   {"page":{"fetched_at":"2026-03-11T00:00:00Z"}},
   {"page":{"success":false}},
   {"page":{"html_storage_path":null}},
   {"page":{"platform":"mecum"}},
   {"page":{"listing_url":"https://barrett-jackson.com/test/docket/vehicle/other"}},
   {"data":{"vin":"DIFFERENT"}},
   {"data":{"restricted":true}},
   {"data":{"year":1970}},
   {"data":{"make":"Other"}},
   {"data":{"model":"Tow Truck"}},
   {"data":{"source_association_basis":"exact_record_url_and_native_labels"}},
   {"data":{"source_captured_at":"2026-03-11T00:00:00Z"}},
   {"merge":{"status":"approved"}},
   {"merge":{"merge_journal":{"method":"merge_into_primary_batch","unmerge":true}}},
   {"merge":{"merge_journal":{}}},
   {"merge":{"id":"00000000-0000-4000-8000-000000000001"}},
   {"merge":{"primary_vehicle_id":null}},
   {"merge":{"merged_at":"2026-10-13T00:00:00Z"}},
   {"merge":{"unmerged_at":"2026-12-10T00:00:00Z"}},
   {"retired":{"year":1970}},
   {"retired":{"vin":"DIFFERENT"}},
   {"retired":{"listing_url":null}},
   {"retired":{"merged_into_vehicle_id":null}},
   {"retired":{"deleted_at":null}},
   {"retired":{"owner_id":"00000000-0000-4000-8000-000000000001"}},
   {"retired":{"is_public":false}},
   {"survivor":{"is_public":false}},
   {"survivor":{"model":"Other"}},
   {"survivor":{"ownership_verified":true}},
   {"survivor":{"vin":null}},
   {"survivor":{"listing_url":null}},
   {"survivor":{"listing_kind":"non_vehicle_item"}},
   {"survivor":{"merged_into_vehicle_id":"00000000-0000-4000-8000-000000000001"}}
 ]$cases$::jsonb) LOOP
   PERFORM test_case(patch);
   IF EXISTS (SELECT FROM public.vehicle_observations p WHERE public.retained_native_listing_source(p)) THEN
     RAISE EXCEPTION 'Unsafe listing after %',patch; END IF;
 END LOOP;
 PERFORM test_case();
END
$test$;

-- A completed result stays on its vehicle even if the association is withdrawn.
UPDATE public.retained_listing_property_work SET status='done',attempts=3,completed_at=now(),
       observation_id=gen_random_uuid()
 WHERE status='pending' AND source_observation_id=(SELECT s FROM facts WHERE n=1);
\ir ../rollbacks/20261223022500_bj_verified_merge_claims_down.sql
\ir ../rollbacks/20261223022500_bj_verified_merge_claims_down.sql
DO $$ BEGIN
 IF EXISTS (SELECT FROM public.vehicle_observations p WHERE public.retained_native_listing_source(p)) OR
    (SELECT count(*) FROM public.retained_listing_property_work w JOIN facts f ON f.s=w.source_observation_id
      WHERE w.vehicle_id=f.old_id AND status='failed' AND attempts=3)<>4 OR
    (SELECT count(*) FROM public.retained_listing_property_work w JOIN facts f ON f.s=w.source_observation_id
      WHERE w.vehicle_id=f.v AND status='done' AND w.observation_id IS NOT NULL AND w.completed_at IS NOT NULL)<>2 OR
    (SELECT previous_scan_receipt#>>'{bj_merged_retry_20261223,untouched_restored}'
       FROM public.retained_listing_property_replay) IS DISTINCT FROM '2'
 THEN RAISE EXCEPTION 'Rollback did not preserve consumed work'; END IF;
END $$;

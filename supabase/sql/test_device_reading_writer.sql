-- The phone's own reading against the actual writer. No real source, model, network or production effects.
-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture setup in an empty disposable PG17 database only.
\ir helpers/photo_lineage_contract_schema.sql
CREATE TABLE emergent_vehicle_clusters(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),cluster_label text,candidate_year integer,candidate_make text,candidate_model text,
 earliest_image timestamptz,latest_image timestamptz,image_count integer NOT NULL DEFAULT 0,
 resolved_to_vehicle_id uuid REFERENCES vehicles(id),resolved_at timestamptz,resolved_by text,resolution_evidence jsonb,
 visual_centroid jsonb,confidence numeric,cluster_label_history jsonb NOT NULL DEFAULT '[]',is_active boolean NOT NULL DEFAULT true,
 created_at timestamptz NOT NULL DEFAULT now(),updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE image_observations(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),image_id uuid NOT NULL REFERENCES vehicle_images(id) ON DELETE CASCADE,
 vehicle_id uuid REFERENCES vehicles(id),cluster_id uuid REFERENCES emergent_vehicle_clusters(id),role text NOT NULL,
 confidence numeric NOT NULL CHECK(confidence BETWEEN 0 AND 1),confidence_basis jsonb NOT NULL DEFAULT '{}',
 bbox jsonb,visual_signature jsonb DEFAULT '{}',layer_version jsonb NOT NULL DEFAULT '{}',observed_by text NOT NULL,
 agent_version text,observed_at timestamptz NOT NULL DEFAULT now(),superseded_by uuid REFERENCES image_observations(id),
 is_active boolean NOT NULL DEFAULT true,
 is_high_confidence_subject boolean GENERATED ALWAYS AS (role='subject' AND confidence>0.85 AND is_active) STORED,
 CHECK(vehicle_id IS NOT NULL OR cluster_id IS NOT NULL OR observed_by IS NOT NULL),
 CHECK(role IN ('subject','background','incidental','plate','odometer','vin','document','part'))
);
ALTER TABLE image_observations ENABLE ROW LEVEL SECURITY;
ALTER TABLE emergent_vehicle_clusters ENABLE ROW LEVEL SECURITY;
-- Exact old signature and execution boundary: CREATE OR REPLACE must preserve it.
CREATE FUNCTION ingest_image_observation(uuid,uuid,text,numeric,text,text,jsonb DEFAULT '{}',boolean DEFAULT NULL,jsonb DEFAULT '{}')
RETURNS uuid LANGUAGE sql SECURITY DEFINER SET search_path=public AS $$ SELECT NULL::uuid $$;
REVOKE ALL ON FUNCTION ingest_image_observation(uuid,uuid,text,numeric,text,text,jsonb,boolean,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION ingest_image_observation(uuid,uuid,text,numeric,text,text,jsonb,boolean,jsonb) TO service_role;
\ir ../migrations/20261018165532_bind_visual_subject_observations.sql


\ir ../migrations/20261018203000_private_subject_source_qualification.sql
\ir ../migrations/20261030205709_retain_single_native_identifier_read.sql
CREATE FUNCTION pg_temp.u(label text) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT md5(label)::uuid $$;
CREATE TABLE device_reading_scenario(n int PRIMARY KEY,id uuid NOT NULL,owner_id uuid NOT NULL,bytes_hex text NOT NULL);
INSERT INTO device_reading_scenario
SELECT n,pg_temp.u('photo '||n),pg_temp.u('photographer'),'ffd8ffe0'||md5('photo '||n) FROM generate_series(1,7) n;
INSERT INTO vehicle_images(id,user_id,image_url,file_hash,storage_path,source,taken_at,created_at,exif_data,
 vision_gate_status,ai_processing_status,is_approved,is_primary)
SELECT id,owner_id,'https://qkgaybvrernstplzjaam.supabase.co/storage/v1/object/public/vehicle-photos/'||path,hash,path,
 'capture_relay_ios',now()-interval '1 day',now()-interval '2 hours',jsonb_build_object('uuid',id),'pending','pending',true,false
FROM (SELECT *,'users/'||owner_id||'/capture-relay/'||hash||'/fixture.JPG' path
 FROM (SELECT *,encode(sha256(decode(bytes_hex,'hex')),'hex') hash FROM device_reading_scenario) h) p;
\setenv PGDATABASE :DBNAME
\! deno run --allow-env=PGDATABASE,PGHOST,PGPORT,PGUSER,CI,DB_CONTRACT_PSQL --allow-run="$DB_CONTRACT_PSQL" supabase/functions/check-image-vehicle-match/deviceReadingContract.ts
\if :SHELL_ERROR
 SELECT 1/0;
\endif
SELECT 'phone reading through the actual writer: synthetic contract passed' AS result;

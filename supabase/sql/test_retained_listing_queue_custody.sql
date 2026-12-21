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
  'retained_description_year_v1' projection_version, '{"existing":1}'::jsonb previous_scan_receipt;
CREATE TABLE parents AS
WITH k(s,err,fields) AS (VALUES
    ('16a85910-fb94-4b11-aeb8-af42036f9133'::uuid,'lease_expired',
     ARRAY['exterior_color','interior_color','make','model','transmission_type','year']),
    ('1c23634d-706b-4b85-adc4-5f8649016691'::uuid,'lease_expired',
     ARRAY['make']),
    ('4490c655-b109-4f8e-a47d-69d59b848ac9'::uuid,'lease_expired',
     ARRAY['make','model','year']),
    ('62946e74-d43f-40f0-a9c7-569c9dc6d801'::uuid,'lease_expired',
     ARRAY['exterior_color','model','year']),
    ('8c80b150-b6ac-4856-9811-6fb089db5e51'::uuid,'lease_expired',
     ARRAY['make','model','year']),
    ('bc99fd3f-f93c-45f4-9d1b-8b42c87d9f76'::uuid,'canonical_request_failed',
     ARRAY['interior_color']),
    ('c1bce562-f3dd-4f72-844f-a9260d0fe087'::uuid,'canonical_request_failed',
     ARRAY['engine_displacement_l']),
    ('c7091efb-228c-4551-8283-03c9515eb857'::uuid,'lease_expired',
     ARRAY['engine_displacement_l','exterior_color','make','model','year']),
    ('c83e86ac-34d3-4daf-aa4c-e298f5b42293'::uuid,'canonical_request_failed',
     ARRAY['make']),
    ('c85114e5-0cb1-4ace-898a-aae166da0e9b'::uuid,'canonical_request_failed',
     ARRAY['model']),
    ('dcbf1ddc-bb09-4504-a8dd-8a32db6f8a22'::uuid,'lease_expired',
     ARRAY['exterior_color','interior_color','make','model','year']),
    ('de5bc2b2-97b3-4c97-a453-01c8a629992d'::uuid,'stale_claim_recovery',
     ARRAY['year']),
    ('f3a57c64-0e40-40fe-8877-661f8684dcc4'::uuid,'lease_expired',
     ARRAY['engine_displacement_l','exterior_color','make','model'])
)
SELECT row_number() OVER (ORDER BY err DESC,s)::int AS i, k.*,
       row_number() OVER (PARTITION BY err ORDER BY s)::int AS n, true AS deny
 FROM k;

CREATE VIEW public.observation_sources AS
SELECT i id, CASE err WHEN 'stale_claim_recovery' THEN 'craigslist' WHEN 'lease_expired' THEN 'mecum'
                      ELSE 'fixture' END AS slug, ARRAY['listing','specification'] AS supported_observations
  FROM parents;
CREATE VIEW public.observation_properties AS
SELECT field id, field property_key, 'core' namespace, now() ratified_at, NULL::timestamptz deprecated_at
 FROM unnest(ARRAY['year','make','model','interior_color','exterior_color','transmission_type','engine_displacement_l']) field;
CREATE VIEW public.vehicle_observations AS
SELECT CASE WHEN x=0 THEN s ELSE md5(s::text)::uuid END AS id, i source_id,
       CASE WHEN err='lease_expired' THEN i+100 ELSE i END vehicle_id,
       CASE WHEN NOT (deny AND n=3) THEN i END merged_from_vehicle_id,
       CASE WHEN x>0 THEN s END source_observation_id,
       CASE WHEN x>0 THEN fields[1] END property_id,
       CASE WHEN x>0 THEN 'retained_listing_'||fields[1]||'_v1:'||s::text END source_identifier,
       CASE WHEN x>0 THEN 'retained_listing_property_projection_v1' ELSE 'next_data_json_parse' END extraction_method,
       'listing' kind,'vehicle' subject_type, NULL::int subject_id,
       (deny AND n=4) is_superseded,
       jsonb_build_object('color','red','interior_color','black','engine_size','5.2','transmission','manual',
                          'year',1990,'make','abc','model','def','hidden',deny AND n=2) structured_data,
       deny AND (err<>'lease_expired' OR n=8) deny_match
  FROM parents CROSS JOIN generate_series(0,1) x WHERE x=0 OR err='canonical_request_failed';
CREATE VIEW public.vehicles AS
SELECT i+x id, NOT (deny AND n=5) is_public,'vehicle' listing_kind,
       CASE WHEN x=0 AND err='lease_expired' THEN now() END deleted_at,
       CASE WHEN x=0 AND err='lease_expired' AND NOT (deny AND n=6) THEN i+100 END merged_into_vehicle_id,
       1990 AS year,'abc' AS make,'def' AS model,CASE WHEN deny AND n=7 AND x=0 THEN 'different' ELSE 'vin' END vin
  FROM parents CROSS JOIN generate_series(0,100,100) x;
CREATE VIEW public.vehicle_merge_proposals AS
SELECT i duplicate_vehicle_id,i+100 primary_vehicle_id,'merged' status,now() merged_at,
       CASE WHEN deny AND n=1 THEN now() END unmerged_at,'{}'::jsonb AS merge_journal FROM parents;
CREATE VIEW public.vehicle_observation_private_shapes AS SELECT true active,'{"hidden":true}'::jsonb structured_match;
CREATE FUNCTION public.observation_is_public(text,jsonb) RETURNS boolean LANGUAGE sql AS 'SELECT true';
CREATE FUNCTION public.retained_listing_property_result_matches(uuid,text,uuid)
RETURNS boolean LANGUAGE sql AS $$ SELECT NOT deny FROM parents WHERE s=$1 $$;
CREATE FUNCTION public.retained_craigslist_year_witness(public.vehicle_observations)
RETURNS jsonb LANGUAGE sql AS $$ SELECT CASE WHEN NOT $1.deny_match THEN '{}'::jsonb END $$;
CREATE FUNCTION public.retained_native_listing_source(public.vehicle_observations)
RETURNS boolean LANGUAGE sql AS $$ SELECT NOT $1.deny_match $$;
CREATE FUNCTION public.retained_listing_identity_value(text,jsonb) RETURNS jsonb LANGUAGE sql AS 'SELECT $2';
CREATE FUNCTION public.retained_powertrain_value(text,jsonb) RETURNS jsonb LANGUAGE sql AS 'SELECT $2';
CREATE TABLE public.retained_listing_property_work AS
SELECT s source_observation_id,field property_id,i vehicle_id,'failed' status,3 attempts,
       err last_error,'2026-11-16'::timestamptz next_attempt_at, NULL::uuid observation_id,
       NULL::timestamptz completed_at,NULL::text locked_by,NULL::timestamptz locked_at
  FROM parents CROSS JOIN LATERAL unnest(fields) field;
ALTER TABLE public.retained_listing_property_work ADD PRIMARY KEY(source_observation_id,property_id);

\ir ../migrations/20261221203600_retained_listing_queue_custody.sql
DO $$ BEGIN
  IF EXISTS(SELECT FROM public.retained_listing_property_work WHERE status<>'failed' OR attempts<>3)
     OR (SELECT previous_scan_receipt FROM public.retained_listing_property_replay)<>'{"existing":1}'::jsonb THEN
    RAISE EXCEPTION 'Ineligible key was retried';
  END IF;
END $$;
UPDATE parents SET deny=false;
\ir ../migrations/20261221203600_retained_listing_queue_custody.sql
DO $$ BEGIN
  IF (SELECT count(*) FROM public.retained_listing_property_work w JOIN parents k ON k.s=w.source_observation_id
       WHERE w.status='pending' AND w.attempts=2 AND w.last_error=k.err
         AND w.next_attempt_at='2026-11-16' AND w.observation_id IS NULL AND w.completed_at IS NULL
         AND w.vehicle_id=CASE WHEN k.err='lease_expired' THEN k.i+100 ELSE k.i END)<>35
     OR NOT (SELECT previous_scan_receipt @> '{"existing":1,"listing_custody_retry_20261221":{"requeued":35}}'
               FROM public.retained_listing_property_replay)
     OR (SELECT count(*) FROM public.retained_listing_property_replay p,
          jsonb_array_elements(p.previous_scan_receipt->'listing_custody_retry_20261221'->'work') x
          WHERE x->>'old_car'<>x->>'current_car' AND x->>'prior_attempts'='3')<>30 THEN
    RAISE EXCEPTION 'Incorrect owner, retry budget or receipt';
  END IF;
END $$;
-- Even if all original keys fail again, a deployment replay must do nothing.
UPDATE public.retained_listing_property_work w SET vehicle_id=k.i,status='failed',attempts=3
 FROM parents k WHERE w.source_observation_id=k.s;
\ir ../migrations/20261221203600_retained_listing_queue_custody.sql
DO $$ BEGIN
  IF EXISTS(SELECT FROM public.retained_listing_property_work WHERE status<>'failed' OR attempts<>3) THEN
    RAISE EXCEPTION 'Second retry granted';
  END IF;
END $$;

-- Fresh disposable PG17 only. Synthetic parent and admission views.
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
CREATE TABLE public.retained_listing_property_replay AS
  SELECT true id,'retained_description_year_v1' projection_version,
         '{"expired_lease_replay_20261221":{"prior_error":"lease_expired","retry_attempts":1},"earlier":42}'::jsonb previous_scan_receipt;
CREATE TABLE fixture AS
WITH pages(s,v,enqueued,due,fields) AS (VALUES
  ('967539cc-7abf-44e5-9fdb-ee41fa0aa35d'::uuid,'b57e9ce0-da37-487e-a169-cca562c0568c'::uuid,
   '2026-12-09 14:24:11.602692+00'::timestamptz,'2026-12-16 08:01:58.695873+00'::timestamptz,
   ARRAY['exterior_color','year']),
  ('967f0a01-ef57-4168-89c6-53fd03a8fc21'::uuid,'5c936786-a292-4b66-af96-de9f53452bdf'::uuid,
   '2026-12-09 14:24:15.746008+00'::timestamptz,'2026-12-16 08:01:58.695873+00'::timestamptz,
   ARRAY['engine_displacement_l','exterior_color','interior_color','make','model','transmission_type','vin','year']),
  ('a9c487fb-df9c-406a-b241-32684972dc6a'::uuid,'7f8989c6-9c6c-486f-90fc-e1a7f7f7b9a1'::uuid,
   '2026-12-09 14:23:55.773534+00'::timestamptz,'2026-12-16 08:01:58.695873+00'::timestamptz,
   ARRAY['engine_configuration','engine_displacement_l','exterior_color','interior_color','make','model','transmission_type','year']),
  ('bf5db00b-7288-4fc1-86eb-2855b2e8874c'::uuid,'267be0b7-021a-48e3-aa99-3610426ea9bf'::uuid,
   '2026-12-09 14:24:27.220783+00'::timestamptz,'2026-12-16 08:01:58.695873+00'::timestamptz,
   ARRAY['engine_displacement_l','exterior_color','interior_color','make','model','transmission_type','vin']),
  ('bf5db00b-7288-4fc1-86eb-2855b2e8874c'::uuid,'267be0b7-021a-48e3-aa99-3610426ea9bf'::uuid,
   '2026-12-09 14:24:27.220783+00'::timestamptz,'2026-12-16 08:07:23.833847+00'::timestamptz,
   ARRAY['engine_configuration','year'])
)
SELECT a.s,a.v,a.enqueued,a.due,x.field,md5(x.field)::uuid p,row_number() OVER (ORDER BY a.s,x.field) n
  FROM pages a,unnest(a.fields) x(field);
CREATE TABLE scenario AS SELECT 'deny'::text flag;
CREATE TABLE public.observation_properties AS
  SELECT DISTINCT p id,field property_key,'core' namespace,now() ratified_at,NULL::timestamptz deprecated_at
    FROM fixture;
CREATE TABLE fixture_cars AS SELECT DISTINCT s,v FROM fixture;
CREATE VIEW public.vehicles AS
  SELECT v id,true is_public,NULL::timestamptz deleted_at,'vehicle' listing_kind,
         CASE WHEN flag='deny' AND s=(SELECT s FROM fixture WHERE n=3) THEN s END merged_into_vehicle_id
    FROM fixture_cars,scenario;
CREATE VIEW public.observation_sources AS SELECT 1 id,'mecum' slug;
CREATE TABLE fixture_claims AS
  SELECT s,v,NULL::uuid p,NULL::text field FROM fixture_cars
  UNION ALL SELECT s,v,p,field FROM fixture;
CREATE VIEW public.vehicle_observations AS
  SELECT CASE WHEN p IS NULL THEN s ELSE md5(s::text||p::text)::uuid END id,
         v vehicle_id,1 source_id,p property_id,
         'vehicle' subject_type, NULL::uuid subject_id, (flag='deny' AND s=(SELECT s FROM fixture WHERE n=1)) is_superseded,
         'sale_result' kind,'next_data_json_parse' extraction_method,
         'retained_listing_'||field||'_v1:'||s::text source_identifier,
         jsonb_build_object('hidden',flag='deny' AND s=(SELECT s FROM fixture WHERE n=11),
                            'native',flag<>'deny' OR s<>(SELECT s FROM fixture WHERE n=19),
                            'year',1960,'make','Test','model','Example','vin','TEST','color','Red','interior_color','Beige',
                            'transmission','Manual','engine_size','6.0L V8') structured_data
    FROM fixture_claims,scenario WHERE p IS NULL OR flag='child';
CREATE VIEW public.vehicle_observation_private_shapes AS SELECT true active,'{"hidden":true}'::jsonb structured_match;
CREATE FUNCTION public.observation_is_public(text,jsonb) RETURNS boolean LANGUAGE sql AS $$ SELECT true $$;
CREATE FUNCTION public.retained_native_listing_source(public.vehicle_observations) RETURNS boolean
  LANGUAGE sql AS $$ SELECT ($1.structured_data->>'native')::boolean $$;
CREATE FUNCTION public.retained_listing_identity_value(text,jsonb) RETURNS jsonb LANGUAGE sql AS $$ SELECT $2 $$;
CREATE FUNCTION public.retained_powertrain_value(text,jsonb) RETURNS jsonb LANGUAGE sql AS $$ SELECT $2 $$;
CREATE TABLE public.retained_listing_property_work AS
SELECT s source_observation_id,p property_id,v vehicle_id,'pending' status,2 attempts,
       'lease_expired' last_error,due next_attempt_at,enqueued created_at,NULL::uuid observation_id,
       NULL::timestamptz completed_at,NULL::text locked_by,NULL::timestamptz locked_at FROM fixture;
ALTER TABLE public.retained_listing_property_work ADD PRIMARY KEY(source_observation_id,property_id);

-- Superseded, retired, private and no longer native.
\ir ../migrations/20261222053430_restore_mecum_property_priority.sql
UPDATE scenario SET flag='child';
\ir ../migrations/20261222053430_restore_mecum_property_priority.sql
UPDATE scenario SET flag='ok';
UPDATE public.retained_listing_property_work w
   SET locked_by=CASE WHEN k.n%3=0 THEN 'worker' END,
       next_attempt_at=k.due + CASE WHEN k.n%3=1 THEN interval '1 second' ELSE interval '0' END,
       attempts=CASE WHEN k.n%3=2 THEN 3 ELSE 2 END
  FROM fixture k WHERE k.s=w.source_observation_id AND k.p=w.property_id;
\ir ../migrations/20261222053430_restore_mecum_property_priority.sql
DO $$ BEGIN
  IF EXISTS(SELECT FROM public.retained_listing_property_work WHERE next_attempt_at=created_at)
     OR EXISTS(SELECT FROM public.retained_listing_property_replay WHERE previous_scan_receipt ? 'mecum_replay_priority_20261222')
  THEN RAISE EXCEPTION 'Unsafe, already filled, changed or claimed work must stay untouched'; END IF;
END $$;
UPDATE public.retained_listing_property_work w SET locked_by=NULL,next_attempt_at=k.due,attempts=2
  FROM fixture k WHERE k.s=w.source_observation_id AND k.p=w.property_id;
\ir ../migrations/20261222053430_restore_mecum_property_priority.sql
DO $$ BEGIN
  IF (SELECT count(*) FROM public.retained_listing_property_work w JOIN fixture k
       ON k.s=w.source_observation_id AND k.p=w.property_id AND k.v=w.vehicle_id
       WHERE w.status='pending' AND w.attempts=2 AND w.next_attempt_at=k.enqueued
         AND w.last_error='lease_expired' AND w.completed_at IS NULL AND w.observation_id IS NULL)<>27
     OR NOT (SELECT previous_scan_receipt @> '{"earlier":42,"mecum_replay_priority_20261222":{"rescheduled":27}}'
               FROM public.retained_listing_property_replay)
     OR (SELECT count(*) FROM public.retained_listing_property_replay p,
          jsonb_array_elements(p.previous_scan_receipt->'mecum_replay_priority_20261222'->'work') x
          JOIN fixture k ON k.s=(x->>'s')::uuid AND k.p=(x->>'p')::uuid
          WHERE k.enqueued=(x->>'original_slot')::timestamptz AND k.due=(x->>'prior_due')::timestamptz AND x->>'prior_attempts'='2')<>27
  THEN RAISE EXCEPTION 'Lost the work, due clock, attempt count or receipt'; END IF;
END $$;
UPDATE public.retained_listing_property_work w SET next_attempt_at=k.due
  FROM fixture k WHERE k.s=w.source_observation_id AND k.p=w.property_id;
\ir ../migrations/20261222053430_restore_mecum_property_priority.sql
DO $$ BEGIN
  IF EXISTS(SELECT FROM public.retained_listing_property_work WHERE next_attempt_at=created_at)
  THEN RAISE EXCEPTION 'Priority granted twice'; END IF;
END $$;

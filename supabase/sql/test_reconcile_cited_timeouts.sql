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
WITH approved(s,p,v,child,field,original_due,failed_due) AS (VALUES
  ('d9a235b8-3924-4050-994c-9c3d59bd0f50'::uuid,'efcb8c61-1ff5-4790-890e-2e09118e87e3'::uuid,
   '0afbf942-09f9-4d0d-b6a2-ef33744d7340'::uuid,'c947cd71-d0dc-4257-9011-473a51e24601'::uuid,
   'exterior_color','2026-11-15 07:11:54.016174+00'::timestamptz,'2026-12-21 21:57:00.863951+00'::timestamptz),
  ('839d86e8-24ff-4a05-a937-0bcd506eb0da'::uuid,'8d274b73-a8a6-43bf-9036-5864d0152725'::uuid,
   '5813d819-18a0-479e-b291-bb3ce06a2d68'::uuid,'d76a2cc7-4ac3-4153-a518-00f4ff2bb1db'::uuid,
   'make','2026-11-16 09:01:57.52787+00'::timestamptz,'2026-12-21 23:32:17.00405+00'::timestamptz),
  ('c8cf6de9-5d34-442b-b5be-c719678735fe'::uuid,'8d274b73-a8a6-43bf-9036-5864d0152725'::uuid,
   '0bfcd6af-c68b-4a71-915d-858546a07b9a'::uuid,'ceedbc0f-93d8-4b00-b803-d0af438a2a26'::uuid,
   'make','2026-11-17 18:17:12.920634+00'::timestamptz,'2026-12-22 01:17:17.749584+00'::timestamptz)
)
SELECT a.*,row_number() OVER (ORDER BY original_due) n,'deny'::text scenario FROM approved a;
CREATE VIEW public.observation_properties AS
  SELECT p id,field property_key,'core' namespace,now() ratified_at,NULL::timestamptz deprecated_at
    FROM fixture WHERE n IN (1,2);
CREATE VIEW public.vehicles AS
  SELECT v id,true is_public,NULL::timestamptz deleted_at,'vehicle' listing_kind,
         CASE WHEN scenario='deny' AND n=2 THEN gen_random_uuid() END merged_into_vehicle_id
    FROM fixture;
CREATE VIEW public.vehicle_observations AS
  SELECT CASE x WHEN 0 THEN s WHEN 1 THEN child ELSE md5(child::text)::uuid END id,
         v vehicle_id,CASE WHEN x>0 THEN s END source_observation_id,CASE WHEN x>0 THEN p END property_id,
         'vehicle' subject_type, NULL::uuid subject_id, (scenario='deny' AND n=1 AND x=1) is_superseded,
         CASE WHEN x=0 THEN 'listing' ELSE 'specification' END kind,
         CASE WHEN x>0 THEN 'retained_listing_property_projection_v1' END extraction_method,
         CASE WHEN x>0 THEN 'retained_listing_'||field||'_v1:'||s::text END source_identifier,
         now() ingested_at,jsonb_build_object('hidden',scenario='private' AND n=x+1) structured_data
    FROM fixture CROSS JOIN generate_series(0,2) x
   WHERE x<2 OR (scenario='private' AND n=3);
CREATE VIEW public.vehicle_observation_private_shapes AS SELECT true active,'{"hidden":true}'::jsonb structured_match;
CREATE FUNCTION public.observation_is_public(text,jsonb) RETURNS boolean LANGUAGE sql AS 'SELECT true';
CREATE FUNCTION public.retained_listing_property_result_matches(uuid,uuid,uuid)
RETURNS boolean LANGUAGE sql AS $$ SELECT NOT (scenario='deny' AND n=3) FROM fixture WHERE s=$1 AND p=$2 AND child=$3 $$;
CREATE TABLE public.retained_listing_property_work AS
SELECT s source_observation_id,p property_id,v vehicle_id,'failed' status,3 attempts,
       'canonical_request_failed' last_error, failed_due next_attempt_at,NULL::uuid observation_id,
       NULL::timestamptz completed_at,NULL::text locked_by,NULL::timestamptz locked_at FROM fixture;
ALTER TABLE public.retained_listing_property_work ADD PRIMARY KEY(source_observation_id,property_id);

-- Superseded result, retired car and refused matcher.
\ir ../migrations/20261222052045_reconcile_cited_timeouts.sql
UPDATE fixture SET scenario='private';
-- Private parent or child and more than one live admission.
\ir ../migrations/20261222052045_reconcile_cited_timeouts.sql
UPDATE fixture SET scenario='ok';
UPDATE public.retained_listing_property_work w SET
  locked_by=CASE WHEN k.n=1 THEN 'busy' END,
  next_attempt_at=k.failed_due + CASE WHEN k.n=2 THEN interval '1 second' ELSE interval '0' END,
  observation_id=CASE WHEN k.n=3 THEN k.child END
FROM fixture k WHERE w.source_observation_id=k.s;
\ir ../migrations/20261222052045_reconcile_cited_timeouts.sql
DO $$ BEGIN
  IF EXISTS(SELECT FROM public.retained_listing_property_work WHERE status<>'failed' OR attempts<>3)
     OR EXISTS(SELECT FROM public.retained_listing_property_replay WHERE previous_scan_receipt ? 'listing_timeout_retry_20261222')
  THEN RAISE EXCEPTION 'Changed, unsafe, ambiguous or claimed work must stay untouched'; END IF;
END $$;
UPDATE public.retained_listing_property_work w SET locked_by=NULL,next_attempt_at=k.failed_due,observation_id=NULL
FROM fixture k WHERE w.source_observation_id=k.s;
\ir ../migrations/20261222052045_reconcile_cited_timeouts.sql
DO $$ BEGIN
  IF (SELECT count(*) FROM public.retained_listing_property_work w JOIN fixture k ON k.s=w.source_observation_id
       WHERE w.status='pending' AND w.attempts=2 AND w.next_attempt_at=k.original_due
         AND w.last_error='canonical_request_failed' AND w.completed_at IS NULL AND w.observation_id IS NULL)<>3
     OR NOT (SELECT previous_scan_receipt @> '{"earlier":42,"listing_timeout_retry_20261222":{"requeued":3,"retry_attempts":1}}'
               FROM public.retained_listing_property_replay)
     OR (SELECT count(*) FROM public.retained_listing_property_replay p,
          jsonb_array_elements(p.previous_scan_receipt->'listing_timeout_retry_20261222'->'work') x
          JOIN fixture k ON k.s=(x->>'s')::uuid
          WHERE k.child=(x->>'child')::uuid AND k.failed_due=(x->>'failed_due')::timestamptz AND x->>'prior_attempts'='3')<>3
  THEN RAISE EXCEPTION 'Lost the retry budget, the due clock or the receipt'; END IF;
END $$;
UPDATE public.retained_listing_property_work w SET status='failed',attempts=3,next_attempt_at=k.failed_due
  FROM fixture k WHERE k.s=w.source_observation_id;
\ir ../migrations/20261222052045_reconcile_cited_timeouts.sql
DO $$ BEGIN
  IF EXISTS(SELECT FROM public.retained_listing_property_work WHERE status<>'failed' OR attempts<>3)
  THEN RAISE EXCEPTION 'Extra retry granted'; END IF;
END $$;

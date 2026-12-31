-- finish_retained_listing_property: judge completion against the source's
-- current custody, not the copy taken at seed time.
--
-- Measured 2026-12-31 06:40Z (job project-retained-listing-properties, assay
-- failed since 2026-12-02): 145 work rows failed after readmission, from 22
-- sources, all last_error='canonical_request_failed'.
--  * 2 BaT sources (13 rows) were moved to another vehicle after seeding.
--    ingest-observation returns their existing projection (200, duplicate),
--    which sits on the source's current vehicle; the finish CAS compared it to
--    the stale work.vehicle_id, refused 'done', and the drain retried to failure.
--  * 20 Barrett-Jackson native sources (132 rows) followed a merge that
--    retained_native_listing_source() does not accept as reviewed. The write
--    trigger refuses them (23514 'ineligible retained listing source' /
--    'Retained identity must match exact source label'); the edge reports 500,
--    so the drain sent 'retry' and they exhausted as failures instead of being
--    refused (skipped) like any other ineligible source.
-- Repair: 'done' is matched to the source's current vehicle and the work row's
-- vehicle_id follows it; a 'retry' on a native-custody source (BJ/Mecum native
-- fields) that the database itself now rules ineligible is recorded as the
-- refusal it is. Transient retries on eligible sources still exhaust to
-- 'failed', so the assay keeps reading real faults.
SET lock_timeout = '5s';
SET statement_timeout = '60s';

CREATE OR REPLACE FUNCTION public.finish_retained_listing_property(p_source uuid, p_property uuid, p_worker text, p_status text, p_result uuid DEFAULT NULL::uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET lock_timeout TO '500ms'
 SET statement_timeout TO '5s'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE q public.retained_listing_property_work%ROWTYPE;p public.vehicle_observations%ROWTYPE;n integer;
BEGIN
 IF p_status NOT IN('done','refused','retry','deferred') OR p_status IS NULL THEN RAISE EXCEPTION 'Invalid completion';END IF;
 SELECT * INTO q FROM public.retained_listing_property_work WHERE source_observation_id=p_source AND property_id=p_property FOR UPDATE;
 IF NOT FOUND OR q.status<>'claimed' OR q.locked_by IS DISTINCT FROM p_worker THEN RETURN false;END IF;
 SELECT * INTO p FROM public.vehicle_observations WHERE id=p_source;
 IF NOT FOUND THEN RETURN false;END IF;
 IF p_status='done' AND (p_result IS NULL OR NOT public.retained_listing_property_result_matches(p_source,p_property,p_result)
  OR NOT EXISTS(SELECT 1 FROM public.vehicle_observations WHERE id=p_result AND vehicle_id=p.vehicle_id)) THEN RETURN false;END IF;
 IF p_status<>'done' AND p_result IS NOT NULL THEN RETURN false;END IF;
 -- A native-fields source the database rules ineligible cannot be admitted by
 -- any retry; record the database's refusal instead of an exhausted failure.
 IF p_status='retry'
  AND p.source_id IN('755185e3-3d21-4373-b806-ddcbf0d5e39c'::uuid,'fee71d50-c59c-4340-b819-cd9a7d074d7f'::uuid)
  AND p.extraction_method IN('retained_native_fields_v1','next_data_json_parse')
  AND public.retained_native_listing_source(p) IS NOT TRUE THEN p_status:='refused';END IF;
 UPDATE public.retained_listing_property_work SET
  status=CASE p_status WHEN 'done' THEN 'done' WHEN 'refused' THEN 'skipped'
   WHEN 'deferred' THEN 'pending' ELSE CASE WHEN attempts>=3 THEN 'failed' ELSE 'pending' END END,
  attempts=CASE p_status WHEN 'refused' THEN 0 WHEN 'deferred' THEN greatest(attempts-1,0) ELSE attempts END,
  next_attempt_at=clock_timestamp()+CASE p_status WHEN 'refused' THEN interval '24 hours'
   WHEN 'deferred' THEN interval '1 minute' ELSE interval '15 minutes' END,
  locked_by=NULL,locked_at=NULL,observation_id=CASE WHEN p_status='done' THEN p_result END,
  completed_at=CASE WHEN p_status='done' THEN clock_timestamp() END,
  vehicle_id=CASE WHEN p_status='done' THEN p.vehicle_id ELSE vehicle_id END,
  last_error=CASE p_status WHEN 'done' THEN NULL WHEN 'refused' THEN 'source_ineligible'
   WHEN 'deferred' THEN 'batch_budget_deferred' ELSE 'canonical_request_failed' END
 WHERE source_observation_id=p_source AND property_id=p_property;
 GET DIAGNOSTICS n=ROW_COUNT;IF n=1 AND p_status='done' AND p_property='ece619f7-c49a-44f7-999f-a41acf5d4dc3'::uuid THEN PERFORM public.enqueue_retained_listing_properties(p_source);END IF;RETURN n=1;
END $function$;

-- The rows that exhausted on these two faults are decided again by the drain
-- under the repaired completion (bounded: 145 rows on 2026-12-31), ahead of
-- the due backlog so the next drains decide them.
UPDATE public.retained_listing_property_work q
SET status='pending',attempts=0,next_attempt_at=now()-interval '2 days',last_error='finish_custody_repaired_readmitted'
FROM public.vehicle_observations p
WHERE p.id=q.source_observation_id AND q.status='failed'
 AND q.last_error IN('canonical_request_failed','lease_expired')
 AND (p.vehicle_id IS DISTINCT FROM q.vehicle_id
  OR (p.source_id IN('755185e3-3d21-4373-b806-ddcbf0d5e39c'::uuid,'fee71d50-c59c-4340-b819-cd9a7d074d7f'::uuid)
   AND p.extraction_method IN('retained_native_fields_v1','next_data_json_parse')
   AND public.retained_native_listing_source(p) IS NOT TRUE));

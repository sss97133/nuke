-- Unwind only an untouched pending attempt from this handoff. Preserve
-- the earlier retry, merge alignment, completed results and dated testimony.
BEGIN;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '1s';
DO $revert$
DECLARE audit jsonb; reverted int;
BEGIN
 SELECT previous_scan_receipt->'bj_aligned_retry_20261223' INTO audit
   FROM public.retained_listing_property_replay
  WHERE id AND projection_version='retained_description_year_v1' FOR UPDATE;
 IF audit IS NULL OR audit ? 'rolled_back_at' THEN RETURN; END IF;
 IF jsonb_typeof(audit->'work') IS DISTINCT FROM 'array'
    OR jsonb_array_length(audit->'work') NOT BETWEEN 1 AND 14
    OR jsonb_array_length(audit->'work') IS DISTINCT FROM (audit->>'requeued')::int THEN
   RAISE EXCEPTION 'Review the aligned Barrett-Jackson receipt'; END IF;
 PERFORM FROM jsonb_to_recordset(audit->'work') k(s uuid,p uuid)
   JOIN public.retained_listing_property_work w ON w.source_observation_id=k.s AND w.property_id=k.p
  FOR UPDATE OF w;
 IF EXISTS (
    SELECT FROM jsonb_to_recordset(audit->'work') k(s uuid,p uuid)
    JOIN public.retained_listing_property_work w ON w.source_observation_id=k.s AND w.property_id=k.p
    WHERE w.status='claimed' OR w.locked_at IS NOT NULL OR w.locked_by IS NOT NULL
 ) THEN RAISE EXCEPTION 'Wait for the retained listing worker'; END IF;
 UPDATE public.retained_listing_property_work w
    SET status='failed',attempts=k.prior_attempts
   FROM jsonb_to_recordset(audit->'work') k(s uuid,p uuid,car uuid,prior_error text,prior_attempts int,due timestamptz,field text)
  WHERE w.source_observation_id=k.s AND w.property_id=k.p AND w.vehicle_id=k.car
    AND (k.s,k.car) IN (
      ('9aba6db7-5093-4adf-8bab-0107adef9571'::uuid,'4ff978ed-7df1-4bd5-85f7-bd163c8a46d9'::uuid),
      ('e35a5213-0338-46cc-b716-ed6af714605f'::uuid,'6dffafb8-ba10-4a52-920d-463ef41f1d3f'::uuid))
    AND k.prior_error='canonical_request_failed' AND k.prior_attempts=3
    AND w.status='pending' AND w.attempts=2 AND w.last_error=k.prior_error AND w.next_attempt_at=k.due
    AND w.locked_at IS NULL AND w.locked_by IS NULL AND w.observation_id IS NULL AND w.completed_at IS NULL
    AND NOT EXISTS (SELECT FROM public.vehicle_observations child
                     WHERE child.source_identifier='retained_listing_'||k.field||'_v1:'||k.s::text);
 GET DIAGNOSTICS reverted=ROW_COUNT;
 UPDATE public.retained_listing_property_replay
    SET previous_scan_receipt=jsonb_set(previous_scan_receipt,'{bj_aligned_retry_20261223}',
          audit||jsonb_build_object('rolled_back_at',clock_timestamp(),'untouched_restored',reverted))
  WHERE id AND projection_version='retained_description_year_v1'
    AND previous_scan_receipt->'bj_aligned_retry_20261223'=audit;
 IF NOT FOUND THEN RAISE EXCEPTION 'Aligned retry audit changed'; END IF;
END
$revert$;
COMMIT;

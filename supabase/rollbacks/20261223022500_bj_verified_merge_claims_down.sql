-- Restore the previous qualifier and only the unclaimed, untouched work.
-- Never move a completed result or its observation. A completion remains
-- in the ledger, subject to the restored source checks on subsequent reads.
BEGIN;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '1s';
DO $revert$
DECLARE
 target constant regprocedure := 'public.retained_native_listing_source(public.vehicle_observations)'::regprocedure;
 definition text := pg_get_functiondef(target);
 current_body text;
 restored text;
 first_marker constant text := '   -- bj_reviewed_merge_v1.';
 after_marker constant text := $mark$   OR (p.structured_data->>'source_association_basis'='exact_record_url_and_native_labels'$mark$;
 audit jsonb;
 reverted integer;
BEGIN
 SELECT prosrc INTO STRICT current_body FROM pg_proc WHERE oid=target AND prosecdef AND provolatile='s';
 IF md5(current_body)='40586ff30a45b0da0d5a0af24ba53639' THEN RETURN; END IF;
 IF md5(current_body)<>'a956a63380fc7722e4171005e8243fcf' THEN
   RAISE EXCEPTION 'Source owner changed since reviewed merges'; END IF;
 restored := left(current_body,strpos(current_body,first_marker)-1) ||
             substr(current_body,strpos(current_body,after_marker));
 IF md5(restored)<>'40586ff30a45b0da0d5a0af24ba53639' THEN
   RAISE EXCEPTION 'Unexpected native source rollback'; END IF;

 SELECT previous_scan_receipt->'bj_merged_retry_20261223' INTO STRICT audit
 FROM public.retained_listing_property_replay
 WHERE id AND projection_version='retained_description_year_v1' FOR UPDATE;
 IF audit IS NOT NULL AND NOT audit ? 'rolled_back_at' THEN
   IF jsonb_array_length(audit->'work') NOT BETWEEN 1 AND 102 THEN
     RAISE EXCEPTION 'Review the Barrett-Jackson receipt'; END IF;
   -- Refuse the rollback during a lease. Wait for the worker to finish.
   PERFORM FROM jsonb_to_recordset(audit->'work') k(s uuid,p uuid)
     JOIN public.retained_listing_property_work w ON w.source_observation_id=k.s AND w.property_id=k.p
    WHERE w.status IN ('pending','claimed','skipped') FOR UPDATE OF w;
   IF EXISTS (
      SELECT FROM jsonb_to_recordset(audit->'work') k(s uuid,p uuid)
      JOIN public.retained_listing_property_work w ON w.source_observation_id=k.s AND w.property_id=k.p
      WHERE w.status='claimed' OR w.locked_at IS NOT NULL OR w.locked_by IS NOT NULL
   ) THEN RAISE EXCEPTION 'Wait for the retained listing worker'; END IF;
   UPDATE public.retained_listing_property_work w
      SET vehicle_id=k.old_car,status='failed',attempts=k.prior_attempts
     FROM jsonb_to_recordset(audit->'work') k(s uuid,p uuid,old_car uuid,current_car uuid,
         prior_error text,prior_attempts int,due timestamptz,field text)
    WHERE w.source_observation_id=k.s AND w.property_id=k.p AND w.vehicle_id=k.current_car
      AND k.prior_attempts=3 AND w.attempts=2 AND w.status='pending' AND w.last_error=k.prior_error
      AND w.next_attempt_at=k.due AND w.locked_at IS NULL AND w.locked_by IS NULL
      AND w.observation_id IS NULL AND w.completed_at IS NULL
      AND NOT EXISTS (SELECT FROM public.vehicle_observations child
                       WHERE child.source_identifier='retained_listing_'||k.field||'_v1:'||k.s::text);
   GET DIAGNOSTICS reverted=ROW_COUNT;
   UPDATE public.retained_listing_property_replay
      SET previous_scan_receipt=jsonb_set(previous_scan_receipt,'{bj_merged_retry_20261223}',
          audit||jsonb_build_object('rolled_back_at',clock_timestamp(),'untouched_restored',reverted))
    WHERE id AND projection_version='retained_description_year_v1' AND previous_scan_receipt->'bj_merged_retry_20261223'=audit;
   IF NOT FOUND THEN RAISE EXCEPTION 'Retry audit changed'; END IF;
 END IF;
 EXECUTE replace(definition,current_body,restored);
 IF NOT EXISTS (SELECT FROM pg_proc WHERE oid=target AND prosrc=restored AND prosecdef AND provolatile='s') THEN
   RAISE EXCEPTION 'Failed to restore native source owner'; END IF;
END
$revert$;
COMMIT;

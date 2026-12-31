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
 next_body text;
 expected text;
 original_acl aclitem[];
 original_path text[];
 original_owner oid;
 audit jsonb;
 reverted integer;
BEGIN
 SELECT prosrc,proacl,proconfig,proowner INTO STRICT current_body,original_acl,original_path,original_owner
 FROM pg_proc WHERE oid=target AND prosecdef AND provolatile='s' AND prokind='f';
 IF md5(current_body) IN ('90faa9c87dc23c7f02d0ed9abc776582','f39c77a61c29c6d502ce96a847c3dcf5') THEN RETURN; END IF;
 expected := CASE md5(current_body)
    WHEN 'ab2cdc099ebb2152bed5ab27f938da47' THEN '90faa9c87dc23c7f02d0ed9abc776582'
    WHEN '37a3361bcbe4bde04fe93f03f894873d' THEN 'f39c77a61c29c6d502ce96a847c3dcf5' END;
 IF expected IS NULL OR length(definition)-length(replace(definition,current_body,''))<>length(current_body) THEN
   RAISE EXCEPTION 'Native source owner changed, review before proceeding';
 END IF;
 -- Remove only the two named additions. The prior digest must match.
 next_body := overlay(current_body placing '' from strpos(current_body,'         -- bj_k10_documents_v1.')
    for strpos(current_body,'       ) proof(source_id,car,proposal,page_sha,observation_hash,serial_sha,data_sha)')-strpos(current_body,'         -- bj_k10_documents_v1.'));
 next_body := overlay(next_body placing $old$         -- The two records must independently name the exact native lot.
         AND NOT EXISTS ($old$ from strpos(next_body,'         -- bj_k10_appearances_v1.')
    for strpos(next_body,'          NOT EXISTS ('||chr(10)||'           SELECT FROM (VALUES (v.listing_url,v.discovery_url),')
       +length('          NOT EXISTS (')-strpos(next_body,'         -- bj_k10_appearances_v1.'));
 next_body := replace(next_body,'         END -- bj_k10_end.'||chr(10),'');
 IF md5(next_body)<>expected THEN RAISE EXCEPTION 'Unexpected K10 rollback'; END IF;

 SELECT previous_scan_receipt->'bj_k10_retry_20261223' INTO STRICT audit
 FROM public.retained_listing_property_replay
 WHERE id AND projection_version='retained_description_year_v1' FOR UPDATE;
 IF audit IS NOT NULL AND NOT audit ? 'rolled_back_at' THEN
   IF jsonb_array_length(audit->'work') NOT BETWEEN 1 AND 12 THEN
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
      SET status='failed',attempts=k.prior_attempts
     FROM jsonb_to_recordset(audit->'work') k(s uuid,p uuid,old_car uuid,current_car uuid,
         prior_error text,prior_attempts int,due timestamptz,field text)
    WHERE w.source_observation_id=k.s AND w.property_id=k.p AND w.vehicle_id=k.current_car
      AND k.old_car=k.current_car AND k.prior_attempts=3 AND w.attempts=2 AND w.status='pending' AND w.last_error=k.prior_error
      AND w.next_attempt_at=k.due AND w.locked_at IS NULL AND w.locked_by IS NULL
      AND w.observation_id IS NULL AND w.completed_at IS NULL
      AND NOT EXISTS (SELECT FROM public.vehicle_observations child
                       WHERE child.source_identifier='retained_listing_'||k.field||'_v1:'||k.s::text);
   GET DIAGNOSTICS reverted=ROW_COUNT;
   UPDATE public.retained_listing_property_replay
      SET previous_scan_receipt=jsonb_set(previous_scan_receipt,'{bj_k10_retry_20261223}',
          audit||jsonb_build_object('rolled_back_at',clock_timestamp(),'untouched_restored',reverted))
    WHERE id AND projection_version='retained_description_year_v1' AND previous_scan_receipt->'bj_k10_retry_20261223'=audit;
   IF NOT FOUND THEN RAISE EXCEPTION 'Retry audit changed'; END IF;
 END IF;
 EXECUTE replace(definition,current_body,next_body);
 IF NOT EXISTS (SELECT FROM pg_proc WHERE oid=target AND prosecdef AND provolatile='s'
     AND proacl IS NOT DISTINCT FROM original_acl AND proconfig IS NOT DISTINCT FROM original_path
     AND proowner=original_owner AND prosrc=next_body AND md5(prosrc)=expected) THEN
   RAISE EXCEPTION 'Unexpected native source owner';
 END IF;
END
$revert$;
COMMIT;

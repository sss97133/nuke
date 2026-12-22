-- finish_bat_sale_snapshot gave every refused capture a flat 24 hour recheck.
-- Measured 2026-12-22: 50,688 refused rows, 1,320-2,280 re-read per hour and
-- none stored; 8 rows have converted since 2026-10-12. The re-reads share an
-- edge worker with project-retained-listing-properties, which skipped 16 of
-- 72 runs in 6 hours as retained_drain_busy.
-- A refused capture now waits 30 to 60 days, spread by row id. A new capture
-- still enters the queue as its own row at once. No queue row is changed here:
-- each one takes the longer wait the next time it is read.
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '6s';

DO $guard$
DECLARE body text;
BEGIN
  SELECT md5(prosrc) INTO STRICT body FROM pg_proc
   WHERE oid = 'public.finish_bat_sale_snapshot(uuid,text,text,uuid,text)'::regprocedure;
  IF body NOT IN ('cd522a6f0209623e9150e8e42cb5d653', 'd5cc15dda617aeeb9793d58fcbafab09') THEN
    RAISE EXCEPTION 'finish_bat_sale_snapshot changed. Rebuild this migration on the current body.';
  END IF;
END
$guard$;

CREATE OR REPLACE FUNCTION public.finish_bat_sale_snapshot(p_id uuid, p_worker text, p_status text, p_observation uuid DEFAULT NULL::uuid, p_reason text DEFAULT NULL::text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET lock_timeout TO '500ms'
AS $function$
DECLARE q public.derivation_queue%ROWTYPE;
BEGIN
 IF p_status NOT IN ('done','skipped','retry') OR p_status IS NULL
   OR (p_status='done' AND (p_observation IS NULL OR p_reason IS NOT NULL)) OR (p_status<>'done' AND p_observation IS NOT NULL)
   OR (p_status<>'done' AND (p_reason IS NULL OR p_reason !~ '^[a-z][a-z0-9_]{0,100}$')) THEN RAISE EXCEPTION 'Invalid completion'; END IF;
 SELECT * INTO q FROM public.derivation_queue WHERE id=p_id AND evidence_type='listing_page_snapshot'
  AND extractor_slug='bat-archived-sale-v1' AND status='claimed' AND locked_by=p_worker FOR UPDATE SKIP LOCKED;
 IF NOT FOUND THEN RETURN false; END IF;
 PERFORM set_config('app.writer','batch-extract-snapshots:source_sale_qualification',true);
 UPDATE public.derivation_queue SET
  status=CASE WHEN p_status='retry' THEN CASE WHEN attempts>=max_attempts AND p_reason<>'batch_budget_deferred' THEN 'failed' ELSE 'pending' END ELSE p_status END,
  attempts=CASE WHEN p_status='skipped' THEN 0 WHEN p_reason='batch_budget_deferred' THEN greatest(0,attempts-1) ELSE attempts END,
  next_attempt_at=now()+CASE WHEN p_status='skipped' THEN make_interval(hours => 720 + (hashtext(p_id::text) & 2147483647) % 720) ELSE interval '15 minutes' END,
  locked_at=NULL,locked_by=NULL,completed_at=CASE WHEN p_status IN ('done','skipped') THEN now() ELSE NULL END,
  error_message=p_reason,source_sale_observation_id=p_observation,
  observation_ids=CASE WHEN p_observation IS NOT NULL THEN ARRAY[p_observation] ELSE NULL END,
  cost_cents=0,credential_source='deterministic'
 WHERE id=p_id;
 IF p_status IN ('done','skipped') THEN
  UPDATE public.bat_sale_replay_state SET last_finished_at=now() WHERE id;
 END IF;
 RETURN true;
END $function$;
COMMIT;

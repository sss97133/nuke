-- Undo of 20261231002200_receipt_question_daily_cap: no cap, no yield view, the claim as it was live on 2026-12-30 (md5 of its body 0d788785…).
-- Usage rows already filed stay: they say what was used.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';
DROP VIEW IF EXISTS public.receipt_question_yield;
DROP FUNCTION IF EXISTS public.file_evidence_judgment_usage(uuid, text, text, text, integer, bigint, bigint, numeric);
CREATE OR REPLACE FUNCTION public.claim_evidence_judgments(p_department text, p_question_kind text, p_limit integer, p_claimed_by text, p_stale_minutes integer DEFAULT 30)
 RETURNS SETOF evidence_judgment_requests
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE q record; j evidence_judgment_requests; n int := 0;
BEGIN
  IF coalesce(auth.role(), '') <> 'service_role' THEN RAISE EXCEPTION 'service role required' USING ERRCODE = '42501'; END IF;
  IF nullif(btrim(coalesce(p_claimed_by, '')), '') IS NULL OR coalesce(p_limit, 0) < 1 THEN
    RAISE EXCEPTION 'claimed_by and a positive limit required' USING ERRCODE = '22023';
  END IF;
  FOR q IN SELECT r.id, r.status FROM evidence_judgment_requests r
            WHERE r.department = p_department AND r.question_kind = p_question_kind
              AND (r.status = 'pending' OR (r.status = 'claimed' AND r.claimed_at < now() - make_interval(mins => p_stale_minutes)))
            ORDER BY r.priority DESC, r.created_at, r.id
            LIMIT 2000 FOR UPDATE SKIP LOCKED LOOP
    EXIT WHEN n >= least(p_limit, 500);
    CONTINUE WHEN cardinality(evidence_judgment_ineligibility(q.id)) > 0;
    UPDATE evidence_judgment_requests r SET status = 'claimed', claimed_at = now(), claimed_by = p_claimed_by,
           lifecycle = r.lifecycle || evidence_judgment_transition(q.status, 'claimed', NULL, p_claimed_by, 'claim', NULL)
     WHERE r.id = q.id RETURNING r.* INTO j;
    n := n + 1;
    RETURN NEXT j;
  END LOOP;
END
$function$;
DROP FUNCTION IF EXISTS public.evidence_judgment_cap_left(text, boolean);
DELETE FROM public.platform_config WHERE config_key = 'evidence_judgment_daily_caps';
COMMIT;

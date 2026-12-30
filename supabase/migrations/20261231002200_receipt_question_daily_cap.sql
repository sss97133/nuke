-- A daily cap on the questions put to a reader, and what a day of them was worth.
--
-- Why: 20261230234500 lets an answer open the next question by itself, for every vehicle, and each question is read on the owner's Claude
-- plan. Nothing bounded a day: six a run, a run every ten minutes, is 864 questions at about 21,300 tokens each. A cap on the questions
-- raised would not bound the reads either: a question whose run ended without an answer is handed out again, which was a third of all
-- hand-outs so far.
--
-- 1. The cap is a row: platform_config evidence_judgment_daily_caps, one number per question kind. receipt_part_visible starts at 20 a day
--    for all vehicles together. A kind without a number is handed out as before.
-- 2. It is counted where a question is handed to a reader (claim_evidence_judgments), as image_pipeline_stages.daily_cap is
--    (20261126091500), on the same Pacific day: the 'claimed' steps in the questions' own lifecycle. A question handed out twice counts
--    twice. A cap that is not a number hands out nothing.
--    evidence_judgment_cap_left(kind) = what is left today; with p_less_open, less the questions already waiting. The job that raises
--    questions on next photos asks for no more than that, and for none when there is no cap.
-- 3. What a reading used is filed in api_usage_logs, the ledger of what agents did for a person, one row per hand-out
--    (file_evidence_judgment_usage), so it also shows in the person's own usage.
-- 4. select * from receipt_question_yield order by day desc: asked, answered, answers that show a part on a vehicle page, tokens.
--
-- To change the cap, in a migration: update public.platform_config set config_value = jsonb_set(config_value, '{receipt_part_visible}', '40'),
-- updated_at = now() where config_key = 'evidence_judgment_daily_caps'. Raise it on what receipt_question_yield says.
-- Contract: supabase/sql/test_receipt_question_daily_cap.sql. Rollback: supabase/rollbacks/20261231002200_receipt_question_daily_cap_down.sql.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

-- The body as read live on 2026-12-30. If it has moved on, stop instead of undoing somebody's change.
DO $guard$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.oid = to_regprocedure('public.claim_evidence_judgments(text,text,integer,text,integer)')
                    AND (md5(p.prosrc) = '0d788785776f4c7130c852c283675595' OR p.prosrc ~ 'evidence_judgment_cap_left')) THEN
    RAISE EXCEPTION 'claim_evidence_judgments changed since this was written. Read it again before replacing it.';
  END IF;
END $guard$;

INSERT INTO public.platform_config (config_key, config_value, description)
VALUES ('evidence_judgment_daily_caps', '{"receipt_part_visible": 20}'::jsonb,
  'How many questions of a kind (evidence_judgment_requests.question_kind) may be handed to a reader in a Pacific day, all vehicles together. Counted at the claim, so a question read twice counts twice. A kind without a number has no cap; a value that is not a number hands out none. receipt_part_visible: 20 since 2026-12-30, read on the owner''s Claude plan at about 21,300 tokens a question, so about 426,000 tokens a day at most. Raise it on what receipt_question_yield shows. Read by evidence_judgment_cap_left. Migration 20261231002200.')
ON CONFLICT (config_key) DO NOTHING;

CREATE OR REPLACE FUNCTION public.evidence_judgment_cap_left(p_question_kind text, p_less_open boolean DEFAULT false)
 RETURNS integer
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT CASE WHEN jsonb_typeof(cap.v) = 'number'
              THEN greatest(floor((cap.v #>> '{}')::numeric)::int - used.n - CASE WHEN p_less_open THEN used.open ELSE 0 END, 0) ELSE 0 END
    FROM (SELECT c.config_value -> p_question_kind AS v FROM public.platform_config c WHERE c.config_key = 'evidence_judgment_daily_caps') cap
    CROSS JOIN LATERAL (
      -- a question handed out today has its last step today or later, whatever became of it since
      SELECT count(*) FILTER (WHERE r.status IN ('pending', 'claimed'))::int AS open,
             coalesce(sum((SELECT count(*) FROM jsonb_array_elements(r.lifecycle) e
                            WHERE e ->> 'to' = 'claimed' AND (e ->> 'at')::timestamptz >= public.image_stage_day_start())), 0)::int AS n
        FROM public.evidence_judgment_requests r
       WHERE r.question_kind = p_question_kind
         AND (r.status IN ('pending', 'claimed') OR (r.lifecycle -> -1 ->> 'at')::timestamptz >= public.image_stage_day_start())) used
   WHERE cap.v IS NOT NULL
$function$;
REVOKE ALL ON FUNCTION public.evidence_judgment_cap_left(text, boolean) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.evidence_judgment_cap_left(text, boolean) TO service_role;
COMMENT ON FUNCTION public.evidence_judgment_cap_left(text, boolean) IS
  'How many questions of this kind may still be handed to a reader today (Pacific day): the number in platform_config evidence_judgment_daily_caps, less today''s hand-outs, and with p_less_open less the questions still open. NULL: the kind has no cap. Read by claim_evidence_judgments and scripts/receipt-work/reconcile-receipt-work.mjs.';

CREATE OR REPLACE FUNCTION public.claim_evidence_judgments(p_department text, p_question_kind text, p_limit integer, p_claimed_by text, p_stale_minutes integer DEFAULT 30)
 RETURNS SETOF evidence_judgment_requests
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE q record; j evidence_judgment_requests; n int := 0; v_left int;
BEGIN
  IF coalesce(auth.role(), '') <> 'service_role' THEN RAISE EXCEPTION 'service role required' USING ERRCODE = '42501'; END IF;
  IF nullif(btrim(coalesce(p_claimed_by, '')), '') IS NULL OR coalesce(p_limit, 0) < 1 THEN
    RAISE EXCEPTION 'claimed_by and a positive limit required' USING ERRCODE = '22023';
  END IF;
  -- A kind with a daily cap hands out what is left of it and no more. The count and the hand-out are one step per kind, so two readers
  -- cannot both take the last question. The lock comes before any row lock; a kind without a cap takes none.
  IF evidence_judgment_cap_left(p_question_kind) IS NOT NULL THEN
    PERFORM pg_advisory_xact_lock(hashtextextended('claim_evidence_judgments:daily_cap:' || p_question_kind, 0));
    v_left := evidence_judgment_cap_left(p_question_kind);
    IF v_left = 0 THEN RETURN; END IF;
  END IF;
  FOR q IN SELECT r.id, r.status FROM evidence_judgment_requests r
            WHERE r.department = p_department AND r.question_kind = p_question_kind
              AND (r.status = 'pending' OR (r.status = 'claimed' AND r.claimed_at < now() - make_interval(mins => p_stale_minutes)))
            ORDER BY r.priority DESC, r.created_at, r.id
            LIMIT 2000 FOR UPDATE SKIP LOCKED LOOP
    EXIT WHEN n >= least(p_limit, 500, v_left);  -- least() leaves a null out
    CONTINUE WHEN cardinality(evidence_judgment_ineligibility(q.id)) > 0;
    UPDATE evidence_judgment_requests r SET status = 'claimed', claimed_at = now(), claimed_by = p_claimed_by,
           lifecycle = r.lifecycle || evidence_judgment_transition(q.status, 'claimed', NULL, p_claimed_by, 'claim', NULL)
     WHERE r.id = q.id RETURNING r.* INTO j;
    n := n + 1;
    RETURN NEXT j;
  END LOOP;
END
$function$;

-- One row per hand-out, under the time it was handed out, so filing it again adds nothing. Tokens the reader did not report stay null.
CREATE OR REPLACE FUNCTION public.file_evidence_judgment_usage(p_id uuid, p_claimed_by text, p_outcome text, p_model text, p_photos integer,
  p_input_tokens bigint DEFAULT NULL, p_output_tokens bigint DEFAULT NULL, p_list_cost_usd numeric DEFAULT NULL)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE j evidence_judgment_requests;
BEGIN
  IF coalesce(auth.role(), '') <> 'service_role' THEN RAISE EXCEPTION 'service role required' USING ERRCODE = '42501'; END IF;
  SELECT * INTO j FROM evidence_judgment_requests r WHERE r.id = p_id AND r.claimed_by = p_claimed_by AND r.claimed_at IS NOT NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'request % was not handed to %', p_id, p_claimed_by USING ERRCODE = '55000'; END IF;
  IF EXISTS (SELECT 1 FROM api_usage_logs l WHERE l.user_id = j.user_id AND l."timestamp" = j.claimed_at AND l.resource_id = p_id::text) THEN RETURN false; END IF;
  INSERT INTO api_usage_logs (user_id, resource, action, resource_id, "timestamp", agent, model, unit, units, units_done, outcome, paid_by,
                              input_tokens, output_tokens, list_cost_usd)
  VALUES (j.user_id, 'photo', j.question_kind, p_id::text, j.claimed_at, coalesce(assistant_platform_key(NULL, NULL, p_model), 'other'), p_model,
          'photo', p_photos, CASE WHEN p_outcome = 'done' THEN p_photos ELSE 0 END, p_outcome,
          -- as file_stage_receipt_usage: the reader runs on the login of the account that owns the machine, an administrator's
          CASE WHEN EXISTS (SELECT 1 FROM admin_users a WHERE a.user_id = j.user_id AND a.is_active) THEN 'own_plan' END,
          p_input_tokens, p_output_tokens, p_list_cost_usd);
  RETURN true;
END
$function$;
REVOKE ALL ON FUNCTION public.file_evidence_judgment_usage(uuid, text, text, text, integer, bigint, bigint, numeric) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.file_evidence_judgment_usage(uuid, text, text, text, integer, bigint, bigint, numeric) TO service_role;
COMMENT ON FUNCTION public.file_evidence_judgment_usage(uuid, text, text, text, integer, bigint, bigint, numeric) IS
  'What one reading of a question used, as one api_usage_logs row (resource photo, action = question_kind, resource_id = the question, timestamp = when it was handed out). Only for the reader it was handed to; a second call for the same hand-out adds nothing and returns false. Written by scripts/receipt-work/answer-receipt-parts.mjs.';

CREATE OR REPLACE VIEW public.receipt_question_yield WITH (security_invoker = true) AS
  WITH asked AS (
    SELECT r.id, r.vehicle_id, r.params, r.answer, (e ->> 'at')::timestamptz AS at,
           -- the hand-out that brought the answer is the last one
           r.answered_at IS NOT NULL AND (e ->> 'at')::timestamptz = r.claimed_at AS answered, r.status = 'answered' AS stands
      FROM public.evidence_judgment_requests r CROSS JOIN LATERAL jsonb_array_elements(r.lifecycle) e
     WHERE r.question_kind = 'receipt_part_visible' AND e ->> 'to' = 'claimed')
  SELECT (a.at AT TIME ZONE 'America/Los_Angeles')::date AS day,
         count(*)::int AS asked,
         count(*) FILTER (WHERE a.answered)::int AS answered,
         count(*) FILTER (WHERE a.answered AND a.stands AND EXISTS (
           SELECT 1 FROM public.receipt_part_answer_photo(a.vehicle_id, a.params -> 'chosen_because', a.answer, (a.params #>> '{context,anchor_date}')::date)))::int AS changed_page,
         sum(u.tokens)::bigint AS tokens,
         count(u.tokens)::int AS tokens_known
    FROM asked a
    LEFT JOIN LATERAL (
      SELECT l.input_tokens + l.output_tokens AS tokens FROM public.api_usage_logs l
       WHERE l.resource = 'photo' AND l.action = 'receipt_part_visible' AND l.resource_id = a.id::text AND l."timestamp" = a.at) u ON true
   GROUP BY 1;
REVOKE ALL ON public.receipt_question_yield FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.receipt_question_yield TO service_role;
COMMENT ON VIEW public.receipt_question_yield IS
  'What the questions about bought parts were worth (grain: Pacific day a question was handed to a reader). asked: hand-outs, the number platform_config evidence_judgment_daily_caps limits. answered: those that brought an answer. changed_page: answers by which a bought part now counts as seen on its vehicle page; asked on photos picked by their own readings, so a part the page did not show before. A yes to a question on the area pick is not counted. tokens: in and out, over the tokens_known hand-outs that reported them.';
COMMIT;

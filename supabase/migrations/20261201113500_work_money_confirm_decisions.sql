-- Owner confirmation of staged money matches (Work → "Money to confirm" on iOS).
--
-- Prepared, NOT applied. Merging this file into main triggers supabase-deploy.yml, which applies it to production;
-- that needs the owner's explicit release approval.
--
--   work_money_pending_read(p_limit): the signed-in owner's staged money items that have no decision yet, newest first,
--     each with its proposed jobs re-checked against the owner's current party scope (a job that closed or left scope
--     since staging is dropped from the proposals, never shown as matchable).
--   work_money_decide(p_staging_id, p_decision, p_work_order_id, p_mark_completed, p_note): the owner's explicit
--     decision on one staged item. 'rejected' records only the decision. 'accepted' records the decision and the
--     chosen job, which must be one of the item's own proposals and still in scope. Only when p_mark_completed is
--     true does it also Sign completion through the existing canonical writer attest_work_completion (same
--     transaction; its eligibility, scope-hash and evidence rules apply unchanged), which is what moves the job's
--     completion stage to recorded in my_work_orders / read_work_order_job_path.
--
-- Never written here: work_order_payments, payment_events, record_work_order_payment, invoices, work_orders.status,
-- staging rows (work_money_staging stays immutable). payment_recorded is pinned false by a CHECK; a later payment
-- path is a separate, owner-approved change.
-- Contract: supabase/sql/test_work_money_confirm.sql (disposable PostgreSQL only).
BEGIN;
SET LOCAL statement_timeout = '10s';
SET LOCAL lock_timeout = '3s';

CREATE TABLE IF NOT EXISTS public.work_money_decisions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  staging_id uuid NOT NULL UNIQUE REFERENCES public.work_money_staging(id) ON DELETE RESTRICT,
  owner_id uuid NOT NULL REFERENCES auth.users(id),
  decision text NOT NULL CHECK (decision IN ('accepted','rejected')),
  work_order_id uuid REFERENCES public.work_orders(id) ON DELETE RESTRICT,
  mark_completed boolean NOT NULL DEFAULT false,
  completion_id uuid,
  completion_hash text,
  payment_recorded boolean NOT NULL DEFAULT false CHECK (payment_recorded = false),
  note text CHECK (note IS NULL OR length(note) <= 2000),
  decided_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  CHECK ((decision = 'accepted') = (work_order_id IS NOT NULL)),
  CHECK (mark_completed = false OR decision = 'accepted'),
  CHECK (mark_completed = (completion_id IS NOT NULL))
);
CREATE INDEX IF NOT EXISTS work_money_decisions_owner ON public.work_money_decisions(owner_id, decided_at DESC);
COMMENT ON TABLE public.work_money_decisions IS 'Owner decisions on staged money items. Writer: work_money_decide only. Accepting links a job; completion is Signed only on explicit request through attest_work_completion. Never a payment.';
ALTER TABLE public.work_money_decisions ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS work_money_decisions_owner_read ON public.work_money_decisions;
CREATE POLICY work_money_decisions_owner_read ON public.work_money_decisions FOR SELECT TO authenticated USING (owner_id = (SELECT auth.uid()));
REVOKE ALL ON public.work_money_decisions FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.work_money_decisions TO authenticated, service_role;

-- "Pending" now means: staged and not yet decided by the owner. Same columns as before.
CREATE OR REPLACE VIEW public.work_money_pending_confirmations WITH (security_invoker=true) AS
SELECT s.* FROM public.work_money_staging s
WHERE s.status = 'pending_confirmation'
  AND NOT EXISTS (SELECT 1 FROM public.work_money_decisions d WHERE d.staging_id = s.id);

CREATE OR REPLACE FUNCTION public.work_money_pending_read(p_limit integer DEFAULT 50)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public SET TimeZone = 'UTC' AS $$
DECLARE
  me uuid := auth.uid();
  lim integer := least(greatest(coalesce(p_limit, 50), 1), 200);
  total integer;
  rows jsonb;
BEGIN
  IF me IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501'; END IF;
  SELECT count(*) INTO total FROM public.work_money_staging s
    WHERE s.owner_id = me AND NOT EXISTS (SELECT 1 FROM public.work_money_decisions d WHERE d.staging_id = s.id);
  SELECT coalesce(jsonb_agg(item ORDER BY received_at DESC, id), '[]'::jsonb) INTO rows FROM (
    SELECT s.id, s.received_at, jsonb_build_object(
      'id', s.id, 'source', s.source, 'kind', s.kind, 'direction', s.direction,
      'amount_cents', s.amount_cents, 'currency', s.currency,
      'counterparty', s.candidate_counterparty, 'vehicle_text', s.candidate_vehicle,
      'received_at', s.received_at, 'observed_at', s.observed_at,
      'confidence', s.confidence, 'reasons', s.reasons,
      'evidence', jsonb_build_object('sender', s.sender, 'subject', s.subject, 'excerpt', s.excerpt,
        'thread_id', s.thread_id, 'attachments', (SELECT coalesce(jsonb_agg(a->>'filename'), '[]'::jsonb)
          FROM jsonb_array_elements(s.attachments) a WHERE a ? 'filename'),
        'classifier_version', s.classifier_version),
      'proposals', (
        SELECT coalesce(jsonb_agg(jsonb_build_object(
            'work_order_id', w.id, 'vehicle_id', w.vehicle_id, 'title', w.title,
            'vehicle_label', nullif(concat_ws(' ', v.year, v.make, v.model), ''),
            'status', w.status, 'confidence', (p->>'confidence')::numeric, 'reasons', coalesce(p->'reasons', '[]'::jsonb))
          ORDER BY (p->>'confidence')::numeric DESC NULLS LAST, w.id), '[]'::jsonb)
        FROM jsonb_array_elements(s.proposals) p
        JOIN public.work_orders w ON w.id = (p->>'work_order_id')::uuid
        LEFT JOIN public.vehicles v ON v.id = w.vehicle_id
        WHERE w.status NOT IN ('completed','paid','cancelled')
          AND EXISTS (SELECT 1 FROM public.work_order_viewer_slots(me, w.id, NULL) vs
                      WHERE vs.work_order_id = w.id AND public.job_reader_is_party(vs.slots))
      )) AS item
    FROM public.work_money_staging s
    WHERE s.owner_id = me AND NOT EXISTS (SELECT 1 FROM public.work_money_decisions d WHERE d.staging_id = s.id)
    ORDER BY s.received_at DESC, s.id
    LIMIT lim
  ) x;
  RETURN jsonb_build_object('rows', rows, 'total', total, 'read_at', now());
END $$;

CREATE OR REPLACE FUNCTION public.work_money_decide(p_staging_id uuid, p_decision text, p_work_order_id uuid DEFAULT NULL,
  p_mark_completed boolean DEFAULT false, p_note text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public SET TimeZone = 'UTC' AS $$
DECLARE
  me uuid := auth.uid();
  s public.work_money_staging%ROWTYPE;
  prior public.work_money_decisions%ROWTYPE;
  attest jsonb;
  d public.work_money_decisions%ROWTYPE;
BEGIN
  IF me IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501'; END IF;
  IF p_decision IS NULL OR p_decision NOT IN ('accepted','rejected') THEN
    RAISE EXCEPTION 'Decision must be accepted or rejected' USING ERRCODE = '22023';
  END IF;
  IF p_note IS NOT NULL AND length(p_note) > 2000 THEN RAISE EXCEPTION 'Note must be at most 2000 characters' USING ERRCODE = '22023'; END IF;
  SELECT * INTO s FROM public.work_money_staging WHERE id = p_staging_id FOR SHARE;
  IF s.id IS NULL OR s.owner_id IS DISTINCT FROM me THEN RAISE EXCEPTION 'Item unavailable' USING ERRCODE = '42501'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('work_money_decision:' || s.id::text, 0));
  SELECT * INTO prior FROM public.work_money_decisions WHERE staging_id = s.id;
  IF prior.id IS NOT NULL THEN
    IF prior.decision = p_decision AND prior.work_order_id IS NOT DISTINCT FROM p_work_order_id
       AND prior.mark_completed = coalesce(p_mark_completed, false) THEN
      RETURN jsonb_build_object('decision_id', prior.id, 'decision', prior.decision, 'work_order_id', prior.work_order_id,
        'completion_id', prior.completion_id, 'duplicate', true, 'payment_recorded', false, 'work_order_status_changed', false);
    END IF;
    RAISE EXCEPTION 'This item already has a different decision' USING ERRCODE = '23505';
  END IF;
  IF p_decision = 'rejected' THEN
    IF p_work_order_id IS NOT NULL OR coalesce(p_mark_completed, false) THEN
      RAISE EXCEPTION 'A rejection names no job and signs no completion' USING ERRCODE = '22023';
    END IF;
  ELSE
    IF p_work_order_id IS NULL THEN RAISE EXCEPTION 'Accepting needs one of the proposed jobs' USING ERRCODE = '22023'; END IF;
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(s.proposals) p WHERE (p->>'work_order_id')::uuid = p_work_order_id) THEN
      RAISE EXCEPTION 'That job was not proposed for this item' USING ERRCODE = '22023';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.work_order_viewer_slots(me, p_work_order_id, NULL) vs
                   JOIN public.work_orders w ON w.id = vs.work_order_id
                   WHERE public.job_reader_is_party(vs.slots) AND w.status NOT IN ('completed','paid','cancelled')) THEN
      RAISE EXCEPTION 'That job is closed or no longer yours to confirm' USING ERRCODE = '42501';
    END IF;
    IF coalesce(p_mark_completed, false) THEN
      -- The canonical completion Sign: its own eligibility, scope-hash and evidence checks; no status, invoice or payment.
      attest := public.attest_work_completion(p_work_order_id,
        public.work_order_completion_basis(p_work_order_id)->>'scope_hash',
        coalesce(p_note, 'Confirmed done from a staged money source item ' || s.id::text), NULL);
    END IF;
  END IF;
  INSERT INTO public.work_money_decisions(staging_id, owner_id, decision, work_order_id, mark_completed, completion_id, completion_hash, note)
  VALUES (s.id, me, p_decision, CASE WHEN p_decision = 'accepted' THEN p_work_order_id END, coalesce(p_mark_completed, false),
    (attest->>'completion_id')::uuid, attest->>'completion_hash', p_note)
  RETURNING * INTO d;
  RETURN jsonb_build_object('decision_id', d.id, 'decision', d.decision, 'work_order_id', d.work_order_id,
    'completion_id', d.completion_id, 'duplicate', false, 'payment_recorded', false, 'work_order_status_changed', false);
END $$;

REVOKE ALL ON FUNCTION public.work_money_pending_read(integer), public.work_money_decide(uuid,text,uuid,boolean,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.work_money_pending_read(integer), public.work_money_decide(uuid,text,uuid,boolean,text) TO authenticated;
COMMENT ON FUNCTION public.work_money_pending_read(integer) IS 'Owner-only: undecided staged money items with in-scope proposed jobs and source evidence. Read only.';
COMMENT ON FUNCTION public.work_money_decide(uuid,text,uuid,boolean,text) IS 'Sign: owner accepts (links one proposed job; optionally Signs completion via attest_work_completion) or rejects one staged money item. Never writes payments or work order status.';
NOTIFY pgrst, 'reload schema';
COMMIT;

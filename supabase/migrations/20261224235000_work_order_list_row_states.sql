-- The job list reads stage states without building the whole job path.
--
-- Defect: work_order_list_row calls read_work_order_job_path for every job in my_work_orders and vehicle_work_orders_read, then uses
--   only each stage's state, the first gap and the number of inconsistencies. The rest (release terms, completion scope, resource
--   detail, retained messages) is built and discarded.
-- Change: work_order_job_path_states returns only state, gaps and inconsistencies per stage, with the job path's own expressions. It
--   calls the resource, quote, provider, start, completion and invoice readers only for a job that has rows for them.
--   work_order_list_row reads it instead; that one call is its only difference. Every output field, slot rule, grant and security
--   mode stays. read_work_order_job_path is unchanged and still serves the job page.
-- Measured on production 2026-12-24, read only, one new session per run, all 28 jobs. The "after" ran as an inline DO block with
-- these bodies, because nothing is created on production before the merge:
--   stage states   13,361 pages -> 7,599 pages (means of 2 runs)
--   list rows      19,450 pages -> 14,051 pages (means of 2 runs); 479 ms -> 278 ms (medians of 5 later runs)
--   equality       stages 28 of 28; whole list rows 112 of 112 (28 jobs, 4 slot sets)
--   repeated later that day, warm, same session, 12 passes each, one signed-in owner's 28 rows, counter cost taken off:
--     7,702 -> 3,704 pages; 441 -> 223 ms (medians). First pass in a session 15,458 -> 10,036 pages. Same rows, order, stages, gaps.
--   No production job has a quote, invoice, start, completion or attached photo yet; the contract covers those (12,288 versions of one job, once).
-- A later change to a source body must change the copy too: test_job_loop_replay.sql pins the sources at the end of the replay.
-- Limit: the saving shrinks for a job that has those rows, because the readers then run.
-- Refuses a body it was not written from, including the job path and overlays the stage rules come from. A replay changes nothing.
-- Undo: supabase/sql/revert_20261224235000_work_order_list_row_states.sql
-- Contract: supabase/sql/test_work_order_list_row_states.sql

BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

DO $guard$
DECLARE r record; v_md5 text;
BEGIN
  SELECT md5(prosrc) INTO v_md5 FROM pg_proc WHERE oid = to_regprocedure('public.work_order_list_row(uuid,text[])');
  IF v_md5 IS NULL OR v_md5 NOT IN ('be184b75faebab841e1717d9e878af89', 'ba205229532ef746381302dc442968b6') THEN
    RAISE EXCEPTION 'public.work_order_list_row has a body this migration was not written from (md5 %)', coalesce(v_md5, 'missing');
  END IF;
  SELECT md5(prosrc) INTO v_md5 FROM pg_proc WHERE oid = to_regprocedure('public.work_order_job_path_states(uuid)');
  IF v_md5 IS NOT NULL AND v_md5 <> '7a47a931703882bbdfa760199ddca471' THEN
    RAISE EXCEPTION 'public.work_order_job_path_states has a body this migration was not written from (md5 %)', v_md5;
  END IF;
  -- The stage rules below are copied from these bodies. If one has changed, the copy must change first.
  FOR r IN SELECT * FROM (VALUES
    ('public.read_work_order_job_path(uuid)', '3f0239949820b9040ce01eb24eb20096'),
    ('public.read_work_order_resources(uuid)', '8668c3fa8b275da74006667f21fb33db'),
    ('public.work_order_quote_state(uuid)', '3b94e01297546ef9c1447f0b159b298c'),
    ('public.work_order_accepted_providers(uuid)', 'ce22c3969e38f98c46a743def2736389'),
    ('public.work_order_accepted_cosigners(uuid)', '85a7c608f0692b403ecdaa4bb4f6a7d2'),
    ('public.work_order_execution_evidence_overlay(uuid,jsonb)', '86bbdd83e40ff8677b7c75aa6f516f91'),
    ('public.work_order_execution_start_overlay(uuid,jsonb)', '8ae9e33fb9729b982e94bbf370665d27'),
    ('public.work_order_completion_overlay(uuid,jsonb)', 'cd429cda608f00c5a9471ebb3f04955f'),
    ('public.work_order_accounting_overlay(uuid,jsonb)', '63c1252a56c69dab6de63482663dffcf'),
    ('public.work_order_retained_testimony_overlay(uuid,text,jsonb)', '306db07203fe959268d737a362188cee')
  ) x(fn, md5) LOOP
    SELECT md5(prosrc) INTO v_md5 FROM pg_proc WHERE oid = to_regprocedure(r.fn);
    IF v_md5 IS DISTINCT FROM r.md5 THEN
      RAISE EXCEPTION '% has a body this migration was not written from (md5 %)', r.fn, coalesce(v_md5, 'missing');
    END IF;
  END LOOP;
END $guard$;

CREATE OR REPLACE FUNCTION public.work_order_job_path_states(p_work_order_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
AS $function$
-- Each stage's state, gaps and inconsistencies, exactly as read_work_order_job_path returns them, without the detail a list
-- does not show. The expressions are that function's own. A helper that only reports on its own table's rows is called only
-- when this job has such rows; its result for a job without them is written beside the check.
-- A change to read_work_order_job_path or its overlays needs the same change here: test_job_loop_replay.sql pins them.
DECLARE
  w public.work_orders%ROWTYPE;
  r jsonb := '{"requirements":[],"fulfillments":[],"specification_summaries":[]}'::jsonb;
  qs jsonb := '{"acceptance":{"state":"not_accepted"}}'::jsonb;
  n_ops integer; n_ops_req integer; n_ops_complete integer; n_ops_withdrawn integer; n_ops_stale integer;
  n_inspection integer; n_inspection_candidates integer; n_insp_jobs integer; n_insp_with_findings integer;
  n_parts integer; n_parts_linked integer; n_labor integer; conflicting integer;
  n_asg integer; n_asg_accept_clock integer; n_asg_unclocked_accept integer; n_asg_unclocked_complete integer;
  n_asg_started integer; n_payouts integer; n_offer_accepts integer; n_cosigns integer;
  n_providers integer := 0; n_cosigners integer := 0;
  n_events integer; n_hist integer; n_pay integer;
  scope_stated boolean; start_clock boolean; completion_clock boolean;
  acceptance_state text; approval_at timestamptz; quote_at timestamptz;
  intake jsonb; inspection jsonb; plan jsonb; terms jsonb; execution jsonb; completion jsonb; accounting jsonb;
BEGIN
  SELECT * INTO w FROM public.work_orders WHERE id=p_work_order_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Work order unavailable'; END IF;
  -- No requirement and no specification: every list in the resource reader is empty.
  IF EXISTS (SELECT 1 FROM public.work_order_resource_requirements WHERE work_order_id=w.id)
    OR EXISTS (SELECT 1 FROM public.work_order_resource_specifications WHERE work_order_id=w.id) THEN
    r := public.read_work_order_resources(w.id);
  END IF;

  scope_stated := COALESCE(NULLIF(btrim(w.scope_description),''),NULLIF(btrim(w.description),''),NULLIF(btrim(w.title),'')) IS NOT NULL;
  intake := jsonb_build_object('state',CASE WHEN w.vehicle_id IS NOT NULL AND scope_stated THEN 'recorded'
      WHEN w.vehicle_id IS NOT NULL OR scope_stated THEN 'partial' ELSE 'absent' END,
    'gaps',to_jsonb(array_remove(ARRAY[CASE WHEN w.vehicle_id IS NULL THEN 'no_vehicle' END,
      CASE WHEN NOT scope_stated THEN 'no_scope' END],NULL)),
    'inconsistencies','[]'::jsonb);

  SELECT count(*),count(*) FILTER (WHERE EXISTS (SELECT 1 FROM jsonb_array_elements(r->'fulfillments') f WHERE f->>'requirement_id'=q->>'id'))
    INTO n_inspection,n_inspection_candidates
    FROM jsonb_array_elements(r->'requirements') q WHERE q->>'requirement_kind'='inspection';
  -- Linked inspection jobs: this job when it is an inspection, otherwise its child inspections.
  SELECT count(*),count(*) FILTER (WHERE fr.n>0)
    INTO n_insp_jobs,n_insp_with_findings
    FROM public.work_orders x
    CROSS JOIN LATERAL (SELECT count(*) n FROM public.vehicle_observations o
      WHERE o.source_id=(SELECT s.id FROM public.observation_sources s WHERE s.slug='owner-input')
        AND o.source_identifier='inspection_findings:'||x.id::text AND o.kind::text='work_record' AND o.is_superseded IS FALSE
        AND o.vehicle_id IS NOT DISTINCT FROM x.vehicle_id AND o.extraction_method='inspection_findings_sign_v1') fr
    WHERE x.scope_category='inspection' AND ((w.scope_category='inspection' AND x.id=w.id)
      OR (w.scope_category IS DISTINCT FROM 'inspection' AND x.parent_work_order_id=w.id));
  inspection := jsonb_build_object('state',CASE WHEN n_insp_jobs>0 THEN CASE WHEN n_insp_with_findings>0 THEN 'recorded' ELSE 'partial' END
      WHEN n_inspection>0 THEN 'recorded' ELSE 'absent' END,
    'gaps',to_jsonb(array_remove(ARRAY[CASE WHEN n_inspection=0 AND n_insp_jobs=0 THEN 'no_inspection_requirement' END,
      CASE WHEN n_inspection>n_inspection_candidates THEN 'inspection_performer_unresolved' END,
      CASE WHEN n_insp_jobs>n_insp_with_findings THEN 'inspection_findings_pending' END],NULL)),
    'inconsistencies','[]'::jsonb);

  SELECT count(*),count(*) FILTER (WHERE li.status='complete'),
      count(*) FILTER (WHERE EXISTS (SELECT 1 FROM jsonb_array_elements(r->'requirements') q WHERE q->>'line_item_id'=li.id::text)),
      count(*) FILTER (WHERE li.source_observation_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.vehicle_observations o
        WHERE o.id=li.source_observation_id AND o.is_superseded IS FALSE AND o.vehicle_id IS NOT DISTINCT FROM w.vehicle_id)),
      count(*) FILTER (WHERE li.source_observation_id IS NOT NULL AND strpos(COALESCE(CASE li.basis_field
        WHEN 'description' THEN w.description ELSE w.scope_description END,''),li.basis_excerpt)=0)
    INTO n_ops,n_ops_complete,n_ops_req,n_ops_withdrawn,n_ops_stale
    FROM public.work_order_line_items li WHERE li.work_order_id=w.id;
  SELECT count(*),count(*) FILTER (WHERE job_op_code IS NOT NULL) INTO n_parts,n_parts_linked
    FROM public.work_order_parts WHERE work_order_id=w.id;
  SELECT count(*) INTO n_labor FROM public.work_order_labor WHERE work_order_id=w.id;
  SELECT count(*) INTO conflicting FROM jsonb_array_elements(r->'specification_summaries') s WHERE s->>'status'='conflicting_evidence';
  plan := jsonb_build_object('state',CASE WHEN n_ops+n_parts+n_labor=0 THEN 'absent' ELSE 'partial' END,
    'gaps',to_jsonb(array_remove(ARRAY[CASE WHEN n_ops=0 AND n_labor=0 THEN 'no_operations' END,
      CASE WHEN n_ops=0 AND n_labor>0 THEN 'operations_only_in_labor_rows' END,
      CASE WHEN n_ops>n_ops_req THEN 'operations_without_requirements' END,
      CASE WHEN n_parts>n_parts_linked THEN 'parts_without_operation_link' END,
      CASE WHEN conflicting>0 THEN 'conflicting_specification' END],NULL)),
    'inconsistencies',to_jsonb(array_remove(ARRAY[
      CASE WHEN n_ops_withdrawn>0 THEN 'operation_source_withdrawn' END,
      CASE WHEN n_ops_stale>0 THEN 'operation_excerpt_missing_from_scope' END],NULL)));

  SELECT count(*),count(*) FILTER (WHERE accepted_at IS NOT NULL),
      count(*) FILTER (WHERE status IN ('accepted','in_progress','completed') AND accepted_at IS NULL),
      count(*) FILTER (WHERE status='completed' AND completed_at IS NULL),
      count(*) FILTER (WHERE started_at IS NOT NULL),
      count(*) FILTER (WHERE actual_payout IS NOT NULL OR paid_at IS NOT NULL),
      count(*) FILTER (WHERE acceptance_observation_id IS NOT NULL),
      count(*) FILTER (WHERE cosign_observation_id IS NOT NULL)
    INTO n_asg,n_asg_accept_clock,n_asg_unclocked_accept,n_asg_unclocked_complete,n_asg_started,n_payouts,n_offer_accepts,n_cosigns
    FROM public.work_order_assignments WHERE work_order_id=w.id;
  -- An accept_offer row counts as an accept clock only while its acceptance is current, a cosigner term only while it is binding.
  -- Both readers return only assignments that carry the matching Sign.
  IF n_offer_accepts>0 THEN
    SELECT count(*) INTO n_providers
      FROM public.work_order_accepted_providers(w.id) ap JOIN public.work_order_resource_fulfillments fu ON fu.id=ap.offer_id;
  END IF;
  IF n_cosigns>0 THEN SELECT count(*) INTO n_cosigners FROM public.work_order_accepted_cosigners(w.id); END IF;
  n_asg_accept_clock := n_asg_accept_clock-(n_offer_accepts-n_providers)-(n_cosigns-n_cosigners);
  -- No quote: work_order_quote_state answers not_accepted and names no quote.
  IF EXISTS (SELECT 1 FROM public.work_order_quotes WHERE work_order_id=w.id) THEN qs := public.work_order_quote_state(w.id); END IF;
  acceptance_state := qs#>>'{acceptance,state}';
  approval_at := CASE WHEN acceptance_state='accepted' THEN (qs#>>'{acceptance,signed_at}')::timestamptz ELSE w.approved_at END;
  quote_at := COALESCE((qs#>>'{current_quote,observed_at}')::timestamptz,w.quoted_at);
  terms := jsonb_build_object('state',CASE WHEN approval_at IS NOT NULL OR n_asg_accept_clock>0 THEN 'recorded'
      WHEN quote_at IS NOT NULL OR w.estimated_total IS NOT NULL OR w.estimated_cost_cents IS NOT NULL OR n_asg>0 THEN 'partial'
      ELSE 'absent' END,
    'gaps',to_jsonb(array_remove(ARRAY[CASE WHEN approval_at IS NULL THEN 'no_approval_clock' END,
      CASE WHEN acceptance_state='withheld' THEN 'acceptance_withheld_'||(qs#>>'{acceptance,withheld_reason}') END,
      CASE WHEN qs#>>'{change_order,state}'='pending' THEN 'change_order_pending' END,CASE WHEN n_asg=0 THEN 'no_assignment' END,
      CASE WHEN n_offer_accepts>n_providers THEN 'provider_acceptance_withheld' END,
      CASE WHEN w.scheduled_start IS NULL OR w.scheduled_end IS NULL THEN 'no_schedule_window' END],NULL)),
    'inconsistencies',to_jsonb(array_remove(ARRAY[CASE WHEN n_asg_unclocked_accept>0 THEN 'assignment_accepted_status_without_clock' END],NULL)));

  SELECT count(*) INTO n_events FROM public.component_events WHERE work_order_id=w.id;
  start_clock := w.started_at IS NOT NULL OR w.actual_start IS NOT NULL;
  execution := jsonb_build_object('state',CASE WHEN start_clock OR n_events>0 THEN 'recorded'
      WHEN n_ops_complete>0 OR n_asg_started>0 THEN 'partial' ELSE 'absent' END,
    'gaps',to_jsonb(array_remove(ARRAY[CASE WHEN NOT start_clock THEN 'no_start_clock' END,
      CASE WHEN n_events=0 THEN 'no_operation_record' END],NULL)),
    'inconsistencies','[]'::jsonb);
  -- No start Sign and no attached photo: both overlays leave state and gaps as they are.
  IF EXISTS (SELECT 1 FROM public.work_order_work_starts WHERE work_order_id=w.id)
    OR EXISTS (SELECT 1 FROM public.work_order_evidence_attachments WHERE work_order_id=w.id) THEN
    execution := public.work_order_execution_start_overlay(w.id, public.work_order_execution_evidence_overlay(w.id, execution));
  END IF;

  SELECT count(*) INTO n_hist FROM public.work_order_status_history WHERE work_order_id=w.id;
  completion_clock := w.completed_at IS NOT NULL OR w.actual_end IS NOT NULL;
  completion := jsonb_build_object('state',CASE WHEN completion_clock THEN 'recorded'
      WHEN w.status IN ('completed','paid') THEN 'status_only' ELSE 'absent' END,
    'gaps',to_jsonb(array_remove(ARRAY[CASE WHEN n_hist=0 THEN 'no_status_history' END],NULL)),
    'inconsistencies',to_jsonb(array_remove(ARRAY[
      CASE WHEN w.status IN ('completed','paid') AND NOT completion_clock THEN 'done_status_without_completion_clock' END,
      CASE WHEN n_asg_unclocked_complete>0 THEN 'assignment_completed_status_without_clock' END],NULL)));
  IF EXISTS (SELECT 1 FROM public.work_order_completion_attestations WHERE work_order_id=w.id) THEN
    completion := public.work_order_completion_overlay(w.id, completion);
  ELSE
    -- No attestation: a clock alone is partial, and the attestation is the gap.
    completion := completion || jsonb_build_object('state',CASE WHEN completion_clock THEN 'partial' ELSE completion->>'state' END,
      'gaps',(completion->'gaps')||'["no_provider_completion_attestation"]'::jsonb);
  END IF;

  SELECT count(*) INTO n_pay FROM public.work_order_payments WHERE work_order_id=w.id;
  accounting := jsonb_build_object('state',CASE WHEN n_pay>0 THEN 'recorded' ELSE 'absent' END,
    'gaps',to_jsonb(array_remove(ARRAY[CASE WHEN n_pay=0 THEN 'no_payment_record' END,
      CASE WHEN n_asg>0 AND n_payouts=0 THEN 'no_payout_record' END],NULL)),
    'inconsistencies',to_jsonb(array_remove(ARRAY[
      CASE WHEN w.status='paid' AND n_pay=0 THEN 'paid_status_without_payment_record' END,
      CASE WHEN n_pay>0 AND w.vehicle_id IS NULL THEN 'payments_without_vehicle' END],NULL)));
  IF EXISTS (SELECT 1 FROM public.work_order_invoices WHERE work_order_id=w.id)
    OR EXISTS (SELECT 1 FROM public.work_order_payment_witnesses WHERE work_order_id=w.id)
    OR EXISTS (SELECT 1 FROM public.work_order_processor_payments WHERE work_order_id=w.id) THEN
    accounting := public.work_order_accounting_overlay(w.id, accounting);
  ELSE
    -- No invoice and no payment evidence: payment records alone are partial, and the invoice is the gap.
    accounting := accounting || jsonb_build_object('state',CASE WHEN n_pay>0 THEN 'partial' ELSE accounting->>'state' END,
      'gaps',(accounting->'gaps')||'["no_invoice"]'::jsonb);
  END IF;

  RETURN jsonb_build_object('work_order_id',w.id,'vehicle_id',w.vehicle_id,'as_of',statement_timestamp(),
    'stages',jsonb_build_object('intake',intake,'inspection',inspection,'plan',plan,'terms',terms,
      'execution',execution,'completion',completion,'accounting',accounting));
END $function$;

REVOKE ALL ON FUNCTION public.work_order_job_path_states(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.work_order_job_path_states(uuid) TO service_role;
COMMENT ON FUNCTION public.work_order_job_path_states(uuid) IS
  'State, gaps and inconsistencies of each job stage, equal to read_work_order_job_path, for job lists. Internal: the callers apply visibility.';

CREATE OR REPLACE FUNCTION public.work_order_list_row(p_work_order_id uuid, p_slots text[])
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
 SET "TimeZone" TO 'UTC'
AS $function$
  WITH x AS (SELECT public.job_reader_is_party(p_slots) AS party),
  y AS (SELECT x.party,
      public.work_order_job_path_for_viewer(public.work_order_job_path_states(p_work_order_id), x.party) AS p,
      public.work_order_open_header(p_work_order_id, x.party) AS h,
      public.work_order_retained_sources_for_viewer(p_work_order_id,auth.uid(),p_slots,NULL,3) AS retained
    FROM x),
  w AS (SELECT * FROM public.work_orders WHERE id = p_work_order_id),
  part_states AS (SELECT coalesce(status,'unstated') AS status, count(*) AS records
    FROM public.work_order_parts WHERE work_order_id=p_work_order_id GROUP BY 1),
  payments AS (SELECT count(*) AS records, sum(pm.amount) AS amount, max(pm.payment_date) AS last_on
    FROM public.work_order_payments pm, y
    WHERE pm.work_order_id=p_work_order_id AND y.party AND pm.status='completed')
  SELECT y.h || jsonb_build_object('work_order_id', p_work_order_id, 'vehicle_id', y.p->'vehicle_id',
    'title', y.h->'display_title', 'slots', to_jsonb(COALESCE(p_slots, '{}'::text[])), 'money_visible', y.party,
    'stage_states', (SELECT jsonb_object_agg(st.key, st.value->>'state') FROM jsonb_each(y.p->'stages') st),
    'first_gap', (SELECT jsonb_build_object('stage', o.stage, 'gap', y.p#>>ARRAY['stages', o.stage, 'gaps', '0'])
      FROM unnest(ARRAY['intake','inspection','plan','terms','execution','completion','accounting']) WITH ORDINALITY o(stage, n)
      WHERE jsonb_array_length(y.p#>ARRAY['stages', o.stage, 'gaps']) > 0 ORDER BY o.n LIMIT 1),
    'inconsistencies', (SELECT count(*) FROM jsonb_each(y.p->'stages') st, jsonb_array_elements(st.value->'inconsistencies')),
    'retained_work', y.retained,
    -- Other callers include the public vehicle job list. Operational context is
    -- for an authenticated viewer with an existing slot, not a new public read.
    'workload', CASE WHEN auth.uid() IS NOT NULL AND coalesce(cardinality(p_slots),0)>0 THEN jsonb_build_object(
      'recorded_status', w.status,
      -- A paid/billed date is not physical completion. An outstanding current
      -- delivery report also remains visible when a legacy status disagrees.
      'disposition', CASE
        WHEN jsonb_array_length(coalesce(y.retained->'responsibility_reports','[]'::jsonb))>0 THEN 'current'
        WHEN w.status IN ('completed','cancelled') THEN 'history' ELSE 'current' END,
      'completed_at', CASE WHEN w.status='completed' THEN w.completed_at END,
      'updated_at', w.updated_at,
      'schedule', jsonb_build_object('start',w.scheduled_start,'end',w.scheduled_end),
      'client', CASE WHEN y.party THEN coalesce(nullif(btrim(w.customer_name),''),
        (SELECT coalesce(nullif(btrim(p.full_name),''),p.username) FROM public.profiles p WHERE p.id=w.customer_id)) END,
      'organization', (SELECT jsonb_build_object('id',o.id,'name',coalesce(o.business_name,o.name))
        FROM public.organizations o WHERE o.id=w.organization_id AND (o.is_public IS TRUE OR y.party)),
      'provider', public.platform_actor_label(w.lead_actor_id),
      'money', CASE WHEN y.party THEN jsonb_build_object(
        'visibility','party','currency',w.currency,
        'estimate',w.estimated_total,'estimate_at',w.quoted_at,
        'received',CASE WHEN payments.records>0 THEN payments.amount END,
        'payment_records',payments.records,'last_payment_on',payments.last_on,
        'payment_basis','completed work_order_payments records; not combined with invoice witnesses',
        'estimate_basis','work_orders.estimated_total; recorded estimate, not an accepted quote',
        'balance',NULL)
        ELSE jsonb_build_object('visibility','withheld') END,
      'time', jsonb_build_object('estimated_hours',w.estimated_hours,'recorded_hours',w.actual_hours,
        'remaining_hours',NULL,'basis','work_orders estimated_hours and actual_hours; not inferred from photo span or billing'),
      'parts',jsonb_build_object('records',(SELECT coalesce(sum(records),0) FROM part_states),
        'states',(SELECT coalesce(jsonb_object_agg(status,records),'{}'::jsonb) FROM part_states),
        'basis','work_order_parts recorded status; quoted does not establish availability or readiness'),
      'source',jsonb_build_object('table','work_orders','record_id',w.id,'as_of',w.updated_at)) END,
    'as_of', y.p->'as_of')
  FROM y CROSS JOIN w CROSS JOIN payments
$function$;

COMMIT;

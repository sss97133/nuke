-- Undoes 20261231064500_paper_figures_stay_with_the_car.sql: the policy, the line in get_field_provenance, the writer, the three helpers, the watch lines and the daily
-- count go. What retire_paper_figures took off cars stays in superseded_rows (reason and source name the call); it goes back from there, by a reviewed migration.
-- Undo it with its functions: link-document-entities, deal-jacket-pipeline and forensic-deal-jacket keep only a pointer on the car. Safe to run twice.
SET lock_timeout = '3s';
SET statement_timeout = '60s';

-- Before the first change: whatever else asks the helpers has to go first (a function by its text; a policy, a view or an index by what it depends on), and the reader
-- has to carry the two lines as they were added. Kept for the end: the hash the reader's copy is recorded with, if it is the live one now.
DO $guard$
DECLARE
  v_who text;
  v_def text := pg_get_functiondef('public.get_field_provenance(uuid,text)'::regprocedure);
BEGIN
  SELECT string_agg(w.who, ', ') INTO v_who FROM (
    SELECT p.oid::regprocedure::text FROM pg_proc p
     WHERE p.prosrc ~ 'paper_evidence_kinds|describes_the_car|amount_said' AND p.oid <> 'public.get_field_provenance(uuid,text)'::regprocedure AND p.proname <> 'retire_paper_figures'
    UNION
    SELECT pg_describe_object(d.classid, d.objid, d.objsubid) FROM pg_depend d JOIN pg_proc h ON h.oid = d.refobjid
     WHERE d.refclassid = 'pg_proc'::regclass AND h.pronamespace = 'viewer_text'::regnamespace AND h.proname IN ('paper_evidence_kinds', 'describes_the_car', 'amount_said')
       AND NOT (d.classid = 'pg_policy'::regclass AND d.objid = (SELECT o.oid FROM pg_policy o WHERE o.polname = 'field_evidence_paper_read' AND o.polrelid = 'public.field_evidence'::regclass))) w (who);
  IF v_who IS NOT NULL THEN RAISE EXCEPTION 'paper_figures undo: still asked by %', v_who; END IF;
  IF position('paper_figures_v1' IN v_def) > 0 AND position(E'      -- paper_figures_v1: field_evidence_paper_read, the table''s own rule, likewise.\n'
    || E'      and ((select privileged from viewer) or viewer_text.describes_the_car(fe.field_name) or coalesce(fe.source_type,'''') <> all ((select viewer_text.paper_evidence_kinds())::text[]))\n' IN v_def) = 0 THEN
    RAISE EXCEPTION 'paper_figures undo: get_field_provenance no longer carries the two lines as they were added';
  END IF;
  PERFORM set_config('paper_figures.agreed', '', false);
  IF to_regclass('public.private_row_policy_copies') IS NOT NULL THEN
    PERFORM set_config('paper_figures.agreed', c.recorded_hash, false) FROM public.private_row_policy_copies c, LATERAL public.private_row_policy_hash(c.relation, c.policy_filter) h
      WHERE c.reader = 'get_field_provenance(uuid,text)' AND c.relation = 'field_evidence' AND c.policy_filter = $q$p.cmd IN ('SELECT', 'ALL')$q$ AND c.active AND h.policy_hash = c.recorded_hash;
  END IF;
END $guard$;

-- The policy, the reader's lines and the copy's hash go together: broken off between them, a second run would find a copy that agrees with no rules and leave it ringing.
-- Only a copy that agreed with the live rules before is moved to them; one that did not goes on ringing.
DO $together$
DECLARE
  v_try int := 0;
  v_def text := pg_get_functiondef('public.get_field_provenance(uuid,text)'::regprocedure);
  c_added text := E'      -- paper_figures_v1: field_evidence_paper_read, the table''s own rule, likewise.\n'
    || E'      and ((select privileged from viewer) or viewer_text.describes_the_car(fe.field_name) or coalesce(fe.source_type,'''') <> all ((select viewer_text.paper_evidence_kinds())::text[]))\n';
BEGIN
  LOOP
    BEGIN
      v_try := v_try + 1;
      DROP POLICY IF EXISTS field_evidence_paper_read ON public.field_evidence;
      EXIT;
    EXCEPTION WHEN lock_not_available THEN
      IF v_try >= 10 THEN RAISE; END IF;
      PERFORM pg_sleep(1);
    END;
  END LOOP;
  IF position(c_added IN v_def) > 0 THEN EXECUTE replace(v_def, c_added, ''); END IF;
  IF to_regclass('public.private_row_policy_copies') IS NULL THEN RETURN; END IF;
  UPDATE public.private_row_policy_copies c
     SET recorded_hash = h.policy_hash, recorded_at = now(), note = replace(c.note, ' | 20261231064500 adds field_evidence_paper_read', '')
    FROM public.private_row_policy_hash('field_evidence', $q$p.cmd IN ('SELECT', 'ALL')$q$) h
   WHERE c.reader = 'get_field_provenance(uuid,text)' AND c.relation = 'field_evidence' AND c.policy_filter = $q$p.cmd IN ('SELECT', 'ALL')$q$ AND c.active
     AND c.recorded_hash = current_setting('paper_figures.agreed', true) AND c.recorded_hash <> h.policy_hash AND position(' | 20261231064500 adds field_evidence_paper_read' IN c.note) > 0;
END $together$;

DELETE FROM public.private_row_probes WHERE owner_lane = 'dealer-papers';
DELETE FROM public.done_check_runs WHERE key = 'paper-figures-patch-in-place';
DELETE FROM public.done_checks WHERE key = 'paper-figures-patch-in-place';
DROP FUNCTION IF EXISTS public.retire_paper_figures(uuid[], jsonb, text, text, boolean);
DROP FUNCTION IF EXISTS viewer_text.paper_evidence_kinds();
DROP FUNCTION IF EXISTS viewer_text.describes_the_car(text);
DROP FUNCTION IF EXISTS viewer_text.amount_said(text);

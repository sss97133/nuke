-- Reverse 20261230031500_contact_withheld_rows: the policies, the trigger and the list go, the two readers take their earlier text
-- again, and their rows in private_row_policy_copies record the policies that are left. No observation or evidence row changes.
-- The list holds ids only; contact_withheld_scan rebuilds it after the file is applied again.
SET statement_timeout = '60s';
SET lock_timeout = '5s';
DROP POLICY IF EXISTS vo_contact_withheld_read ON public.vehicle_observations;
DROP POLICY IF EXISTS field_evidence_contact_read ON public.field_evidence;
DROP POLICY IF EXISTS extraction_metadata_contact_read ON public.extraction_metadata;
DROP TRIGGER IF EXISTS trg_listing_contact_withheld ON public.vehicle_observations;

DO $readers$
DECLARE
  r record; v_def text; v_new text;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.get_field_provenance(uuid,text)', 'contact_withheld_rows_v1',
     $t$      -- contact_withheld_rows_v1 (20261230031500): vo_contact_withheld_read hides a listed row from a caller not tied to the
      -- vehicle; a claim drawn from a listed row goes with it.
      and ((select privileged from viewer)
        or not exists (select 1 from public.contact_withheld_rows w
                        where w.relation = 'vehicle_observations' and w.row_id in (o.id, a.id)))
$t$),
    ('public.get_field_provenance(uuid,text)', 'field_evidence_contact_v1',
     $t$      -- field_evidence_contact_v1 (20261230031500): field_evidence_contact_read hides a label that holds a contact likewise.
      and ((select privileged from viewer) or not viewer_text.label_holds_contact(fe.field_name, fe.proposed_value))
$t$),
    ('public.retained_projection_verdicts_for(uuid[])', 'contact_withheld_rows_v1',
     $t$     -- contact_withheld_rows_v1 (20261230031500): vo_contact_withheld_read hides a listed row from anon: neither the source p
     -- nor the projection o may be listed
     AND NOT EXISTS (SELECT 1 FROM public.contact_withheld_rows w
                      WHERE w.relation = 'vehicle_observations' AND w.row_id IN (p.id, o.id))
$t$)) x(reader, marker, term) LOOP
    v_def := pg_get_functiondef(r.reader::regprocedure);
    CONTINUE WHEN position(r.marker IN v_def) = 0;
    v_new := replace(v_def, r.term, '');
    IF position(r.marker IN v_new) > 0 THEN RAISE EXCEPTION '%: the % term is not the text this file expects', r.reader, r.marker; END IF;
    EXECUTE v_new;
  END LOOP;
END $readers$;

DO $copies$
BEGIN
  IF to_regclass('public.private_row_policy_copies') IS NULL THEN RETURN; END IF;
  UPDATE public.private_row_policy_copies c
     SET recorded_hash = h.policy_hash, recorded_at = now(), note = c.note || ' | 20261230031500 undone'
    FROM (VALUES ('vehicle_observations'), ('field_evidence')) r(rel), LATERAL public.private_row_policy_hash(r.rel, $q$p.cmd IN ('SELECT', 'ALL')$q$) h
   WHERE c.relation = r.rel AND c.policy_filter = $q$p.cmd IN ('SELECT', 'ALL')$q$ AND c.active AND c.recorded_hash <> h.policy_hash
     AND c.reader IN ('get_field_provenance(uuid,text)', 'retained_projection_verdicts_for(uuid[])');
END $copies$;

DROP FUNCTION IF EXISTS public.contact_withheld_scan(uuid[]);
DROP FUNCTION IF EXISTS public.trg_listing_contact_withheld();
DROP FUNCTION IF EXISTS public.listing_labels_hold_contact(jsonb, jsonb);
DROP FUNCTION IF EXISTS viewer_text.contact_withheld(text, uuid);
DROP FUNCTION IF EXISTS viewer_text.label_holds_contact(text, text);
DROP FUNCTION IF EXISTS public.listing_label_keys();
DROP TABLE IF EXISTS public.contact_withheld_rows;
RESET lock_timeout;
RESET statement_timeout;

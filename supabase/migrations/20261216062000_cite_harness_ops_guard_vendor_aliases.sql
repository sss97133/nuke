-- Cite three reference tables whose rows are defined by committed migrations, and enforce them.
-- harness_model_rules (20 rows), ops_session_guard_rule (5) and supply_vendor_aliases (37) had no citation column.
-- Every row's literal is in the migration that inserted it; the citation is that file at the commit that added it.
-- Writers that add rows later are updated so they keep citing: vendor_organization_proposals_fold cites the proposal.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '50s';

-- 1. harness_model_rules. Definitions are immutable (harness_model_rules_immutable); the trigger is paused only for this backfill.
ALTER TABLE public.harness_model_rules ADD COLUMN IF NOT EXISTS citation text;
ALTER TABLE public.harness_model_rules DISABLE TRIGGER harness_model_rules_immutable;
UPDATE public.harness_model_rules h SET citation = m.c || ': harness check ' || h.rule_key || ' version ' || h.version || ' is defined in its INSERT'
  FROM (VALUES
    ('circuit_segments','1','supabase/migrations/20261125233922_harness_model_evaluation_loop.sql@e469dd405'),
    ('segment_links','1','supabase/migrations/20261125233922_harness_model_evaluation_loop.sql@e469dd405'),
    ('segment_specification','1','supabase/migrations/20261125233922_harness_model_evaluation_loop.sql@e469dd405'),
    ('wire_stock_key','1','supabase/migrations/20261125233922_harness_model_evaluation_loop.sql@e469dd405'),
    ('material_source_status','1','supabase/migrations/20261125233922_harness_model_evaluation_loop.sql@e469dd405'),
    ('new_wire_demand','1','supabase/migrations/20261125233922_harness_model_evaluation_loop.sql@e469dd405'),
    ('planned_wire_amount','1','supabase/migrations/20261125233922_harness_model_evaluation_loop.sql@e469dd405'),
    ('termination_cavity_key','1','supabase/migrations/20261125233922_harness_model_evaluation_loop.sql@e469dd405'),
    ('terminal_catalog_key','1','supabase/migrations/20261125233922_harness_model_evaluation_loop.sql@e469dd405'),
    ('seal_catalog_key','1','supabase/migrations/20261125233922_harness_model_evaluation_loop.sql@e469dd405'),
    ('tool_catalog_key','1','supabase/migrations/20261125233922_harness_model_evaluation_loop.sql@e469dd405'),
    ('engineering_coverage','1','supabase/migrations/20261125233922_harness_model_evaluation_loop.sql@e469dd405'),
    ('new_wire_demand','2','supabase/migrations/20261126021500_harness_manual_sheets.sql@ad09f3e41'),
    ('segment_links','3','supabase/migrations/20261126061300_harness_contact_end_accounting.sql@2b3457a2b'),
    ('termination_cavity_key','2','supabase/migrations/20261126061300_harness_contact_end_accounting.sql@2b3457a2b'),
    ('circuit_segments','2','supabase/migrations/20261126061300_harness_contact_end_accounting.sql@2b3457a2b'),
    ('component_source_status','1','supabase/migrations/20261126062400_harness_component_requirements.sql@42c9138ac'),
    ('component_part_assignment','1','supabase/migrations/20261126062400_harness_component_requirements.sql@42c9138ac'),
    ('component_quantity_basis','1','supabase/migrations/20261126062400_harness_component_requirements.sql@42c9138ac'),
    ('segment_plan_agreement','1','supabase/migrations/20261126231500_harness_recorded_plan_agreement.sql@1a73dff0d')
  ) AS m(rule_key, version, c)
 WHERE h.rule_key = m.rule_key AND h.version = m.version AND h.citation IS NULL;
ALTER TABLE public.harness_model_rules ENABLE TRIGGER harness_model_rules_immutable;
COMMENT ON COLUMN public.harness_model_rules.citation IS 'Rule 3. path@commit of the migration whose INSERT defines this rule version.';

-- 2. ops_session_guard_rule: all five rows are the VALUES list of its migration.
ALTER TABLE public.ops_session_guard_rule ADD COLUMN IF NOT EXISTS citation text;
UPDATE public.ops_session_guard_rule SET citation = 'supabase/migrations/20261213162300_ops_session_guard.sql@352c21ca1: rule for application_name ' || application_name || ' is defined in its INSERT'
 WHERE citation IS NULL AND application_name IN ('agent_read','repo_q','pg_cron','supabase_deploy','*');
COMMENT ON COLUMN public.ops_session_guard_rule.citation IS 'Rule 3. path@commit of the migration whose INSERT defines this rule.';

-- 3. supply_vendor_aliases: receipt spellings mapped to a vendor, as the migrations list them.
ALTER TABLE public.supply_vendor_aliases ADD COLUMN IF NOT EXISTS citation text;
UPDATE public.supply_vendor_aliases SET citation = 'supabase/migrations/20261111090000_day_documents_vendor_page_install.sql@6b57a02b3: alias classic industries is defined in its INSERT'
 WHERE citation IS NULL AND alias_key = 'classic industries';
UPDATE public.supply_vendor_aliases SET citation = 'supabase/migrations/20261020050000_organization_supply_from_receipts.sql@c956b0207: alias ' || alias_key || ' -> ' || vendor_slug || ' is defined in its INSERT'
 WHERE citation IS NULL AND alias_key IN ('american polishing & plating','auto zone','autozone','carquest','carquest auto parts','champion cooling systems','cj pony parts inc','cti industrial supply','davis off road','ecklers','ernie''s upholstery','george''s tire & auto repair','harbor freight','harbor freight tools','holley','holley performance products inc','km racing','lesa''s auto body supplies inc','lmc truck','lowe''s','offroad design','o''reilly','o reilly auto parts','o''reilly auto parts','reilly auto parts','reilly parts','rockauto','sms auto fabrics','snap on tools order','speedway motors','summit racing','toms offroad','toms offroad inc','tuckers classic auto parts','wild horses 4x4','wild horses inc');
COMMENT ON COLUMN public.supply_vendor_aliases.citation IS 'Rule 3. path@commit of the migration whose INSERT defines this alias, or the vendor_organization_proposals row that promoted it.';

-- The fold promotes a proposal into an alias; the proposal is the row's source.
CREATE OR REPLACE FUNCTION public.vendor_organization_proposals_fold(p_run text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE
  v_run text := coalesce(p_run, 'vendor-organization-proposals:' || to_char(clock_timestamp() AT TIME ZONE 'UTC', 'YYYYMMDD"T"HH24MISS"Z"'));
  v_retired int; v_added int; v_promoted int := 0; p record; v_slug text;
BEGIN
  IF NOT pg_try_advisory_xact_lock(hashtext('vendor_organization_proposals_fold')) THEN
    RETURN jsonb_build_object('run', v_run, 'skipped', 'another fold holds the lock');
  END IF;
  CREATE TEMP TABLE IF NOT EXISTS _vop_due (vendor_key text, vendor_slug text, organization_id uuid, witness_kinds text[], candidates int,
    receipts int, linked_receipts int, proposed_supply_kinds text[], state text) ON COMMIT DROP;
  TRUNCATE _vop_due;
  INSERT INTO _vop_due SELECT * FROM public.vendor_organization_proposals_due();

  -- a live row stays while its content is unchanged; a promoted row stays while its organisation is still the key's
  UPDATE public.vendor_organization_proposals x SET retired_at = now()
   WHERE x.retired_at IS NULL
     AND NOT EXISTS (SELECT 1 FROM _vop_due d
                      WHERE d.vendor_key = x.vendor_key AND d.organization_id IS NOT DISTINCT FROM x.organization_id
                        AND d.vendor_slug IS NOT DISTINCT FROM x.vendor_slug AND d.witness_kinds = x.witness_kinds
                        AND d.candidates = x.candidates AND d.proposed_supply_kinds IS NOT DISTINCT FROM x.proposed_supply_kinds
                        AND (d.state = x.state OR (x.state = 'promoted' AND d.state = 'ready')))
     AND NOT (x.state = 'promoted' AND EXISTS (SELECT 1 FROM public.supply_vendor_aliases a JOIN public.supply_vendors v ON v.vendor_slug = a.vendor_slug
                                                WHERE a.alias_key = x.vendor_key AND v.organization_id = x.organization_id));
  GET DIAGNOSTICS v_retired = ROW_COUNT;

  INSERT INTO public.vendor_organization_proposals (vendor_key, vendor_slug, organization_id, witness_kinds, candidates, receipts,
         linked_receipts, proposed_supply_kinds, state, run_id)
  SELECT d.vendor_key, d.vendor_slug, d.organization_id, d.witness_kinds, d.candidates, d.receipts, d.linked_receipts,
         d.proposed_supply_kinds, d.state, v_run
    FROM _vop_due d
   WHERE NOT EXISTS (SELECT 1 FROM public.vendor_organization_proposals x
                      WHERE x.retired_at IS NULL AND x.vendor_key = d.vendor_key
                        AND coalesce(x.organization_id, '00000000-0000-0000-0000-000000000000'::uuid)
                          = coalesce(d.organization_id, '00000000-0000-0000-0000-000000000000'::uuid));
  GET DIAGNOSTICS v_added = ROW_COUNT;

  -- promotion through the register only; its triggers carry the organisation to the receipts
  FOR p IN SELECT x.* FROM public.vendor_organization_proposals x WHERE x.retired_at IS NULL AND x.state = 'ready' ORDER BY x.id LOOP
    IF p.vendor_slug IS NOT NULL THEN
      UPDATE public.supply_vendors v
         SET decision = 'existing_organization', organization_id = p.organization_id,
             basis = v.basis || '; organisation from vendor_organization_proposals ' || p.id || ' (' || array_to_string(p.witness_kinds, '+') || ')'
       WHERE v.vendor_slug = p.vendor_slug AND v.decision = 'gap_no_stable_identifier';
    ELSE
      v_slug := 'vop_' || btrim(regexp_replace(p.vendor_key, '[^a-z0-9]+', '_', 'g'), '_');
      INSERT INTO public.supply_vendors (vendor_slug, business_name, decision, organization_id, domain, supply_kinds, basis, reviewed_at)
      SELECT v_slug, coalesce(nullif(btrim(o.business_name), ''), o.name), 'existing_organization', o.id, NULL, p.proposed_supply_kinds,
             'vendor_organization_proposals ' || p.id || ' (' || array_to_string(p.witness_kinds, '+') || '); ' || p.receipts || ' receipts',
             current_date
        FROM public.organizations o WHERE o.id = p.organization_id
      ON CONFLICT (vendor_slug) DO NOTHING;
      INSERT INTO public.supply_vendor_aliases (alias_key, vendor_slug, citation)
      SELECT p.vendor_key, v_slug, 'vendor_organization_proposals ' || p.id || ': alias promoted by vendor_organization_proposals_fold (' || array_to_string(p.witness_kinds, '+') || ')'
        WHERE EXISTS (SELECT 1 FROM public.supply_vendors v WHERE v.vendor_slug = v_slug AND v.organization_id = p.organization_id)
      ON CONFLICT (alias_key) DO NOTHING;
    END IF;
    IF EXISTS (SELECT 1 FROM public.supply_vendor_aliases a JOIN public.supply_vendors v ON v.vendor_slug = a.vendor_slug
                WHERE a.alias_key = p.vendor_key AND v.organization_id = p.organization_id) THEN
      UPDATE public.vendor_organization_proposals SET state = 'promoted' WHERE id = p.id;
      v_promoted := v_promoted + 1;
    END IF;
  END LOOP;

  RETURN jsonb_build_object('run', v_run, 'added', v_added, 'retired', v_retired, 'promoted', v_promoted,
    'live', (SELECT jsonb_object_agg(state, n) FROM (SELECT state, count(*) n FROM public.vendor_organization_proposals
                                                     WHERE retired_at IS NULL GROUP BY 1) s));
END
$function$;

DO $$
DECLARE n int;
BEGIN
  SELECT count(*) INTO n FROM public.harness_model_rules WHERE citation IS NULL;     IF n <> 0 THEN RAISE EXCEPTION 'harness_model_rules: % uncited', n; END IF;
  SELECT count(*) INTO n FROM public.ops_session_guard_rule WHERE citation IS NULL;  IF n <> 0 THEN RAISE EXCEPTION 'ops_session_guard_rule: % uncited', n; END IF;
  SELECT count(*) INTO n FROM public.supply_vendor_aliases WHERE citation IS NULL;   IF n <> 0 THEN RAISE EXCEPTION 'supply_vendor_aliases: % uncited', n; END IF;
  IF (SELECT tgenabled FROM pg_trigger WHERE tgname = 'harness_model_rules_immutable') <> 'O' THEN RAISE EXCEPTION 'harness_model_rules_immutable not enabled'; END IF;
END $$;

SELECT public.register_reference_table('harness_model_rules', 'enforced', 'policy', 'citation',
  'every rule version cites the migration whose INSERT defines it');
SELECT public.register_reference_table('ops_session_guard_rule', 'enforced', 'policy', 'citation',
  'every rule cites supabase/migrations/20261213162300_ops_session_guard.sql, whose INSERT defines it');
SELECT public.register_reference_table('supply_vendor_aliases', 'enforced', 'mapping', 'citation',
  'every alias cites the migration whose INSERT defines it; vendor_organization_proposals_fold cites the proposal it promotes');

DO $$ DECLARE v text; BEGIN
  SELECT string_agg(table_name || ': ' || problem, '; ') INTO v FROM public.reference_table_registry_violations();
  IF v IS NOT NULL THEN RAISE EXCEPTION 'registry violations: %', v; END IF;
END $$;

COMMIT;

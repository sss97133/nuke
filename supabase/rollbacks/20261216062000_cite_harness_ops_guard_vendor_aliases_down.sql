-- Rollback of 20261216062000_cite_harness_ops_guard_vendor_aliases.sql
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '50s';

DO $$ DECLARE t text; c text; BEGIN
  FOREACH t IN ARRAY ARRAY['harness_model_rules','ops_session_guard_rule','supply_vendor_aliases'] LOOP
    FOR c IN SELECT conname FROM pg_constraint WHERE conrelid = format('public.%I', t)::regclass AND contype = 'c'
              AND pg_get_constraintdef(oid) ~ 'length\(btrim\(citation\)\)' LOOP
      EXECUTE format('ALTER TABLE public.%I DROP CONSTRAINT %I', t, c);
    END LOOP;
  END LOOP;
END $$;

ALTER TABLE public.harness_model_rules DISABLE TRIGGER harness_model_rules_immutable;
ALTER TABLE public.harness_model_rules DROP COLUMN IF EXISTS citation;
ALTER TABLE public.harness_model_rules ENABLE TRIGGER harness_model_rules_immutable;
ALTER TABLE public.ops_session_guard_rule DROP COLUMN IF EXISTS citation;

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
      INSERT INTO public.supply_vendor_aliases (alias_key, vendor_slug)
      SELECT p.vendor_key, v_slug WHERE EXISTS (SELECT 1 FROM public.supply_vendors v WHERE v.vendor_slug = v_slug AND v.organization_id = p.organization_id)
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

ALTER TABLE public.supply_vendor_aliases DROP COLUMN IF EXISTS citation;

UPDATE public.reference_table_registry
   SET status = 'debt', citation_column = NULL, set_not_null = false, grandfathered = true,
       reason = 'no citation column; rows rest only on the migration or code that seeded them. Add a NOT NULL citation column, backfill it from a real source, then register as enforced'
 WHERE table_name IN ('harness_model_rules','ops_session_guard_rule','supply_vendor_aliases');

COMMIT;

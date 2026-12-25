-- get_effective_org_config(uuid): read the stored signals, never compute them, and return no receipt amounts.
--
-- The organization page calls it for every visitor. It runs as its caller, and when an organization had no explicit
-- settings and nothing stored, it called the owner-run writer analyze_organization_data_signals, which scans the
-- organization and updates its row. That call is why the writer had to stay open to anon (20260927170000,
-- 20261014031500, 20261121113427). It also passed on receipts.avg_value and receipts.total_investment, the average and
-- the sum of the organization's receipts. No web, phone, edge or script code reads either from this result.
--
-- Now: stored signals only, STABLE (a statement that writes is refused), both amounts removed for every caller;
-- receipts.total, a count, stays because the page's Work Orders tab shows it.
-- With nothing stored the page gets the existing default: source 'default', type 'unknown', focus 'mixed', no
-- data_signals. On 2026-12-24 that is 52 of 5,774 organizations, 1 of them public. The receipts and timeline triggers
-- still fill the signals.
-- Privileges are unchanged. Contract: supabase/sql/test_org_signals_writer_gate.sql
-- Undo: supabase/rollbacks/20261224235821_org_config_reads_stored_signals_down.sql (after undoing 20261224235822)
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

DO $guard$
DECLARE live text := (SELECT md5(prosrc) FROM pg_proc WHERE oid = to_regprocedure('public.get_effective_org_config(uuid)'));
BEGIN
  IF live IS DISTINCT FROM '0e6044db4434919d3191a6dfc2ad9f70' AND live IS DISTINCT FROM '09dbffc3c33209cada8ee89966113273' THEN
    RAISE EXCEPTION 'org_config_reads_stored: get_effective_org_config md5 is %, expected 0e6044db4434919d3191a6dfc2ad9f70; rebase on the live body', live;
  END IF;
END $guard$;

CREATE OR REPLACE FUNCTION public.get_effective_org_config(p_organization_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
  v_org RECORD;
  v_explicit_type TEXT;
  v_explicit_specializations TEXT[];
  v_data_signals JSONB;
  v_final_config JSONB;
BEGIN
  -- Get org with all relevant fields
  SELECT 
    business_type,
    specializations,
    services_offered,
    ui_config,
    data_signals
  INTO v_org
  FROM businesses
  WHERE id = p_organization_id;
  
  IF NOT FOUND THEN
    RETURN jsonb_build_object('error', 'Organization not found');
  END IF;
  
  -- Priority 1: Explicit UI config (user manually set)
  IF v_org.ui_config IS NOT NULL AND v_org.ui_config != '{}'::jsonb THEN
    RETURN jsonb_build_object(
      'source', 'explicit_ui_config',
      'config', v_org.ui_config,
      'respect_explicit', true,
      'effective_type', v_org.ui_config->>'type',
      'effective_primary_focus', v_org.ui_config->>'primary_focus'
    );
  END IF;
  
  -- Priority 2: Explicit business_type/specializations
  v_explicit_type := v_org.business_type;
  v_explicit_specializations := COALESCE(v_org.specializations, ARRAY[]::TEXT[]);
  
  IF v_explicit_type IS NOT NULL AND v_explicit_type != 'other' THEN
    -- Infer UI config from explicit business type
    v_final_config := jsonb_build_object(
      'type', v_explicit_type,
      'primary_focus', CASE
        WHEN v_explicit_type IN ('body_shop', 'garage', 'restoration_shop', 'performance_shop') THEN 'service'
        WHEN v_explicit_type = 'dealership' THEN 'inventory'
        WHEN v_explicit_type = 'auction_house' THEN 'auctions'
        ELSE 'mixed'
      END,
      'specializations', to_jsonb(v_explicit_specializations)
    );
    
    RETURN jsonb_build_object(
      'source', 'explicit_business_type',
      'config', v_final_config,
      'respect_explicit', true,
      'effective_type', v_explicit_type,
      'effective_primary_focus', v_final_config->>'primary_focus'
    );
  END IF;
  
  -- Priority 3: Data-driven (only if no explicit settings)
  -- org_config_reads_stored_v1: stored signals only. When nothing is stored the default below answers; this function
  -- never computes or writes them. The receipt sums are private amounts and leave here for no caller; the count stays.
  v_data_signals := COALESCE(v_org.data_signals, '{}'::jsonb) #- '{receipts,avg_value}' #- '{receipts,total_investment}';

  IF v_data_signals != '{}'::jsonb AND v_data_signals->>'inferred_type' IS NOT NULL THEN
    v_final_config := jsonb_build_object(
      'type', v_data_signals->>'inferred_type',
      'primary_focus', v_data_signals->>'primary_focus',
      'confidence', (v_data_signals->>'confidence')::NUMERIC
    );
    
    RETURN jsonb_build_object(
      'source', 'data_driven',
      'config', v_final_config,
      'respect_explicit', false,
      'effective_type', v_data_signals->>'inferred_type',
      'effective_primary_focus', v_data_signals->>'primary_focus',
      'data_signals', v_data_signals
    );
  END IF;
  
  -- Fallback: Default config
  RETURN jsonb_build_object(
    'source', 'default',
    'config', jsonb_build_object(
      'type', 'unknown',
      'primary_focus', 'mixed'
    ),
    'respect_explicit', false,
    'effective_type', 'unknown',
    'effective_primary_focus', 'mixed'
  );
END;
$function$;

COMMIT;

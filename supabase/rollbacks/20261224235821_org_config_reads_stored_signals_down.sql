-- Undo 20261224235821: puts back the body read from production on 2026-12-24. Run 20261224235822's undo first, or a
-- visitor's call fails on the revoked writer.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

DO $order$ BEGIN
  IF NOT has_function_privilege('anon', 'public.analyze_organization_data_signals(uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'undo 20261224235822 first: the old body calls the writer as the visitor';
  END IF;
END $order$;

DO $guard$
DECLARE live text := (SELECT md5(prosrc) FROM pg_proc WHERE oid = to_regprocedure('public.get_effective_org_config(uuid)'));
BEGIN
  IF live IS DISTINCT FROM '09dbffc3c33209cada8ee89966113273' AND live IS DISTINCT FROM '0e6044db4434919d3191a6dfc2ad9f70' THEN
    RAISE EXCEPTION 'org_config_reads_stored_down: get_effective_org_config md5 is %, expected 09dbffc3c33209cada8ee89966113273; rebase on the live body', live;
  END IF;
END $guard$;

CREATE OR REPLACE FUNCTION public.get_effective_org_config(p_organization_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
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
  v_data_signals := COALESCE(v_org.data_signals, '{}'::jsonb);
  
  -- If no data signals, analyze now
  IF v_data_signals = '{}'::jsonb OR v_data_signals IS NULL THEN
    v_data_signals := analyze_organization_data_signals(p_organization_id);
  END IF;
  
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

-- nuke_estimate_current(vehicle_id): the active pricing model's estimate for one vehicle (20261209233000).
--
-- WHY. Legacy readers still show v1 (nuke_estimates) after v2 was promoted on 2026-12-02 (pricing_config
-- active_estimate_model = 'v2'): the vehicle page hook useNukeEstimate reads nuke_estimates directly, so a car
-- the feed gates as mileage_unknown can still show a v1 deal label on its page. This function reads the same
-- row the feed serves (vehicle_valuation_feed, one row per vehicle, unique index), so the page, the feed and
-- hero_deals agree. v1 stays recoverable: with active_estimate_model = 'v1' the feed carries v1 and so does this.
-- Shape matches the NukeEstimate type the page already renders; deal_gate_reason says why a label is absent.
-- REVERT: supabase/rollbacks/20261209233000_nuke_estimate_current_down.sql

begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';

CREATE OR REPLACE FUNCTION public.nuke_estimate_current(p_vehicle_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $fn$
  SELECT jsonb_build_object(
    'vehicle_id', f.vehicle_id,
    'estimated_value', f.nuke_estimate,
    'value_low', f.nuke_estimate_low,
    'value_high', f.nuke_estimate_high,
    'confidence_score', f.nuke_estimate_confidence,
    'confidence_interval_pct', CASE WHEN f.nuke_estimate > 0
      THEN round(((f.nuke_estimate_high - f.nuke_estimate_low) / 2 / f.nuke_estimate * 100)::numeric, 1) END,
    'price_tier', f.price_tier,
    'deal_score', f.deal_score,
    'deal_score_label', f.deal_score_label,
    'deal_gate_reason', f.deal_gate_reason,
    'heat_score', f.heat_score,
    'heat_score_label', f.heat_score_label,
    'model_version', f.model_version,
    'estimate_model', f.estimate_model,
    'channel', f.channel,
    'channel_value', f.channel_value,
    'channel_value_low', f.channel_value_low,
    'channel_value_high', f.channel_value_high,
    'calculated_at', f.valuation_calculated_at,
    'signal_weights', '{}'::jsonb,
    'input_count', NULL)
  FROM public.vehicle_valuation_feed f
  JOIN public.vehicles v ON v.id = f.vehicle_id
  WHERE f.vehicle_id = p_vehicle_id
    AND f.nuke_estimate IS NOT NULL
    AND v.deleted_at IS NULL
    AND coalesce(v.is_public, true)
$fn$;
COMMENT ON FUNCTION public.nuke_estimate_current(uuid) IS
  'Active-model estimate for one public vehicle, read from vehicle_valuation_feed (same row as the feed and hero_deals).';
REVOKE ALL ON FUNCTION public.nuke_estimate_current(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.nuke_estimate_current(uuid) TO anon, authenticated, service_role;

commit;

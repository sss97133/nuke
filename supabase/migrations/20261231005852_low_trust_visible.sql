-- vehicle_event_low_trust: give a visitor the same answer as the server.
--
-- The function ran as its caller, and vehicle_event_trust has row security without a policy. So for anon and authenticated it
-- found no row and always said false: a price marked low trust passed as fine. Case: car 1a158c6f, 48,500.
-- It now runs as its owner, and still answers only true or false for one event id. The marks, their writer and what
-- corroborated them stay closed. Who may call it is unchanged.
-- vehicle_price_facts and the model pop-up ask vehicle_sale_price_untrusted_read_batch, which already runs as its owner: they do
-- not change. This repairs readers that call the check directly as the caller: popup_make_intel, get_comp_tiers,
-- get_ymm_market_index, get_vehicle_current_price and popup_source_intel_compute.
-- Cost: the function has its own search_path, so it was never inlined; only the switch of role is added.
-- Undo: supabase/rollbacks/20261231005852_low_trust_visible_down.sql
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.vehicle_event_low_trust(p_event_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE PARALLEL SAFE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'pg_temp'
AS $function$
  SELECT EXISTS (SELECT 1 FROM public.vehicle_event_trust t WHERE t.event_id = p_event_id AND t.retired_at IS NULL AND t.trust = 'low')
$function$;
COMMENT ON FUNCTION public.vehicle_event_low_trust(uuid) IS
  'True when the event carries a live low-trust mark in vehicle_event_trust. Runs as its owner, because that table is closed to visitors: as the caller it told them false for every event.';
COMMIT;

-- source_alias_mapping: five raw source_platform spellings that resolve_platform_slug() split from their source
-- (20261203031500). Rule rows only; no testimony row is rewritten.
--
-- MEASURED 2026-12-03. Distinct vehicle_events.source_platform (skip scan over idx_vehicle_events_platform), each run
-- through resolve_platform_slug(): these resolved to a slug of their own, so readers that group by the resolved slug
-- (market_source_landing_read, scripts/discovery/sale-event-candidates.sql) counted one source twice:
--   barrettjackson              54,127 events -> 'barrettjackson'               (registry slug barrett-jackson)
--   sbx                             38 events -> 'sbx'                          (alias table already maps sbxcars -> sbx-cars)
--   gatewayclassiccars              77 events -> 'gatewayclassiccars'           (market_source_days slug gateway-classic-cars)
--   www.gatewayclassiccars.com     227 events -> 'wwwgatewayclassiccarscom'
--   ebay_motors                (most-common value) -> 'ebay-motors'            (alias table maps ebay-motors and
--                                                                                ebay_motors_extract -> ebay)
-- The alias table's PK is raw_value; ON CONFLICT DO NOTHING leaves any row an operator already set.
-- Not changed: supabase/functions/_shared/normalizeVehicle.ts SOURCE_ALIASES mirrors this table for writers; new rows
-- reach readers through resolve_platform_slug() now, and the mirror follows in a function-deploy PR.
-- REVERT: delete from source_alias_mapping where notes like '%20261203031500%';
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

INSERT INTO public.source_alias_mapping (raw_value, canonical_slug, notes) VALUES
  ('barrettjackson', 'barrett-jackson', 'no-separator variant (20261203031500)'),
  ('sbx', 'sbx-cars', 'short form (20261203031500)'),
  ('gateway-classic-cars', 'gateway-classic-cars', 'primary (20261203031500)'),
  ('gatewayclassiccars', 'gateway-classic-cars', 'no-separator variant (20261203031500)'),
  ('www.gatewayclassiccars.com', 'gateway-classic-cars', 'domain form (20261203031500)'),
  ('ebay_motors', 'ebay', 'underscore form of ebay-motors (20261203031500)')
ON CONFLICT (raw_value) DO NOTHING;

DO $check$
BEGIN
  IF public.resolve_platform_slug('www.gatewayclassiccars.com') <> 'gateway-classic-cars'
     OR public.resolve_platform_slug('barrettjackson') <> 'barrett-jackson'
     OR public.resolve_platform_slug('sbx') <> 'sbx-cars'
     OR public.resolve_platform_slug('ebay_motors') <> 'ebay' THEN
    RAISE EXCEPTION 'source_alias_mapping: a duplicate key still resolves to its own slug';
  END IF;
END
$check$;
COMMIT;

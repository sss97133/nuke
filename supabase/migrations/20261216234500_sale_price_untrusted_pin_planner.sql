-- vehicle_sale_price_untrusted: record the watchdog's planner pin in the repo (prod-only change, 2026-12-16 ~18:56 AST).
--
-- WHY. refresh-feed-mv (cron 447) SETs enable_indexscan/bitmapscan/nestloop = off for its session. Those settings
-- leaked into vehicle_sale_price_untrusted(), called per vehicle from vehicle_sale_price_untrusted_ids, and each of its
-- EXISTS probes on vehicle_events became a scan. The watchdog measured on prod (10 duplicate-role vehicles): 32 ms
-- normally, over 50 s under the kill switches, and about 0 with this pin. It applied
-- nuke-strategy/migration_20261216_vehicle_sale_price_untrusted_pin_planner.sql on prod by hand, outside the repo.
-- WHAT. The same three ALTER FUNCTION ... SET statements and the same comment, so a rebuilt database matches prod.
-- Already applied on prod: ALTER FUNCTION ... SET is idempotent, so re-applying changes nothing.
-- Revert: supabase/rollbacks/20261216234500_sale_price_untrusted_pin_planner_down.sql
SET lock_timeout = '20s';
SET statement_timeout = '30s';

ALTER FUNCTION public.vehicle_sale_price_untrusted(uuid, numeric) SET enable_indexscan = on;
ALTER FUNCTION public.vehicle_sale_price_untrusted(uuid, numeric) SET enable_bitmapscan = on;
ALTER FUNCTION public.vehicle_sale_price_untrusted(uuid, numeric) SET enable_nestloop = on;
COMMENT ON FUNCTION public.vehicle_sale_price_untrusted(uuid, numeric) IS 'Per-vehicle sale-price trust probe. Planner settings pinned on (20261216) so callers that disable index/nestloop plans (cron 447 feed MV refresh) do not turn each EXISTS probe into a vehicle_events scan. Long-term: typed fold vehicle_sale_price_trust.';

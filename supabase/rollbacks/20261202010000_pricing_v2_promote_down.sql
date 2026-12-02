-- Revert 20261202010000: back to the v1 estimate (nuke_estimates is untouched by v2).
begin;
set local lock_timeout = '5s';
set local statement_timeout = '30s';
UPDATE public.pricing_config SET value = 'v1', set_at = now(), set_by = 'rollback 20261202010000' WHERE key = 'active_estimate_model';
UPDATE public.pricing_config SET value = '0.6', set_at = now(), set_by = 'rollback 20261202010000' WHERE key = 'deal_min_confidence';
commit;
-- then: REFRESH MATERIALIZED VIEW CONCURRENTLY public.vehicle_valuation_feed;

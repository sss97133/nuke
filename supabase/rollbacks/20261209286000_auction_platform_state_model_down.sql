-- Down for 20261209286000_auction_platform_state_model.sql. Drops the new objects; no existing table is touched.
BEGIN;
DROP VIEW IF EXISTS public.auction_event_display_v1, public.vehicle_price_facts_v1, public.vehicle_market_state_v1,
  public.vehicle_high_bid_v1, public.vehicle_sale_price_v1;
DROP FUNCTION IF EXISTS public.declare_market_state_v1(uuid, text, text);
DROP TABLE IF EXISTS public.auction_recheck_requests, public.vehicle_market_state_log, public.vehicle_sale_events;
DROP FUNCTION IF EXISTS public.vehicle_market_state_log_append_only();
DROP FUNCTION IF EXISTS public.auction_outcome_normalize_v1(text, text);
DROP TABLE IF EXISTS public.auction_source_post_auction_rules, public.auction_source_outcome_map, public.auction_outcome_normalized;
COMMIT;

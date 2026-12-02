-- vehicles.sale_price_currency: column SELECT for anon and authenticated (20261202184500).
--
-- WHY. #2293 (2026-10-19) moved anon to column grants on vehicles. The sale-price readers rebuilt
-- on 2026-10-25 (20261025235500_sale_price_readers_usd) read sale_price_currency, which was never
-- granted, so they fail for every logged-out visitor. Probed 2026-12-02 with the public key:
--   get_make_market_stats('Ferrari'), get_year_market_stats(1973), get_comp_tiers(1973,'Porsche','911'),
--   get_ymm_market_index(1970,1972) -> HTTP 401, 42501 "permission denied for table vehicles".
-- get_make_market_stats and get_year_market_stats feed the vehicle profile header
-- (nuke_frontend/src/pages/vehicle-profile/hooks/useVehicleHeaderData.ts).
--
-- WHAT. GRANT SELECT (sale_price_currency) ON vehicles TO anon, authenticated. anon already
-- selects sale_price and sale_price_usd on the same rows; the currency of that price is not
-- private. Row visibility (RLS) is unchanged. Tables: vehicles (one column grant).
-- REVERT: revoke select (sale_price_currency) on public.vehicles from anon, authenticated;

begin;
set local lock_timeout = '10s';
set local statement_timeout = '60s';

grant select (sale_price_currency) on public.vehicles to anon, authenticated;

commit;

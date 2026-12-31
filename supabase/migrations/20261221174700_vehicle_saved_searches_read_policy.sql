-- Saved vehicle searches: give the public read grant its missing RLS policy.
--
-- Diagnosis, measured live 2026-12-21 (search-perf receipt, fix-in-place run): the #5203 migration
-- (20261220235900) created public.vehicle_saved_searches with RLS enabled and
--   GRANT SELECT ... TO anon, authenticated, service_role
-- but no CREATE POLICY. With RLS on and no policy, every non-bypassing role sees zero rows.
-- run_saved_vehicle_search(text, integer, integer) is SECURITY INVOKER and reads the table as its
-- caller, so as anon (the Liquid Glass band board's publishable key) the wrapper found no saved
-- search row and returned 0 rows, while service_role (which bypasses RLS) returned the band's
-- 2,300 rows on 2026-12-21. The parameterized reader search_vehicles_in_band never reads this
-- table and worked as anon throughout; only the saved-search wrapper path was affected.
--
-- The rows are public definitions: a name, a price band, source names and two listing-text flags.
-- No user data, no testimony. The grant already says public read; this policy is the missing half
-- of that pair, in the shape every comparable public definition table uses
-- (feed_source_rollup_read, 20261016160000: CREATE POLICY ... FOR SELECT TO anon, authenticated
-- USING (true), beside the same REVOKE/GRANT pair).
--
-- Serves the brief: the band board is a surface that shows a time-boxed position the user can act
-- on; it reads as anon, so the saved search that generates its band has to be readable as anon.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DROP POLICY IF EXISTS vehicle_saved_searches_read ON public.vehicle_saved_searches;
CREATE POLICY vehicle_saved_searches_read ON public.vehicle_saved_searches
  FOR SELECT TO anon, authenticated USING (true);

COMMIT;

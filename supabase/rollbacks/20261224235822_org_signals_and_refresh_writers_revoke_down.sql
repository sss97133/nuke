-- Undo 20261224235822: the grants read from production on 2026-12-24. This reopens three writers to logged-out callers.
-- The two refresh functions were open through PUBLIC only; the organization writer also had direct grants.
BEGIN;
SET LOCAL lock_timeout = '5s';
GRANT EXECUTE ON FUNCTION public.analyze_organization_data_signals(uuid) TO PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.card_county_home_refresh(integer, boolean) TO PUBLIC;
GRANT EXECUTE ON FUNCTION public.refresh_finish_track_record_cache() TO PUBLIC;
COMMIT;

-- vehicle_events: a member's own lots, by seller and by buyer, newest first.
--
-- WHY. The member page for an unclaimed account (/profile/external/:id, profileStatsService
-- getPublicProfileByExternalIdentity) reads vehicle_events twice:
--   seller_external_identity_id = $1 and source_platform = 'bat'                          order by ended_at desc limit 100
--   buyer_external_identity_id  = $1 and source_platform = 'bat' and event_status = 'sold' order by ended_at desc limit 50
-- No index leads with either column (pg_index, 2026-12-25), so the planner walks about 300,000 BaT rows for one member
-- (EXPLAIN as anon: cost 1,117,822 and 493,314) and signed-out reads stop at the 15 s limit. The claimed-account page
-- (getUserProfileData, buyer id IN (...)) and the members list (BaTMembers, seller count) filter by the same columns.
--
-- WHAT. Partial on the id being present: pg_stats has 93.7% of seller ids and 97.4% of buyer ids null, so about 87,000
-- and 36,000 of 1.38M rows are indexed. Equality and IN on the id imply IS NOT NULL, so these reads can use them.
-- ended_at DESC is DESC NULLS FIRST, the order PostgREST asks for. Same shape as idx_vehicle_events_org_platform_ended.
--
-- BUILD. CONCURRENTLY: reads and writes continue. The SETs govern the build over the deploy's shorter limits. If it is
-- interrupted, the check below names the INVALID index; drop it CONCURRENTLY and re-run.
-- Undo: supabase/rollbacks/20261225081500_vehicle_events_member_indexes_down.sql
SET statement_timeout = '15min';
SET lock_timeout = '3min';

CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_vehicle_events_seller_platform_ended
  ON public.vehicle_events (seller_external_identity_id, source_platform, ended_at DESC)
  WHERE seller_external_identity_id IS NOT NULL;

CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_vehicle_events_buyer_platform_ended
  ON public.vehicle_events (buyer_external_identity_id, source_platform, ended_at DESC)
  WHERE buyer_external_identity_id IS NOT NULL;

-- An interrupted concurrent build leaves an INVALID index that IF NOT EXISTS would then skip.
DO $$
DECLARE bad text;
BEGIN
  SELECT string_agg(indexrelid::regclass::text, ', ') INTO bad FROM pg_index
  WHERE indexrelid IN ('public.idx_vehicle_events_seller_platform_ended'::regclass,
                       'public.idx_vehicle_events_buyer_platform_ended'::regclass) AND NOT (indisvalid AND indisready);
  IF bad IS NOT NULL THEN
    RAISE EXCEPTION 'INVALID index on vehicle_events: %; DROP INDEX CONCURRENTLY it and re-run', bad;
  END IF;
END $$;

COMMENT ON INDEX public.idx_vehicle_events_seller_platform_ended IS
  'A member''s events as seller, by platform, newest first. Partial: only events with a seller account id. Serves the member page and the members list.';
COMMENT ON INDEX public.idx_vehicle_events_buyer_platform_ended IS
  'A member''s events as buyer, by platform, newest first. Partial: only events with a buyer account id. Serves the member page and the claimed profile.';

RESET lock_timeout;
RESET statement_timeout;

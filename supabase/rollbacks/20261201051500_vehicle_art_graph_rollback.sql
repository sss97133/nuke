-- Rollback for the #4163 art + graph migrations (20261201051500_vehicle_visual_assets_resolver.sql,
-- 20261201052000_vehicle_graph_aggregates.sql). Run only on a decision to revert.
-- Every object below is new in those files (none existed in production before, checked 2026-12-01).
-- vehicle_visual_assets holds only the catalogue rows those migrations seeded (regenerable from
-- apps/nuke-capture-ios/scripts/generate_vehicle_visual_assets_migration.py); it is retired, not dropped,
-- if any row was added after the seed.
BEGIN;
SET LOCAL lock_timeout = '3s';
DROP FUNCTION IF EXISTS public.cohort_sellers(text, text, int, int);
DROP FUNCTION IF EXISTS public.vehicle_graph_edges(uuid);
DROP FUNCTION IF EXISTS public.resolve_vehicle_asset(uuid);
DROP FUNCTION IF EXISTS public.resolve_vehicle_assets(uuid[]);
DO $$ BEGIN
  IF to_regclass('public.vehicle_visual_assets') IS NOT NULL THEN
    IF (SELECT count(*) FROM public.vehicle_visual_assets WHERE recorded_at > '2026-12-02') = 0 THEN
      EXECUTE 'DROP TABLE public.vehicle_visual_assets';
    ELSE
      EXECUTE 'REVOKE SELECT ON public.vehicle_visual_assets FROM anon, authenticated';
    END IF;
  END IF;
END $$;
NOTIFY pgrst, 'reload schema';
COMMIT;

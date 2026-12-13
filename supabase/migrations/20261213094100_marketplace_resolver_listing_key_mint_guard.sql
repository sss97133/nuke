-- Marketplace resolver: holder lookup by the one listing key, no vehicle minted without an identity; the feeder
-- resumes at 50 per run and also queues listings whose vehicle was merged.
--
-- WHY (prod, read-only, 2026-12-13 09:40Z).
--   a. Step 4b (20261213071100) compared vehicles.listing_url against three spellings of the listing's url.
--      idx_vehicles_listing_url_key is valid (105 MB) and vehicle_for_listing_key reads the one key any spelling
--      folds to (normalize_listing_url_key), followed through merges.
--   b. The resolver minted a vehicle from any listing: 27 of 322 new public Facebook vehicles in 100 minutes had no
--      make and model or were a parts advert (measured by the title reader's author, 20261213 #4847). 199 of the
--      3,830 listings still pointing at a missing vehicle have neither parsed_make nor parsed_model.
--   c. marketplace-listing-dangling-enqueue was paused at 07:15Z (it queued 300 per run and every listing became a
--      create; the resolver's 30 s unit was cancelled 15 of 20 runs). Since 20261213071100: 17 runs, 0 failed,
--      max 8 s. 2,701 listings point at a vehicle that has been merged away and nothing queues them: the resolver
--      follows a merge only for a listing it is handed.
-- WHAT.
--   1. Step 4b's listing_url arm becomes vehicle_for_listing_key(v_url) (marker listing_key_lookup_v2).
--   2. Before the mint: a listing with no parsed make and no parsed model, or whose title the title reader calls a
--      parts advert (marketplace_title_identity(title).part_ad; no row = not a parts advert), is logged
--      skipped_no_identity and leaves the queue (marker mint_identity_guard_v1). Lookups above it still link.
--   3. marketplace_listing_dangling_enqueue(p_limit, p_merged): as before for listings on a missing vehicle, plus
--      up to p_merged listings on a merged vehicle (a keyed re-point, no create).
--   4. The job: active again, 50 + 20 per run every 15 minutes (the resolver takes at most 24 per 5 minutes = 72).
-- Reversal: cron.alter_job(<jobid>, active := false) stops the feed.
-- guardrail-allow(testimony-write): resolve_marketplace_listing_vehicle: re-created from its own definition with two patched steps; its vehicle_images write is unchanged

BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

DO $patch$
DECLARE
  def text := pg_get_functiondef('public.resolve_marketplace_listing_vehicle(uuid,text,boolean)'::regprocedure);
  old_text text; new_text text; n int;
BEGIN
  IF to_regprocedure('public.vehicle_for_listing_key(text)') IS NULL
     OR to_regprocedure('public.marketplace_title_identity(text)') IS NULL
     OR NOT EXISTS (SELECT FROM pg_index WHERE indexrelid = to_regclass('public.idx_vehicles_listing_url_key') AND indisvalid) THEN
    RAISE EXCEPTION 'vehicle_for_listing_key, its valid index or marketplace_title_identity is missing';
  END IF;

  IF position('listing_key_lookup_v2' in def) = 0 THEN
    old_text := $old$          SELECT public.vehicle_merge_terminal(v.id), v.created_at
            FROM public.vehicles v WHERE v.listing_url IN (m.url, v_url, 'https://facebook.com/marketplace/item/' || nullif(btrim(m.facebook_id), ''))) t
$old$;
    new_text := $new$          -- listing_key_lookup_v2: listing_url by the one listing key, whatever the spelling
          SELECT k.id, v.created_at
            FROM (SELECT public.vehicle_for_listing_key(v_url) AS id) k JOIN public.vehicles v ON v.id = k.id) t
$new$;
    n := (length(def) - length(replace(def, old_text, ''))) / length(old_text);
    IF n <> 1 THEN
      RAISE EXCEPTION 'resolve_marketplace_listing_vehicle anchor drifted: step 4b listing_url arm (found % times)', n;
    END IF;
    def := replace(def, old_text, new_text);
  END IF;

  IF position('mint_identity_guard_v1' in def) = 0 THEN
    old_text := $old$  IF v_id IS NULL THEN
    v_price := coalesce(m.current_price, m.price::numeric);
$old$;
    new_text := $new$  -- mint_identity_guard_v1: no vehicle is minted from a listing that names no make and model, or is a parts advert
  IF v_id IS NULL AND ((m.parsed_make IS NULL AND m.parsed_model IS NULL)
       OR coalesce((SELECT ti.part_ad FROM public.marketplace_title_identity(m.title) ti LIMIT 1), false)) THEN
    DELETE FROM public.marketplace_listing_vehicle_queue WHERE listing_id = m.id;
    INSERT INTO public.marketplace_listing_vehicle_log (run_id, listing_id, vehicle_id, action, detail)
    VALUES (v_run, m.id, NULL, 'skipped_no_identity',
            CASE WHEN m.parsed_make IS NULL AND m.parsed_model IS NULL THEN 'no parsed make or model' ELSE 'parts advert by title' END);
    RETURN 'skipped_no_identity';
  END IF;

$new$ || old_text;
    n := (length(def) - length(replace(def, old_text, ''))) / length(old_text);
    IF n <> 1 THEN
      RAISE EXCEPTION 'resolve_marketplace_listing_vehicle anchor drifted: the mint step (found % times)', n;
    END IF;
    def := replace(def, old_text, new_text);
  END IF;

  EXECUTE def;
END
$patch$;

DROP FUNCTION IF EXISTS public.marketplace_listing_dangling_enqueue(integer);
CREATE OR REPLACE FUNCTION public.marketplace_listing_dangling_enqueue(p_limit integer DEFAULT 50, p_merged integer DEFAULT 20)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE v_queued int; v_n int := 0; v_m int := 0;
BEGIN
  SELECT count(*) INTO v_queued FROM public.marketplace_listing_vehicle_queue;
  IF v_queued < 100 THEN
    WITH pick AS (
      SELECT DISTINCT m.id
        FROM public.marketplace_listing_event_log l
        JOIN public.marketplace_listings m ON m.id = l.listing_id
       WHERE l.action = 'skipped_missing_vehicle'
         AND m.vehicle_id IS NOT NULL
         AND NOT EXISTS (SELECT FROM public.vehicles v WHERE v.id = m.vehicle_id)
         AND NOT EXISTS (SELECT FROM public.marketplace_listing_vehicle_queue q WHERE q.listing_id = m.id)
       LIMIT greatest(0, least(coalesce(p_limit, 50), 1000))
    ), ins AS (
      INSERT INTO public.marketplace_listing_vehicle_queue (listing_id)
      SELECT id FROM pick ON CONFLICT (listing_id) DO NOTHING RETURNING 1
    )
    SELECT count(*) INTO v_n FROM ins;

    -- a listing on a vehicle that was merged away: the resolver re-points it to the survivor (followed_merge)
    WITH pick AS (
      SELECT m.id
        FROM public.vehicles v
        JOIN public.marketplace_listings m ON m.vehicle_id = v.id
       WHERE v.merged_into_vehicle_id IS NOT NULL
         AND NOT EXISTS (SELECT FROM public.marketplace_listing_vehicle_queue q WHERE q.listing_id = m.id)
       LIMIT greatest(0, least(coalesce(p_merged, 20), 1000))
    ), ins AS (
      INSERT INTO public.marketplace_listing_vehicle_queue (listing_id)
      SELECT id FROM pick ON CONFLICT (listing_id) DO NOTHING RETURNING 1
    )
    SELECT count(*) INTO v_m FROM ins;
  END IF;
  RETURN jsonb_build_object('queued_before', v_queued, 'enqueued', v_n, 'enqueued_merged', v_m);
END
$fn$;

COMMENT ON FUNCTION public.marketplace_listing_dangling_enqueue(integer, integer) IS
  'Queues for resolve-marketplace-listing-vehicle, while its queue is under 100: up to p_limit listings whose vehicle_id names a missing vehicle, and up to p_merged listings whose vehicle was merged away. 20261213094100.';
REVOKE ALL ON FUNCTION public.marketplace_listing_dangling_enqueue(integer, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.marketplace_listing_dangling_enqueue(integer, integer) TO service_role;

DO $job$
DECLARE j bigint;
BEGIN
  SELECT jobid INTO j FROM cron.job WHERE jobname = 'marketplace-listing-dangling-enqueue';
  IF j IS NULL THEN RAISE EXCEPTION 'marketplace-listing-dangling-enqueue is not scheduled'; END IF;
  PERFORM cron.alter_job(j, schedule := '8-59/15 * * * *', active := true,
    command := $cmd$SET client_min_messages = error; SET statement_timeout = '90s'; SET lock_timeout = '5s'; SELECT public.marketplace_listing_dangling_enqueue(50, 20) WHERE NOT public.auction_close_yield('marketplace-listing-dangling-enqueue');$cmd$);
END
$job$;

COMMIT;

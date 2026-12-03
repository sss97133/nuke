-- listing_work_plan_read(uuid): re-read its copy of the vehicle_images read policies and record the live hash.
--
-- WHY. private-row-exposure-watch has failed every hour since 2026-12-02 11:41Z with
--   "exposed 1 of 49 probed: listing_work_plan_read(uuid) policy copy of vehicle_images [ta-policies] anon -, stranger - of -".
-- That is a policy_copy row (private_row_policy_copies), not a row probe: no private row was sampled or returned.
-- Path: 20261125233000 (#3942) was written 2026-11-25 against the vehicle_images SELECT/ALL hash of that morning
-- (3af9ebbc...) and hard-coded it. 20261126034500 (applied 2026-11-25 13:25Z) then narrowed
-- "Organization members can view org vehicle images" (TO authenticated, + organization_vehicle_link_grants), moving the
-- live hash to d00a311f... and re-recording the two copies that existed then. #3942 merged 2026-12-02 10:58Z and
-- inserted its row with the stale hash, so the watch read drift from its first run.
--
-- RE-READ (2026-12-03, live). The only policy that differs between the two hashes is the organization policy, and it was
-- narrowed. The body (prosrc md5 944df52c...) restates no organization branch: an image-derived claim is returned only if
-- the vehicle is public, undeleted and not a non_vehicle_item, the photo is not sensitive, and the photo is
-- gallery-eligible (vehicle_images_public + vehicle_image_gallery_eligible, stricter than "Users can view images for
-- public vehicles"), or the caller uploaded it, or vehicle_viewer_tied (false for anon). A narrowing of a branch the copy
-- does not restate cannot widen the copy. Probe on prod, rolled back: 10 public cars whose image-keyed condition
-- observations cite photos the gallery does not show; as anon and as a signed-in stranger (random sub) each call
-- returned 0 image ids and counted 3 claims in exclusions.image_claims_excluded_not_shown (30 of 30 withheld).
--
-- WHAT. One UPDATE of the copy row, guarded: only over the live policy hash and the body that were re-read, and only from
-- the stale hash (idempotent when already recorded). Nothing else changes.
-- REVERT. UPDATE public.private_row_policy_copies SET recorded_hash = '3af9ebbc1bebf423e3bd1e0b7c45a194'
--   WHERE reader = 'listing_work_plan_read(uuid)' AND relation = 'vehicle_images';
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

DO $reread$
DECLARE live text; body text; rec text;
BEGIN
  IF to_regclass('public.private_row_policy_copies') IS NULL
     OR to_regprocedure('public.listing_work_plan_read(uuid)') IS NULL THEN
    RAISE NOTICE 'listing_work_plan_read policy copy: registry or reader absent, nothing to re-read';
    RETURN;
  END IF;
  SELECT h.policy_hash INTO live FROM public.private_row_policy_hash('vehicle_images', 'p.cmd IN (''SELECT'', ''ALL'')') h;
  SELECT md5(prosrc) INTO body FROM pg_proc WHERE oid = 'public.listing_work_plan_read(uuid)'::regprocedure;
  SELECT c.recorded_hash INTO rec FROM public.private_row_policy_copies c
   WHERE c.reader = 'listing_work_plan_read(uuid)' AND c.relation = 'vehicle_images' AND c.policy_filter = 'p.cmd IN (''SELECT'', ''ALL'')';
  IF rec IS NULL THEN RAISE EXCEPTION 'listing_work_plan_read policy copy row is missing'; END IF;
  IF rec = live THEN RETURN; END IF;
  IF live IS DISTINCT FROM 'd00a311fd7235bb19240f3fd812493c4' THEN
    RAISE EXCEPTION 'vehicle_images read policies changed since the 2026-12-03 re-read (live %); re-read before recording', live;
  END IF;
  IF body IS DISTINCT FROM '944df52cd774410e5255b870dee251e4' THEN
    RAISE EXCEPTION 'listing_work_plan_read body changed since the 2026-12-03 re-read (prosrc md5 %); re-read before recording', body;
  END IF;
  IF rec <> '3af9ebbc1bebf423e3bd1e0b7c45a194' THEN
    RAISE EXCEPTION 'listing_work_plan_read copy recorded % (expected the stale 3af9ebbc...); re-read before recording', rec;
  END IF;
  UPDATE public.private_row_policy_copies c
     SET recorded_hash = live, recorded_at = now(),
         note = c.note || ' | 20261203141900: re-read 2026-12-03; recorded hash was stale at insert (written 11-25 before'
                       || ' 20261126034500 narrowed the organization policy); body restates no organization branch'
   WHERE c.reader = 'listing_work_plan_read(uuid)' AND c.relation = 'vehicle_images' AND c.policy_filter = 'p.cmd IN (''SELECT'', ''ALL'')';
END
$reread$;

-- Verify: the assay no longer names this copy (the watch itself may still fail on an unrelated relation).
DO $verify$
DECLARE r jsonb;
BEGIN
  IF to_regprocedure('public.assay_private_row_exposure()') IS NULL OR to_regclass('public.private_row_policy_copies') IS NULL THEN RETURN; END IF;
  r := public.assay_private_row_exposure();
  IF r->'exposed' ? 'listing_work_plan_read(uuid) policy copy of vehicle_images' THEN
    RAISE EXCEPTION 'listing_work_plan_read copy still reads as drift: %', r->'exposed';
  END IF;
END
$verify$;

COMMIT;

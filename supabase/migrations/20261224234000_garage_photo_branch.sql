-- get_user_garage finds the cars an account photographed in the last 60 days without reading every recent photo's row.
--
-- Defect: the "documenting" branch walks (user_id, created_at) and visits the row of each recent photo to learn whether it is filed on
--   a vehicle. For the measured owner 6,054 of 6,561 rows were not, so 4,633 table pages were touched to keep 507 photos on 8 cars.
-- Change: idx_vehicle_images_user_sync already carries vehicle_id and created_at. The cars, with this account's newest photo time on
--   each, come from that index alone. The newest photo that is not superseded is then read per car through
--   idx_vehicle_images_created_at, starting at that time, so newer photos from other accounts on the same car are not read.
--   Rows, order, columns, language, volatility, security, settings, owner and grants stay. No index and no table is changed.
-- Measured on production 2026-12-24, read only, EXPLAIN (ANALYZE, BUFFERS), generic plan, whole function body, all pages in memory:
--   that owner                          8,603 blocks -> 5,049 (the branch 6,252 -> 2,694, of which 853 are heap fetches)
--   1,875 older photos, none recent       990 blocks -> 1,033: the index walk covers all of an account's photos, not 60 days of them
--   other accounts and a stranger          37-53 blocks -> within 8 of that
--   time in memory                      no gain: fastest of 14 runs 15.8 ms -> 14.8 ms, medians 22.7 and 29.1 ms, both noisy
--   The gain is pages not read from disk, and it is an estimate: the old walk over two other 60-day ranges read 4,033 pages in 2.3 s
--   and 4,208 pages in 2.5 s when they were not in memory; the new branch touches at most 2,694 in all.
--   Heap fetches rise as this account's rows are updated between vacuums (every 10,000 dead rows; 9,804 when measured).
-- Same rows in the same order in one snapshot for every account with photos and an unknown id, each as itself and as a stranger. The
--   branch alone also agrees on four older date ranges, which hold superseded photos and ties on the newest time.
-- Refuses a body it was not written from; a replay changes nothing.
-- Undo: supabase/sql/revert_20261224234000_garage_photo_branch.sql
-- Contract: supabase/sql/test_garage_photo_branch.sql

BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

DO $guard$
DECLARE v_md5 text;
BEGIN
  SELECT md5(prosrc) INTO v_md5 FROM pg_proc WHERE oid = to_regprocedure('public.get_user_garage(uuid)');
  IF v_md5 IS NULL OR v_md5 NOT IN ('0846f45c83bb12201ee55d6cd4f6546c', '713a093f302de77d7bd3eba70e0d3f94') THEN
    RAISE EXCEPTION 'get_user_garage(uuid) has a body this migration was not written from (md5 %)', coalesce(v_md5, 'missing');
  END IF;
END $guard$;

CREATE OR REPLACE FUNCTION public.get_user_garage(p_user_id uuid)
 RETURNS TABLE(vehicle_id uuid, year integer, make text, model text, trim_name text, image_url text, current_value numeric, purchase_price numeric, image_count bigint, relationship text, last_activity_at timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
#variable_conflict use_column
BEGIN
  RETURN QUERY
-- The owner, or the service role (no user id; the books and attribution scripts), sees everything.
  WITH viewer AS (SELECT coalesce(auth.uid() = p_user_id, false) OR coalesce(auth.role() = 'service_role', false) AS is_own),
  -- The vehicles this account filed a photo on in the last 60 days, from idx_vehicle_images_user_sync alone: most of an account's
  -- photos are not filed on a vehicle, and reading each one's row to learn that was most of this function's reads.
  recent AS MATERIALIZED (
    SELECT vi.vehicle_id, max(vi.created_at) newest FROM vehicle_images vi
      WHERE vi.user_id=p_user_id AND vi.vehicle_id IS NOT NULL AND vi.created_at >= now() - interval '60 days'
        AND (SELECT is_own FROM viewer)
      GROUP BY vi.vehicle_id
  ),
  -- prec = precedence when one vehicle is reached by several routes (lower wins).
  --   1 owner | 2 previously_owned | 3 consigned (significant non-owner role) | 4 documenting (own photos / work in last 60d)
  --   5 contributor | 6 profile_record
  src AS (
    -- owner / co_owner permissions and approved title verifications: 'owner' (owner's own view and the public projection alike)
    SELECT vehicle_id, 1 prec, NULL::timestamptz act FROM vehicle_user_permissions
      WHERE user_id=p_user_id AND revoked_at IS NULL AND coalesce(is_active,true) AND role IN ('owner','co_owner')
    UNION ALL SELECT vehicle_id, 1, NULL FROM ownership_verifications WHERE user_id=p_user_id AND status='approved'
    -- Owner-only routes (every relationship the record holds).
    UNION ALL SELECT vehicle_id, 1, NULL FROM vehicle_ownerships WHERE owner_profile_id=p_user_id AND is_current=true AND (SELECT is_own FROM viewer)
    -- significant non-owner roles carried as their own role
    UNION ALL SELECT vehicle_id, 2, NULL FROM vehicle_user_permissions
      WHERE user_id=p_user_id AND revoked_at IS NULL AND coalesce(is_active,true) AND role='previously_owned' AND (SELECT is_own FROM viewer)
    UNION ALL SELECT vehicle_id, 2, NULL FROM discovered_vehicles WHERE user_id=p_user_id AND is_active=true AND relationship_type='previously_owned' AND (SELECT is_own FROM viewer)
    UNION ALL SELECT vehicle_id, 3, NULL FROM vehicle_user_permissions
      WHERE user_id=p_user_id AND revoked_at IS NULL AND coalesce(is_active,true) AND role='consigned' AND (SELECT is_own FROM viewer)
    -- documenting: own photo uploads or work sessions in the last 60 days, ranked by recency
    UNION ALL SELECT r.vehicle_id, 4, p.created_at FROM recent r CROSS JOIN LATERAL (
      SELECT vi.created_at FROM vehicle_images vi
        WHERE vi.vehicle_id=r.vehicle_id AND vi.user_id=p_user_id AND vi.created_at >= now() - interval '60 days'
          AND vi.created_at <= r.newest -- start at this account's own newest photo, past newer ones from other accounts
          AND coalesce(vi.is_superseded,false)=false
        ORDER BY vi.created_at DESC LIMIT 1) p
    UNION ALL SELECT ws.vehicle_id, 4, max(ws.session_date)::timestamptz FROM work_sessions ws
      WHERE ws.user_id=p_user_id AND ws.vehicle_id IS NOT NULL AND ws.session_date >= current_date - 60 AND (SELECT is_own FROM viewer)
      GROUP BY ws.vehicle_id
    -- an ended contributor row (status other than active: disclaim_vehicle_tie, earlier deactivations) is not a tie
    UNION ALL SELECT vehicle_id, 5, NULL FROM vehicle_contributors WHERE user_id=p_user_id AND coalesce(status, 'active') = 'active'
      AND (SELECT is_own FROM viewer)
    -- Creating a profile relates it to this account; it does not establish ownership.
    UNION ALL SELECT v.id, 6, NULL FROM vehicles v
      WHERE v.user_id=p_user_id AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL AND (SELECT is_own FROM viewer)
  ),
  -- follow merged_into_vehicle_id (two hops) to the canonical vehicle
  canon AS (
    SELECT coalesce(m2.id, m1.id, sv.id) AS vid, s.prec, s.act
    FROM src s
    JOIN vehicles sv ON sv.id = s.vehicle_id
    LEFT JOIN vehicles m1 ON m1.id = sv.merged_into_vehicle_id
    LEFT JOIN vehicles m2 ON m2.id = m1.merged_into_vehicle_id
  ),
  dedup AS (SELECT vid AS vehicle_id, MIN(prec) pr, max(act) act FROM canon GROUP BY vid)
  SELECT v.id, v.year, v.make, v.model, v.trim,
         COALESCE(v.primary_image_url,
                  (SELECT vi2.image_url FROM vehicle_images vi2
                     WHERE vi2.vehicle_id = v.id AND vi2.image_url IS NOT NULL
                       -- the definer skips RLS and the vision gate; a stranger gets only an admitted frame
                       AND ((SELECT is_own FROM viewer) OR public.vehicle_image_gallery_eligible(vi2))
                     ORDER BY vi2.created_at LIMIT 1)),
         -- the stored class price (vehicle_class_price, written by refresh_vehicle_class_price); never nuke_estimates
         CASE WHEN (SELECT is_own FROM viewer) AND d.pr <> 6 THEN
           (SELECT cp.value FROM vehicle_class_price cp
              WHERE cp.vehicle_id = v.id AND cp.status = 'priced') END,
         CASE WHEN (SELECT is_own FROM viewer) AND d.pr <> 6 THEN v.purchase_price END,
         COALESCE(v.image_count, 0)::bigint,
         CASE d.pr WHEN 1 THEN 'owner' WHEN 2 THEN 'previously_owned' WHEN 3 THEN 'consigned' WHEN 4 THEN 'documenting' WHEN 5 THEN 'contributor' ELSE 'profile_record' END,
         -- genuine activity only (EXIF photos by owner/contributors, real work sessions, genuine timeline events); see vehicle_activity
         va.last_activity_at
  FROM dedup d JOIN vehicles v ON v.id=d.vehicle_id
  LEFT JOIN vehicle_activity va ON va.vehicle_id = v.id
  WHERE v.merged_into_vehicle_id IS NULL AND v.deleted_at IS NULL
    AND ((SELECT is_own FROM viewer) OR v.is_public = true)
  -- display order: consigned (active deal) ranks above documenting (photos only) and previously_owned (historical)
  -- owner > consigned > documenting > previously_owned > contributor > profile_record
  ORDER BY CASE d.pr WHEN 1 THEN 1 WHEN 3 THEN 2 WHEN 4 THEN 3 WHEN 2 THEN 4 WHEN 5 THEN 5 ELSE 6 END,
           va.last_activity_at DESC NULLS LAST, v.year;
END;
$function$;

COMMIT;

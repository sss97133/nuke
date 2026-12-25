-- Image order repair: leave a photo with no known date undated.
--
-- fix_vehicle_images_for_vehicle copied created_at, the load time, into every NULL taken_at before it numbered the
-- photos, so one run would undo every correct NULL. It now orders by coalesce(taken_at, created_at), which gives the
-- same positions and primary photo. backfill_vehicle_images_order_batch no longer picks a vehicle only because a photo
-- is undated; it would pick the same ones on every run.
--
-- Both are service_role only, and no job calls them (checked 2026-12-24). CREATE OR REPLACE keeps their grants.
--
-- guardrail-allow(testimony-write): fix_vehicle_images_for_vehicle: existing repair function, redefined with its own position and is_primary updates; the only change removes its write to taken_at
--
-- Undo: supabase/sql/revert_20261225041500_image_order_keeps_unknown_dates.sql
-- Contract: supabase/sql/test_image_order_keeps_unknown_dates.sql

BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

DO $guard$
DECLARE r record;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.fix_vehicle_images_for_vehicle(uuid)', '70f2b5e6f4b2909cc3c57d63f9f81273', 'd78de2b9e075b476a16eabea97e0ae9c'),
    ('public.backfill_vehicle_images_order_batch(integer)', 'cc78b3036d133f66e6bbade04b63251a', 'ddb67e39b0f527ba5789877a7ac9c3da')) AS f(sig, a, b)
  LOOP
    IF NOT EXISTS (SELECT 1 FROM pg_proc WHERE oid = to_regprocedure(r.sig) AND md5(prosrc) IN (r.a, r.b)) THEN
      RAISE EXCEPTION '% is missing or has a body this file was not written from', r.sig;
    END IF;
  END LOOP;
END $guard$;

CREATE OR REPLACE FUNCTION public.fix_vehicle_images_for_vehicle(p_vehicle_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  IF p_vehicle_id IS NULL THEN
    RETURN;
  END IF;

  -- 1) A photo with no known date keeps taken_at NULL. It sorts by created_at, which is where it sorted when this
  --    step copied created_at into taken_at.

  -- 2) Recompute position (0-based) for non-document, non-duplicate images
  WITH ranked AS (
    SELECT
      id,
      ROW_NUMBER() OVER (
        ORDER BY
          is_primary DESC,
          COALESCE(taken_at, created_at) DESC NULLS LAST,
          created_at DESC,
          id ASC
      ) AS rn
    FROM public.vehicle_images
    WHERE vehicle_id = p_vehicle_id
      AND (is_document IS NULL OR is_document = false)
      AND (is_duplicate IS NULL OR is_duplicate = false)
  )
  UPDATE public.vehicle_images vi
  SET position = ranked.rn - 1
  FROM ranked
  WHERE vi.id = ranked.id
    AND (vi.position IS DISTINCT FROM ranked.rn - 1);

  -- 3) Ensure exactly one primary image per vehicle (best-ranked becomes primary)
  WITH ranked AS (
    SELECT
      id,
      ROW_NUMBER() OVER (
        ORDER BY
          is_primary DESC,
          COALESCE(taken_at, created_at) DESC NULLS LAST,
          created_at DESC,
          id ASC
      ) AS rn
    FROM public.vehicle_images
    WHERE vehicle_id = p_vehicle_id
      AND (is_document IS NULL OR is_document = false)
      AND (is_duplicate IS NULL OR is_duplicate = false)
  ),
  keepers AS (
    SELECT id FROM ranked WHERE rn = 1
  )
  UPDATE public.vehicle_images
  SET is_primary = (id IN (SELECT id FROM keepers))
  WHERE vehicle_id = p_vehicle_id
    AND (is_document IS NULL OR is_document = false)
    AND (is_duplicate IS NULL OR is_duplicate = false);
END;
$function$;

CREATE OR REPLACE FUNCTION public.backfill_vehicle_images_order_batch(p_batch_size integer DEFAULT 50)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_batch int := LEAST(500, GREATEST(1, COALESCE(p_batch_size, 50)));
  v_vehicle_ids uuid[];
  v_id uuid;
  v_processed int := 0;
BEGIN
  -- Candidate vehicles: have at least one non-doc/non-dup image AND need fixing:
  -- - no primary or multiple primaries
  SELECT array_agg(vehicle_id) INTO v_vehicle_ids
  FROM (
    SELECT vi.vehicle_id
    FROM public.vehicle_images vi
    WHERE vi.vehicle_id IS NOT NULL
      AND (vi.is_document IS NULL OR vi.is_document = false)
      AND (vi.is_duplicate IS NULL OR vi.is_duplicate = false)
    GROUP BY vi.vehicle_id
    HAVING
      SUM(CASE WHEN vi.is_primary = true THEN 1 ELSE 0 END) <> 1
    ORDER BY MAX(COALESCE(vi.updated_at, vi.created_at)) DESC
    LIMIT v_batch
  ) c;

  IF v_vehicle_ids IS NULL OR array_length(v_vehicle_ids, 1) IS NULL THEN
    RETURN 0;
  END IF;

  FOREACH v_id IN ARRAY v_vehicle_ids
  LOOP
    PERFORM public.fix_vehicle_images_for_vehicle(v_id);
    v_processed := v_processed + 1;
  END LOOP;

  RETURN v_processed;
END;
$function$;

COMMIT;

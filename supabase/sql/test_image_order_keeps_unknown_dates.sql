-- Contract for 20261225041500_image_order_keeps_unknown_dates and its undo. Run by scripts/ci/run-db-contracts.sh.
--
-- Checked: the repair leaves NULL taken_at NULL, gives the same positions and primary photo as before, leaves documents
-- and duplicates alone, and the batch skips a vehicle whose only gap is an undated photo. The undo restores the start.
-- ALLOW_RAW_TESTIMONY_WRITE: made-up rows in a disposable database, refused anywhere else by the check below.
\set ON_ERROR_STOP on
SELECT current_database() LIKE 'dm_refinement_%' AS disposable \gset
\if :disposable
\else
  \echo 'refusing: not a disposable database'
  \quit 3
\endif
SET client_min_messages = warning;
DO $roles$
DECLARE r text;
BEGIN
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated', 'service_role'] LOOP
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I NOLOGIN', r); END IF;
  END LOOP;
END $roles$;

CREATE TABLE public.vehicles (id uuid PRIMARY KEY);
INSERT INTO public.vehicles VALUES ('a0000000-0000-4000-8000-000000000001'), ('a0000000-0000-4000-8000-000000000002');
CREATE TABLE public.vehicle_images (id int PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id), taken_at timestamptz, created_at timestamptz,
  updated_at timestamptz, is_document boolean, is_duplicate boolean, is_primary boolean, "position" int);
CREATE FUNCTION public.seed() RETURNS void LANGUAGE sql AS $$
  TRUNCATE public.vehicle_images;
  INSERT INTO public.vehicle_images VALUES
    -- vehicle 1: no primary; undated photos between and above dated ones, a tie, a document and a duplicate
    (1, 'a0000000-0000-4000-8000-000000000001', '2026-01-05', '2026-02-01', NULL, false, false, false, NULL),
    (2, 'a0000000-0000-4000-8000-000000000001', NULL,         '2026-01-07', NULL, NULL,  NULL,  false, NULL),
    (3, 'a0000000-0000-4000-8000-000000000001', NULL,         '2026-01-03', NULL, false, false, false, NULL),
    (4, 'a0000000-0000-4000-8000-000000000001', '2026-01-07', '2026-01-07', NULL, false, false, false, NULL),
    (5, 'a0000000-0000-4000-8000-000000000001', NULL,         '2026-01-09', NULL, true,  false, false, 90),
    (6, 'a0000000-0000-4000-8000-000000000001', NULL,         '2026-01-09', NULL, false, true,  false, 91),
    -- vehicle 2: one primary, one undated photo, nothing to repair
    (7, 'a0000000-0000-4000-8000-000000000002', '2026-01-01', '2026-01-01', NULL, false, false, true,  5),
    (8, 'a0000000-0000-4000-8000-000000000002', NULL,         '2026-01-02', NULL, false, false, false, 6);
$$;
CREATE FUNCTION public.undated() RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(id::text, ',' ORDER BY id) FROM public.vehicle_images WHERE taken_at IS NULL $$;
CREATE FUNCTION public.placed() RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(id || ':' || coalesce("position"::text, '-') || CASE WHEN is_primary THEN '*' ELSE '' END, ' ' ORDER BY id)
  FROM public.vehicle_images $$;
CREATE FUNCTION public.bodies() RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(md5(prosrc), ',' ORDER BY proname) FROM pg_proc
  WHERE proname IN ('fix_vehicle_images_for_vehicle', 'backfill_vehicle_images_order_batch') $$;

-- The bodies in production before the migration.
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

  -- 1) Normalize timestamps for stable ordering (legacy rows can have taken_at NULL)
  UPDATE public.vehicle_images
  SET taken_at = created_at
  WHERE vehicle_id = p_vehicle_id
    AND (is_document IS NULL OR is_document = false)
    AND taken_at IS NULL;

  -- 2) Recompute position (0-based) for non-document, non-duplicate images
  WITH ranked AS (
    SELECT
      id,
      ROW_NUMBER() OVER (
        ORDER BY
          is_primary DESC,
          taken_at DESC NULLS LAST,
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
          taken_at DESC NULLS LAST,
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
  -- - no primary or multiple primaries, OR
  -- - any missing taken_at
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
      OR SUM(CASE WHEN vi.taken_at IS NULL THEN 1 ELSE 0 END) > 0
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

CREATE TEMP TABLE was AS SELECT public.bodies() AS b, ''::text AS one;
SELECT public.seed();
SELECT public.fix_vehicle_images_for_vehicle('a0000000-0000-4000-8000-000000000001');
UPDATE was SET one = public.placed();
DO $$ BEGIN
  ASSERT public.undated() = '5,8', 'before: the repair fills undated photos, got ' || public.undated();
END $$;

\ir ../migrations/20261225041500_image_order_keeps_unknown_dates.sql
\ir ../migrations/20261225041500_image_order_keeps_unknown_dates.sql

SELECT public.seed();
SELECT public.fix_vehicle_images_for_vehicle('a0000000-0000-4000-8000-000000000001');
DO $$ BEGIN
  ASSERT public.undated() = '2,3,5,6,8', 'an undated photo was given a date: ' || public.undated();
  ASSERT public.placed() = (SELECT one FROM was), 'order or primary changed: ' || public.placed();
END $$;
SELECT public.seed();
DO $$ DECLARE n int; BEGIN
  n := public.backfill_vehicle_images_order_batch(50);
  ASSERT n = 1, 'only the vehicle without a primary needs repair, got ' || n;
  ASSERT public.undated() = '2,3,5,6,8', 'the batch dated a photo: ' || public.undated();
  ASSERT public.backfill_vehicle_images_order_batch(50) = 0, 'a second run must find nothing';
END $$;

\ir revert_20261225041500_image_order_keeps_unknown_dates.sql
DO $$ BEGIN
  ASSERT public.bodies() = (SELECT b FROM was), 'the undo did not restore the start';
END $$;
SELECT 'image_order_keeps_unknown_dates: ok';

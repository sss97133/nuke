-- The photos a person has filed to a car, listed as they are filed, so builder history does not look them up one by one.
--
-- Production, largest account (16,364 filed photos on 172 cars), 2026-12-30 23:25 UTC, _profile_vehicle_evidence_v1 from a cold disk, 6.4 s:
--   1,958 photos without a position, each looked up in vehicle_images to see if it is a copy   2,770 ms   2,049 pages from disk
--   the filed photos, by idx_vehicle_images_capture_ledger                                       882 ms   1,595
--   the person's garage statements: 2,465 observations opened, 11 kept                           623 ms   1,018
--   idx_vehicle_images_gps_cover, read whole for the copy flags                                  602 ms     272
--   vehicles, opened once per photo (16,455 times for 172 cars)                                  430 ms      71, and 65,720 in memory
-- An index holding the flags would have to read all 8.3 million pages of vehicle_images to be built. Five people have photos; the list is small.
--
-- What changes
--   person_filed_photos           one row per photo a person filed to a car: when it was taken, and whether it counts (not a copy, not replaced).
--   track_user_image_counts       already runs once per write to vehicle_images and sees the rows before and after. It now keeps the list too, so
--                                 a photo filed, refiled, unfiled, marked a copy or deleted is in the list when the write commits. No new trigger.
--   person_filed_photos_check     builds a person's list, then compares it with the photos once a day and repairs it. Job person-filed-photos.
--   person_filed_photos_builds    when each person's list was last compared, and how many rows were wrong.
--   person_filed_photos_missed    a write the list could not take. The upload stands, and the readers use the photos until the next comparison.
--   _profile_vehicle_evidence_v1  same rows as before. Reads the list when the person has one and it missed nothing; else what it read before. Looks each car up
--                                 once, and finds garage statements by the index on structured_data.
--   profile_vehicle_relationships_read_v1   also says when the list was last compared: photos_checked_at.
--
-- A person's list is closed to everybody else: row security gives a signed-in person their own rows, and a visitor none.
-- Merge after 20261231002600_analyzed_count_matches_list, whose track_user_image_counts this starts from; the guard refuses any other.
-- Contract: supabase/sql/test_person_filed_photos.sql
-- Undo: supabase/sql/revert_20261231005430_person_filed_photos.sql
SET lock_timeout = '5s';
SET statement_timeout = '30s';

DO $guard$
DECLARE r record;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public._profile_vehicle_evidence_v1(uuid,uuid)', 'a91c14b209e8b806e2ba2c838b4659ec', 'b82993d7711de3f6fbdb27603fc4bbf1'),
    ('public.profile_vehicle_relationships_read_v1(uuid)', '16574a20eeb325c84a27d518e93dc1e8', '399e285b709e7f765a27a8e0af047eeb'),
    ('public.track_user_image_counts()', 'dc5fdaa2ff65f79a1ec34c9afbc509ed', 'b4b6c716de515b4721e540e6fcf3eb86')) v(fn, was, is_now)
  LOOP
    IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = to_regprocedure(r.fn)) IN (r.was, r.is_now) IS NOT TRUE THEN
      RAISE EXCEPTION '% is not the body this starts from (20261230234600, 20261231002600); deploy those first, or read it again', r.fn USING ERRCODE = '55000';
    END IF;
  END LOOP;
END $guard$;

-- guardrail-allow(center-key-fk): person_filed_photos.image_id: keyed to vehicle_images (id) by the KEYS part below, with short lock waits
-- guardrail-allow(center-key-fk): person_filed_photos.vehicle_id: keyed to vehicles (id) by the KEYS part below, with short lock waits
CREATE TABLE IF NOT EXISTS public.person_filed_photos (
  image_id uuid PRIMARY KEY,
  user_id uuid NOT NULL,
  vehicle_id uuid NOT NULL,
  observed_at timestamptz,
  counts boolean NOT NULL
);
CREATE INDEX IF NOT EXISTS person_filed_photos_user_car ON public.person_filed_photos (user_id, vehicle_id) INCLUDE (image_id, observed_at, counts);
-- For the key: a car that goes is looked up here. The photo's side of it is the primary key.
CREATE INDEX IF NOT EXISTS person_filed_photos_car ON public.person_filed_photos (vehicle_id);
COMMENT ON TABLE public.person_filed_photos IS 'One row per photo a person filed to a car, kept by track_user_image_counts as vehicle_images changes and compared daily by person_filed_photos_check. Source: vehicle_images (user_id and vehicle_id set). Rebuildable.';
COMMENT ON COLUMN public.person_filed_photos.image_id IS 'vehicle_images.id.';
COMMENT ON COLUMN public.person_filed_photos.user_id IS 'vehicle_images.user_id.';
COMMENT ON COLUMN public.person_filed_photos.vehicle_id IS 'vehicle_images.vehicle_id.';
COMMENT ON COLUMN public.person_filed_photos.observed_at IS 'coalesce(taken_at, created_at) of the photo.';
COMMENT ON COLUMN public.person_filed_photos.counts IS 'Not marked a copy (is_duplicate) and not replaced (is_superseded).';

CREATE TABLE IF NOT EXISTS public.person_filed_photos_builds (
  user_id uuid PRIMARY KEY,
  built_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  checked_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  photos integer NOT NULL,
  repaired integer NOT NULL
);
COMMENT ON TABLE public.person_filed_photos_builds IS 'When each person''s list in person_filed_photos was built and last compared with vehicle_images. No row: the readers use vehicle_images.';
COMMENT ON COLUMN public.person_filed_photos_builds.photos IS 'Photos on the list at the last comparison. Unit: count.';
COMMENT ON COLUMN public.person_filed_photos_builds.repaired IS 'Rows the last comparison had to add, change or remove. Above 0 after the first build means a write went past the trigger. Unit: count.';

CREATE TABLE IF NOT EXISTS public.person_filed_photos_missed (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  user_id uuid NOT NULL,
  missed_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  reason text NOT NULL
);
CREATE INDEX IF NOT EXISTS person_filed_photos_missed_user ON public.person_filed_photos_missed (user_id);
COMMENT ON TABLE public.person_filed_photos_missed IS 'A write to vehicle_images that the person''s list could not take. While a person has a row here the readers use vehicle_images; the next comparison clears it. Normally empty.';
COMMENT ON COLUMN public.person_filed_photos_missed.reason IS 'SQLSTATE of the error, for example 55P03: the write waited for a comparison longer than its own lock_timeout.';

-- KEYS. Each needs the other table still for a moment, and every write to it waits meanwhile: at most 2 s a try, then 2 s for them to pass, 20 tries, one key a
-- transaction. The list is empty here, so nothing is read.
SET statement_timeout = '100s';
DO $key$
BEGIN
  FOR i IN 1..20 LOOP
    EXIT WHEN EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'person_filed_photos_image_id_fkey');
    BEGIN
      PERFORM set_config('lock_timeout', '2s', true);
      ALTER TABLE public.person_filed_photos ADD CONSTRAINT person_filed_photos_image_id_fkey FOREIGN KEY (image_id) REFERENCES public.vehicle_images (id) ON DELETE CASCADE;
    EXCEPTION WHEN lock_not_available THEN
      IF i = 20 THEN RAISE; END IF;
      PERFORM pg_sleep(2);
    END;
  END LOOP;
END $key$;
DO $key$
BEGIN
  FOR i IN 1..20 LOOP
    EXIT WHEN EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'person_filed_photos_vehicle_id_fkey');
    BEGIN
      PERFORM set_config('lock_timeout', '2s', true);
      ALTER TABLE public.person_filed_photos ADD CONSTRAINT person_filed_photos_vehicle_id_fkey FOREIGN KEY (vehicle_id) REFERENCES public.vehicles (id) ON DELETE CASCADE;
    EXCEPTION WHEN lock_not_available THEN
      IF i = 20 THEN RAISE; END IF;
      PERFORM pg_sleep(2);
    END;
  END LOOP;
END $key$;
SET statement_timeout = '30s';

ALTER TABLE public.person_filed_photos_missed ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.person_filed_photos ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.person_filed_photos_builds ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.person_filed_photos, public.person_filed_photos_builds, public.person_filed_photos_missed FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.person_filed_photos, public.person_filed_photos_builds TO authenticated, service_role;
GRANT SELECT ON public.person_filed_photos_missed TO service_role;
DO $policy$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND policyname = 'person_filed_photos_own') THEN
    CREATE POLICY person_filed_photos_own ON public.person_filed_photos FOR SELECT TO authenticated USING (user_id = (SELECT auth.uid()));
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND policyname = 'person_filed_photos_builds_own') THEN
    CREATE POLICY person_filed_photos_builds_own ON public.person_filed_photos_builds FOR SELECT TO authenticated USING (user_id = (SELECT auth.uid()));
  END IF;
END $policy$;

CREATE OR REPLACE FUNCTION public.track_user_image_counts()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
  -- Most statements touch only rows with no user (scrapers); they return here. Measured on a local PG17 fixture:
  -- 500 one-row UPDATEs took 7 ms with no trigger and with this check, 76 ms when the queries below ran every time.
  IF TG_OP = 'INSERT' THEN
    IF NOT EXISTS (SELECT 1 FROM new_rows WHERE user_id IS NOT NULL) THEN RETURN NULL; END IF;
  ELSIF TG_OP = 'UPDATE' THEN
    IF NOT EXISTS (SELECT 1 FROM new_rows WHERE user_id IS NOT NULL)
       AND NOT EXISTS (SELECT 1 FROM old_rows WHERE user_id IS NOT NULL) THEN RETURN NULL; END IF;
  ELSIF NOT EXISTS (SELECT 1 FROM old_rows WHERE user_id IS NOT NULL) THEN
    RETURN NULL;
  END IF;

  IF TG_OP = 'INSERT' THEN
    INSERT INTO public.user_image_counts (user_id, taken_day, created_day, n_all, n_owned, n_capture,
      n_capture_analyzed, n_capture_pending, n_capture_filed, n_capture_taken)
    SELECT n.user_id,
           (coalesce(n.taken_at, n.created_at) AT TIME ZONE 'UTC')::date,
           (n.created_at AT TIME ZONE 'UTC')::date,
           count(*),
           count(*) FILTER (WHERE n.source NOT IN ('bat_import','bat_listing','external_import','organization_import','scraper','scraped')),
           count(*) FILTER (WHERE n.source = 'capture_relay_ios'),
           count(*) FILTER (WHERE n.source = 'capture_relay_ios' AND n.ai_processing_status IN ('analyzed','completed') AND n.is_duplicate IS NOT TRUE),
           count(*) FILTER (WHERE n.source = 'capture_relay_ios' AND n.ai_processing_status IN ('pending','processing','queued')),
           count(*) FILTER (WHERE n.source = 'capture_relay_ios' AND n.vehicle_id IS NOT NULL),
           count(*) FILTER (WHERE n.source = 'capture_relay_ios' AND n.taken_at IS NOT NULL)
    FROM new_rows n
    WHERE n.user_id IS NOT NULL
    GROUP BY 1, 2, 3;

    INSERT INTO public.user_image_deep_reads AS d (image_id, user_id, updated_at)
    SELECT n.id, n.user_id, n.updated_at
    FROM new_rows n
    WHERE n.user_id IS NOT NULL AND n.is_superseded IS NOT TRUE AND n.ai_scan_metadata ? 'byok_deep_analysis'
    ON CONFLICT (image_id) DO UPDATE SET user_id = excluded.user_id, updated_at = excluded.updated_at;

    IF EXISTS (SELECT 1 FROM new_rows n WHERE n.user_id IS NOT NULL AND n.vehicle_id IS NOT NULL) THEN
      -- An upload never fails for the list. On any error the person is noted as missed: readers go back to the photos, and the job compares again.
      -- A note is only ever added here, so it waits for nobody, also not for a comparison under way, and that comparison cannot clear it.
      BEGIN
        PERFORM pg_advisory_xact_lock_shared(hashtextextended('person_filed_photos:' || u.user_id, 0))
          FROM (SELECT DISTINCT n.user_id FROM new_rows n WHERE n.user_id IS NOT NULL AND n.vehicle_id IS NOT NULL ORDER BY 1) u;
        INSERT INTO public.person_filed_photos AS f (image_id, user_id, vehicle_id, observed_at, counts)
        SELECT n.id, n.user_id, n.vehicle_id, coalesce(n.taken_at, n.created_at), n.is_superseded IS NOT TRUE AND n.is_duplicate IS NOT TRUE
        FROM new_rows n
        WHERE n.user_id IS NOT NULL AND n.vehicle_id IS NOT NULL
        ON CONFLICT (image_id) DO UPDATE SET user_id = excluded.user_id, vehicle_id = excluded.vehicle_id,
          observed_at = excluded.observed_at, counts = excluded.counts;
      EXCEPTION WHEN OTHERS THEN
        RAISE WARNING 'person_filed_photos: % (%); read from the photos until the next comparison', SQLERRM, SQLSTATE;
        INSERT INTO public.person_filed_photos_missed (user_id, reason) SELECT u.user_id, SQLSTATE FROM (SELECT DISTINCT n.user_id FROM new_rows n) u WHERE u.user_id IS NOT NULL;
      END;
    END IF;

  ELSIF TG_OP = 'UPDATE' THEN
    INSERT INTO public.user_image_counts (user_id, taken_day, created_day, n_all, n_owned, n_capture,
      n_capture_analyzed, n_capture_pending, n_capture_filed, n_capture_taken)
    SELECT c.user_id, c.taken_day, c.created_day, sum(c.n_all), sum(c.n_owned), sum(c.n_capture),
           sum(c.n_capture_analyzed), sum(c.n_capture_pending), sum(c.n_capture_filed), sum(c.n_capture_taken)
    FROM (
      SELECT n.user_id,
             (coalesce(n.taken_at, n.created_at) AT TIME ZONE 'UTC')::date AS taken_day,
             (n.created_at AT TIME ZONE 'UTC')::date AS created_day,
             count(*) AS n_all,
             count(*) FILTER (WHERE n.source NOT IN ('bat_import','bat_listing','external_import','organization_import','scraper','scraped')) AS n_owned,
             count(*) FILTER (WHERE n.source = 'capture_relay_ios') AS n_capture,
             count(*) FILTER (WHERE n.source = 'capture_relay_ios' AND n.ai_processing_status IN ('analyzed','completed') AND n.is_duplicate IS NOT TRUE) AS n_capture_analyzed,
             count(*) FILTER (WHERE n.source = 'capture_relay_ios' AND n.ai_processing_status IN ('pending','processing','queued')) AS n_capture_pending,
             count(*) FILTER (WHERE n.source = 'capture_relay_ios' AND n.vehicle_id IS NOT NULL) AS n_capture_filed,
             count(*) FILTER (WHERE n.source = 'capture_relay_ios' AND n.taken_at IS NOT NULL) AS n_capture_taken
      FROM new_rows n WHERE n.user_id IS NOT NULL GROUP BY 1, 2, 3
      UNION ALL
      SELECT o.user_id,
             (coalesce(o.taken_at, o.created_at) AT TIME ZONE 'UTC')::date,
             (o.created_at AT TIME ZONE 'UTC')::date,
             -count(*),
             -count(*) FILTER (WHERE o.source NOT IN ('bat_import','bat_listing','external_import','organization_import','scraper','scraped')),
             -count(*) FILTER (WHERE o.source = 'capture_relay_ios'),
             -count(*) FILTER (WHERE o.source = 'capture_relay_ios' AND o.ai_processing_status IN ('analyzed','completed') AND o.is_duplicate IS NOT TRUE),
             -count(*) FILTER (WHERE o.source = 'capture_relay_ios' AND o.ai_processing_status IN ('pending','processing','queued')),
             -count(*) FILTER (WHERE o.source = 'capture_relay_ios' AND o.vehicle_id IS NOT NULL),
             -count(*) FILTER (WHERE o.source = 'capture_relay_ios' AND o.taken_at IS NOT NULL)
      FROM old_rows o WHERE o.user_id IS NOT NULL GROUP BY 1, 2, 3
    ) c
    GROUP BY 1, 2, 3
    HAVING sum(c.n_all) <> 0 OR sum(c.n_owned) <> 0 OR sum(c.n_capture) <> 0 OR sum(c.n_capture_analyzed) <> 0
        OR sum(c.n_capture_pending) <> 0 OR sum(c.n_capture_filed) <> 0 OR sum(c.n_capture_taken) <> 0;

    INSERT INTO public.user_image_deep_reads AS d (image_id, user_id, updated_at)
    SELECT n.id, n.user_id, n.updated_at
    FROM new_rows n
    WHERE n.user_id IS NOT NULL AND n.is_superseded IS NOT TRUE AND n.ai_scan_metadata ? 'byok_deep_analysis'
    ON CONFLICT (image_id) DO UPDATE SET user_id = excluded.user_id, updated_at = excluded.updated_at;

    DELETE FROM public.user_image_deep_reads d
    USING new_rows n
    WHERE d.image_id = n.id
      AND (n.user_id IS NULL OR n.is_superseded IS TRUE OR NOT coalesce(n.ai_scan_metadata ? 'byok_deep_analysis', false));

    -- Filed, refiled, unfiled, handed to another person, marked or unmarked a copy: only photos where one of those changed.
    IF EXISTS (SELECT 1 FROM new_rows n JOIN old_rows o ON o.id = n.id
      WHERE (n.user_id IS NOT NULL OR o.user_id IS NOT NULL)
        AND (n.user_id, n.vehicle_id, coalesce(n.taken_at, n.created_at), n.is_superseded IS NOT TRUE AND n.is_duplicate IS NOT TRUE)
          IS DISTINCT FROM (o.user_id, o.vehicle_id, coalesce(o.taken_at, o.created_at), o.is_superseded IS NOT TRUE AND o.is_duplicate IS NOT TRUE)) THEN
      -- An upload never fails for the list. On any error the person is noted as missed: readers go back to the photos, and the job compares again.
      -- A note is only ever added here, so it waits for nobody, also not for a comparison under way, and that comparison cannot clear it.
      BEGIN
        PERFORM pg_advisory_xact_lock_shared(hashtextextended('person_filed_photos:' || u.user_id, 0))
          FROM (SELECT n.user_id FROM new_rows n WHERE n.user_id IS NOT NULL UNION SELECT o.user_id FROM old_rows o WHERE o.user_id IS NOT NULL ORDER BY 1) u;
        DELETE FROM public.person_filed_photos f USING new_rows n WHERE f.image_id = n.id AND (n.user_id IS NULL OR n.vehicle_id IS NULL);
        INSERT INTO public.person_filed_photos AS f (image_id, user_id, vehicle_id, observed_at, counts)
        SELECT n.id, n.user_id, n.vehicle_id, coalesce(n.taken_at, n.created_at), n.is_superseded IS NOT TRUE AND n.is_duplicate IS NOT TRUE
        FROM new_rows n JOIN old_rows o ON o.id = n.id
        WHERE n.user_id IS NOT NULL AND n.vehicle_id IS NOT NULL
          AND (n.user_id, n.vehicle_id, coalesce(n.taken_at, n.created_at), n.is_superseded IS NOT TRUE AND n.is_duplicate IS NOT TRUE)
            IS DISTINCT FROM (o.user_id, o.vehicle_id, coalesce(o.taken_at, o.created_at), o.is_superseded IS NOT TRUE AND o.is_duplicate IS NOT TRUE)
        ON CONFLICT (image_id) DO UPDATE SET user_id = excluded.user_id, vehicle_id = excluded.vehicle_id,
          observed_at = excluded.observed_at, counts = excluded.counts;
      EXCEPTION WHEN OTHERS THEN
        RAISE WARNING 'person_filed_photos: % (%); read from the photos until the next comparison', SQLERRM, SQLSTATE;
        INSERT INTO public.person_filed_photos_missed (user_id, reason) SELECT u.user_id, SQLSTATE FROM (SELECT n.user_id FROM new_rows n UNION SELECT o.user_id FROM old_rows o) u WHERE u.user_id IS NOT NULL;
      END;
    END IF;

  ELSIF TG_OP = 'DELETE' THEN
    INSERT INTO public.user_image_counts (user_id, taken_day, created_day, n_all, n_owned, n_capture,
      n_capture_analyzed, n_capture_pending, n_capture_filed, n_capture_taken)
    SELECT o.user_id,
           (coalesce(o.taken_at, o.created_at) AT TIME ZONE 'UTC')::date,
           (o.created_at AT TIME ZONE 'UTC')::date,
           -count(*),
           -count(*) FILTER (WHERE o.source NOT IN ('bat_import','bat_listing','external_import','organization_import','scraper','scraped')),
           -count(*) FILTER (WHERE o.source = 'capture_relay_ios'),
           -count(*) FILTER (WHERE o.source = 'capture_relay_ios' AND o.ai_processing_status IN ('analyzed','completed') AND o.is_duplicate IS NOT TRUE),
           -count(*) FILTER (WHERE o.source = 'capture_relay_ios' AND o.ai_processing_status IN ('pending','processing','queued')),
           -count(*) FILTER (WHERE o.source = 'capture_relay_ios' AND o.vehicle_id IS NOT NULL),
           -count(*) FILTER (WHERE o.source = 'capture_relay_ios' AND o.taken_at IS NOT NULL)
    FROM old_rows o
    WHERE o.user_id IS NOT NULL
    GROUP BY 1, 2, 3;

    DELETE FROM public.user_image_deep_reads d USING old_rows o WHERE d.image_id = o.id;

    IF EXISTS (SELECT 1 FROM old_rows o WHERE o.user_id IS NOT NULL AND o.vehicle_id IS NOT NULL) THEN
      -- An upload never fails for the list. On any error the person is noted as missed: readers go back to the photos, and the job compares again.
      -- A note is only ever added here, so it waits for nobody, also not for a comparison under way, and that comparison cannot clear it.
      BEGIN
        PERFORM pg_advisory_xact_lock_shared(hashtextextended('person_filed_photos:' || u.user_id, 0))
          FROM (SELECT DISTINCT o.user_id FROM old_rows o WHERE o.user_id IS NOT NULL AND o.vehicle_id IS NOT NULL ORDER BY 1) u;
        DELETE FROM public.person_filed_photos f USING old_rows o WHERE f.image_id = o.id;
      EXCEPTION WHEN OTHERS THEN
        RAISE WARNING 'person_filed_photos: % (%); read from the photos until the next comparison', SQLERRM, SQLSTATE;
        INSERT INTO public.person_filed_photos_missed (user_id, reason) SELECT u.user_id, SQLSTATE FROM (SELECT DISTINCT o.user_id FROM old_rows o) u WHERE u.user_id IS NOT NULL;
      END;
    END IF;
  END IF;
  RETURN NULL;
END
$function$;

-- One person a call, the one waiting longest. The photos are read once before the lock, so the pages are in memory while it is held: a write that
-- files a photo of this person waits for the comparison, and a comparison waits at most 2 s for such writes, then leaves it to the next run.
CREATE OR REPLACE FUNCTION public.person_filed_photos_check()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
 SET lock_timeout TO '2s'
AS $function$
DECLARE
  v_user uuid;
  v_photos integer;
  v_repaired integer;
BEGIN
  SELECT p.user_id INTO v_user
  FROM (SELECT c.user_id FROM public.user_image_counts c UNION SELECT b.user_id FROM public.person_filed_photos_builds b UNION SELECT m.user_id FROM public.person_filed_photos_missed m) p
  LEFT JOIN public.person_filed_photos_builds b USING (user_id)
  CROSS JOIN LATERAL (SELECT EXISTS (SELECT 1 FROM public.person_filed_photos_missed m WHERE m.user_id = p.user_id) AS missed) x
  WHERE p.user_id IS NOT NULL AND (x.missed OR b.checked_at IS NULL OR b.checked_at < now() - interval '20 hours')
  ORDER BY x.missed DESC, b.checked_at NULLS FIRST, p.user_id
  LIMIT 1;
  IF v_user IS NULL THEN RETURN 0; END IF;

  PERFORM count(*) FILTER (WHERE vi.is_superseded IS NOT TRUE AND vi.is_duplicate IS NOT TRUE)
  FROM public.vehicle_images vi WHERE vi.user_id = v_user AND vi.vehicle_id IS NOT NULL;
  BEGIN
    PERFORM pg_advisory_xact_lock(hashtextextended('person_filed_photos:' || v_user, 0));
  EXCEPTION WHEN lock_not_available THEN
    RETURN 0;
  END;

  -- Before the photos are read: what is cleared here was committed with its photo, so the read below sees it. A write that ends later keeps its note.
  DELETE FROM public.person_filed_photos_missed m WHERE m.user_id = v_user;

  WITH photo AS MATERIALIZED (
    SELECT vi.id, vi.vehicle_id, coalesce(vi.taken_at, vi.created_at) AS observed_at,
           vi.is_superseded IS NOT TRUE AND vi.is_duplicate IS NOT TRUE AS counts
    FROM public.vehicle_images vi WHERE vi.user_id = v_user AND vi.vehicle_id IS NOT NULL
      -- vehicle_images' own key to vehicles was never checked against its old rows; a photo of no car is in no answer.
      AND EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = vi.vehicle_id)
  ), gone AS (
    DELETE FROM public.person_filed_photos f
    WHERE f.user_id = v_user AND NOT EXISTS (SELECT 1 FROM photo p WHERE p.id = f.image_id)
    RETURNING 1
  ), put AS (
    INSERT INTO public.person_filed_photos AS f (image_id, user_id, vehicle_id, observed_at, counts)
    SELECT p.id, v_user, p.vehicle_id, p.observed_at, p.counts FROM photo p
    -- Rows that are right are not touched: a delete under way holds its own, and waits for this comparison.
    WHERE NOT EXISTS (SELECT 1 FROM public.person_filed_photos f WHERE f.image_id = p.id
      AND (f.user_id, f.vehicle_id, f.observed_at, f.counts) IS NOT DISTINCT FROM (v_user, p.vehicle_id, p.observed_at, p.counts))
    ON CONFLICT (image_id) DO UPDATE SET user_id = excluded.user_id, vehicle_id = excluded.vehicle_id,
      observed_at = excluded.observed_at, counts = excluded.counts
    RETURNING 1
  )
  SELECT (SELECT count(*) FROM photo), (SELECT count(*) FROM gone) + (SELECT count(*) FROM put) INTO v_photos, v_repaired;

  INSERT INTO public.person_filed_photos_builds AS b (user_id, photos, repaired) VALUES (v_user, v_photos, v_repaired)
  ON CONFLICT (user_id) DO UPDATE SET checked_at = excluded.checked_at, photos = excluded.photos, repaired = excluded.repaired;
  RETURN v_repaired;
END
$function$;
COMMENT ON FUNCTION public.person_filed_photos_check() IS 'Builds or compares the person_filed_photos of one person, first one whose list missed a write, else the one whose comparison is oldest and at least 20 hours old. Returns rows repaired. Job person-filed-photos.';
REVOKE ALL ON FUNCTION public.person_filed_photos_check() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.person_filed_photos_check() TO service_role;

CREATE OR REPLACE FUNCTION public._profile_vehicle_evidence_v1(p_user_id uuid, p_vehicle_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(vehicle_id uuid, signal text, kind text, evidence_table text, evidence_id uuid, organization_id uuid, observed_at timestamp with time zone, confidence numeric, detail jsonb)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
#variable_conflict use_column
BEGIN
  RETURN QUERY
WITH listed AS MATERIALIZED (SELECT EXISTS (SELECT 1 FROM public.person_filed_photos_builds b WHERE b.user_id = p_user_id)
    AND NOT EXISTS (SELECT 1 FROM public.person_filed_photos_missed m WHERE m.user_id = p_user_id) AS yes),
  filed AS MATERIALIZED (
    -- The user's photos that are filed to a vehicle. From person_filed_photos once the person's list was built: it knows which are copies or
    -- replaced. Until then from an index alone, and counts is unknown.
    SELECT l.vehicle_id, l.image_id AS id, l.observed_at, l.counts
    FROM public.person_filed_photos l
    WHERE l.user_id = p_user_id AND (SELECT yes FROM listed)
    UNION ALL
    SELECT vi.vehicle_id, vi.id, coalesce(vi.taken_at, vi.created_at), NULL
    FROM public.vehicle_images vi
    WHERE vi.user_id = p_user_id AND vi.vehicle_id IS NOT NULL AND NOT (SELECT yes FROM listed)),
  flagged AS MATERIALIZED (
    -- For a large library with no list yet: whether each is a copy or replaced. idx_vehicle_images_gps_cover knows for every photo with a
    -- position. Below 5,000 filed photos this is empty and the direct scan in ev reads fewer pages; the answer is the same either way.
    SELECT f.vehicle_id, f.id, f.observed_at, g.id IS NOT NULL AS known,
           g.is_superseded IS NOT TRUE AND g.is_duplicate IS NOT TRUE AS counts
    FROM filed f
    LEFT JOIN public.vehicle_images g ON g.vehicle_id = f.vehicle_id AND g.id = f.id
      AND g.latitude IS NOT NULL AND g.longitude IS NOT NULL AND NULLIF(btrim(g.image_url), '') IS NOT NULL
    WHERE NOT (SELECT yes FROM listed) AND (SELECT count(*) FROM filed) > 5000),
  stated AS MATERIALIZED (
    -- The owners' garage statements, by idx_vobs_structured_data_gin. By submitter the planner reads all a person ever submitted: 2,465 rows for 11.
    SELECT o.* FROM public.vehicle_observations o
    WHERE o.structured_data @> '{"correction": {"relationship": {}}}' AND o.extraction_method = 'garage_owner_correction_v1'),
  ev AS MATERIALIZED (
    -- title
    SELECT ov.vehicle_id, 'owner_title' AS signal, 'title_verification' AS kind, 'ownership_verifications' AS evidence_table, ov.id AS evidence_id,
           NULL::uuid AS organization_id, coalesce(ov.approved_at, ov.human_reviewed_at, ov.created_at)::timestamptz AS observed_at,
           0.95::numeric AS confidence, jsonb_build_object('status', ov.status) AS detail
    FROM public.ownership_verifications ov
    WHERE ov.user_id = p_user_id AND ov.status = 'approved' AND ov.verification_category = 'title_document'
      AND ov.title_document_url ~ '^https://'
    -- purchase: the user's own documents and payments
    UNION ALL
    SELECT d.vehicle_id, 'owner_purchase', 'purchase_document', 'vehicle_documents', d.id, NULL, d.created_at, 0.8,
           jsonb_build_object('document_type', d.document_type, 'title', d.title, 'amount', d.amount, 'currency', d.currency)
    FROM public.vehicle_documents d
    WHERE d.uploaded_by = p_user_id
      AND ((d.document_type = 'books_decision' AND d.title ~* '^expense:.*acquisition' AND d.amount > 0)
        OR (d.document_type IN ('title', 'bill_of_sale', 'legal_document')
            AND coalesce(d.title, '') ~* '(purchase agreement|bill of sale|certificate of title|^title$)'))
    UNION ALL
    SELECT pe.scope_id, 'owner_purchase', 'purchase_payment', 'payment_events', pe.id, NULL, pe.paid_at, 0.8,
           jsonb_build_object('amount', pe.amount_usd, 'currency', 'USD', 'counterparty', pe.counterparty_name)
    FROM public.payment_events pe
    WHERE pe.user_id = p_user_id AND pe.scope_type = 'vehicle' AND pe.direction = 'out' AND pe.amount_usd > 0
      AND pe.is_superseded IS NOT TRUE
    -- deal jackets: the user's own -> owner; a jacket with no creator and no organization -> conflict; an organization's -> that org's inventory
    UNION ALL
    SELECT dj.vehicle_id,
           CASE WHEN dj.created_by = p_user_id THEN 'owner_deal_jacket'
                WHEN dj.organization_id IS NULL THEN 'conflict'
                WHEN dj.sold_date IS NOT NULL THEN 'org_past_inventory'
                ELSE 'org_inventory' END,
           'deal_jacket', 'deal_jackets', dj.id, dj.organization_id, dj.created_at,
           CASE WHEN dj.created_by = p_user_id THEN 0.85 ELSE 0.6 END,
           jsonb_build_object('deal_type', dj.deal_type, 'acquisition_date', dj.acquisition_date, 'sold_date', dj.sold_date)
    FROM public.deal_jackets dj
    WHERE dj.vehicle_id IS NOT NULL
      AND (dj.created_by = p_user_id
           OR dj.vehicle_id IN (SELECT v.id FROM public.vehicles v WHERE p_user_id IN (v.owner_id, v.user_id, v.uploaded_by))
           OR dj.vehicle_id IN (SELECT f.vehicle_id FROM filed f))
    -- contribution
    UNION ALL
    SELECT f.vehicle_id, 'contribution_photo', 'photo', 'vehicle_images', f.id, NULL, f.observed_at, 0.9,
           NULL
    FROM filed f WHERE f.counts
    UNION ALL  -- no list yet
    SELECT vi.vehicle_id, 'contribution_photo', 'photo', 'vehicle_images', vi.id, NULL, coalesce(vi.taken_at, vi.created_at), 0.9,
           NULL
    FROM public.vehicle_images vi
    WHERE vi.user_id = p_user_id AND vi.vehicle_id IS NOT NULL
      AND vi.is_superseded IS NOT TRUE AND vi.is_duplicate IS NOT TRUE
      AND NOT (SELECT yes FROM listed) AND (SELECT count(*) FROM filed) <= 5000
    UNION ALL  -- no list yet and a large library: only the photos whose flags no index holds are looked up in the table
    SELECT f.vehicle_id, 'contribution_photo', 'photo', 'vehicle_images', f.id, NULL, f.observed_at, 0.9,
           NULL
    FROM flagged f WHERE f.known AND f.counts
    UNION ALL
    SELECT f.vehicle_id, 'contribution_photo', 'photo', 'vehicle_images', f.id, NULL, f.observed_at, 0.9,
           NULL
    FROM flagged f JOIN public.vehicle_images vi ON vi.id = f.id
    WHERE NOT f.known AND vi.is_superseded IS NOT TRUE AND vi.is_duplicate IS NOT TRUE
    UNION ALL
    SELECT v.id, 'contribution_upload', 'record_created', 'vehicles', v.id, NULL, v.created_at, 0.7,
           jsonb_build_object('uploaded_by', v.uploaded_by = p_user_id, 'user_id', v.user_id = p_user_id)
    FROM public.vehicles v WHERE p_user_id IN (v.uploaded_by, v.user_id)
    UNION ALL
    SELECT w.vehicle_id, 'contribution_work', 'work_session', 'work_sessions', w.id, NULL, coalesce(w.start_time, w.created_at), 0.8,
           jsonb_build_object('owner_confirmed', w.owner_confirmed_at IS NOT NULL, 'status', w.status)
    FROM public.work_sessions w WHERE w.user_id = p_user_id AND w.vehicle_id IS NOT NULL
    -- the user's own garage statements (owner-input testimony)
    UNION ALL
    SELECT o.vehicle_id,
           CASE WHEN (o.structured_data #>> '{correction,relationship,ownership_denied}')::boolean IS TRUE THEN 'denial'
                WHEN (o.structured_data #> '{correction,relationship,roles}') ? 'consignment' THEN 'consigned'
                ELSE 'conflict' END,
           'owner_statement', 'vehicle_observations', o.id, NULL, o.observed_at, 0.5,
           o.structured_data #> '{correction,relationship}'
    FROM stated o
    WHERE o.submitted_by_user_id = p_user_id
      AND o.is_superseded IS NOT TRUE AND o.vehicle_id IS NOT NULL
      AND o.structured_data #> '{correction,relationship}' IS NOT NULL
      AND ((o.structured_data #>> '{correction,relationship,ownership_denied}')::boolean IS TRUE
           OR jsonb_array_length(coalesce(o.structured_data #> '{correction,relationship,roles}', '[]'::jsonb)) > 0)
    -- money and paper that point at ownership without proving it
    UNION ALL
    SELECT pe.scope_id, 'conflict', 'sale_proceeds', 'payment_events', pe.id, NULL, pe.paid_at, 0.5,
           jsonb_build_object('amount', pe.amount_usd, 'currency', 'USD', 'description', left(pe.description, 200))
    FROM public.payment_events pe
    WHERE pe.user_id = p_user_id AND pe.scope_type = 'vehicle' AND pe.direction = 'in' AND pe.is_superseded IS NOT TRUE
    UNION ALL
    SELECT coalesce(r.vehicle_id, CASE WHEN r.scope_type = 'vehicle'
             AND r.scope_id ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN r.scope_id::uuid END),
           'conflict', 'sale_document', 'receipts', r.id, NULL, coalesce(r.receipt_date, r.transaction_date)::timestamptz, 0.5,
           jsonb_build_object('document_kind', r.document_kind, 'vendor', r.vendor_name)
    FROM public.receipts r
    WHERE r.user_id = p_user_id AND r.document_kind IN ('vehicle_sale', 'vehicle_transaction') AND r.duplicate_of IS NULL AND r.is_superseded IS NOT TRUE
    UNION ALL
    SELECT d.vehicle_id, 'conflict', 'book_entry', 'vehicle_documents', d.id, NULL, d.created_at, 0.5,
           jsonb_build_object('document_type', d.document_type, 'title', d.title)
    FROM public.vehicle_documents d
    WHERE d.uploaded_by = p_user_id AND d.document_type IN ('books_decision', 'provenance_citation', 'legal_document')
      AND NOT coalesce((d.document_type = 'books_decision' AND d.title ~* '^expense:.*acquisition' AND d.amount > 0)
            OR (d.document_type = 'legal_document' AND coalesce(d.title, '') ~* '(purchase agreement|bill of sale|certificate of title|^title$)'), false)
    UNION ALL
    SELECT o.vehicle_id, 'conflict', 'ownership_fold', 'vehicle_ownerships', o.id, NULL, o.created_at, 0.5,
           jsonb_build_object('role', o.role, 'ownership_type', o.ownership_type, 'is_current', o.is_current, 'end_date', o.end_date,
                              'verification_id', o.verification_id)
    FROM public.vehicle_ownerships o
    WHERE o.owner_profile_id = p_user_id AND o.superseded_at IS NULL
      AND NOT EXISTS (SELECT 1 FROM public.ownership_verifications t WHERE t.id = o.verification_id AND t.status = 'approved'
                        AND t.verification_category = 'title_document' AND t.title_document_url ~ '^https://')
    UNION ALL
    SELECT p.vehicle_id, CASE WHEN p.role = 'consigned' THEN 'consigned' ELSE 'conflict' END, 'role_grant',
           'vehicle_user_permissions', p.id, NULL, coalesce(p.granted_at, p.created_at), 0.4,
           jsonb_build_object('role', p.role)
    FROM public.vehicle_user_permissions p
    WHERE p.user_id = p_user_id AND p.revoked_at IS NULL AND coalesce(p.is_active, true)
      AND p.role IN ('owner', 'co_owner', 'previously_owned', 'consigned')
    UNION ALL
    SELECT c.vehicle_id, CASE WHEN c.role = 'consigner' THEN 'consigned' ELSE 'conflict' END, 'contributor_role',
           'vehicle_contributors', c.id, c.organization_id, c.created_at, 0.4, jsonb_build_object('role', c.role, 'status', c.status)
    FROM public.vehicle_contributors c
    WHERE c.user_id = p_user_id AND coalesce(c.status, 'active') = 'active'
      AND c.role IN ('owner', 'previous_owner', 'consigner', 'sales_agent', 'seller', 'buyer')
    UNION ALL
    SELECT v.id, 'conflict', 'typed_purchase_fields', 'vehicles', v.id, NULL, v.created_at, 0.2,
           jsonb_build_object('purchase_price', v.purchase_price, 'purchase_date', v.purchase_date)
    FROM public.vehicles v
    WHERE p_user_id IN (v.owner_id, v.user_id, v.uploaded_by) AND (v.purchase_price > 0 OR v.purchase_date IS NOT NULL)
    UNION ALL
    SELECT v.id, 'assertion', 'owner_id_field', 'vehicles', v.id, NULL, v.created_at, NULL,
           jsonb_build_object('entry_type', v.entry_type)
    FROM public.vehicles v WHERE v.owner_id = p_user_id),
  cars AS MATERIALIZED (  -- each car looked up once, not once per photo
    SELECT v.id FROM public.vehicles v
    WHERE v.id IN (SELECT DISTINCT ev.vehicle_id FROM ev WHERE p_vehicle_id IS NULL OR ev.vehicle_id = p_vehicle_id) AND v.deleted_at IS NULL),
  scoped AS (
    SELECT ev.* FROM ev JOIN cars ON cars.id = ev.vehicle_id WHERE p_user_id IS NOT NULL),
  orgs AS (
    SELECT ov.vehicle_id,
           CASE WHEN ov.relationship_type IN ('owner', 'consigner', 'current_consignment', 'supplier_inventory') THEN 'org_inventory'
                ELSE 'org_custody' END,
           'org_link', 'organization_vehicles', ov.id, ov.organization_id, ov.created_at,
           CASE WHEN ov.user_confirmed IS TRUE THEN 0.9 WHEN ov.auto_tagged IS TRUE THEN 0.4 ELSE 0.6 END,
           jsonb_build_object('relationship_type', ov.relationship_type, 'status', ov.status, 'start_date', ov.start_date,
                              'user_confirmed', ov.user_confirmed, 'auto_tagged', ov.auto_tagged)
    FROM public.organization_vehicles ov
    WHERE ov.vehicle_id IN (SELECT DISTINCT s.vehicle_id FROM scoped s)
      AND ov.status = 'active' AND ov.end_date IS NULL AND ov.user_rejected IS NOT TRUE
      AND ov.relationship_type IN ('owner', 'consigner', 'current_consignment', 'supplier_inventory', 'work_location', 'storage',
                                   'service_provider', 'upholstery', 'painter', 'fabricator', 'transport', 'inspector'))
  SELECT * FROM scoped
  UNION ALL SELECT * FROM orgs
  ORDER BY 1, 2, 4, 5;
END;
$function$;

CREATE OR REPLACE FUNCTION public.profile_vehicle_relationships_read_v1(p_user_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE _res jsonb;
BEGIN
  SELECT _sub._val INTO _res FROM (
WITH viewer AS (
    SELECT coalesce((SELECT auth.uid()) = p_user_id, false) OR coalesce((SELECT auth.role()) = 'service_role', false) AS own),
  -- Read once: roles and ownership class both come from these rows.
  ev AS MATERIALIZED (SELECT * FROM public._profile_vehicle_evidence_v1(p_user_id, NULL)),
  -- A deal jacket is shown only when the account itself may read it (its creator, a public jacket, or an active
  -- member of the jacket's organization for a non-privileged one), mirroring the deal_jackets policies.
  e AS (SELECT ev.* FROM ev
        WHERE ev.evidence_table <> 'deal_jackets'
           OR EXISTS (SELECT 1 FROM public.deal_jackets dj WHERE dj.id = ev.evidence_id
                        AND (dj.created_by = p_user_id OR dj.visibility::text = 'public'
                             OR (dj.visibility::text IN ('org', 'principals')
                                 AND dj.organization_id IN (SELECT oc.organization_id FROM public.organization_contributors oc
                                   WHERE oc.user_id = p_user_id AND oc.status = 'active'
                                     AND oc.role IN ('owner', 'admin', 'co_founder', 'board_member', 'manager', 'employee', 'technician')))))),
  c AS (SELECT * FROM public._profile_ownership_class_of_v1(ARRAY(
          SELECT ROW(ev.vehicle_id, ev.signal, ev.kind, ev.evidence_table, ev.evidence_id, ev.confidence)::public.profile_evidence_key FROM ev))),
  roles AS (
    SELECT e.vehicle_id,
           CASE WHEN e.signal LIKE 'owner\_%' THEN 'owner'
                WHEN e.signal LIKE 'contribution\_%' THEN 'contributor'
                WHEN e.signal = 'consigned' THEN 'consignment_agent'
                WHEN e.signal = 'org_inventory' THEN 'organization_inventory'
                WHEN e.signal = 'org_past_inventory' THEN 'organization_past_inventory'
                WHEN e.signal = 'org_custody' THEN 'custody' END AS role,
           e.organization_id,
           max(e.confidence) AS confidence,
           count(*) AS evidence_count,
           jsonb_agg(DISTINCT e.kind ORDER BY e.kind) AS kinds,
           jsonb_agg(e.evidence_table || ':' || e.evidence_id ORDER BY e.evidence_table, e.evidence_id) AS ids,
           bool_and(e.evidence_table = 'organization_vehicles') AS public_ids,
           min(e.observed_at) AS first_at, max(e.observed_at) AS last_at
    FROM e WHERE e.signal NOT IN ('conflict', 'denial', 'assertion')
    GROUP BY 1, 2, 3),
  veh AS (
    SELECT v.id, v.year, v.make, v.model, v.is_public, v.owner_id = p_user_id AS owner_id_is_user, v.entry_type
    FROM public.vehicles v WHERE v.id IN (SELECT DISTINCT e.vehicle_id FROM e)),
  per_vehicle AS (
    SELECT veh.id, veh.year,
           jsonb_build_object(
             'vehicle_id', veh.id, 'year', veh.year, 'make', veh.make, 'model', veh.model,
             -- A visitor sees owner only when a title backs it; a private purchase, payment or jacket stays unresolved.
             'ownership_class', CASE WHEN (SELECT own FROM viewer) THEN c.ownership_class
                                     WHEN c.ownership_class = 'contributor' THEN c.ownership_class
                                     WHEN c.ownership_class = 'owner' AND c.owner_ids::text LIKE '%ownership_verifications:%' THEN 'owner'
                                     ELSE 'unresolved' END,
             'ownership_confidence', CASE WHEN (SELECT own FROM viewer) OR c.ownership_class = 'contributor'
                                            OR (c.ownership_class = 'owner' AND c.owner_ids::text LIKE '%ownership_verifications:%')
                                          THEN c.confidence END,
             'roles', (SELECT jsonb_agg(jsonb_build_object(
                         'role', r.role, 'organization_id', r.organization_id, 'confidence', r.confidence,
                         'evidence_count', r.evidence_count, 'evidence_kinds', r.kinds,
                         'evidence_ids', CASE WHEN (SELECT own FROM viewer) OR r.public_ids THEN
                                           CASE WHEN r.role = 'contributor' AND r.evidence_count > 50
                                                THEN NULL ELSE r.ids END END,
                         'evidence_ids_via', CASE WHEN r.role = 'contributor' AND r.evidence_count > 50 AND (SELECT own FROM viewer)
                                                  THEN '_profile_vehicle_evidence_v1(user, vehicle)' END,
                         'first_at', r.first_at, 'last_at', r.last_at)
                       ORDER BY r.role, r.organization_id NULLS FIRST)
                       FROM roles r WHERE r.vehicle_id = veh.id
                         AND ((SELECT own FROM viewer)
                              OR r.role = 'contributor'
                              -- visitors see an organization role only from a public organization link, never from a jacket
                              OR (r.role IN ('organization_inventory', 'custody') AND r.kinds ? 'org_link')
                              OR (r.role = 'owner' AND r.kinds ? 'title_verification'))),
             'conflicts', CASE WHEN (SELECT own FROM viewer) THEN c.conflict_ids END,
             'denials', CASE WHEN (SELECT own FROM viewer) THEN c.denial_ids END,
             'asserted', CASE WHEN (SELECT own FROM viewer) THEN
                           jsonb_build_object('owner_id_is_user', coalesce(veh.owner_id_is_user, false), 'entry_type', veh.entry_type) END
           ) AS j
    FROM veh LEFT JOIN c ON c.vehicle_id = veh.id
    WHERE (SELECT own FROM viewer) OR veh.is_public IS TRUE)
  SELECT jsonb_build_object(
    'function', 'profile_vehicle_relationships_read', 'version', 1, 'user_id', p_user_id,
    'evidence_visible', (SELECT own FROM viewer),
    -- Photos are kept as they are filed; this is when the list was last compared with the photos themselves. NULL: no list yet, read from the photos.
    'photos_checked_at', (SELECT b.checked_at FROM public.person_filed_photos_builds b WHERE b.user_id = p_user_id),
    'class_counts', (SELECT jsonb_object_agg(k, n ORDER BY k) FROM (
                       SELECT (p.j ->> 'ownership_class') AS k, count(*) AS n FROM per_vehicle p GROUP BY 1) s),
    'vehicles', (SELECT jsonb_agg(p.j ORDER BY p.year NULLS LAST, p.id) FROM per_vehicle p),
    'rule', 'Roles come from evidence rows only (see _profile_vehicle_evidence_v1). vehicles.owner_id and entry_type are shown under asserted and never count as evidence. Owner needs a title, purchase record or own deal jacket; photos or creating the record make a contributor; anything pointing at ownership without proof is a conflict and leaves the vehicle ambiguous.')
  ) AS _sub(_val);
  RETURN _res;
END;
$function$;


INSERT INTO public.pipeline_registry (table_name, column_name, owned_by, description, do_not_write_directly, write_via)
SELECT t.name, NULL, t.owner, t.what, true, t.via
  FROM (VALUES ('person_filed_photos', 'track_user_image_counts', 'The photos each person filed to a car, one row per photo.', 'triggers trg_user_image_counts_* on vehicle_images'),
               ('person_filed_photos_builds', 'person_filed_photos_check', 'When each person''s filed photos were last compared with vehicle_images.', 'cron person-filed-photos'),
               ('person_filed_photos_missed', 'track_user_image_counts', 'Writes a person''s list of filed photos could not take, until the next comparison.', 'triggers trg_user_image_counts_* on vehicle_images')) AS t (name, owner, what, via)
 WHERE NOT EXISTS (SELECT 1 FROM public.pipeline_registry r WHERE r.table_name = t.name AND r.column_name IS NULL);

DO $job$
BEGIN
  PERFORM cron.schedule('person-filed-photos', '4-59/10 * * * *', $cmd$SET statement_timeout = '60s'; SELECT public.person_filed_photos_check();$cmd$);
  IF NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'person-filed-photos') THEN
    PERFORM public.job_registry_register('person-filed-photos', 'library',
      'Builds each person''s list of filed photos and compares it with the photos once a day. The builder history on a profile reads the list.',
      60000, 7, 0.2, interval '1 day', 0.01,
      'One person a run, five people; a run with nobody due reads one small table. The largest account''s photos took 7.2 s from a cold disk (production, 2026-12-30).',
      'migration 20261231005430_person_filed_photos', false, 3, 'supabase/migrations/20261231005430_person_filed_photos.sql');
  END IF;
END $job$;

RESET lock_timeout;
RESET statement_timeout;

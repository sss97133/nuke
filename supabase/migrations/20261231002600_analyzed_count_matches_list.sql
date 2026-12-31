-- "Analyzed" counts the photos the Analyzed list shows, and the list has one fixed order, so it can be read a page at a time.
--
-- Merge after 20261231001800_read_photos_counted, whose three bodies this starts from; the guard refuses any other.
--
--   track_user_image_counts, backfill_user_image_counts   n_capture_analyzed leaves out copies (is_duplicate), as the list always has.
--       Largest account, 2026-12-30: 11,028 read, 274 of them copies of another photo, 10,754 listed. After the recount the count is 10,754 too.
--   get_user_analyzed_photos   photos with the same time are ordered by id. 281 of the 10,754 share a time with another; by time alone
--       their order could change between two pages, and a photo on the edge would be skipped or sent twice.
--       The first page also stops once it is full: 185,363 page visits -> 9,501 for that account (EXPLAIN ANALYZE, 500 photos). Before,
--       every page read all 13,626 phone photos; with cold pages that took 6.1 s (11,707 pages from disk). Later pages read further.
--
-- No row is written here. The recount after 20261231001800 is needed once, after both have deployed; if it already ran, run it again:
--   SELECT DISTINCT format('SELECT public.backfill_user_image_counts(%L, %L, %L)', user_id, make_date(y, 1, 1), make_date(y + 1, 1, 1))
--     FROM (SELECT user_id, extract(year FROM taken_day)::int AS y FROM public.user_image_counts WHERE n_capture <> 0 AND taken_day IS NOT NULL) d
--   \gexec
--
-- Contract: supabase/sql/test_analyzed_count_matches_list.sql
-- Undo: supabase/sql/revert_20261231002600_analyzed_count_matches_list.sql, then the same recount.
SET lock_timeout = '5s';
SET statement_timeout = '30s';

DO $guard$
DECLARE r record;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.get_user_analyzed_photos(uuid,integer,integer)', '157b304ee745f5bd0b3f24befa2e10f7', '9670dc12a13f55098f850aebc28bc99c'),
    ('public.track_user_image_counts()', 'd04ebdfa5ec783fbde28048b9cc5101a', 'dc5fdaa2ff65f79a1ec34c9afbc509ed'),
    ('public.backfill_user_image_counts(uuid,date,date)', '3db5f86ce52d8e537988a493e8fcb16a', '95bec77c07ca8db708e51fe965edd39b')) v(fn, was, is_now)
  LOOP
    IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = r.fn::regprocedure) NOT IN (r.was, r.is_now) THEN
      RAISE EXCEPTION '% is not the body of 20261231001800_read_photos_counted; deploy that first, or read it again', r.fn USING ERRCODE = '55000';
    END IF;
  END LOOP;
END $guard$;

CREATE OR REPLACE FUNCTION public.get_user_analyzed_photos(p_user_id uuid, p_limit integer DEFAULT 120, p_offset integer DEFAULT 0)
 RETURNS SETOF jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT jsonb_build_object(
    'id', t.id, 'url', t.image_url, 'thumb', COALESCE(t.thumbnail_url, t.image_url),
    'vehicle_id', t.vehicle_id, 'taken_at', t.taken_at, 'file_name', t.file_name,
    'scene', CASE WHEN r.labelled THEN (SELECT substring(l from 7) FROM unnest(t.labels) l WHERE l LIKE 'scene:%' LIMIT 1) ELSE k.scene END,
    'phase', (SELECT substring(l from 7) FROM unnest(t.labels) l WHERE l LIKE 'phase:%'  LIMIT 1),
    'intent', (SELECT substring(l from 8) FROM unnest(t.labels) l WHERE l LIKE 'intent:%' LIMIT 1),
    'components', CASE WHEN r.labelled
      THEN (SELECT jsonb_agg(l) FROM unnest(t.labels) l
              WHERE l NOT LIKE 'scene:%' AND l NOT LIKE 'phase:%' AND l NOT LIKE 'intent:%')
      -- The classifier's words. A type the app has no scene for is written out; 'other' only when nothing else is known.
      ELSE (SELECT jsonb_agg(x.line ORDER BY x.o)
              FROM (VALUES (1, CASE WHEN k.scene IS NULL AND (r.type <> 'other' OR r.said IS NULL)
                                    THEN upper(left(r.type, 1)) || replace(substr(r.type, 2), '_', ' ') END),
                           (2, r.said)) x(o, line)
             WHERE x.line IS NOT NULL) END,
    'analyzed_at', t.analyzed_at, 'analyzed_by', t.analyzed_by)
  FROM (
    SELECT vi.id, vi.image_url, vi.thumbnail_url, vi.vehicle_id, vi.taken_at, vi.file_name, vi.labels,
           vi.ai_scan_metadata->'classification' AS reading,
           vi.order_at,
           COALESCE(vi.vision_analyzed_at, (vi.ai_scan_metadata->>'processed_at')::timestamptz, vi.ai_processing_completed_at) AS analyzed_at,
           NULLIF(vi.ai_scan_metadata->>'pipeline_version','') AS analyzed_by
    -- Walked newest first along idx_vehicle_images_user_contrib_day, so a page stops when it is full. Without OFFSET 0 the planner
    -- folds this in, expects one row, and reads every photo of the person before it sorts. Every photo with a person has a date.
    FROM (SELECT w.*, COALESCE(w.taken_at, w.created_at) AS order_at FROM public.vehicle_images w
           WHERE w.user_id = p_user_id ORDER BY COALESCE(w.taken_at, w.created_at) DESC OFFSET 0) vi
    WHERE auth.uid() = p_user_id
      AND vi.source = 'capture_relay_ios'
      AND vi.ai_processing_status IN ('analyzed','completed')
      AND COALESCE(vi.is_duplicate, false) = false
      -- A photo that was read but says nothing is counted, not listed: its card would be blank.
      AND (cardinality(vi.labels) > 0
           OR btrim(vi.ai_scan_metadata->'classification'->>'image_type') <> ''
           OR btrim(regexp_replace(vi.ai_scan_metadata->'classification'->>'description', '\s*\[Apple ML:[^\]]*\]\s*$', '')) <> '')
    ORDER BY vi.order_at DESC, vi.id
    LIMIT GREATEST(p_limit,0) OFFSET GREATEST(p_offset,0)
  ) t
  CROSS JOIN LATERAL (
    SELECT coalesce(cardinality(t.labels), 0) > 0 AS labelled,
           NULLIF(btrim(t.reading->>'image_type'), '') AS type,
           NULLIF(btrim(regexp_replace(t.reading->>'description', '\s*\[Apple ML:[^\]]*\]\s*$', '')), '') AS said) r
  -- The classifier's types in the words the app draws as a scene (PhotoReadingField).
  LEFT JOIN (VALUES ('vehicle_exterior', 'body_exterior'), ('vehicle_interior', 'body_interior'), ('engine_bay', 'engine_bay'),
                    ('undercarriage', 'undercarriage'), ('receipt_document', 'receipt_document'), ('vin_plate', 'data_plate'),
                    ('drawing', 'hand_drawn_diagram')) k(type, scene) ON k.type = r.type
  ORDER BY t.order_at DESC, t.id;
$function$;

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
  END IF;
  RETURN NULL;
END
$function$;

CREATE OR REPLACE FUNCTION public.backfill_user_image_counts(p_user_id uuid, p_from date, p_to date)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_lo timestamptz := p_from::timestamp AT TIME ZONE 'UTC';
  v_hi timestamptz := p_to::timestamp AT TIME ZONE 'UTC';
  v_rows integer;
BEGIN
  IF p_user_id IS NULL OR (p_from IS NULL) <> (p_to IS NULL) THEN
    RAISE EXCEPTION 'backfill_user_image_counts: a user and both band ends (or neither) are required';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtext('public.user_image_counts'));

  WITH src AS MATERIALIZED (
    SELECT vi.id, vi.user_id, vi.created_at, vi.taken_at, vi.source, vi.ai_processing_status, vi.vehicle_id,
           vi.updated_at, vi.is_duplicate, (vi.is_superseded IS NOT TRUE AND vi.ai_scan_metadata ? 'byok_deep_analysis') AS deep
    FROM public.vehicle_images vi
    WHERE vi.user_id = p_user_id
      AND ((p_from IS NULL AND coalesce(vi.taken_at, vi.created_at) IS NULL)
        OR (coalesce(vi.taken_at, vi.created_at) >= v_lo AND coalesce(vi.taken_at, vi.created_at) < v_hi))
  ),
  cleared AS (
    DELETE FROM public.user_image_counts c
    WHERE c.user_id = p_user_id
      AND ((p_from IS NULL AND c.taken_day IS NULL) OR (c.taken_day >= p_from AND c.taken_day < p_to))
  ),
  counted AS (
    INSERT INTO public.user_image_counts (user_id, taken_day, created_day, n_all, n_owned, n_capture,
      n_capture_analyzed, n_capture_pending, n_capture_filed, n_capture_taken)
    SELECT s.user_id,
           (coalesce(s.taken_at, s.created_at) AT TIME ZONE 'UTC')::date,
           (s.created_at AT TIME ZONE 'UTC')::date,
           count(*),
           count(*) FILTER (WHERE s.source NOT IN ('bat_import','bat_listing','external_import','organization_import','scraper','scraped')),
           count(*) FILTER (WHERE s.source = 'capture_relay_ios'),
           count(*) FILTER (WHERE s.source = 'capture_relay_ios' AND s.ai_processing_status IN ('analyzed','completed') AND s.is_duplicate IS NOT TRUE),
           count(*) FILTER (WHERE s.source = 'capture_relay_ios' AND s.ai_processing_status IN ('pending','processing','queued')),
           count(*) FILTER (WHERE s.source = 'capture_relay_ios' AND s.vehicle_id IS NOT NULL),
           count(*) FILTER (WHERE s.source = 'capture_relay_ios' AND s.taken_at IS NOT NULL)
    FROM src s
    GROUP BY 1, 2, 3
  ),
  listed AS (
    -- a row a trigger already wrote is as new as this snapshot or newer
    INSERT INTO public.user_image_deep_reads (image_id, user_id, updated_at)
    SELECT s.id, s.user_id, s.updated_at FROM src s WHERE s.deep
    ON CONFLICT (image_id) DO NOTHING
  )
  SELECT count(*) INTO v_rows FROM src;
  RETURN v_rows;
END
$function$;

COMMENT ON COLUMN public.user_image_counts.n_capture_analyzed IS 'capture_relay_ios rows that were read: ai_processing_status completed, or analyzed (the run of 2026-06-12 and 13) and is not marked a copy (is_duplicate), as get_user_analyzed_photos lists them. Unit: count (signed). Source: vehicle_images.ai_processing_status, is_duplicate. Grain: one key. Clock: as of recorded_at.';

RESET lock_timeout;
RESET statement_timeout;

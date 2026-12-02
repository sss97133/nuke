-- guardrail-allow(testimony-write): record_vehicle_image_phashes: fills the derived phash/dhash columns only where NULL, never overwrites a stored value, one run row per landing; the photo row itself (url, source, time, owner) is untouched.
-- guardrail-allow(testimony-write): link_near_duplicate_vehicle_images: sets the existing is_duplicate/duplicate_of marker that retire_duplicate_vehicle_image sets, with the before-image logged to capture_exact_copy_log per row and undone by revert_duplicate_image_run; supersedes, never deletes.
-- guardrail-allow(testimony-write): revert_duplicate_image_run: the live revert writer of 20261122000500, redefined with the same two UPDATEs; only its writer filter widens to admit this linker's runs.
-- Cross-source near-duplicate photos: one physical photo counts once even when it reaches a vehicle through several
-- channels (owner's phone relay, iPhoto, SSD sweep, and the same frames re-uploaded to a listing site).
--
-- Why. On 2026-12-02 the proof vehicle (20d21fb0) held 978 vehicle_images rows: bat_import 487, capture_relay_ios 422,
-- iphoto 44, ssd_blast 14, imessage_thread 10, daily_receipt 1; vehicles.image_count read 955. 477 of the 487 listing
-- URLs carry the owner's own iPhone file number (IMG_####): the listing gallery is largely his shots re-imported, so
-- the same photo counted once per channel. No live path compared across channels:
--   - retire_duplicate_vehicle_image (20261122000500) needs a hard key (file_hash, image_url, asset id); a listing site
--     re-encodes and resizes, so the bytes never match;
--   - flag_cross_sweep_moment_duplicates buckets on taken_at; listing rows carry none;
--   - flag_image_burst_duplicates reads vehicle_images.phash, which was NULL on all 978 rows (dhash was filled only on
--     the 422 relay rows, by a recipe no repo file documents);
--   - the edge function dedup-vehicle-images (deployed, no caller) asks the storage render endpoint for a 9x8 thumbnail,
--     which a listing URL does not serve, chains matches by union-find, and writes the marker with a raw UPDATE.
--
-- Rows involved (no new table keyed by a photo):
--   vehicle_images.phash            the 64-bit pHash, 16 hex, filled only where NULL by record_vehicle_image_phashes
--                                    (algorithm named on the run row and on the rule row)
--   vehicle_images.is_duplicate / duplicate_of
--                                    the existing marker every gallery, count and cover reader honours
--                                    (vehicle_image_gallery_eligible, update_vehicle_image_count, sync_vehicle_primary_image)
--   capture_exact_copy_log          the existing revert log of that marker (allowlisted, 2026-11-12); this writer adds
--                                    writer 'link_near_duplicate_vehicle_images', matched_on 'phash'
--   image_near_duplicate_rules      new, one row per rule: thresholds and the sample check that set them
--   image_near_duplicate_runs       new, vehicle grain: one row per hash landing or link run (the rows/day gauge)
--
-- The rule (link_near_duplicate_vehicle_images): candidates are the vehicle's rows that are not superseded, not already
-- a duplicate, have a 16-hex phash and a stored picture. Two rows are the same photo when their pHash Hamming distance is
-- at most rule.max_phash_distance, their dHash distance at most rule.max_dhash_distance, and, when both carry a capture clock, the clocks agree within
-- rule.max_clock_gap_seconds after a whole-hour zone offset (so two burst frames of one subject stay two photos).
-- Rows are walked in evidence order (earliest taken_at, then the original over the re-upload: is_external false
-- before true, then the row carrying a reading, then the larger file, then id); each row links straight to the nearest
-- canonical already chosen (no chaining), or becomes a canonical itself. Only a gallery-eligible row can be a canonical,
-- so the photo stays visible. A copy that carries an active reviewed reading is refused (trg_withdraw_reviewed_image_analysis
-- would strip it); it stays counted and is reported as held. Nothing is deleted; the per-run revert is
-- revert_duplicate_image_run, which now also restores this writer's rows.
--
-- The count readers and the profile use is the existing vehicles.image_count (update_vehicle_image_count counts
-- gallery-eligible rows, which excludes is_duplicate). vehicle_photo_identity_counts(vehicle) returns the breakdown
-- (rows, distinct photos, linked copies by source pair, unhashed and unassessed rows) for the service role.
--
-- Jobs: pg_cron 'image-near-duplicate-link' (every 30 min) links vehicles whose newest hash landing is newer than their
-- newest link run, bounded to 1 vehicle x 25 links a run (each mark fires the per-row image_count trigger, about 60 ms on a 960-row vehicle, 2026-12-02) under the 10 s statement timeout. Hashes come from scripts/images/perceptual-hash-images.py
-- (.github/workflows/image-perceptual-hash.yml, hourly, bounded), which reads image_perceptual_hash_pending.
--
-- Service role only. Contract: supabase/sql/test_vehicle_image_near_duplicate_links.sql.
BEGIN;
SET LOCAL statement_timeout = '60s';
SET LOCAL lock_timeout = '5s';

DO $guard$
BEGIN
  IF to_regclass('public.capture_exact_copy_log') IS NULL
     OR to_regprocedure('public.compute_vehicle_activity(uuid)') IS NULL
     OR to_regprocedure('public.vehicle_image_holds_wrong_bytes(uuid)') IS NULL
     OR to_regprocedure('public.vehicle_image_gallery_eligible(public.vehicle_images)') IS NULL
     OR to_regprocedure('public.revert_duplicate_image_run(uuid,uuid,integer)') IS NULL THEN
    RAISE EXCEPTION 'near-duplicate links: a prerequisite (capture_exact_copy_log, compute_vehicle_activity, vehicle_image_holds_wrong_bytes, vehicle_image_gallery_eligible, revert_duplicate_image_run) is missing';
  END IF;
  IF (SELECT count(*) FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'capture_exact_copy_log'
        AND column_name IN ('run_id', 'image_id', 'original_id', 'prior', 'signature', 'writer', 'vehicle_id', 'kept_vehicle_id',
                            'matched_on', 'match_value', 'reason', 'actor', 'before_image', 'reverted_at', 'reverted_by', 'revert_note')) <> 16 THEN
    RAISE EXCEPTION 'near-duplicate links: capture_exact_copy_log drifted from the shape 20261122000500 left';
  END IF;
END $guard$;

-- 1. The rule rows ------------------------------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.image_near_duplicate_rules (
  rule_id text PRIMARY KEY,
  hash_algo text NOT NULL,
  max_phash_distance smallint NOT NULL CHECK (max_phash_distance BETWEEN 0 AND 24),
  max_dhash_distance smallint NOT NULL CHECK (max_dhash_distance BETWEEN 0 AND 24),
  max_clock_gap_seconds integer NOT NULL CHECK (max_clock_gap_seconds BETWEEN 0 AND 600),
  active boolean NOT NULL DEFAULT false,
  verified jsonb NOT NULL,
  note text,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS image_near_duplicate_rules_one_active ON public.image_near_duplicate_rules (active) WHERE active;
ALTER TABLE public.image_near_duplicate_rules ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.image_near_duplicate_rules IS
  'Rule rows for cross-source near-duplicate photos (link_near_duplicate_vehicle_images): the hash algorithm, the largest '
  'pHash and dHash Hamming distances (both must hold) that are still the same photo, the capture-clock agreement two clocked rows need, and in '
  'verified the sample check that set them (vehicle, pairs viewed, precision; an agent''s judgment, labelled). One active row.';

-- 2. Runs, vehicle grain ------------------------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.image_near_duplicate_runs (
  run_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  vehicle_id uuid NOT NULL REFERENCES public.vehicles(id),
  kind text NOT NULL CHECK (kind IN ('hash', 'link')),
  rule_id text REFERENCES public.image_near_duplicate_rules(rule_id),
  hash_algo text,
  actor text NOT NULL,
  rows_in integer NOT NULL DEFAULT 0,
  rows_written integer NOT NULL DEFAULT 0,
  result jsonb NOT NULL DEFAULT '{}'::jsonb,
  started_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  finished_at timestamptz,
  CHECK (kind <> 'hash' OR hash_algo IS NOT NULL),
  CHECK (kind <> 'link' OR rule_id IS NOT NULL)
);
CREATE INDEX IF NOT EXISTS image_near_duplicate_runs_vehicle_kind ON public.image_near_duplicate_runs (vehicle_id, kind, started_at DESC);
CREATE INDEX IF NOT EXISTS image_near_duplicate_runs_started ON public.image_near_duplicate_runs (started_at DESC);
ALTER TABLE public.image_near_duplicate_runs ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.image_near_duplicate_runs IS
  'One row per landing of perceptual hashes (kind hash, record_vehicle_image_phashes) or per near-duplicate link run '
  '(kind link, link_near_duplicate_vehicle_images, not written for a dry run) on one vehicle. rows_written per day and '
  'the newest started_at are the gauges; the cron job image-near-duplicate-link picks vehicles whose newest hash run is '
  'newer than their newest link run.';

-- 3. The log accepts the new writer --------------------------------------------------------------------------------------
ALTER TABLE public.capture_exact_copy_log DROP CONSTRAINT IF EXISTS capture_exact_copy_log_retire_fields;
ALTER TABLE public.capture_exact_copy_log ADD CONSTRAINT capture_exact_copy_log_retire_fields CHECK (
  writer = 'capture_exact_copy_v1'
  OR (writer = 'retire_duplicate_vehicle_image'
      AND matched_on IS NOT NULL AND matched_on IN ('file_hash', 'image_url', 'asset_uuid') AND match_value IS NOT NULL
      AND reason IS NOT NULL AND btrim(reason) <> '' AND actor IS NOT NULL AND before_image IS NOT NULL)
  OR (writer = 'link_near_duplicate_vehicle_images'
      AND matched_on = 'phash' AND match_value IS NOT NULL
      AND reason IS NOT NULL AND btrim(reason) <> '' AND before_image IS NOT NULL));
COMMENT ON TABLE public.capture_exact_copy_log IS
  'Revert log of photo rows marked is_duplicate of another row, one row per (run, photo). Writers: capture_exact_copy_v1 '
  '(unfiled byte-identical copies; revert capture_exact_copy_revert_v1), retire_duplicate_vehicle_image (a second copy '
  'proven by file_hash, image_url or asset id) and link_near_duplicate_vehicle_images (a copy within the active '
  'image_near_duplicate_rules pHash distance, e.g. a listing re-upload of the owner''s photo; match_value holds the '
  'distance, clock gap and rule); before_image = the row as it was; revert revert_duplicate_image_run. Holds no reading.';

-- 4. Hash landing --------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.record_vehicle_image_phashes(p_vehicle_id uuid, p_rows jsonb, p_hash_algo text, p_actor text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE
  v_in int;
  v_bad int;
  v_written int;
  v_run uuid;
BEGIN
  IF p_vehicle_id IS NULL OR nullif(btrim(p_hash_algo), '') IS NULL OR nullif(btrim(p_actor), '') IS NULL
     OR jsonb_typeof(p_rows) IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'record_vehicle_image_phashes: vehicle, rows (array), hash algorithm and actor are required' USING ERRCODE = '22004';
  END IF;
  v_in := jsonb_array_length(p_rows);
  IF v_in > 1000 THEN
    RAISE EXCEPTION 'record_vehicle_image_phashes: at most 1000 rows per call (got %)', v_in USING ERRCODE = '22023';
  END IF;
  SELECT count(*) INTO v_bad FROM jsonb_array_elements(p_rows) e
   WHERE coalesce(e->>'phash', '') !~ '^[0-9a-f]{16}$' OR coalesce(e->>'dhash', '') !~ '^[0-9a-f]{16}$'
      OR coalesce(e->>'image_id', '') !~* '^[0-9a-f-]{36}$';
  IF v_bad > 0 THEN
    RAISE EXCEPTION 'record_vehicle_image_phashes: % rows lack an image_id or a 16-hex phash and dhash', v_bad USING ERRCODE = '22023';
  END IF;

  -- fill only where empty: a stored hash is never overwritten (another writer may have made it; the iOS relay fills
  -- dhash with a recipe that differs from imagehash's by at most 3 bits on the 422 relay rows read 2026-12-02)
  UPDATE public.vehicle_images vi
     SET phash = coalesce(vi.phash, e.phash), dhash = coalesce(vi.dhash, e.dhash)
    FROM (SELECT DISTINCT ON ((x->>'image_id')::uuid) (x->>'image_id')::uuid AS image_id, x->>'phash' AS phash, x->>'dhash' AS dhash
            FROM jsonb_array_elements(p_rows) x) e
   WHERE vi.id = e.image_id AND vi.vehicle_id = p_vehicle_id AND (vi.phash IS NULL OR vi.dhash IS NULL);
  GET DIAGNOSTICS v_written = ROW_COUNT;

  INSERT INTO public.image_near_duplicate_runs (vehicle_id, kind, hash_algo, actor, rows_in, rows_written, result, finished_at)
  VALUES (p_vehicle_id, 'hash', p_hash_algo, p_actor, v_in, v_written,
          jsonb_build_object('skipped_not_on_vehicle_or_already_hashed', v_in - v_written), clock_timestamp())
  RETURNING run_id INTO v_run;
  RETURN jsonb_build_object('run_id', v_run, 'vehicle_id', p_vehicle_id, 'rows_in', v_in, 'upserted', v_written);
END $function$;

-- Rows of one vehicle that still need a hash (bounded).
CREATE OR REPLACE FUNCTION public.image_perceptual_hash_pending(p_vehicle_id uuid, p_limit integer DEFAULT 500)
 RETURNS TABLE (id uuid, image_url text, source text)
 LANGUAGE sql
 STABLE
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  SELECT vi.id, vi.image_url, vi.source
    FROM public.vehicle_images vi
   WHERE vi.vehicle_id = p_vehicle_id
     AND (vi.phash IS NULL OR vi.dhash IS NULL)
     AND coalesce(vi.is_superseded, false) = false
     AND coalesce(vi.is_duplicate, false) = false
     AND vi.image_url ~* '^https://'
   ORDER BY vi.created_at, vi.id
   LIMIT least(greatest(coalesce(p_limit, 500), 1), 1000)
$function$;

-- Vehicles the hash job should visit: a vehicle with an account holder (vehicles.user_id, where owner uploads land) on a
-- monitored auction (live, or ended in the last 30 days), with rows still unhashed. Driven from idx_vehicles_user_id and
-- idx_monitored_auctions_vehicle: 160 candidates, 1 match, 1.3 ms on 2026-12-02. (Driving from the 7,373 monitored lots
-- and probing vehicle_images for an owner original hit the 10 s statement timeout.)
CREATE OR REPLACE FUNCTION public.image_near_duplicate_due_vehicles(p_limit integer DEFAULT 3)
 RETURNS TABLE (vehicle_id uuid, unhashed integer)
 LANGUAGE sql
 STABLE
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  SELECT v.id, u.n::int
    FROM public.vehicles v
    CROSS JOIN LATERAL (
      SELECT count(*) AS n
        FROM public.vehicle_images vi
       WHERE vi.vehicle_id = v.id
         AND (vi.phash IS NULL OR vi.dhash IS NULL) AND vi.image_url ~* '^https://'
         AND coalesce(vi.is_superseded, false) = false AND coalesce(vi.is_duplicate, false) = false
    ) u
   WHERE v.user_id IS NOT NULL
     AND EXISTS (SELECT 1 FROM public.monitored_auctions ma
                  WHERE ma.vehicle_id = v.id AND (ma.is_live OR ma.auction_end_time > now() - interval '30 days'))
     AND u.n > 0
   ORDER BY u.n DESC, v.id
   LIMIT least(greatest(coalesce(p_limit, 3), 1), 20)
$function$;

-- 5. The linker ----------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.link_near_duplicate_vehicle_images(
  p_vehicle_id uuid, p_actor text, p_dry_run boolean DEFAULT true, p_max_links integer DEFAULT 100, p_rule_id text DEFAULT NULL)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE
  r public.image_near_duplicate_rules%ROWTYPE;
  c record;
  best record;
  v_run uuid := gen_random_uuid();
  v_links int := 0;
  v_written int := 0;
  v_held int := 0;
  v_groups int := 0;
  v_candidates int;
  v_activity boolean := false;
  v_pairs jsonb;
  v_sample jsonb := '[]'::jsonb;
  v_held_rows jsonb := '[]'::jsonb;
  k public.vehicle_images%ROWTYPE;
BEGIN
  IF p_vehicle_id IS NULL OR nullif(btrim(p_actor), '') IS NULL THEN
    RAISE EXCEPTION 'link_near_duplicate_vehicle_images: vehicle and actor are required' USING ERRCODE = '22004';
  END IF;
  IF p_rule_id IS NULL THEN
    SELECT * INTO r FROM public.image_near_duplicate_rules WHERE active;
  ELSE
    SELECT * INTO r FROM public.image_near_duplicate_rules WHERE rule_id = p_rule_id;
  END IF;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('status', 'refused', 'reason', 'no_rule', 'rule_id', p_rule_id);
  END IF;

  -- no IF EXISTS: its NOTICE would stall the pg_cron launcher (scripts/guardrails/cron-notice-prefix.mjs)
  IF to_regclass('pg_temp._nd_cand') IS NOT NULL THEN DROP TABLE pg_temp._nd_cand; END IF;
  CREATE TEMP TABLE _nd_cand ON COMMIT DROP AS
  SELECT vi.id, vi.source, vi.taken_at, vi.user_id, vi.is_primary,
         ('x' || vi.phash)::bit(64) AS ph,
         ('x' || vi.dhash)::bit(64) AS dh,
         coalesce(vi.is_external, false) AS is_copy_channel,
         EXISTS (SELECT 1 FROM public.image_observations io
                  WHERE io.image_id = vi.id AND io.is_active AND io.agent_version = 'reviewed_image_analysis_v1') AS has_reading,
         public.vehicle_image_gallery_eligible(vi) AS eligible,
         row_number() OVER (ORDER BY vi.taken_at ASC NULLS LAST, coalesce(vi.is_external, false),
                            (EXISTS (SELECT 1 FROM public.image_observations io
                                      WHERE io.image_id = vi.id AND io.is_active
                                        AND io.agent_version = 'reviewed_image_analysis_v1')) DESC,
                            vi.file_size DESC NULLS LAST, vi.id) AS ord,
         NULL::uuid AS canonical_id, NULL::int AS dist, NULL::int AS ddist, NULL::numeric AS gap_s, false AS is_canonical
    FROM public.vehicle_images vi
   WHERE vi.vehicle_id = p_vehicle_id
     AND coalesce(vi.is_superseded, false) = false
     AND coalesce(vi.is_duplicate, false) = false
     AND vi.phash ~ '^[0-9a-f]{16}$'
     AND vi.dhash ~ '^[0-9a-f]{16}$'
     AND vi.image_url ~* '^https://'
     AND NOT public.vehicle_image_holds_wrong_bytes(vi.id);
  GET DIAGNOSTICS v_candidates = ROW_COUNT;
  CREATE INDEX ON _nd_cand (ord);

  -- walk in evidence order; each row links straight to the nearest canonical already chosen, or becomes one
  FOR c IN SELECT * FROM _nd_cand ORDER BY ord LOOP
    SELECT k2.id, bit_count(k2.ph # c.ph)::int AS dist, bit_count(k2.dh # c.dh)::int AS ddist,
           CASE WHEN k2.taken_at IS NOT NULL AND c.taken_at IS NOT NULL
                THEN abs(extract(epoch FROM (c.taken_at - k2.taken_at))) END AS gap_s
      INTO best
      FROM _nd_cand k2
     WHERE k2.is_canonical
       AND bit_count(k2.ph # c.ph) <= r.max_phash_distance
       AND bit_count(k2.dh # c.dh) <= r.max_dhash_distance
       AND (k2.taken_at IS NULL OR c.taken_at IS NULL
            OR (abs(extract(epoch FROM (c.taken_at - k2.taken_at))) <= 14 * 3600
                AND least(mod(abs(extract(epoch FROM (c.taken_at - k2.taken_at)))::numeric, 3600),
                          3600 - mod(abs(extract(epoch FROM (c.taken_at - k2.taken_at)))::numeric, 3600)) <= r.max_clock_gap_seconds))
     ORDER BY bit_count(k2.ph # c.ph) + bit_count(k2.dh # c.dh), k2.ord
     LIMIT 1;
    IF best.id IS NULL THEN
      IF c.eligible THEN
        UPDATE _nd_cand SET is_canonical = true WHERE id = c.id;
        v_groups := v_groups + 1;
      END IF;
    ELSIF c.has_reading OR c.is_primary THEN
      -- marking it would strip its reading (or move the cover): it stays counted, and serves as a canonical itself
      v_held := v_held + 1;
      UPDATE _nd_cand SET is_canonical = c.eligible, canonical_id = best.id, dist = best.dist, ddist = best.ddist, gap_s = best.gap_s WHERE id = c.id;
      IF jsonb_array_length(v_held_rows) < 50 THEN
        v_held_rows := v_held_rows || jsonb_build_object('image_id', c.id, 'canonical', best.id, 'phash_distance', best.dist,
                         'dhash_distance', best.ddist, 'reason', CASE WHEN c.has_reading THEN 'copy_holds_reading' ELSE 'copy_is_cover' END);
      END IF;
    ELSE
      UPDATE _nd_cand SET canonical_id = best.id, dist = best.dist, ddist = best.ddist, gap_s = best.gap_s WHERE id = c.id;
      v_links := v_links + 1;
    END IF;
  END LOOP;

  SELECT coalesce(jsonb_object_agg(pair, n), '{}'::jsonb) INTO v_pairs FROM (
    SELECT d.source || ' -> ' || k3.source AS pair, count(*) AS n
      FROM _nd_cand d JOIN _nd_cand k3 ON k3.id = d.canonical_id
     WHERE NOT (d.has_reading OR d.is_primary)
     GROUP BY 1) s;

  IF p_dry_run THEN
    SELECT coalesce(jsonb_agg(x), '[]'::jsonb) INTO v_sample FROM (
      SELECT jsonb_build_object('image_id', d.id, 'source', d.source, 'canonical', d.canonical_id, 'phash_distance', d.dist,
                                'dhash_distance', d.ddist, 'clock_gap_s', d.gap_s) AS x
        FROM _nd_cand d WHERE d.canonical_id IS NOT NULL AND NOT (d.has_reading OR d.is_primary)
       ORDER BY d.dist + d.ddist DESC, d.ord LIMIT 200) s;
    RETURN jsonb_build_object('status', 'dry_run', 'vehicle_id', p_vehicle_id, 'rule_id', r.rule_id,
      'candidates', v_candidates, 'distinct_among_candidates', v_candidates - v_links,
      'links', v_links, 'held', v_held, 'by_source_pair', v_pairs, 'held_rows', v_held_rows, 'links_sample', v_sample);
  END IF;

  FOR c IN
    SELECT d.* FROM _nd_cand d
     WHERE d.canonical_id IS NOT NULL AND NOT (d.has_reading OR d.is_primary)
     ORDER BY d.ord
     LIMIT greatest(coalesce(p_max_links, 100), 0)
  LOOP
    PERFORM 1 FROM public.vehicle_images WHERE id IN (c.id, c.canonical_id) ORDER BY id FOR UPDATE;
    SELECT * INTO k FROM public.vehicle_images WHERE id = c.id;
    -- re-check under the lock: the copy and its canonical are still live and unmarked
    CONTINUE WHEN coalesce(k.is_duplicate, false) OR coalesce(k.is_superseded, false) OR k.vehicle_id IS DISTINCT FROM p_vehicle_id;
    CONTINUE WHEN NOT EXISTS (SELECT 1 FROM public.vehicle_images o WHERE o.id = c.canonical_id
                                AND coalesce(o.is_duplicate, false) = false AND coalesce(o.is_superseded, false) = false);

    INSERT INTO public.capture_exact_copy_log (run_id, image_id, original_id, user_id, file_hash, prior, signature, writer,
      vehicle_id, kept_vehicle_id, matched_on, match_value, reason, actor, before_image)
    VALUES (v_run, k.id, c.canonical_id, k.user_id, k.file_hash,
      jsonb_build_object('is_duplicate', k.is_duplicate, 'duplicate_of', k.duplicate_of, 'is_primary', k.is_primary),
      encode(sha256(convert_to(concat_ws('|', 'link_near_duplicate_vehicle_images', v_run, k.id, c.canonical_id, c.dist, r.rule_id), 'UTF8')), 'hex'),
      'link_near_duplicate_vehicle_images', p_vehicle_id, p_vehicle_id, 'phash',
      format('phash_distance=%s;dhash_distance=%s;clock_gap_s=%s;rule=%s', c.dist, c.ddist, coalesce(c.gap_s::text, 'none'), r.rule_id),
      format('near-duplicate of %s (%s copy of %s); actor %s', c.canonical_id, c.source,
             (SELECT source FROM _nd_cand WHERE id = c.canonical_id), p_actor),
      NULL, to_jsonb(k));

    UPDATE public.vehicle_images
       SET is_duplicate = true, duplicate_of = c.canonical_id, is_primary = false, updated_at = now()
     WHERE id = k.id;
    v_written := v_written + 1;
    IF k.user_id IS NOT NULL AND k.taken_at IS NOT NULL THEN v_activity := true; END IF;
  END LOOP;

  IF v_activity THEN PERFORM public.compute_vehicle_activity(p_vehicle_id); END IF;

  INSERT INTO public.image_near_duplicate_runs (run_id, vehicle_id, kind, rule_id, actor, rows_in, rows_written, result, finished_at)
  VALUES (v_run, p_vehicle_id, 'link', r.rule_id, p_actor, v_candidates, v_written,
          jsonb_build_object('links_found', v_links, 'linked', v_written, 'remaining', v_links - v_written, 'held', v_held,
                             'groups', v_groups, 'by_source_pair', v_pairs, 'held_rows', v_held_rows,
                             'activity_recomputed', v_activity),
          clock_timestamp());

  RETURN jsonb_build_object('status', 'linked', 'run_id', v_run, 'vehicle_id', p_vehicle_id, 'rule_id', r.rule_id,
    'candidates', v_candidates, 'links_found', v_links, 'linked', v_written, 'remaining', v_links - v_written,
    'held', v_held, 'by_source_pair', v_pairs);
END $function$;

-- The job body: vehicles whose newest hash landing is newer than their newest link run.
CREATE OR REPLACE FUNCTION public.link_near_duplicates_due(p_vehicles integer DEFAULT 5, p_max_links integer DEFAULT 100)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE
  v record;
  res jsonb;
  out jsonb := '[]'::jsonb;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.image_near_duplicate_rules WHERE active) THEN
    RETURN jsonb_build_object('status', 'no_active_rule');
  END IF;
  FOR v IN
    SELECT h.vehicle_id
      FROM (SELECT vehicle_id, max(started_at) AS hashed_at FROM public.image_near_duplicate_runs
             WHERE kind = 'hash' AND rows_written > 0 GROUP BY vehicle_id) h
      LEFT JOIN (SELECT vehicle_id, max(started_at) AS linked_at,
                        (array_agg(result->>'remaining' ORDER BY started_at DESC))[1]::int AS remaining
                   FROM public.image_near_duplicate_runs WHERE kind = 'link' GROUP BY vehicle_id) l USING (vehicle_id)
     WHERE l.linked_at IS NULL OR l.linked_at < h.hashed_at OR coalesce(l.remaining, 0) > 0
     ORDER BY h.hashed_at
     LIMIT least(greatest(coalesce(p_vehicles, 5), 1), 20)
  LOOP
    res := public.link_near_duplicate_vehicle_images(v.vehicle_id, 'cron:image-near-duplicate-link', false, p_max_links);
    out := out || jsonb_build_array(res - 'by_source_pair');
  END LOOP;
  RETURN jsonb_build_object('status', 'ok', 'vehicles', jsonb_array_length(out), 'runs', out);
END $function$;

-- 6. The breakdown reader ------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.vehicle_photo_identity_counts(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  WITH v AS (
    SELECT vi.*, public.vehicle_image_gallery_eligible(vi) AS eligible
      FROM public.vehicle_images vi WHERE vi.vehicle_id = p_vehicle_id
  ), live AS (SELECT * FROM v WHERE coalesce(is_superseded, false) = false)
  SELECT jsonb_build_object(
    'vehicle_id', p_vehicle_id,
    'as_of', now(),
    'rows', (SELECT count(*) FROM live),
    'distinct_photos', (SELECT count(*) FROM live WHERE eligible),
    'image_count', (SELECT image_count FROM public.vehicles WHERE id = p_vehicle_id),
    'rows_by_source', (SELECT jsonb_object_agg(coalesce(source, 'unknown'), n) FROM (SELECT source, count(*) n FROM live GROUP BY 1) s),
    'distinct_by_source', (SELECT coalesce(jsonb_object_agg(coalesce(source, 'unknown'), n), '{}'::jsonb) FROM (SELECT source, count(*) n FROM live WHERE eligible GROUP BY 1) s),
    'near_duplicate_copies_by_pair', (SELECT coalesce(jsonb_object_agg(pair, n), '{}'::jsonb) FROM (
        SELECT d.source || ' -> ' || k.source AS pair, count(*) n
          FROM live d JOIN public.capture_exact_copy_log l ON l.image_id = d.id AND l.writer = 'link_near_duplicate_vehicle_images'
                                                        AND l.reverted_at IS NULL AND l.original_id = d.duplicate_of
          JOIN v k ON k.id = d.duplicate_of
         WHERE d.is_duplicate GROUP BY 1) s),
    'near_duplicate_groups', (SELECT count(DISTINCT d.duplicate_of) FROM live d
          JOIN public.capture_exact_copy_log l ON l.image_id = d.id AND l.writer = 'link_near_duplicate_vehicle_images'
                                              AND l.reverted_at IS NULL AND l.original_id = d.duplicate_of
         WHERE d.is_duplicate),
    'other_duplicates', (SELECT count(*) FROM live d WHERE d.is_duplicate AND NOT EXISTS (
          SELECT 1 FROM public.capture_exact_copy_log l WHERE l.image_id = d.id AND l.writer = 'link_near_duplicate_vehicle_images'
             AND l.reverted_at IS NULL AND l.original_id = d.duplicate_of)),
    'not_assessed_no_picture', (SELECT count(*) FROM live WHERE coalesce(image_url, '') !~* '^https://'),
    'unhashed', (SELECT count(*) FROM live WHERE (phash IS NULL OR dhash IS NULL) AND coalesce(is_duplicate, false) = false AND image_url ~* '^https://'),
    'last_hash_run', (SELECT max(started_at) FROM public.image_near_duplicate_runs WHERE vehicle_id = p_vehicle_id AND kind = 'hash'),
    'last_link_run', (SELECT max(started_at) FROM public.image_near_duplicate_runs WHERE vehicle_id = p_vehicle_id AND kind = 'link'))
$function$;

-- 7. The revert also restores this writer's rows (body otherwise as 20261122000500) --------------------------------------
CREATE OR REPLACE FUNCTION public.revert_duplicate_image_run(p_run_id uuid, p_actor uuid, p_limit integer DEFAULT 200)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE
  l record;
  v record;
  n_restored int := 0;
  n_changed int := 0;
  n_left int;
  vehicles uuid[] := '{}';
  vid uuid;
BEGIN
  IF p_run_id IS NULL OR p_actor IS NULL THEN
    RAISE EXCEPTION 'revert_duplicate_image_run: run and actor are required' USING ERRCODE = '22004';
  END IF;
  FOR l IN
    SELECT * FROM public.capture_exact_copy_log
    WHERE run_id = p_run_id AND writer IN ('retire_duplicate_vehicle_image', 'link_near_duplicate_vehicle_images') AND reverted_at IS NULL
    ORDER BY image_id
    LIMIT greatest(coalesce(p_limit, 200), 1)
    FOR UPDATE
  LOOP
    UPDATE public.vehicle_images vi
       SET is_duplicate = (l.prior->>'is_duplicate')::boolean,
           duplicate_of = (l.prior->>'duplicate_of')::uuid,
           updated_at = now()
     WHERE vi.id = l.image_id AND vi.is_duplicate IS TRUE AND vi.duplicate_of = l.original_id
    RETURNING vi.vehicle_id, vi.user_id, vi.taken_at INTO v;
    IF FOUND THEN
      n_restored := n_restored + 1;
      -- the cover flag comes back only when no other photo on that vehicle took it meanwhile
      IF (l.prior->>'is_primary')::boolean IS TRUE AND v.vehicle_id IS NOT NULL
         AND NOT EXISTS (SELECT 1 FROM public.vehicle_images o WHERE o.vehicle_id = v.vehicle_id AND o.is_primary AND o.id <> l.image_id) THEN
        UPDATE public.vehicle_images SET is_primary = true WHERE id = l.image_id;
      END IF;
      IF v.vehicle_id IS NOT NULL AND v.user_id IS NOT NULL AND v.taken_at IS NOT NULL AND NOT (v.vehicle_id = ANY (vehicles)) THEN
        vehicles := vehicles || v.vehicle_id;
      END IF;
      UPDATE public.capture_exact_copy_log SET reverted_at = now(), reverted_by = p_actor
       WHERE run_id = l.run_id AND image_id = l.image_id;
    ELSE
      n_changed := n_changed + 1;
      UPDATE public.capture_exact_copy_log SET reverted_at = now(), reverted_by = p_actor,
             revert_note = 'row no longer carried this run''s marker; left as it was'
       WHERE run_id = l.run_id AND image_id = l.image_id;
    END IF;
  END LOOP;
  FOREACH vid IN ARRAY vehicles LOOP
    PERFORM public.compute_vehicle_activity(vid);
  END LOOP;
  SELECT count(*) INTO n_left FROM public.capture_exact_copy_log
   WHERE run_id = p_run_id AND writer IN ('retire_duplicate_vehicle_image', 'link_near_duplicate_vehicle_images') AND reverted_at IS NULL;
  RETURN jsonb_build_object('run_id', p_run_id, 'restored', n_restored, 'left_as_changed', n_changed, 'remaining', n_left);
END $function$;

COMMENT ON FUNCTION public.revert_duplicate_image_run(uuid, uuid, integer) IS
  'Undoes one retire_duplicate_vehicle_image or link_near_duplicate_vehicle_images run, p_limit rows per call; returns restored, left_as_changed and remaining.';
COMMENT ON FUNCTION public.record_vehicle_image_phashes(uuid, jsonb, text, text) IS
  'Lands perceptual hashes on one vehicle''s rows: fills vehicle_images.phash only where NULL (never overwrites), at most '
  '1000 rows a call, and writes one image_near_duplicate_runs row (kind hash, with the algorithm). Service role only.';
COMMENT ON FUNCTION public.link_near_duplicate_vehicle_images(uuid, text, boolean, integer, text) IS
  'Marks cross-source near-duplicate photos of one vehicle under the active image_near_duplicate_rules row: each copy '
  'is_duplicate of its canonical (earliest taken_at, original before re-upload), logged in capture_exact_copy_log, '
  'revert revert_duplicate_image_run. A copy holding a reviewed reading or the cover is held, not marked. Dry run by default.';
COMMENT ON FUNCTION public.vehicle_photo_identity_counts(uuid) IS
  'Distinct photos of one vehicle (gallery-eligible rows, the same rule vehicles.image_count uses) with the breakdown: '
  'rows by source, near-duplicate copies by source pair, groups, unhashed and unassessed rows. Service role only.';

REVOKE ALL ON FUNCTION public.record_vehicle_image_phashes(uuid, jsonb, text, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.image_perceptual_hash_pending(uuid, integer) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.image_near_duplicate_due_vehicles(integer) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.link_near_duplicate_vehicle_images(uuid, text, boolean, integer, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.link_near_duplicates_due(integer, integer) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.vehicle_photo_identity_counts(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.revert_duplicate_image_run(uuid, uuid, integer) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public.image_near_duplicate_rules, public.image_near_duplicate_runs FROM anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_vehicle_image_phashes(uuid, jsonb, text, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.image_perceptual_hash_pending(uuid, integer) TO service_role;
GRANT EXECUTE ON FUNCTION public.image_near_duplicate_due_vehicles(integer) TO service_role;
GRANT EXECUTE ON FUNCTION public.link_near_duplicate_vehicle_images(uuid, text, boolean, integer, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.link_near_duplicates_due(integer, integer) TO service_role;
GRANT EXECUTE ON FUNCTION public.vehicle_photo_identity_counts(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.revert_duplicate_image_run(uuid, uuid, integer) TO service_role;
GRANT SELECT, INSERT, UPDATE ON TABLE public.image_near_duplicate_rules, public.image_near_duplicate_runs TO service_role;

-- 8. The rule row ----------------------------------------------------------------------------------------------------
-- Measured 2026-12-02 on the proof vehicle (968 rows hashed with this algorithm; every pair within pHash 12 tabulated
-- against the iPhone file number IMG_#### that 477 listing URLs and the relay file names carry):
--   same number: pHash 0-2 with dHash 0-3 (414 pairs), one pair at pHash 4 / dHash 2;
--   different number (different photos): nearest at pHash 2 / dHash 5 and pHash 4 / dHash 3, all printed receipts
--   of one vendor's form, viewed side by side.
-- So pHash <= 2 AND dHash <= 4. Of the resulting 396 links, 20 nearest the threshold were viewed side by side:
-- 20 the same photo. Misses against a relay original with the same number: 4 of 394 (one at pHash 4, three rotated
-- 90 degrees between the copy and the original).
INSERT INTO public.image_near_duplicate_rules (rule_id, hash_algo, max_phash_distance, max_dhash_distance, max_clock_gap_seconds, active, verified, note)
VALUES ('phash2_dhash4_v1', 'imagehash-4.3.2:phash8+dhash8:exif_transpose', 2, 4, 1, true,
  jsonb_build_object(
    'judged_by', 'agent (Claude), labelled judgment, 2026-12-02',
    'vehicle_id', '20d21fb0-4651-4469-a0ba-e751309a1e54',
    'rows_hashed', 968,
    'same_file_number_pairs', jsonb_build_object('phash_0_2_dhash_0_3', 414, 'phash_4_dhash_2', 1),
    'nearest_different_photo', jsonb_build_array('phash 2 / dhash 5', 'phash 4 / dhash 3'),
    'links_planned', 396,
    'pairs_viewed', 20, 'pairs_same_photo', 20,
    'missed_with_same_file_number', jsonb_build_object('of', 394, 'missed', 4, 'why', 'one at phash 4; three rotated 90 degrees')),
  'dHash may come from the iOS relay recipe, which differs from imagehash by at most 3 bits (24 of 422 relay rows, 2026-12-02); the dHash bound leaves room for it.')
ON CONFLICT (rule_id) DO NOTHING;

-- 9. The job ------------------------------------------------------------------------------------------------------------
DO $cron$
BEGIN
  IF to_regnamespace('cron') IS NOT NULL THEN
    PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'image-near-duplicate-link';
    PERFORM cron.schedule('image-near-duplicate-link', '17,47 * * * *',
      $job$SELECT public.link_near_duplicates_due(1, 25);$job$);
  END IF;
END $cron$;

COMMIT;

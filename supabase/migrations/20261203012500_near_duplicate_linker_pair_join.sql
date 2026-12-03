-- guardrail-allow(testimony-write): link_near_duplicate_vehicle_images: same writer as 20261203004700 (is_duplicate/duplicate_of with the before-image in capture_exact_copy_log, undone by revert_duplicate_image_run); this file only replaces its walk with a set-based pair join.
-- Linker walk, set-based. 20261203004700 searched the canonicals once per candidate row inside a PL/pgSQL loop: 5.8 s of
-- fixed cost on the proof vehicle's 955 hashed rows (dry run through PostgREST, 2026-12-03), so the cron's
-- link_near_duplicates_due(1, 25) sat at 9.5 s under the postgres role's 10 s statement timeout. Now every pair within
-- the rule is found in one join, rows with no earlier neighbour become canonicals in one UPDATE, and the loop visits only
-- rows that have a neighbour. Same rule, same evidence order, same result (contract:
-- supabase/sql/test_vehicle_image_near_duplicate_links.sql applies this file after 20261203004700).
BEGIN;
SET LOCAL statement_timeout = '60s';
SET LOCAL lock_timeout = '5s';

DO $guard$
BEGIN
  IF to_regprocedure('public.link_near_duplicate_vehicle_images(uuid, text, boolean, integer, text)') IS NULL THEN
    RAISE EXCEPTION 'prerequisite: link_near_duplicate_vehicle_images (20261203004700) is not live';
  END IF;
END
$guard$;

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

  -- every pair within the rule, found once in one set-based join (row a later than row b in evidence order); the walk
  -- below only visits rows that have an earlier neighbour. Before: one scan of the canonicals per row, 5.8 s for 955
  -- rows on the proof vehicle (2026-12-03), most of the cron's 10 s.
  IF to_regclass('pg_temp._nd_pair') IS NOT NULL THEN DROP TABLE pg_temp._nd_pair; END IF;
  CREATE TEMP TABLE _nd_pair ON COMMIT DROP AS
  SELECT a.id AS a_id, b.id AS b_id, b.ord AS b_ord,
         bit_count(a.ph # b.ph)::int AS dist, bit_count(a.dh # b.dh)::int AS ddist,
         CASE WHEN a.taken_at IS NOT NULL AND b.taken_at IS NOT NULL
              THEN abs(extract(epoch FROM (a.taken_at - b.taken_at))) END AS gap_s
    FROM _nd_cand a
    JOIN _nd_cand b ON b.ord < a.ord
   WHERE bit_count(a.ph # b.ph) <= r.max_phash_distance
     AND bit_count(a.dh # b.dh) <= r.max_dhash_distance
     AND (a.taken_at IS NULL OR b.taken_at IS NULL
          OR (abs(extract(epoch FROM (a.taken_at - b.taken_at))) <= 14 * 3600
              AND least(mod(abs(extract(epoch FROM (a.taken_at - b.taken_at)))::numeric, 3600),
                        3600 - mod(abs(extract(epoch FROM (a.taken_at - b.taken_at)))::numeric, 3600)) <= r.max_clock_gap_seconds));
  CREATE INDEX ON _nd_pair (a_id);

  -- a row with no earlier neighbour is its own photo: a canonical when the gallery shows it
  UPDATE _nd_cand d SET is_canonical = true
   WHERE d.eligible AND NOT EXISTS (SELECT 1 FROM _nd_pair p WHERE p.a_id = d.id);
  GET DIAGNOSTICS v_groups = ROW_COUNT;

  -- walk the rest in evidence order; each links straight to the nearest canonical already chosen, or becomes one
  FOR c IN SELECT d.* FROM _nd_cand d WHERE EXISTS (SELECT 1 FROM _nd_pair p WHERE p.a_id = d.id) ORDER BY d.ord LOOP
    SELECT p.b_id AS id, p.dist, p.ddist, p.gap_s
      INTO best
      FROM _nd_pair p
      JOIN _nd_cand k2 ON k2.id = p.b_id
     WHERE p.a_id = c.id AND k2.is_canonical
     ORDER BY p.dist + p.ddist, p.b_ord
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


REVOKE ALL ON FUNCTION public.link_near_duplicate_vehicle_images(uuid, text, boolean, integer, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.link_near_duplicate_vehicle_images(uuid, text, boolean, integer, text) TO service_role;

COMMIT;

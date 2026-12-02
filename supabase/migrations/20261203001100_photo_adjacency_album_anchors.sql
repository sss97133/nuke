-- Album-adjacent filer, third piece: anchors are album photos (or reviewed filings), and a second copy of a filed photo
-- is not an adjacent photo.
-- Measured 2026-12-02 (read-only: Photos.sqlite opened immutable, vehicle_images through REST) for user 0b9f107a:
--   filed source=iphoto rows 9,946: 9,656 have their Photos asset in a vehicle album, 217 do not, 73 unmatched;
--   filed source=capture_relay_ios rows 1,103: 240 in a vehicle album, 794 not, 69 unmatched.
-- So "stamped at ingest by a trusted source" is not album membership. The 20-frame spot check of the scorer's proposals
-- showed the cost: iphoto rows ingested 2026-03-26 with no album and no attribution audit sit on a pickup's record while
-- showing a harbour ferry and a two-seat city EV; frames taken beside them were proposed for the pickup.
-- The database holds no keyed album membership (image_set_members has 0 rows for the 133 album_sync_map rows that name
-- a set), and only the Mac can read the library, so the scanner passes the ids of the filed rows whose Photos asset it
-- saw in a vehicle album; the run row keeps them (photo_adjacency_runs.album_anchor_ids) with the library snapshot time.
-- A filing with an attribution audit is judged by its signal as before.
-- Same capture: a candidate taken within 1 s of a filed row at the site is a second copy of that photo (three of the
-- spot-check frames were pixel-identical to their anchor); it is blocked from clear (reason same_capture_as_filed_row).
SET lock_timeout = '5s';
SET statement_timeout = '60s';

ALTER TABLE public.photo_adjacency_runs ADD COLUMN IF NOT EXISTS album_anchor_ids uuid[];
COMMENT ON COLUMN public.photo_adjacency_runs.album_anchor_ids IS
  'Filed vehicle_images ids whose Photos asset the scan saw in a vehicle album (title starting with a model year), at '
  'photos_snapshot_at; the only ingest-stamped filings photo_adjacency_score treats as anchors for this run.';

DROP FUNCTION public.photo_adjacency_score(uuid, uuid[], boolean);

CREATE FUNCTION public.photo_adjacency_score(p_user uuid, p_image_ids uuid[], p_holdout boolean DEFAULT false,
                                             p_album_anchor_ids uuid[] DEFAULT NULL)
RETURNS TABLE (image_id uuid, vehicle_id uuid, rank integer, band text, combined numeric, margin numeric, signals jsonb)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $fn$
DECLARE
  r_window  numeric := (SELECT num_value FROM photo_adjacency_rules WHERE rule_key = 'window_s' AND enabled);
  r_radius  numeric := (SELECT num_value FROM photo_adjacency_rules WHERE rule_key = 'radius_m' AND enabled);
  r_contest numeric := (SELECT num_value FROM photo_adjacency_rules WHERE rule_key = 'contest_s' AND enabled);
  r_seq     numeric := (SELECT num_value FROM photo_adjacency_rules WHERE rule_key = 'sequence_s' AND enabled);
  r_days    numeric := (SELECT num_value FROM photo_adjacency_rules WHERE rule_key = 'context_days' AND enabled);
  r_minctx  numeric := (SELECT num_value FROM photo_adjacency_rules WHERE rule_key = 'min_context_frames' AND enabled);
  r_margin  numeric := (SELECT num_value FROM photo_adjacency_rules WHERE rule_key = 'min_context_margin' AND enabled);
  r_max     numeric := (SELECT num_value FROM photo_adjacency_rules WHERE rule_key = 'max_images_per_call' AND enabled);
  r_types   text[]  := (SELECT text_values FROM photo_adjacency_rules WHERE rule_key = 'image_types' AND enabled);
BEGIN
  IF p_user IS NULL OR p_image_ids IS NULL THEN RAISE EXCEPTION 'photo_adjacency_score: user and image ids required'; END IF;
  IF cardinality(p_image_ids) > r_max THEN
    RAISE EXCEPTION 'photo_adjacency_score: % images; at most % per call', cardinality(p_image_ids), r_max;
  END IF;
  IF r_window IS NULL OR r_radius IS NULL OR r_contest IS NULL OR r_seq IS NULL OR r_days IS NULL OR r_minctx IS NULL
     OR r_margin IS NULL OR r_types IS NULL THEN
    RAISE EXCEPTION 'photo_adjacency_score: a rule row is missing or disabled';
  END IF;
  RETURN QUERY
  WITH c0 AS MATERIALIZED (
    SELECT vi.id, vi.vehicle_id AS filed_vehicle, vi.taken_at, vi.latitude::float8 AS lat, vi.longitude::float8 AS lon,
           vi.ai_scan_metadata #>> '{classification,description}' AS descr,
           array_remove(ARRAY[
             CASE WHEN vi.taken_at IS NULL THEN 'no_capture_time' END,
             CASE WHEN vi.latitude IS NULL OR vi.longitude IS NULL THEN 'no_gps' END,
             CASE WHEN coalesce(vi.is_sensitive, false) OR coalesce(vi.is_duplicate, false) OR coalesce(vi.is_superseded, false)
                    OR coalesce(vi.is_document, false) OR coalesce(vi.doc_flag, false) THEN 'not_fileable' END,
             CASE WHEN vi.vision_gate_status::text IN ('rejected_personal', 'rejected_misattributed') THEN 'gate_rejected' END,
             CASE WHEN coalesce(vi.image_vehicle_match_status, '') IN ('mismatch', 'unrelated') THEN 'match_rejected' END,
             CASE WHEN vi.ai_scan_metadata #> '{classification,is_automotive}' IS DISTINCT FROM 'true'::jsonb
                    OR coalesce(vi.ai_scan_metadata #>> '{classification,image_medium}', 'photograph') <> 'photograph'
                    OR NOT (coalesce(vi.ai_scan_metadata #>> '{classification,image_type}', '') = ANY (r_types))
                  THEN 'no_physical_classification' END
           ], NULL) AS blockers
      FROM vehicle_images vi
     WHERE vi.id = ANY (p_image_ids) AND vi.user_id = p_user AND (p_holdout OR vi.vehicle_id IS NULL)
  ),
  -- every row of the user near any candidate in time (the widest window) and place, read once through
  -- (user_id, taken_at); its system and anchor trust are computed once per row
  pool AS MATERIALIZED (
    SELECT p.*, (SELECT substr(r.rule_key, 8) FROM photo_adjacency_rules r
                  WHERE r.rule_key LIKE 'system:%' AND r.enabled AND nullif(btrim(p.descr), '') IS NOT NULL
                    AND p.descr ~* ('\m(' || array_to_string(r.text_values, '|') || ')') ORDER BY r.num_value, r.rule_key LIMIT 1) AS sys,
           (p.vehicle_id IS NOT NULL AND p.ok_anchor AND photo_adjacency_anchor_trusted(p.id, p.vehicle_id, p.source)
            -- a filing stamped at ingest anchors only when the caller saw its photo in a vehicle album
            AND (p.id = ANY (coalesce(p_album_anchor_ids, '{}'))
                 OR EXISTS (SELECT 1 FROM reattribution_audit a WHERE a.old_observation_id = p.id
                                                                  AND a.new_vehicle_id = p.vehicle_id))) AS trusted
      FROM (
        SELECT DISTINCT ON (x.id) x.id, x.vehicle_id, x.taken_at, x.latitude::float8 AS lat, x.longitude::float8 AS lon, x.source,
               x.ai_scan_metadata #>> '{classification,description}' AS descr,
               (NOT coalesce(x.is_duplicate, false) AND NOT coalesce(x.is_superseded, false)
                AND NOT coalesce(x.is_document, false) AND NOT coalesce(x.is_sensitive, false)
                AND coalesce(x.vision_gate_status::text, '') NOT IN ('rejected_personal', 'rejected_misattributed')
                AND coalesce(x.image_vehicle_match_status, '') NOT IN ('mismatch', 'unrelated')) AS ok_anchor,
               NOT coalesce(x.is_duplicate, false) AS ok_neighbour
          FROM c0
          JOIN LATERAL (
            SELECT * FROM vehicle_images x
             WHERE x.user_id = p_user
               AND x.taken_at >= c0.taken_at - make_interval(days => r_days::int)
               AND x.taken_at <= c0.taken_at + make_interval(days => r_days::int)
          ) x ON x.id <> c0.id AND x.latitude IS NOT NULL AND x.longitude IS NOT NULL
         WHERE c0.lat IS NOT NULL AND c0.taken_at IS NOT NULL
           AND 6371000 * sqrt(power(radians(x.latitude::float8 - c0.lat), 2)
                              + power(cos(radians(c0.lat)) * radians(x.longitude::float8 - c0.lon), 2)) <= r_radius
         ORDER BY x.id
      ) p
  ),
  c AS (
    SELECT c0.*, (SELECT substr(r.rule_key, 8) FROM photo_adjacency_rules r
                   WHERE r.rule_key LIKE 'system:%' AND r.enabled AND nullif(btrim(c0.descr), '') IS NOT NULL
                     AND c0.descr ~* ('\m(' || array_to_string(r.text_values, '|') || ')') ORDER BY r.num_value, r.rule_key LIMIT 1) AS own_sys
      FROM c0
  ),
  -- pairs of candidate and pool row at the site (pool rows are within radius of some candidate; re-check this one)
  pr AS MATERIALIZED (
    SELECT c.id AS cid, p.id AS pid, p.vehicle_id AS vid, p.sys, p.trusted, p.ok_neighbour,
           abs(extract(epoch FROM p.taken_at - c.taken_at))::numeric AS dt, (p.taken_at < c.taken_at) AS before
      FROM c JOIN pool p ON p.id <> c.id
       AND p.taken_at BETWEEN c.taken_at - make_interval(days => r_days::int) AND c.taken_at + make_interval(days => r_days::int)
       AND 6371000 * sqrt(power(radians(p.lat - c.lat), 2) + power(cos(radians(c.lat)) * radians(p.lon - c.lon), 2)) <= r_radius
  ),
  nb AS (SELECT cid, pid AS aid, vid, dt, before FROM pr WHERE trusted AND dt <= r_contest),
  seq AS (
    SELECT pr.cid, pr.sys, count(*) AS n FROM pr JOIN c ON c.id = pr.cid
     WHERE c.own_sys IS NULL AND pr.ok_neighbour AND pr.sys IS NOT NULL AND pr.dt <= r_seq
     GROUP BY 1, 2
  ),
  seq_top AS (
    SELECT DISTINCT ON (cid) cid, sys, n, (count(*) OVER (PARTITION BY cid, n) > 1) AS tied_top
      FROM (SELECT cid, sys, n, max(n) OVER (PARTITION BY cid) AS mx FROM seq) z
     WHERE n = mx ORDER BY cid, sys
  ),
  cs AS (
    SELECT c.*, coalesce(c.own_sys, CASE WHEN NOT st.tied_top THEN st.sys END) AS sys,
           CASE WHEN c.own_sys IS NOT NULL THEN 'own_text' WHEN st.sys IS NOT NULL AND NOT st.tied_top THEN 'sequence'
                WHEN st.sys IS NOT NULL THEN 'sequence_tied' ELSE 'none' END AS sys_basis
      FROM c LEFT JOIN seq_top st ON st.cid = c.id
  ),
  ctx AS (
    SELECT pr.cid, pr.vid, count(*) AS frames, count(*) FILTER (WHERE pr.sys = cs.sys) AS same_sys
      FROM pr JOIN cs ON cs.id = pr.cid
     WHERE pr.trusted
     GROUP BY 1, 2
  ),
  adj AS (
    SELECT nb.cid, nb.vid, min(nb.dt) AS near_dt, count(*) FILTER (WHERE nb.dt <= r_window) AS in_window,
           bool_or(nb.before AND nb.dt <= r_window) AND bool_or(NOT nb.before AND nb.dt <= r_window) AS sandwiched,
           (array_agg(nb.aid ORDER BY nb.dt))[1:5] AS anchors
      FROM nb GROUP BY 1, 2
  ),
  per AS (
    SELECT cs.id AS cid, cs.filed_vehicle, cs.sys, cs.sys_basis,
           cs.blockers || CASE WHEN EXISTS (SELECT 1 FROM pr x WHERE x.cid = cs.id AND x.vid IS NOT NULL AND x.dt < 1)
                               THEN ARRAY['same_capture_as_filed_row'] ELSE '{}'::text[] END AS blockers,
           adj.vid, adj.near_dt, adj.in_window,
           adj.sandwiched, adj.anchors,
           coalesce(ctx.same_sys, 0) AS same_sys, coalesce(ctx.frames, 0) AS frames,
           (SELECT count(*) FROM adj a2 WHERE a2.cid = cs.id AND a2.in_window > 0) AS n_adjacent,
           (SELECT count(*) FROM adj a2 WHERE a2.cid = cs.id AND a2.vid <> adj.vid) AS n_contesting,
           coalesce((SELECT max(k.same_sys) FROM ctx k WHERE k.cid = cs.id AND k.vid <> adj.vid), 0) AS best_other,
           coalesce((SELECT sum(k.same_sys) FROM ctx k WHERE k.cid = cs.id), 0) AS total_sys,
           (SELECT jsonb_object_agg(k.vid::text, jsonb_build_object('same_sys', k.same_sys, 'frames', k.frames))
              FROM ctx k WHERE k.cid = cs.id) AS site_cars
      FROM cs JOIN adj ON adj.cid = cs.id
      LEFT JOIN ctx ON ctx.cid = cs.id AND ctx.vid = adj.vid
     WHERE adj.in_window > 0
  ),
  judged AS (
    SELECT per.*,
           CASE WHEN cardinality(per.blockers) = 0 AND per.n_adjacent = 1 AND per.n_contesting = 0 AND per.sys IS NOT NULL
                     AND per.same_sys >= r_minctx AND per.same_sys - per.best_other >= r_margin THEN 'clear'
                WHEN per.n_adjacent = 1 AND per.n_contesting = 0 THEN 'likely'
                ELSE 'tie' END AS band,
           array_remove(ARRAY[
             CASE WHEN per.n_adjacent > 1 THEN 'several_adjacent_cars' END,
             CASE WHEN per.n_contesting > 0 THEN 'other_car_at_site_within_contest_window' END,
             CASE WHEN per.sys IS NULL THEN 'system_unknown' END,
             CASE WHEN per.sys IS NOT NULL AND per.same_sys < r_minctx THEN 'no_same_system_work_for_car_in_window' END,
             CASE WHEN per.sys IS NOT NULL AND per.same_sys >= r_minctx AND per.same_sys - per.best_other < r_margin
                  THEN 'other_car_has_as_much_same_system_work' END
           ] || per.blockers, NULL) AS reasons
      FROM per
  )
  SELECT j.cid, j.vid,
         (row_number() OVER (PARTITION BY j.cid ORDER BY j.same_sys DESC, j.near_dt, j.vid))::integer,
         j.band,
         CASE WHEN j.total_sys > 0 THEN round(j.same_sys::numeric / j.total_sys, 4) ELSE 0 END,
         CASE WHEN j.total_sys > 0 THEN round(greatest(-1, least(1, (j.same_sys - j.best_other)::numeric / j.total_sys)), 4)
              ELSE 0 END,
         jsonb_build_object('rule', 'album_adjacent_v1', 'near_dt_s', round(j.near_dt, 1), 'in_window', j.in_window,
           'sandwiched', j.sandwiched, 'anchors', to_jsonb(j.anchors), 'system', j.sys, 'system_basis', j.sys_basis,
           'same_system_frames', j.same_sys, 'car_frames_in_context', j.frames, 'best_other_same_system', j.best_other,
           'adjacent_cars', j.n_adjacent, 'contesting_cars', j.n_contesting, 'site_cars', coalesce(j.site_cars, '{}'::jsonb),
           'reasons', to_jsonb(j.reasons), 'holdout_filed_vehicle', CASE WHEN p_holdout THEN j.filed_vehicle END)
    FROM judged j;
END
$fn$;

COMMENT ON FUNCTION public.photo_adjacency_score(uuid, uuid[], boolean, uuid[]) IS
  'Album-adjacent filer rule: for each unfiled candidate photo (or, with p_holdout, a filed one judged as if unfiled), '
  'one row per adjacent car with band clear/likely/tie, combined = the car''s share of same-system trusted frames at '
  'the site in the context window, margin = its lead over the best other car, and the signals. Anchors: filings with '
  'a trusted attribution signal, or ingest-stamped filings listed in p_album_anchor_ids (seen in a vehicle album). '
  'Reads photo_adjacency_rules. Writes nothing.';
REVOKE ALL ON FUNCTION public.photo_adjacency_score(uuid, uuid[], boolean, uuid[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.photo_adjacency_score(uuid, uuid[], boolean, uuid[]) TO service_role;

CREATE OR REPLACE FUNCTION public.photo_adjacency_run_record(p_run_id uuid, p_user uuid, p_receipt jsonb)
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = public, pg_temp
AS $fn$
  INSERT INTO photo_adjacency_runs (run_id, user_id, launched_by, window_from, window_to, photos_snapshot_at, scan,
                                    album_anchor_ids)
  VALUES (p_run_id, p_user, coalesce(p_receipt->>'launched_by', 'shell'), (p_receipt->>'window_from')::timestamptz,
          (p_receipt->>'window_to')::timestamptz, (p_receipt->>'photos_snapshot_at')::timestamptz,
          coalesce(p_receipt->'scan', '{}'::jsonb),
          ARRAY(SELECT jsonb_array_elements_text(coalesce(p_receipt->'album_anchor_ids', '[]'::jsonb))::uuid))
  ON CONFLICT (run_id) DO UPDATE SET launched_by = excluded.launched_by, window_from = excluded.window_from,
    window_to = excluded.window_to, photos_snapshot_at = excluded.photos_snapshot_at, scan = excluded.scan,
    album_anchor_ids = excluded.album_anchor_ids, updated_at = now();
$fn$;

-- apply scores with the run's album anchors; no function-level statement_timeout (calls are bounded at 10 frames)
CREATE OR REPLACE FUNCTION public.photo_adjacency_apply(p_run_id uuid, p_user uuid, p_image_ids uuid[], p_mode text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
AS $fn$
DECLARE s record; v_cid uuid; v_n int; q int := 0; f int := 0; refused jsonb := '[]'::jsonb; b jsonb; res jsonb;
  gate jsonb; v_clear jsonb := '[]'::jsonb; cnt record; v_album uuid[];
BEGIN
  IF p_run_id IS NULL OR p_user IS NULL OR p_mode NOT IN ('dry', 'gate', 'apply') THEN
    RAISE EXCEPTION 'photo_adjacency_apply: run, user and mode dry|gate|apply required';
  END IF;
  CREATE TEMP TABLE IF NOT EXISTS _pa_scores (image_id uuid, vehicle_id uuid, rank int, band text, combined numeric,
    margin numeric, signals jsonb) ON COMMIT DROP;
  TRUNCATE _pa_scores;
  -- the run's album anchors, recorded by photo_adjacency_run_record from the scan (none: only reviewed filings anchor)
  SELECT r.album_anchor_ids INTO v_album FROM photo_adjacency_runs r WHERE r.run_id = p_run_id AND r.user_id = p_user;
  INSERT INTO _pa_scores SELECT * FROM photo_adjacency_score(p_user, p_image_ids, false, v_album);
  SELECT count(DISTINCT image_id) AS scored,
         count(DISTINCT image_id) FILTER (WHERE band = 'clear' AND rank = 1) AS clear,
         count(DISTINCT image_id) FILTER (WHERE band = 'likely' AND rank = 1) AS likely,
         count(DISTINCT image_id) FILTER (WHERE band = 'tie' AND rank = 1) AS tie
    INTO cnt FROM _pa_scores;

  IF p_mode = 'dry' THEN
    RETURN jsonb_build_object('run_id', p_run_id, 'mode', p_mode, 'scored', cnt.scored, 'clear', cnt.clear,
      'likely', cnt.likely, 'tie', cnt.tie,
      'unscored', cardinality(p_image_ids) - cnt.scored,
      'items', (SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.image_id, x.rank), '[]') FROM _pa_scores x));
  END IF;

  IF p_mode = 'gate' THEN
    FOR s IN SELECT * FROM _pa_scores ORDER BY image_id, rank LOOP
      INSERT INTO capture_set_candidates (run_id, user_id, set_key, image_ids, vehicle_id, rank, combined, margin, band,
                                          signals, method, created_by)
      VALUES (p_run_id, p_user, 'album_adjacent:' || s.image_id, ARRAY[s.image_id], s.vehicle_id, s.rank, s.combined,
              s.margin, s.band, s.signals, 'album_adjacent_v1', 'rule:album_adjacent_v1')
      ON CONFLICT (run_id, set_key, vehicle_id) DO NOTHING
      RETURNING id INTO v_cid;
      GET DIAGNOSTICS v_n = ROW_COUNT;
      IF v_n = 1 THEN
        INSERT INTO capture_set_members (candidate_id, image_id, role, added_run, added_via)
        VALUES (v_cid, s.image_id, 'unfiled', p_run_id, 'writer') ON CONFLICT DO NOTHING;
        q := q + 1;
      END IF;
      IF s.band = 'clear' AND s.rank = 1 THEN
        v_clear := v_clear || jsonb_build_array(jsonb_build_object('image_id', s.image_id, 'vehicle_id', s.vehicle_id));
      END IF;
    END LOOP;
    IF jsonb_array_length(v_clear) > 0 THEN gate := filing_gate_enqueue(p_run_id::text, v_clear); END IF;
    INSERT INTO photo_adjacency_runs (run_id, user_id, launched_by, scored, clear, likely, tie, unscored, queued)
    VALUES (p_run_id, p_user, 'shell', cnt.scored, cnt.clear, cnt.likely, cnt.tie, cardinality(p_image_ids) - cnt.scored, q)
    ON CONFLICT (run_id) DO UPDATE SET scored = photo_adjacency_runs.scored + excluded.scored,
      clear = photo_adjacency_runs.clear + excluded.clear, likely = photo_adjacency_runs.likely + excluded.likely,
      tie = photo_adjacency_runs.tie + excluded.tie, unscored = photo_adjacency_runs.unscored + excluded.unscored,
      queued = photo_adjacency_runs.queued + excluded.queued, updated_at = now();
    RETURN jsonb_build_object('run_id', p_run_id, 'mode', p_mode, 'scored', cnt.scored, 'clear', cnt.clear,
      'likely', cnt.likely, 'tie', cnt.tie, 'queued', q, 'gate', gate);
  END IF;

  -- apply
  FOR s IN
    SELECT k.image_id, k.vehicle_id, k.combined, k.signals
      FROM capture_set_candidates c
      JOIN _pa_scores k ON k.image_id = c.image_ids[1] AND k.vehicle_id = c.vehicle_id AND k.band = 'clear' AND k.rank = 1
     WHERE c.run_id = p_run_id AND c.user_id = p_user AND c.method = 'album_adjacent_v1' AND c.band = 'clear'
       AND c.rank = 1 AND c.revoked_at IS NULL
  LOOP
    SELECT jsonb_build_object('vehicle_id', vehicle_id, 'vision_gate_status', vision_gate_status, 'is_approved', is_approved,
           'approval_status', approval_status, 'is_primary', is_primary) INTO b FROM vehicle_images WHERE id = s.image_id;
    IF b->>'vehicle_id' IS NOT NULL THEN refused := refused || to_jsonb(s.image_id::text); CONTINUE; END IF;
    res := attribute_testimony('image', s.image_id, s.vehicle_id, 'album_adjacent_v1: run ' || p_run_id, p_user,
                               s.combined, 'album_adjacent_work_context');
    INSERT INTO capture_set_links (run_id, set_key, image_id, vehicle_id, confidence, evidence, before_image, result)
    VALUES (p_run_id, 'album_adjacent:' || s.image_id, s.image_id, s.vehicle_id, s.combined,
            jsonb_build_object('basis', 'album_adjacent_work_context', 'signals', s.signals), b, res);
    IF coalesce((res->>'success')::boolean, false) THEN f := f + 1; ELSE refused := refused || to_jsonb(s.image_id::text); END IF;
  END LOOP;
  UPDATE photo_adjacency_runs SET filed = filed + f, updated_at = now() WHERE run_id = p_run_id;
  RETURN jsonb_build_object('run_id', p_run_id, 'mode', p_mode, 'filed', f, 'refused', refused);
END
$fn$;

-- Album-adjacent photo filer: a Photos frame that is not in any vehicle album, taken within minutes and metres of a
-- trusted frame of a car, is filed to that car only when the car's own work context at the site that week explains
-- the frame better than any other car's. The rest is queued for review.
--
-- Case (2026-12-02): two frames of seat panels before and after SEM dye (2026-04-28 19:05:23Z and 19:16:30Z, 5 s and
-- 11 min after a reviewed Firebird frame, same shop) were ingested on 2026-11-15 but never filed, so they were absent
-- from the car's record during its auction. The close-ups carry no identity of their own; the car's interior work
-- that week (red seats torn out 04-27, carpet fitted 04-27) does, and the only other car with trusted frames at the
-- site that week shows chassis work.
--
-- Reuse, not a parallel:
--   capture_set_candidates / capture_set_members  queued proposals, method 'album_adjacent_v1' (never a filing)
--   filing_run_gate / auto_filing_audit_queue      the visual pre-gate every filing run passes (trg_filing_gate)
--   attribute_testimony('image', ...)              the first-attribution writer (reattribution_audit row)
--   capture_set_links + capture_sets_revert(run)   per-photo filing receipt and the existing revert
-- New:
--   photo_adjacency_rules  every threshold, trusted signal and system keyword list the scorer reads
--   photo_adjacency_runs   one row per scan (the Mac job reads Photos.sqlite read-only), its counts and newest time
--
-- Rule (photo_adjacency_score), per unfiled candidate frame C with GPS and a current physical classification:
--   anchors   trusted frames of a car: stamped at ingest by an album intake source with no later attribution, or
--             first-attributed by a trusted signal (reviewed visual chain, owner confirm, VIN read). Proposal
--             filings (scored_session, set_agreement, gps_proximity) are never anchors, nor are this filer's own.
--   adjacent  a car with an anchor within window_s and radius_m of C.
--   contested another car with an anchor within contest_s and radius_m of C.
--   system    C's system from its classification text (system:* rows); if none, the most common system of the
--             classified frames within sequence_s and radius_m (its neighbours).
--   context   per car, its trusted frames at the site within context_days whose system equals C's.
--   clear     one adjacent car, not contested, system known, context >= min_context_frames and
--             context minus the best other car's context >= min_context_margin. Otherwise 'likely' (one adjacent
--             car) or 'tie' (several, or contested).

SET lock_timeout = '5s';
SET statement_timeout = '60s';

-- 1. Rules ---------------------------------------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.photo_adjacency_rules (
  rule_key    text PRIMARY KEY CHECK (rule_key = lower(btrim(rule_key)) AND length(rule_key) BETWEEN 1 AND 80),
  num_value   numeric,
  text_values text[],
  enabled     boolean NOT NULL DEFAULT true,
  note        text NOT NULL,
  updated_at  timestamptz NOT NULL DEFAULT now(),
  CHECK (num_value IS NOT NULL OR text_values IS NOT NULL)
);
COMMENT ON TABLE public.photo_adjacency_rules IS
  'Rules of the album-adjacent photo filer (photo_adjacency_score): thresholds (num_value), trusted anchor signals '
  'and sources, and system:<key> keyword patterns (text_values, case-insensitive regex; num_value = priority, lower '
  'first). Read by photo_adjacency_score; changed by migration.';
ALTER TABLE public.photo_adjacency_rules ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.photo_adjacency_rules FROM PUBLIC, anon, authenticated;

INSERT INTO public.photo_adjacency_rules (rule_key, num_value, text_values, note) VALUES
 ('window_s', 900, NULL, 'Candidate is adjacent to a car when one of its anchors is within this many seconds.'),
 ('radius_m', 50, NULL, 'And within this many metres (phone GPS at one site).'),
 ('contest_s', 3600, NULL, 'Another car with an anchor within this many seconds at the site contests the frame.'),
 ('sequence_s', 1800, NULL, 'A frame whose own text names no system takes the commonest system of its classified neighbours within this many seconds.'),
 ('context_days', 3, NULL, 'Work context window: a car''s trusted frames at the site within this many days either side.'),
 ('min_context_frames', 1, NULL, 'The car needs at least this many same-system trusted frames in the context window.'),
 ('min_context_margin', 1, NULL, 'And this many more than any other car with trusted frames at the site in that window.'),
 ('max_images_per_call', 200, NULL, 'Bound on one scoring call.'),
 ('trusted_signals', NULL, ARRAY['reviewed_visual_chain','owner_session_confirm','vin_in_frame','capture_set_vin_read',
   'capture_set_manual_visual','device_album_map'],
  'First-attribution signals (reattribution_audit reason ''signal=...'') whose filings are anchors.'),
 ('trusted_ingest_sources', NULL, ARRAY['iphoto','capture_relay_ios'],
  'Sources whose vehicle stamp at ingest (no attribution audit row for the current car) is an anchor: the per-car Photos album intake and the phone''s own filing.'),
 ('image_types', NULL, ARRAY['vehicle_exterior','vehicle_interior','engine_bay','undercarriage','detail_closeup',
   'part_closeup','progress_shot'],
  'Classification image types a candidate may have (the physical set the reviewed filing writer also accepts).'),
 ('system:interior', 10, ARRAY['interior','seat','upholst','carpet','headliner','door card','door trim','door panel',
   'trim panel','dash','console','cabin','foam','vinyl','pillar','sun visor','kick panel','armrest','steering wheel'],
  'Interior and seating.'),
 ('system:engine', 20, ARRAY['engine','carburet','intake manifold','valve cover','radiator','alternator','cylinder head',
   'distributor','air cleaner','fan belt'], 'Engine and its accessories.'),
 ('system:chassis', 30, ARRAY['undercarriage','underside','frame rail','suspension','floor pan','axle','chassis','control arm',
   'leaf spring','coil spring','differential','driveshaft','on a lift','transmission','exhaust','brake'],
  'Chassis, driveline, brakes and exhaust.'),
 ('system:body', 40, ARRAY['fender','quarter panel','door skin','bodywork','body work','primer','paint','rust','bumper',
   'hood','trunk','grille','exterior','three-quarter','tailgate','bed '], 'Body, paint and exterior.'),
 ('system:wheels', 50, ARRAY['wheel','tire','tyre','rim'], 'Wheels and tyres.'),
 ('system:electrical', 60, ARRAY['wiring','harness','gauge','fuse','battery','relay'], 'Electrical.')
ON CONFLICT (rule_key) DO NOTHING;

-- 2. Runs ----------------------------------------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.photo_adjacency_runs (
  run_id              uuid PRIMARY KEY,
  user_id             uuid NOT NULL,
  launched_by         text NOT NULL CHECK (launched_by IN ('launchd', 'shell')),
  window_from         timestamptz,
  window_to           timestamptz,
  photos_snapshot_at  timestamptz,
  scan                jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(scan) = 'object'),
  scored              integer NOT NULL DEFAULT 0,
  clear               integer NOT NULL DEFAULT 0,
  likely              integer NOT NULL DEFAULT 0,
  tie                 integer NOT NULL DEFAULT 0,
  unscored            integer NOT NULL DEFAULT 0,
  queued              integer NOT NULL DEFAULT 0,
  filed               integer NOT NULL DEFAULT 0,
  created_at          timestamptz NOT NULL DEFAULT now(),
  updated_at          timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE public.photo_adjacency_runs IS
  'One row per album-adjacent scan (Mac job ag.nuke.album-adjacent, scripts/album-adjacent/). scan holds the local '
  'Photos.sqlite counts (assets scanned, candidates, in Nuke unfiled, in Nuke filed, not in Nuke); scored/clear/'
  'likely/tie/queued/filed are written by photo_adjacency_apply. Health: newest created_at and rows per day.';
ALTER TABLE public.photo_adjacency_runs ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.photo_adjacency_runs FROM PUBLIC, anon, authenticated;
CREATE INDEX IF NOT EXISTS photo_adjacency_runs_user_created ON public.photo_adjacency_runs (user_id, created_at DESC);

-- Anchor trust reads the attribution audit by image; 14k rows (2026-12-02), so the build is instant.
CREATE INDEX IF NOT EXISTS idx_reattribution_audit_old_observation
  ON public.reattribution_audit (old_observation_id, new_vehicle_id);

-- 3. Helpers -------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.photo_adjacency_system(p_text text)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $fn$
  SELECT substr(r.rule_key, 8) FROM public.photo_adjacency_rules r
   WHERE r.rule_key LIKE 'system:%' AND r.enabled AND nullif(btrim(p_text), '') IS NOT NULL
     AND p_text ~* ANY (r.text_values)
   ORDER BY r.num_value, r.rule_key LIMIT 1;
$fn$;
COMMENT ON FUNCTION public.photo_adjacency_system(text) IS
  'The system a photo''s classification text names, from photo_adjacency_rules system:* rows (first by priority), or null.';

CREATE OR REPLACE FUNCTION public.photo_adjacency_anchor_trusted(p_image_id uuid, p_vehicle_id uuid, p_source text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $fn$
  SELECT p_vehicle_id IS NOT NULL AND CASE
    WHEN NOT EXISTS (SELECT 1 FROM public.reattribution_audit a
                      WHERE a.old_observation_id = p_image_id AND a.new_vehicle_id = p_vehicle_id)
      THEN p_source = ANY (coalesce((SELECT text_values FROM public.photo_adjacency_rules
                                      WHERE rule_key = 'trusted_ingest_sources' AND enabled), '{}'))
    ELSE coalesce((SELECT split_part(split_part(a.reason, 'signal=', 2), ';', 1)
                     FROM public.reattribution_audit a
                    WHERE a.old_observation_id = p_image_id AND a.new_vehicle_id = p_vehicle_id
                    ORDER BY a.created_at DESC LIMIT 1)
                  = ANY (coalesce((SELECT text_values FROM public.photo_adjacency_rules
                                    WHERE rule_key = 'trusted_signals' AND enabled), '{}')), false)
  END;
$fn$;
COMMENT ON FUNCTION public.photo_adjacency_anchor_trusted(uuid, uuid, text) IS
  'Whether a filed photo is an anchor for the album-adjacent filer: stamped at ingest by a trusted source with no '
  'later attribution to its car, or attributed to its car by a trusted signal (photo_adjacency_rules).';

-- 4. Score ---------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.photo_adjacency_score(p_user uuid, p_image_ids uuid[], p_holdout boolean DEFAULT false)
RETURNS TABLE (image_id uuid, vehicle_id uuid, rank integer, band text, combined numeric, margin numeric, signals jsonb)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp SET statement_timeout = '120s'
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
  WITH c AS (
    SELECT vi.id, vi.vehicle_id AS filed_vehicle, vi.taken_at, vi.latitude::float8 AS lat, vi.longitude::float8 AS lon,
           photo_adjacency_system(vi.ai_scan_metadata #>> '{classification,description}') AS own_sys,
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
  -- trusted anchors of any car near each candidate (contest window superset of the adjacency window)
  nb AS (
    SELECT c.id AS cid, a.id AS aid, a.vehicle_id AS vid,
           abs(extract(epoch FROM a.taken_at - c.taken_at))::numeric AS dt,
           (a.taken_at < c.taken_at) AS before
      FROM c
      JOIN LATERAL (
        SELECT x.id, x.vehicle_id, x.taken_at, x.latitude::float8 AS lat, x.longitude::float8 AS lon
          FROM vehicle_images x
         WHERE x.user_id = p_user AND x.taken_at BETWEEN c.taken_at - make_interval(secs => r_contest)
                                                      AND c.taken_at + make_interval(secs => r_contest)
           AND x.id <> c.id AND x.vehicle_id IS NOT NULL AND x.latitude IS NOT NULL AND x.longitude IS NOT NULL
           AND NOT coalesce(x.is_duplicate, false) AND NOT coalesce(x.is_superseded, false)
           AND NOT coalesce(x.is_document, false) AND NOT coalesce(x.is_sensitive, false)
           AND coalesce(x.vision_gate_status::text, '') NOT IN ('rejected_personal', 'rejected_misattributed')
           AND coalesce(x.image_vehicle_match_status, '') NOT IN ('mismatch', 'unrelated')
           AND photo_adjacency_anchor_trusted(x.id, x.vehicle_id, x.source)
      ) a ON 6371000 * sqrt(power(radians(a.lat - c.lat), 2)
                            + power(cos(radians(c.lat)) * radians(a.lon - c.lon), 2)) <= r_radius
     WHERE c.lat IS NOT NULL AND c.taken_at IS NOT NULL
  ),
  -- the frame's system: its own text, else the commonest system among classified neighbours in the sequence window
  seq AS (
    SELECT c.id AS cid, s.sys, count(*) AS n
      FROM c
      JOIN LATERAL (
        SELECT photo_adjacency_system(x.ai_scan_metadata #>> '{classification,description}') AS sys,
               x.latitude::float8 AS lat, x.longitude::float8 AS lon
          FROM vehicle_images x
         WHERE x.user_id = p_user AND x.id <> c.id
           AND x.taken_at BETWEEN c.taken_at - make_interval(secs => r_seq) AND c.taken_at + make_interval(secs => r_seq)
           AND x.latitude IS NOT NULL AND NOT coalesce(x.is_duplicate, false)
      ) s ON s.sys IS NOT NULL
         AND 6371000 * sqrt(power(radians(s.lat - c.lat), 2) + power(cos(radians(c.lat)) * radians(s.lon - c.lon), 2)) <= r_radius
     WHERE c.own_sys IS NULL AND c.lat IS NOT NULL AND c.taken_at IS NOT NULL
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
  -- work context: every car with trusted frames at the site within context_days, its same-system frame count
  ctx AS (
    SELECT cs.id AS cid, x.vehicle_id AS vid,
           count(*) AS frames,
           count(*) FILTER (WHERE photo_adjacency_system(x.ai_scan_metadata #>> '{classification,description}') = cs.sys) AS same_sys
      FROM cs
      JOIN vehicle_images x
        ON x.user_id = p_user AND x.id <> cs.id
       AND x.taken_at BETWEEN cs.taken_at - make_interval(days => r_days::int) AND cs.taken_at + make_interval(days => r_days::int)
       AND x.vehicle_id IS NOT NULL AND x.latitude IS NOT NULL AND x.longitude IS NOT NULL
       AND NOT coalesce(x.is_duplicate, false) AND NOT coalesce(x.is_superseded, false)
       AND 6371000 * sqrt(power(radians(x.latitude::float8 - cs.lat), 2)
                          + power(cos(radians(cs.lat)) * radians(x.longitude::float8 - cs.lon), 2)) <= r_radius
       AND photo_adjacency_anchor_trusted(x.id, x.vehicle_id, x.source)
     WHERE cs.lat IS NOT NULL AND cs.taken_at IS NOT NULL
     GROUP BY 1, 2
  ),
  adj AS (
    SELECT nb.cid, nb.vid, min(nb.dt) AS near_dt, count(*) FILTER (WHERE nb.dt <= r_window) AS in_window,
           bool_or(nb.before AND nb.dt <= r_window) AND bool_or(NOT nb.before AND nb.dt <= r_window) AS sandwiched,
           (array_agg(nb.aid ORDER BY nb.dt))[1:5] AS anchors
      FROM nb GROUP BY 1, 2
  ),
  per AS (
    SELECT cs.id AS cid, cs.filed_vehicle, cs.sys, cs.sys_basis, cs.blockers, adj.vid, adj.near_dt, adj.in_window,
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
COMMENT ON FUNCTION public.photo_adjacency_score(uuid, uuid[], boolean) IS
  'Album-adjacent filer rule: for each unfiled candidate photo (or, with p_holdout, a filed one judged as if unfiled), '
  'one row per adjacent car with band clear/likely/tie, combined = the car''s share of same-system trusted frames at '
  'the site in the context window, margin = its lead over the best other car (both 0..1 shares), and the signals. Reads '
  'photo_adjacency_rules. Writes nothing.';

-- 5. Apply ---------------------------------------------------------------------------------------------------------------
-- p_mode 'dry'   score only.
--        'gate'  score; queue every (photo, car) as capture_set_candidates (method album_adjacent_v1) and send the clear
--                ones to filing_gate_enqueue for visual verification. Writes no filing.
--        'apply' file this run's clear rank-1 candidates that still score clear for the same car, through
--                attribute_testimony, with a capture_set_links receipt (trg_filing_gate refuses an unverified run;
--                capture_sets_revert(run) undoes it).
CREATE OR REPLACE FUNCTION public.photo_adjacency_apply(p_run_id uuid, p_user uuid, p_image_ids uuid[], p_mode text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp SET statement_timeout = '170s'
AS $fn$
DECLARE s record; v_cid uuid; v_n int; q int := 0; f int := 0; refused jsonb := '[]'::jsonb; b jsonb; res jsonb;
  gate jsonb; v_clear jsonb := '[]'::jsonb; cnt record;
BEGIN
  IF p_run_id IS NULL OR p_user IS NULL OR p_mode NOT IN ('dry', 'gate', 'apply') THEN
    RAISE EXCEPTION 'photo_adjacency_apply: run, user and mode dry|gate|apply required';
  END IF;
  CREATE TEMP TABLE IF NOT EXISTS _pa_scores (image_id uuid, vehicle_id uuid, rank int, band text, combined numeric,
    margin numeric, signals jsonb) ON COMMIT DROP;
  TRUNCATE _pa_scores;
  INSERT INTO _pa_scores SELECT * FROM photo_adjacency_score(p_user, p_image_ids, false);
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
COMMENT ON FUNCTION public.photo_adjacency_apply(uuid, uuid, uuid[], text) IS
  'Album-adjacent filer writer. dry: score. gate: queue capture_set_candidates (method album_adjacent_v1) and send '
  'clear items to filing_gate_enqueue. apply: file the run''s clear items that still score clear, via '
  'attribute_testimony (signal album_adjacent_work_context) with capture_set_links receipts; revert with '
  'capture_sets_revert(run).';

CREATE OR REPLACE FUNCTION public.photo_adjacency_run_record(p_run_id uuid, p_user uuid, p_receipt jsonb)
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = public, pg_temp
AS $fn$
  INSERT INTO photo_adjacency_runs (run_id, user_id, launched_by, window_from, window_to, photos_snapshot_at, scan)
  VALUES (p_run_id, p_user, coalesce(p_receipt->>'launched_by', 'shell'), (p_receipt->>'window_from')::timestamptz,
          (p_receipt->>'window_to')::timestamptz, (p_receipt->>'photos_snapshot_at')::timestamptz,
          coalesce(p_receipt->'scan', '{}'::jsonb))
  ON CONFLICT (run_id) DO UPDATE SET launched_by = excluded.launched_by, window_from = excluded.window_from,
    window_to = excluded.window_to, photos_snapshot_at = excluded.photos_snapshot_at, scan = excluded.scan,
    updated_at = now();
$fn$;
COMMENT ON FUNCTION public.photo_adjacency_run_record(uuid, uuid, jsonb) IS
  'Records the Mac scan''s receipt (window, Photos snapshot time, local counts) on photo_adjacency_runs.';

REVOKE ALL ON FUNCTION public.photo_adjacency_system(text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.photo_adjacency_anchor_trusted(uuid, uuid, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.photo_adjacency_score(uuid, uuid[], boolean) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.photo_adjacency_apply(uuid, uuid, uuid[], text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.photo_adjacency_run_record(uuid, uuid, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.photo_adjacency_system(text) TO service_role;
GRANT EXECUTE ON FUNCTION public.photo_adjacency_anchor_trusted(uuid, uuid, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.photo_adjacency_score(uuid, uuid[], boolean) TO service_role;
GRANT EXECUTE ON FUNCTION public.photo_adjacency_apply(uuid, uuid, uuid[], text) TO service_role;
GRANT EXECUTE ON FUNCTION public.photo_adjacency_run_record(uuid, uuid, jsonb) TO service_role;
GRANT SELECT, INSERT, UPDATE ON public.photo_adjacency_runs TO service_role;
GRANT SELECT ON public.photo_adjacency_rules TO service_role;

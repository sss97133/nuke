-- Album-adjacent filer, second piece: the scorer reads each user row near the candidates once.
-- Measured 2026-12-02 22:10 UTC on production after 20261202230500 deployed: photo_adjacency_score on the two
-- 2026-04-28 seat-panel frames was cancelled at the 10 s statement timeout inside photo_adjacency_system (504 through
-- PostgREST), because the system and trust functions ran per joined row. The pooled shape below (one MATERIALIZED pool
-- per call, read through (user_id, taken_at), system and trust computed once per pool row) answered the same two
-- frames in 2.2 s round trip as a read-only probe: pool 50 rows, 37 trusted, 97 candidate-row pairs.
-- The same probe showed the keyword rows matching inside words: 'cabin' matched "cabinets" (a welding-machine frame
-- counted as a Mustang interior frame). Keywords now match at a word start ('\m' || keyword); a row that needs the
-- whole word ends its keyword with \M.
SET lock_timeout = '5s';
SET statement_timeout = '60s';

UPDATE public.photo_adjacency_rules
   SET text_values = array_replace(text_values, 'cabin', 'cabin\M'), updated_at = now()
 WHERE rule_key = 'system:interior' AND 'cabin' = ANY (text_values);
-- The scorer no longer carries its own statement_timeout (a function-level SET does not extend the caller's statement
-- timer, and the rule is to narrow the query, not raise the timeout); bounded calls answer inside the role default.
-- Measured on the same probe: 10 frames per call answered in about 2 s, 40 hit the 10 s timeout. Each call reads
-- every row within context_days of each frame, so the bound is 10, not 200.
UPDATE public.photo_adjacency_rules SET num_value = 10, note = 'Bound on one scoring call (measured: 10 frames ~2 s, 40 frames > 10 s).', updated_at = now()
 WHERE rule_key = 'max_images_per_call';
UPDATE public.photo_adjacency_rules
   SET text_values = array_replace(text_values, 'rim', 'rim\M'), updated_at = now()
 WHERE rule_key = 'system:wheels';
UPDATE public.photo_adjacency_rules
   SET note = note || ' Keywords match at a word start; a trailing \M requires the whole word.', updated_at = now()
 WHERE rule_key LIKE 'system:%' AND note NOT LIKE '%word start%';

CREATE OR REPLACE FUNCTION public.photo_adjacency_system(p_text text)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp
AS $fn$
  SELECT substr(r.rule_key, 8) FROM public.photo_adjacency_rules r
   WHERE r.rule_key LIKE 'system:%' AND r.enabled AND nullif(btrim(p_text), '') IS NOT NULL
     AND p_text ~* ('\m(' || array_to_string(r.text_values, '|') || ')')
   ORDER BY r.num_value, r.rule_key LIMIT 1;
$fn$;

CREATE OR REPLACE FUNCTION public.photo_adjacency_score(p_user uuid, p_image_ids uuid[], p_holdout boolean DEFAULT false)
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
           (p.vehicle_id IS NOT NULL AND p.ok_anchor AND photo_adjacency_anchor_trusted(p.id, p.vehicle_id, p.source)) AS trusted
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

REVOKE ALL ON FUNCTION public.photo_adjacency_score(uuid, uuid[], boolean) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.photo_adjacency_score(uuid, uuid[], boolean) TO service_role;

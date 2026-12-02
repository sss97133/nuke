-- vehicle_identity_candidates v1
-- Candidate key edges (model / trim / body_style) per vehicle, each confidence-scored with cited
-- evidence, produced by a versioned producer from the existing taxonomy (oem_trim_levels,
-- canonical_models, canonical_body_styles, model_drivetrain_rules, vin_decoded_data), plus the
-- search fold that lets search_vehicles_fts read those edges.
--
-- vehicles.model is never rewritten here. A vehicle whose model field holds a trim
-- ("silverado", "trans am", "cheyenne"), a body style ("pickup", "coupe") or that carries a trim
-- only in its text ("mach 1") gets candidate rows; search reads candidates at confidence >= 0.35
-- and ranks them below rows whose own make/model matched.
--
-- Write path: vic_start_run() -> vic_produce_v1(ids, run_id) -> vic_finish_run().
-- Every row carries producer, code_version and run_id; vic_runs.git_commit records the commit.
-- Revert: vic_revert_run(run_id, reason) retires the run's rows and restores rows it superseded.
-- Nothing here deletes rows.

CREATE OR REPLACE FUNCTION public.vic_norm(p text)
RETURNS text LANGUAGE sql IMMUTABLE PARALLEL SAFE
AS $$ SELECT nullif(regexp_replace(lower(coalesce(p, '')), '[^a-z0-9]', '', 'g'), '') $$;

-- Family key: "C/K Truck", "C/K Series" and "C/K" fold to one key; "SL-Class" and "SL" too.
CREATE OR REPLACE FUNCTION public.vic_family_norm(p text)
RETURNS text LANGUAGE sql IMMUTABLE PARALLEL SAFE
AS $$ SELECT public.vic_norm(regexp_replace(lower(coalesce(p, '')), '[\s-]*(series|trucks?|class|pickups?)$', '')) $$;

CREATE TABLE IF NOT EXISTS public.vehicle_identity_candidate_runs (
  run_id          text PRIMARY KEY,
  producer        text NOT NULL,
  code_version    text NOT NULL,
  git_commit      text,
  mode            text NOT NULL CHECK (mode IN ('backfill', 'sweep', 'single', 'dry_run')),
  scope           jsonb NOT NULL DEFAULT '{}'::jsonb,
  counts          jsonb NOT NULL DEFAULT '{}'::jsonb,
  started_at      timestamptz NOT NULL DEFAULT now(),
  finished_at     timestamptz,
  reverted_at     timestamptz,
  reverted_reason text
);

CREATE TABLE IF NOT EXISTS public.vehicle_identity_candidates (
  id                 bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  vehicle_id         uuid NOT NULL REFERENCES public.vehicles(id),
  key_kind           text NOT NULL CHECK (key_kind IN ('model', 'trim', 'body_style')),
  value              text NOT NULL,
  value_norm         text GENERATED ALWAYS AS (public.vic_norm(value)) STORED,
  alias_norms        text[] NOT NULL DEFAULT '{}'::text[],
  canonical_model_id uuid REFERENCES public.canonical_models(id),
  oem_trim_level_id  uuid REFERENCES public.oem_trim_levels(id),
  confidence         numeric(4,3) NOT NULL CHECK (confidence >= 0 AND confidence <= 1),
  evidence           jsonb NOT NULL DEFAULT '[]'::jsonb,
  producer           text NOT NULL,
  code_version       text NOT NULL,
  run_id             text NOT NULL REFERENCES public.vehicle_identity_candidate_runs(run_id),
  created_at         timestamptz NOT NULL DEFAULT now(),
  retired_at         timestamptz,
  retired_by_run     text
);

CREATE UNIQUE INDEX IF NOT EXISTS vic_active_key_uq
  ON public.vehicle_identity_candidates (vehicle_id, key_kind, value_norm) WHERE retired_at IS NULL;
CREATE INDEX IF NOT EXISTS vic_search_alias_gin
  ON public.vehicle_identity_candidates USING gin (alias_norms) WHERE retired_at IS NULL AND confidence >= 0.35;
CREATE INDEX IF NOT EXISTS vic_vehicle_idx ON public.vehicle_identity_candidates (vehicle_id);
CREATE INDEX IF NOT EXISTS vic_run_idx ON public.vehicle_identity_candidates (run_id);
CREATE INDEX IF NOT EXISTS vic_retired_by_run_idx ON public.vehicle_identity_candidates (retired_by_run) WHERE retired_by_run IS NOT NULL;

ALTER TABLE public.vehicle_identity_candidate_runs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vehicle_identity_candidates ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.vehicle_identity_candidate_runs FROM anon, authenticated;
REVOKE ALL ON public.vehicle_identity_candidates FROM anon, authenticated;

COMMENT ON TABLE public.vehicle_identity_candidates IS
  'Candidate key edges per vehicle (model/trim/body_style) with confidence 0..1 and evidence[] '
  '(kind, field, token, weight, rule refs). Produced by vic_produce_v1; read by search_vehicles_fts '
  'at confidence >= 0.35. Retire-only; revert with vic_revert_run(run_id, reason).';

CREATE OR REPLACE FUNCTION public.vic_start_run(p_mode text, p_scope jsonb DEFAULT '{}'::jsonb, p_git_commit text DEFAULT NULL)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $$
DECLARE v_run text := 'vic_' || to_char(clock_timestamp() AT TIME ZONE 'UTC', 'YYYYMMDD"T"HH24MISS') || '_' || substr(md5(random()::text), 1, 8);
BEGIN
  INSERT INTO vehicle_identity_candidate_runs (run_id, producer, code_version, git_commit, mode, scope)
  VALUES (v_run, 'vic_produce_v1', 'vic_v1.0.0', p_git_commit, p_mode, coalesce(p_scope, '{}'::jsonb));
  RETURN v_run;
END $$;

CREATE OR REPLACE FUNCTION public.vic_finish_run(p_run_id text, p_counts jsonb, p_scope_patch jsonb DEFAULT '{}'::jsonb)
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path TO 'public'
AS $$
  UPDATE vehicle_identity_candidate_runs
     SET finished_at = now(), counts = counts || coalesce(p_counts, '{}'::jsonb), scope = scope || coalesce(p_scope_patch, '{}'::jsonb)
   WHERE run_id = p_run_id;
$$;

-- ---------------------------------------------------------------------------------------------
-- Producer. Taxonomy-driven and make-generic: no make, model or trim is named in this function.
-- ---------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.vic_produce_v1(p_vehicle_ids uuid[], p_run_id text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $fn$
DECLARE
  c_producer CONSTANT text := 'vic_produce_v1';
  c_version  CONSTANT text := 'vic_v1.0.0';
  v_scoped int; v_retired int; v_inserted int; v_by_kind jsonb;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM vehicle_identity_candidate_runs WHERE run_id = p_run_id AND reverted_at IS NULL) THEN
    RAISE EXCEPTION 'vic_produce_v1: run % is missing or reverted', p_run_id;
  END IF;
  IF p_vehicle_ids IS NULL OR cardinality(p_vehicle_ids) = 0 THEN
    RETURN jsonb_build_object('scoped', 0, 'retired', 0, 'inserted', 0);
  END IF;

  DROP TABLE IF EXISTS _vic_v, _vic_bw, _vic_gram, _vic_trim, _vic_alias, _vic_hit, _vic_mc, _vic_final;

  -- Public, live, vehicle rows only. Private / deleted / non-vehicle rows get no edges (and lose
  -- any they had, through the retire step below, which covers every id passed in).
  CREATE TEMP TABLE _vic_v ON COMMIT DROP AS
  SELECT v.id, lower(v.make) AS mk, v.year, v.model, public.vic_norm(v.model) AS mn,
         CASE WHEN upper(v.drivetrain) IN ('4WD', '4X4', 'AWD') THEN '4WD'
              WHEN upper(v.drivetrain) IN ('2WD', 'RWD', 'FWD') THEN '2WD' END AS dt_col,
         public.vic_norm(v.canonical_body_style) AS bs,
         CASE WHEN length(v.vin) = 17 THEN upper(v.vin) END AS vin17,
         lower(concat_ws(' ', v.listing_title, v.title, v.bat_listing_title)) AS t_title,
         lower(left(coalesce(v.description, ''), 4000)) AS t_desc
    FROM vehicles v
   WHERE v.id = ANY(p_vehicle_ids)
     AND v.is_public AND v.deleted_at IS NULL
     AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
     AND v.year IS NOT NULL AND v.make IS NOT NULL AND public.vic_norm(v.model) IS NOT NULL;
  GET DIAGNOSTICS v_scoped = ROW_COUNT;

  -- Body-style words (canonical_body_styles names + aliases).
  CREATE TEMP TABLE _vic_bw ON COMMIT DROP AS
  SELECT DISTINCT x.n AS bw, b.canonical_name
    FROM canonical_body_styles b
    CROSS JOIN LATERAL unnest(coalesce(b.aliases, '{}'::text[]) || ARRAY[b.canonical_name, b.display_name]) a(val)
    CROSS JOIN LATERAL (SELECT public.vic_norm(a.val) AS n) x
   WHERE b.is_active AND x.n IS NOT NULL;

  -- Token n-grams (1..3 adjacent tokens, separators dropped) of title and description, so
  -- "k-10", "k 10" and "k10" all read as the gram k10 and "mach 1" as mach1.
  CREATE TEMP TABLE _vic_gram ON COMMIT DROP AS
  WITH tok AS (
    SELECT v.id, f.field, t.w, t.i
      FROM _vic_v v
      CROSS JOIN LATERAL (VALUES ('title', v.t_title), ('description', v.t_desc)) f(field, txt)
      CROSS JOIN LATERAL regexp_split_to_table(f.txt, '[^a-z0-9]+') WITH ORDINALITY t(w, i)
     WHERE t.w <> '' AND f.txt <> ''
  ), win AS (
    SELECT id, field, w, lead(w, 1) OVER p AS w1, lead(w, 2) OVER p AS w2
      FROM tok WINDOW p AS (PARTITION BY id, field ORDER BY i)
  )
  SELECT DISTINCT id, field, g
    FROM win CROSS JOIN LATERAL unnest(ARRAY[w, w || w1, w || w1 || w2]) g
   WHERE g IS NOT NULL;
  CREATE INDEX ON _vic_gram (g, id);

  -- (a) model field equals an OEM trim name for this make in this year (and is not a body word).
  CREATE TEMP TABLE _vic_trim ON COMMIT DROP AS
  SELECT DISTINCT ON (v.id, public.vic_family_norm(t.model_family))
         v.id, t.id AS trim_id, t.trim_name, t.model_family, public.vic_family_norm(t.model_family) AS fam
    FROM _vic_v v
    JOIN oem_trim_levels t
      ON lower(t.make) = v.mk AND public.vic_norm(t.trim_name) = v.mn
     AND v.year BETWEEN coalesce(t.year_start, 0) AND coalesce(t.year_end, 9999)
   WHERE NOT EXISTS (SELECT 1 FROM _vic_bw b WHERE b.bw = v.mn)
   ORDER BY v.id, public.vic_family_norm(t.model_family), t.year_start NULLS LAST, t.id;

  -- Canonical-model alias norms for the makes in scope (one row per make, model norm, alias norm).
  CREATE TEMP TABLE _vic_alias ON COMMIT DROP AS
  SELECT lower(cm.make) AS mk, public.vic_norm(cm.canonical_model) AS cn, cm.id AS cm_id, cm.canonical_model,
         cm.canonical_series, cm.year_start, cm.year_end, cm.body_styles, x.n AS an,
         regexp_replace(lower(btrim(a.val)), '[\s_-]+', ' ', 'g') AS araw,
         (x.n ~ '^[a-z]{1,3}[0-9]{1,4}[a-z]{0,2}$') AS code_like
    FROM canonical_models cm
    CROSS JOIN LATERAL unnest(coalesce(cm.aliases, '{}'::text[]) || ARRAY[cm.canonical_model]) a(val)
    CROSS JOIN LATERAL (SELECT public.vic_norm(a.val) AS n) x
   WHERE lower(cm.make) IN (SELECT DISTINCT mk FROM _vic_v)
     AND x.n IS NOT NULL AND x.n ~ '[a-z]' AND (length(x.n) >= 3 OR x.n ~ '[0-9]')
     AND NOT EXISTS (SELECT 1 FROM _vic_bw b WHERE b.bw = x.n);
  CREATE INDEX ON _vic_alias (mk, an);
  CREATE INDEX ON _vic_alias (mk, cn);

  -- Model candidates: (a1) members of the trim's family / models whose aliases carry the trim as a
  -- suffix ("k10 silverado"), year-gated; (a2) for body-word models, dated models whose code-like
  -- alias or full name appears in the text.
  CREATE TEMP TABLE _vic_mc ON COMMIT DROP AS
  WITH fam AS (
    SELECT tr.id, a.cn,
           (array_agg(a.cm_id ORDER BY (a.year_start IS NULL), a.cm_id))[1] AS cm_id,
           (array_agg(a.canonical_model ORDER BY (a.year_start IS NULL), a.cm_id))[1] AS value,
           array_agg(DISTINCT tr.trim_name) AS trims, array_agg(DISTINCT tr.model_family) AS families,
           (array_agg(tr.trim_id))[1] AS trim_id, 'taxonomy_family'::text AS source
      FROM _vic_trim tr
      JOIN _vic_v v ON v.id = tr.id
      JOIN _vic_alias a ON a.mk = v.mk
       AND v.year BETWEEN coalesce(a.year_start, 0) AND coalesce(a.year_end, 9999)
     WHERE a.cn <> v.mn
       AND NOT EXISTS (SELECT 1 FROM _vic_bw b WHERE b.bw = a.cn)
       AND ( public.vic_family_norm(a.canonical_model) = tr.fam
          OR public.vic_family_norm(a.canonical_series) = tr.fam
          OR right(a.araw, length(regexp_replace(lower(btrim(tr.trim_name)), '[\s_-]+', ' ', 'g')) + 1)
             = ' ' || regexp_replace(lower(btrim(tr.trim_name)), '[\s_-]+', ' ', 'g') )
     GROUP BY tr.id, a.cn
  ), body_text AS (
    SELECT v.id, a.cn,
           (array_agg(a.cm_id ORDER BY a.cm_id))[1] AS cm_id,
           (array_agg(a.canonical_model ORDER BY a.cm_id))[1] AS value,
           NULL::text[] AS trims, NULL::text[] AS families, NULL::uuid AS trim_id, 'body_model_text'::text AS source
      FROM _vic_v v
      JOIN _vic_gram g ON g.id = v.id
      JOIN _vic_alias a ON a.mk = v.mk AND a.an = g.g
       AND a.year_start IS NOT NULL AND v.year BETWEEN a.year_start AND coalesce(a.year_end, 9999)
     WHERE EXISTS (SELECT 1 FROM _vic_bw b WHERE b.bw = v.mn)
       AND (a.code_like OR (a.an = a.cn AND length(a.an) >= 4))
       AND a.cn <> v.mn
     GROUP BY v.id, a.cn
  ), u AS (
    SELECT * FROM fam
    UNION ALL
    SELECT bt.* FROM body_text bt WHERE NOT EXISTS (SELECT 1 FROM fam f WHERE f.id = bt.id AND f.cn = bt.cn)
  )
  SELECT u.*,
         count(*) FILTER (WHERE u.source = 'taxonomy_family') OVER (PARTITION BY u.id) AS n_family,
         (SELECT array_agg(DISTINCT a2.an) FROM _vic_alias a2 JOIN _vic_v v2 ON v2.id = u.id
           WHERE a2.mk = v2.mk AND a2.cn = u.cn AND a2.an <> v2.mn) AS alias_norms
    FROM u;

  -- Evidence per model candidate.
  CREATE TEMP TABLE _vic_hit ON COMMIT DROP AS
  SELECT mc.id, mc.cn,
         (SELECT min(g.g) FROM _vic_gram g WHERE g.id = mc.id AND g.field = 'title' AND g.g = ANY(mc.alias_norms)) AS title_tok,
         (SELECT min(g.g) FROM _vic_gram g WHERE g.id = mc.id AND g.field = 'description' AND g.g = ANY(mc.alias_norms)) AS desc_tok,
         (SELECT d.model FROM vin_decoded_data d WHERE d.vin = v.vin17 AND d.model IS NOT NULL
             AND (public.vic_norm(d.model) = mc.cn OR public.vic_norm(d.model) = ANY(mc.alias_norms)) LIMIT 1) AS vin_model,
         coalesce(v.dt_col,
           CASE WHEN EXISTS (SELECT 1 FROM _vic_gram g WHERE g.id = mc.id AND g.g IN ('4x4', '4wd', 'fourwheeldrive', 'awd')) THEN '4WD'
                WHEN EXISTS (SELECT 1 FROM _vic_gram g WHERE g.id = mc.id AND g.g IN ('2wd', '4x2')) THEN '2WD' END) AS dt,
         CASE WHEN v.dt_col IS NOT NULL THEN 'vehicles.drivetrain' ELSE 'text' END AS dt_src,
         (SELECT jsonb_agg(jsonb_build_object('rule_id', r.id, 'pattern', r.model_pattern,
                   'result', CASE WHEN norm_allowed @> ARRAY[eff.dt] THEN 'compatible' ELSE 'conflict' END))
            FROM model_drivetrain_rules r
            CROSS JOIN LATERAL (SELECT array_agg(CASE WHEN upper(x) IN ('4WD', '4X4', 'AWD') THEN '4WD'
                                                      WHEN upper(x) IN ('2WD', 'RWD', 'FWD') THEN '2WD' END) AS norm_allowed
                                  FROM unnest(r.allowed_drivetrains) x WHERE x IS NOT NULL) na
            CROSS JOIN LATERAL (SELECT coalesce(v.dt_col,
                 CASE WHEN EXISTS (SELECT 1 FROM _vic_gram g WHERE g.id = mc.id AND g.g IN ('4x4', '4wd', 'fourwheeldrive', 'awd')) THEN '4WD'
                      WHEN EXISTS (SELECT 1 FROM _vic_gram g WHERE g.id = mc.id AND g.g IN ('2wd', '4x2')) THEN '2WD' END) AS dt) eff
           WHERE lower(r.make) = v.mk AND mc.value ~* r.model_pattern AND eff.dt IS NOT NULL AND na.norm_allowed IS NOT NULL) AS dt_rules,
         (SELECT CASE WHEN v.bs IS NULL OR cm.body_styles IS NULL OR cardinality(cm.body_styles) = 0 THEN NULL
                      WHEN EXISTS (SELECT 1 FROM unnest(cm.body_styles) b WHERE public.vic_norm(b) = v.bs
                                      OR EXISTS (SELECT 1 FROM _vic_bw w WHERE w.bw = public.vic_norm(b) AND public.vic_norm(w.canonical_name) = v.bs))
                      THEN 'match' ELSE 'mismatch' END
            FROM canonical_models cm WHERE cm.id = mc.cm_id) AS body_check,
         EXISTS (SELECT 1 FROM _vic_alias s
                  WHERE s.mk = v.mk AND s.cn = v.mn AND s.an = s.cn AND s.year_start IS NOT NULL
                    AND v.year BETWEEN s.year_start AND coalesce(s.year_end, 9999)
                    AND public.vic_family_norm(coalesce(s.canonical_series, s.canonical_model)) <> ALL (
                        SELECT public.vic_family_norm(f) FROM unnest(coalesce(mc.families, '{}'::text[])) f)
                    AND mc.source = 'taxonomy_family') AS self_model_conflict
    FROM _vic_mc mc JOIN _vic_v v ON v.id = mc.id;

  CREATE TEMP TABLE _vic_final ON COMMIT DROP AS
  WITH s1 AS (
    SELECT mc.*, h.title_tok, h.desc_tok, h.vin_model, h.dt, h.dt_src, h.dt_rules, h.body_check, h.self_model_conflict,
           coalesce(h.dt_rules @> '[{"result":"conflict"}]'::jsonb, false) AS dt_conflict,
           coalesce(h.dt_rules @> '[{"result":"compatible"}]'::jsonb, false) AND NOT coalesce(h.dt_rules @> '[{"result":"conflict"}]'::jsonb, false) AS dt_compat,
           CASE WHEN mc.source = 'taxonomy_family'
                THEN (0.6 / sqrt(greatest(mc.n_family, 1))) * CASE WHEN h.self_model_conflict THEN 0.5 ELSE 1 END
                ELSE 0 END AS prior
      FROM _vic_mc mc JOIN _vic_hit h ON h.id = mc.id AND h.cn = mc.cn
  ), s2 AS (
    SELECT s1.*,
           greatest(prior, CASE WHEN vin_model IS NOT NULL THEN 0.97 WHEN title_tok IS NOT NULL THEN 0.9
                                WHEN desc_tok IS NOT NULL THEN 0.75 ELSE 0 END) AS c1,
           CASE WHEN dt_conflict THEN 0 WHEN vin_model IS NOT NULL THEN 3 WHEN title_tok IS NOT NULL THEN 2
                WHEN desc_tok IS NOT NULL THEN 1 ELSE 0 END AS tier,
           count(*) OVER (PARTITION BY id) AS n_all
      FROM s1
  ), s3 AS (
    SELECT s2.*,
           CASE WHEN dt_conflict THEN least(c1, 0.05)
                WHEN dt_compat THEN least(c1 + 0.15, CASE WHEN vin_model IS NOT NULL THEN 0.97 ELSE 0.95 END)
                ELSE c1 END
           * CASE WHEN body_check = 'mismatch' AND n_all > 1 THEN 0.3 ELSE 1 END AS c3,
           max(tier) OVER (PARTITION BY id) AS top_tier
      FROM s2
  ), s4 AS (
    SELECT s3.*, count(*) FILTER (WHERE tier = top_tier AND tier > 0) OVER (PARTITION BY id) AS n_top
      FROM s3
  ), model_rows AS (
    SELECT id AS vehicle_id, 'model'::text AS key_kind, value, alias_norms, cm_id AS canonical_model_id, trim_id AS oem_trim_level_id,
           round((CASE WHEN top_tier = 0 THEN c3
                       WHEN tier = top_tier THEN CASE WHEN n_top > 1 THEN least(c3, 0.6) ELSE c3 END
                       ELSE c3 * CASE WHEN tier > 0 THEN 0.5 ELSE 0.3 END END)::numeric, 3) AS confidence,
           (SELECT coalesce(jsonb_agg(e), '[]'::jsonb) FROM (VALUES
              (CASE WHEN source = 'taxonomy_family' THEN jsonb_build_object('kind', 'taxonomy_family', 'field', 'vehicles.model',
                   'trims', trims, 'families', families, 'oem_trim_level_id', trim_id, 'n_family_candidates', n_family, 'weight', round(prior::numeric, 3)) END),
              (CASE WHEN source = 'body_model_text' THEN jsonb_build_object('kind', 'body_word_model_text', 'field', 'vehicles.model') END),
              (CASE WHEN title_tok IS NOT NULL THEN jsonb_build_object('kind', 'text_alias', 'field', 'title', 'token', title_tok, 'weight', 0.9) END),
              (CASE WHEN desc_tok IS NOT NULL THEN jsonb_build_object('kind', 'text_alias', 'field', 'description', 'token', desc_tok, 'weight', 0.75) END),
              (CASE WHEN vin_model IS NOT NULL THEN jsonb_build_object('kind', 'vin_decode', 'field', 'vin_decoded_data.model', 'token', vin_model, 'weight', 0.97) END),
              (CASE WHEN dt_rules IS NOT NULL THEN jsonb_build_object('kind', 'drivetrain', 'field', dt_src, 'value', dt, 'rules', dt_rules) END),
              (CASE WHEN body_check IS NOT NULL THEN jsonb_build_object('kind', 'body_style', 'field', 'vehicles.canonical_body_style', 'result', body_check) END),
              (CASE WHEN self_model_conflict THEN jsonb_build_object('kind', 'model_field_is_dated_canonical_model', 'weight', 0.5) END),
              (CASE WHEN top_tier > 0 AND tier < top_tier THEN jsonb_build_object('kind', 'sibling_has_stronger_evidence', 'weight', CASE WHEN tier > 0 THEN 0.5 ELSE 0.3 END) END),
              (CASE WHEN n_top > 1 AND tier = top_tier THEN jsonb_build_object('kind', 'siblings_tied', 'n', n_top, 'cap', 0.6) END)
            ) x(e) WHERE e IS NOT NULL) AS evidence
      FROM s4
  ), trim_field_rows AS (
    -- (b) trim key from the model field itself.
    SELECT tr.id AS vehicle_id, 'trim'::text AS key_kind, tr.trim_name AS value,
           array_remove(ARRAY[public.vic_norm(tr.trim_name), public.vic_norm(tr.model_family || tr.trim_name)], NULL) AS alias_norms,
           NULL::uuid AS canonical_model_id, tr.trim_id AS oem_trim_level_id, 0.7::numeric AS confidence,
           jsonb_build_array(jsonb_build_object('kind', 'model_field_equals_oem_trim', 'field', 'vehicles.model',
             'family', tr.model_family, 'oem_trim_level_id', tr.trim_id, 'weight', 0.7)) AS evidence
      FROM _vic_trim tr
  ), trim_text_rows AS (
    -- (c) trim key from text, for a vehicle whose model is the trim's family ("Mustang" + "Mach 1").
    SELECT DISTINCT ON (v.id, public.vic_norm(t.trim_name))
           v.id AS vehicle_id, 'trim'::text AS key_kind, t.trim_name AS value,
           array_remove(ARRAY[public.vic_norm(t.trim_name), public.vic_norm(t.model_family || t.trim_name)], NULL) AS alias_norms,
           NULL::uuid AS canonical_model_id, t.id AS oem_trim_level_id,
           CASE WHEN g.field = 'title' THEN 0.8 ELSE 0.45 END::numeric AS confidence,
           jsonb_build_array(jsonb_build_object('kind', 'text_oem_trim', 'field', g.field, 'token', g.g,
             'family', t.model_family, 'oem_trim_level_id', t.id, 'weight', CASE WHEN g.field = 'title' THEN 0.8 ELSE 0.45 END)) AS evidence
      FROM _vic_v v
      JOIN oem_trim_levels t ON lower(t.make) = v.mk
       AND v.year BETWEEN coalesce(t.year_start, 0) AND coalesce(t.year_end, 9999)
       AND (public.vic_family_norm(t.model_family) = public.vic_family_norm(v.model)
            OR (length(public.vic_family_norm(t.model_family)) >= 3 AND v.mn LIKE public.vic_family_norm(t.model_family) || '%'))
      JOIN _vic_gram g ON g.id = v.id AND g.g = public.vic_norm(t.trim_name)
     WHERE g.g ~ '[a-z]' AND (length(g.g) >= 4 OR g.g ~ '[0-9]')
       AND g.g <> v.mn
       AND NOT EXISTS (SELECT 1 FROM _vic_bw b WHERE b.bw = g.g)
     ORDER BY v.id, public.vic_norm(t.trim_name), (g.field = 'title') DESC, t.year_start NULLS LAST, t.id
  ), body_rows AS (
    -- (d) body-style key from a body word in the model field.
    SELECT DISTINCT ON (v.id) v.id AS vehicle_id, 'body_style'::text AS key_kind, b.canonical_name AS value,
           '{}'::text[] AS alias_norms, NULL::uuid, NULL::uuid, 0.8::numeric,
           jsonb_build_array(jsonb_build_object('kind', 'model_field_is_body_style', 'field', 'vehicles.model', 'token', v.mn, 'weight', 0.8))
      FROM _vic_v v JOIN _vic_bw b ON b.bw = v.mn
     ORDER BY v.id, b.canonical_name
  ), alias_hit AS (
    -- (e) model field is a separator/spelling variant or alias of a canonical model ("k 10", "k-10",
    -- "trans-am") that make/model ILIKE cannot see. Trim and body-word rows are handled above.
    SELECT v.id, a.cn,
           (array_agg(a.cm_id ORDER BY (a.year_start IS NULL), a.cm_id))[1] AS cm_id,
           (array_agg(a.canonical_model ORDER BY (a.year_start IS NULL), a.cm_id))[1] AS value,
           bool_or(a.cn = v.mn) AS spelling_variant
      FROM _vic_v v
      JOIN _vic_alias a ON a.mk = v.mk AND a.an = v.mn
       AND v.year BETWEEN coalesce(a.year_start, 0) AND coalesce(a.year_end, 9999)
     WHERE position(lower(a.canonical_model) IN lower(v.model)) = 0
       AND NOT EXISTS (SELECT 1 FROM _vic_trim t WHERE t.id = v.id)
       AND NOT EXISTS (SELECT 1 FROM _vic_bw b WHERE b.bw = v.mn)
     GROUP BY v.id, a.cn
  ), alias_rows AS (
    SELECT ah.id AS vehicle_id, 'model'::text AS key_kind, ah.value,
           (SELECT array_agg(DISTINCT a2.an) FROM _vic_alias a2 JOIN _vic_v v2 ON v2.id = ah.id
             WHERE a2.mk = v2.mk AND a2.cn = ah.cn) AS alias_norms,
           ah.cm_id AS canonical_model_id, NULL::uuid AS oem_trim_level_id,
           round(((CASE WHEN ah.spelling_variant THEN 0.95 ELSE 0.5 END) / sqrt(count(*) OVER (PARTITION BY ah.id)))::numeric, 3) AS confidence,
           jsonb_build_array(jsonb_build_object('kind', CASE WHEN ah.spelling_variant THEN 'model_field_spelling_variant' ELSE 'model_field_alias' END,
             'field', 'vehicles.model', 'n_alias_targets', count(*) OVER (PARTITION BY ah.id),
             'weight', round(((CASE WHEN ah.spelling_variant THEN 0.95 ELSE 0.5 END) / sqrt(count(*) OVER (PARTITION BY ah.id)))::numeric, 3))) AS evidence
      FROM alias_hit ah
  ), allrows AS (
    SELECT * FROM model_rows WHERE confidence >= 0.05
    UNION ALL SELECT * FROM alias_rows
    UNION ALL SELECT * FROM trim_field_rows
    UNION ALL SELECT * FROM trim_text_rows
    UNION ALL SELECT * FROM body_rows
  )
  SELECT DISTINCT ON (vehicle_id, key_kind, public.vic_norm(value)) *
    FROM allrows
   ORDER BY vehicle_id, key_kind, public.vic_norm(value), confidence DESC;

  UPDATE vehicle_identity_candidates
     SET retired_at = now(), retired_by_run = p_run_id
   WHERE vehicle_id = ANY(p_vehicle_ids) AND retired_at IS NULL AND producer = c_producer;
  GET DIAGNOSTICS v_retired = ROW_COUNT;

  INSERT INTO vehicle_identity_candidates
    (vehicle_id, key_kind, value, alias_norms, canonical_model_id, oem_trim_level_id, confidence, evidence, producer, code_version, run_id)
  SELECT vehicle_id, key_kind, value, coalesce(alias_norms, '{}'::text[]), canonical_model_id, oem_trim_level_id,
         least(greatest(confidence, 0), 1), evidence, c_producer, c_version, p_run_id
    FROM _vic_final;
  GET DIAGNOSTICS v_inserted = ROW_COUNT;

  SELECT coalesce(jsonb_object_agg(key_kind, n), '{}'::jsonb) INTO v_by_kind
    FROM (SELECT key_kind, count(*) n FROM _vic_final GROUP BY 1) k;

  RETURN jsonb_build_object('scoped', v_scoped, 'requested', cardinality(p_vehicle_ids),
                            'retired', v_retired, 'inserted', v_inserted, 'by_kind', v_by_kind);
END
$fn$;

-- ---------------------------------------------------------------------------------------------
-- Revert-by-run. Retires the run's active rows and restores the rows it superseded. Refuses when a
-- later run already superseded this run's rows (revert that later run first).
-- ---------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.vic_revert_run(p_run_id text, p_reason text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $$
DECLARE v_later text; v_retired int; v_restored int;
BEGIN
  IF p_reason IS NULL OR btrim(p_reason) = '' THEN RAISE EXCEPTION 'vic_revert_run: reason required'; END IF;
  IF NOT EXISTS (SELECT 1 FROM vehicle_identity_candidate_runs WHERE run_id = p_run_id AND reverted_at IS NULL) THEN
    RAISE EXCEPTION 'vic_revert_run: run % missing or already reverted', p_run_id;
  END IF;
  SELECT min(retired_by_run) INTO v_later FROM vehicle_identity_candidates
   WHERE run_id = p_run_id AND retired_by_run IS NOT NULL AND retired_by_run NOT LIKE 'revert:%';
  IF v_later IS NOT NULL THEN
    RAISE EXCEPTION 'vic_revert_run: rows of % were superseded by %; revert that run first', p_run_id, v_later;
  END IF;
  UPDATE vehicle_identity_candidates SET retired_at = now(), retired_by_run = 'revert:' || p_run_id
   WHERE run_id = p_run_id AND retired_at IS NULL;
  GET DIAGNOSTICS v_retired = ROW_COUNT;
  UPDATE vehicle_identity_candidates SET retired_at = NULL, retired_by_run = NULL
   WHERE retired_by_run = p_run_id;
  GET DIAGNOSTICS v_restored = ROW_COUNT;
  UPDATE vehicle_identity_candidate_runs SET reverted_at = now(), reverted_reason = p_reason WHERE run_id = p_run_id;
  RETURN jsonb_build_object('run_id', p_run_id, 'retired', v_retired, 'restored', v_restored);
END $$;

-- ---------------------------------------------------------------------------------------------
-- Landing sweep: newly created vehicles (any source) get edges within one cron tick.
-- ---------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.vic_sweep_v1(p_limit int DEFAULT 1000)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $$
DECLARE v_wm timestamptz; v_ids uuid[]; v_max timestamptz; v_run text; v_res jsonb;
BEGIN
  SELECT max((scope->>'created_to')::timestamptz) INTO v_wm
    FROM vehicle_identity_candidate_runs WHERE mode = 'sweep' AND reverted_at IS NULL AND finished_at IS NOT NULL;
  v_wm := coalesce(v_wm, now() - interval '2 hours');
  SELECT array_agg(id ORDER BY created_at), max(created_at) INTO v_ids, v_max
    FROM (SELECT id, created_at FROM vehicles WHERE created_at > v_wm ORDER BY created_at LIMIT greatest(p_limit, 1)) s;
  IF v_ids IS NULL THEN RETURN jsonb_build_object('ids', 0, 'watermark', v_wm); END IF;
  v_run := vic_start_run('sweep', jsonb_build_object('created_from', v_wm), 'migration:20261201213000');
  v_res := vic_produce_v1(v_ids, v_run);
  PERFORM vic_finish_run(v_run, v_res, jsonb_build_object('created_to', v_max, 'ids', cardinality(v_ids)));
  RETURN v_res || jsonb_build_object('run_id', v_run);
END $$;

-- ---------------------------------------------------------------------------------------------
-- Backfill target pairs: (make, model) values that are an OEM trim name, a body word, or an OEM
-- trim family name for that make. Read through idx_vehicles_lower_make_model.
-- ---------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.vic_target_pairs()
RETURNS TABLE(mk text, md text) LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $$
  SELECT DISTINCT mk, md FROM (
    SELECT lower(make) mk, lower(btrim(trim_name)) md FROM oem_trim_levels
    UNION SELECT lower(make), lower(btrim(model_family)) FROM oem_trim_levels
    UNION SELECT lower(cm.make), lower(btrim(a)) FROM canonical_models cm CROSS JOIN LATERAL unnest(cm.aliases) a
          WHERE lower(btrim(a)) <> lower(cm.canonical_model) AND public.vic_norm(a) = public.vic_norm(cm.canonical_model)
    UNION SELECT lower(t.make), lower(btrim(a)) FROM (SELECT DISTINCT make FROM oem_trim_levels) t
          CROSS JOIN canonical_body_styles b CROSS JOIN LATERAL unnest(coalesce(b.aliases, '{}'::text[]) || ARRAY[b.display_name]) a
  ) x WHERE mk IS NOT NULL AND md IS NOT NULL AND md <> ''
  ORDER BY mk, md;
$$;

-- One backfill step: next p_batch vehicle ids of the current target pair (keyset on id).
-- Cursor lives in the run's scope (pair_index, after_id). Returns done=true when pairs run out.
CREATE OR REPLACE FUNCTION public.vic_backfill_step(p_run_id text, p_batch int DEFAULT 50)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $$
DECLARE v_scope jsonb; v_idx int; v_after uuid; v_mk text; v_md text; v_ids uuid[]; v_last uuid; v_res jsonb; v_n int;
BEGIN
  SELECT scope INTO v_scope FROM vehicle_identity_candidate_runs
   WHERE run_id = p_run_id AND mode = 'backfill' AND reverted_at IS NULL AND finished_at IS NULL FOR UPDATE;
  IF v_scope IS NULL THEN RAISE EXCEPTION 'vic_backfill_step: % is not an open backfill run', p_run_id; END IF;
  v_idx := coalesce((v_scope->>'pair_index')::int, 0);
  v_after := (v_scope->>'after_id')::uuid;
  LOOP
    SELECT p.mk, p.md INTO v_mk, v_md FROM public.vic_target_pairs() p OFFSET v_idx LIMIT 1;
    IF v_mk IS NULL THEN
      PERFORM vic_finish_run(p_run_id, '{}'::jsonb, jsonb_build_object('pair_index', v_idx, 'done', true));
      RETURN jsonb_build_object('done', true, 'pair_index', v_idx);
    END IF;
    SELECT array_agg(id ORDER BY id) INTO v_ids FROM (
      SELECT id FROM vehicles WHERE lower(make) = v_mk AND lower(model) = v_md
         AND (v_after IS NULL OR id > v_after) ORDER BY id LIMIT greatest(p_batch, 1)) s;
    EXIT WHEN v_ids IS NOT NULL;
    v_idx := v_idx + 1; v_after := NULL;
  END LOOP;
  v_n := cardinality(v_ids); v_last := v_ids[v_n];
  v_res := vic_produce_v1(v_ids, p_run_id);
  UPDATE vehicle_identity_candidate_runs
     SET scope = scope || jsonb_build_object('pair_index', CASE WHEN v_n < p_batch THEN v_idx + 1 ELSE v_idx END,
                                             'after_id', CASE WHEN v_n < p_batch THEN NULL ELSE v_last END),
         counts = jsonb_build_object(
           'steps', coalesce((counts->>'steps')::int, 0) + 1,
           'requested', coalesce((counts->>'requested')::int, 0) + (v_res->>'requested')::int,
           'scoped', coalesce((counts->>'scoped')::int, 0) + (v_res->>'scoped')::int,
           'inserted', coalesce((counts->>'inserted')::int, 0) + (v_res->>'inserted')::int,
           'retired', coalesce((counts->>'retired')::int, 0) + (v_res->>'retired')::int)
   WHERE run_id = p_run_id;
  RETURN v_res || jsonb_build_object('pair', v_mk || ' / ' || v_md, 'pair_index', v_idx, 'done', false);
END $$;

REVOKE ALL ON FUNCTION public.vic_start_run(text, jsonb, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.vic_finish_run(text, jsonb, jsonb) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.vic_produce_v1(uuid[], text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.vic_revert_run(text, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.vic_sweep_v1(int) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.vic_target_pairs() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.vic_backfill_step(text, int) FROM PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------------------------------------
-- Search fold: search_vehicles_fts reads candidate edges. Body below is the live definition
-- (md5 0981c81f14d39faa97b4c45d46d02b18 on 2026-12-01) plus strong_ids in the three make/model
-- ILIKE branches and a trailing candidate branch.
-- ---------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.search_vehicles_fts(query_text text, limit_count integer DEFAULT 20, p_auto_only boolean DEFAULT true, offset_count integer DEFAULT 0)
 RETURNS TABLE(id uuid, year integer, make text, model text, vin text, status text, sale_price integer, current_value numeric, relevance real)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  parsed_make text;
  tokens text[];
  remaining_offset bigint := COALESCE(offset_count, 0);
  remaining_limit bigint := limit_count;
  candidate record;
  has_year_prefix boolean := false;
  raw_query text;
  year_val integer;
  rest_text text;
  q_full text;
  q_rest text;
  q_after_make text;
  first_tok text;
  after_year text[];
  q_norms text[];
  strong_ids uuid[] := '{}'::uuid[];
  c_ids uuid[]; c_cd numeric[]; c_cm numeric[];
  k_ids uuid[] := '{}'::uuid[]; k_conf numeric[] := '{}'::numeric[];
  pre_year boolean := false;
  pre_year_val integer;
BEGIN
  IF remaining_offset < 0 THEN RAISE EXCEPTION 'OFFSET must not be negative' USING ERRCODE = '2201X'; END IF;
  IF remaining_limit < 0 THEN RAISE EXCEPTION 'LIMIT must not be negative' USING ERRCODE = '2201W'; END IF;
  IF remaining_limit = 0 THEN RETURN; END IF;
  tokens := string_to_array(regexp_replace(query_text, '\s*&\s*', ' ', 'g'), ' ');
  raw_query := regexp_replace(query_text, '\s*&\s*', ' ', 'g');

  -- Carry one offset/limit across ordered, disjoint branches. Each branch scans
  -- at most the still-skipped + still-needed rows; full primary pages never run
  -- the broader fallback. NULL LIMIT retains PostgreSQL's unbounded behavior.
  -- Candidate identity edges (vehicle_identity_candidates). Query norms: whole query, query
  -- after a leading year, and the part after a leading make token. Edges at confidence >= 0.8
  -- (strong_ids) join the make/model branches below at those branches' rank; edges at
  -- 0.35-0.8 follow every make/model branch in the trailing candidate branch.
  IF array_length(tokens, 1) >= 2 AND tokens[1] ~ '^\d{4}$' AND tokens[1]::integer BETWEEN 1886 AND 2030 THEN
    pre_year := true; pre_year_val := tokens[1]::integer;
    q_rest := public.vic_norm(array_to_string(tokens[2:], ' '));
    after_year := tokens[2:];
  ELSE
    after_year := tokens;
  END IF;
  q_full := public.vic_norm(raw_query);
  IF array_length(after_year, 1) >= 2 THEN
    first_tok := lower(after_year[1]);
    q_after_make := public.vic_norm(array_to_string(after_year[2:], ' '));
  END IF;
  q_norms := array_remove(ARRAY[q_full, q_rest, q_after_make], NULL);
  IF cardinality(q_norms) > 0 THEN
    -- Two steps so the planner never hash-joins vehicles: edge hits by GIN first, then the
    -- (make, year) check by primary key.
    SELECT array_agg(s.vehicle_id), array_agg(s.cd), array_agg(s.cm) INTO c_ids, c_cd, c_cm
      FROM (SELECT c.vehicle_id,
                   max(c.confidence) FILTER (WHERE c.alias_norms && array_remove(ARRAY[q_full, q_rest], NULL)) AS cd,
                   max(c.confidence) FILTER (WHERE q_after_make IS NOT NULL AND c.alias_norms @> ARRAY[q_after_make]) AS cm
              FROM public.vehicle_identity_candidates c
             WHERE c.retired_at IS NULL AND c.confidence >= 0.35 AND c.alias_norms && q_norms
             GROUP BY c.vehicle_id
             LIMIT 50000) s;
    IF c_ids IS NOT NULL THEN
      SELECT coalesce(array_agg(e.vehicle_id), '{}'::uuid[]), coalesce(array_agg(e.conf), '{}'::numeric[]) INTO k_ids, k_conf
        FROM (SELECT u.vehicle_id, greatest(u.cd, CASE WHEN lower(v2.make) = first_tok THEN u.cm END) AS conf
                FROM unnest(c_ids, c_cd, c_cm) u(vehicle_id, cd, cm)
                JOIN public.vehicles v2 ON v2.id = u.vehicle_id
               WHERE (NOT pre_year OR v2.year = pre_year_val)) e
       WHERE e.conf IS NOT NULL;
      SELECT coalesce(array_agg(u.vehicle_id), '{}'::uuid[]) INTO strong_ids
        FROM unnest(k_ids, k_conf) u(vehicle_id, conf) WHERE u.conf >= 0.8;
    END IF;
  END IF;

  -- Year prefix: "1967 camaro"
  IF array_length(tokens, 1) >= 2 AND tokens[1] ~ '^\d{4}$' THEN
    year_val := tokens[1]::integer;
    IF year_val BETWEEN 1886 AND 2030 THEN
      has_year_prefix := true;
      rest_text := trim(array_to_string(tokens[2:], ' '));
      FOR candidate IN
      SELECT v.id, v.year, v.make, v.model, v.vin, v.status, (CASE WHEN public.vehicle_sale_price_untrusted(v.id, v.sale_price::numeric) THEN NULL WHEN coalesce(v.sale_price_currency, 'USD') = 'USD' THEN v.sale_price ELSE round(v.sale_price_usd)::integer END)::integer AS sale_price, v.current_value,
        0.98::real AS relevance
      FROM public.vehicles v
      WHERE v.is_public = true
        AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
        AND v.year = year_val
        AND v.make IS NOT NULL AND v.model IS NOT NULL
        AND ((lower(v.make) || ' ' || lower(v.model)) ILIKE '%' || lower(rest_text) || '%' OR (cardinality(strong_ids) > 0 AND v.id = ANY(strong_ids)))
        AND (NOT p_auto_only OR is_auto_vehicle(v.canonical_vehicle_type, v.make))
      ORDER BY (v.primary_image_url IS NOT NULL) DESC,
               COALESCE(v.image_count, 0) DESC,
               COALESCE(v.bat_view_count, v.view_count, 0) DESC,
               (CASE WHEN coalesce(v.sale_price_currency, 'USD') = 'USD' THEN v.sale_price::numeric ELSE v.sale_price_usd END) DESC NULLS LAST,
               v.year DESC, v.id
      LIMIT remaining_offset + remaining_limit
      LOOP
        IF remaining_offset > 0 THEN
          remaining_offset := remaining_offset - 1;
        ELSE
          id := candidate.id; year := candidate.year; make := candidate.make;
          model := candidate.model; vin := candidate.vin; status := candidate.status;
          sale_price := candidate.sale_price; current_value := candidate.current_value;
          relevance := candidate.relevance;
          RETURN NEXT;
          remaining_limit := remaining_limit - 1;
          IF remaining_limit = 0 THEN RETURN; END IF;
        END IF;
      END LOOP;
    END IF;
  END IF;

  -- Single token: exact make match
  IF array_length(tokens, 1) = 1 THEN
    parsed_make := trim(tokens[1]);
    FOR candidate IN
    SELECT v.id, v.year, v.make, v.model, v.vin, v.status, (CASE WHEN public.vehicle_sale_price_untrusted(v.id, v.sale_price::numeric) THEN NULL WHEN coalesce(v.sale_price_currency, 'USD') = 'USD' THEN v.sale_price ELSE round(v.sale_price_usd)::integer END)::integer AS sale_price, v.current_value,
      0.95::real AS relevance
    FROM public.vehicles v
    WHERE v.is_public = true
      AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
      AND v.year IS NOT NULL AND v.make IS NOT NULL AND v.model IS NOT NULL
      AND v.make = initcap(parsed_make)
      AND (NOT p_auto_only OR is_auto_vehicle(v.canonical_vehicle_type, v.make))
    ORDER BY (v.primary_image_url IS NOT NULL) DESC,
             COALESCE(v.image_count, 0) DESC,
             COALESCE(v.bat_view_count, v.view_count, 0) DESC,
             (CASE WHEN coalesce(v.sale_price_currency, 'USD') = 'USD' THEN v.sale_price::numeric ELSE v.sale_price_usd END) DESC NULLS LAST,
             v.year DESC, v.id
    LIMIT remaining_offset + remaining_limit
    LOOP
      IF remaining_offset > 0 THEN
        remaining_offset := remaining_offset - 1;
      ELSE
        id := candidate.id; year := candidate.year; make := candidate.make;
        model := candidate.model; vin := candidate.vin; status := candidate.status;
        sale_price := candidate.sale_price; current_value := candidate.current_value;
        relevance := candidate.relevance;
        RETURN NEXT;
        remaining_limit := remaining_limit - 1;
        IF remaining_limit = 0 THEN RETURN; END IF;
      END IF;
    END LOOP;

    -- Trigram make+model search
    FOR candidate IN
    SELECT v.id, v.year, v.make, v.model, v.vin, v.status, (CASE WHEN public.vehicle_sale_price_untrusted(v.id, v.sale_price::numeric) THEN NULL WHEN coalesce(v.sale_price_currency, 'USD') = 'USD' THEN v.sale_price ELSE round(v.sale_price_usd)::integer END)::integer AS sale_price, v.current_value,
      0.9::real AS relevance
    FROM public.vehicles v
    WHERE v.is_public = true
      AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
      AND v.year IS NOT NULL AND v.make IS NOT NULL AND v.model IS NOT NULL
      AND ((lower(v.make) || ' ' || lower(v.model)) ILIKE '%' || lower(parsed_make) || '%' OR (cardinality(strong_ids) > 0 AND v.id = ANY(strong_ids)))
      AND v.make != initcap(parsed_make)
      AND (NOT p_auto_only OR is_auto_vehicle(v.canonical_vehicle_type, v.make))
    ORDER BY (v.primary_image_url IS NOT NULL) DESC,
             COALESCE(v.image_count, 0) DESC,
             COALESCE(v.bat_view_count, v.view_count, 0) DESC,
             (CASE WHEN coalesce(v.sale_price_currency, 'USD') = 'USD' THEN v.sale_price::numeric ELSE v.sale_price_usd END) DESC NULLS LAST,
             v.year DESC, v.id
    LIMIT remaining_offset + remaining_limit
    LOOP
      IF remaining_offset > 0 THEN
        remaining_offset := remaining_offset - 1;
      ELSE
        id := candidate.id; year := candidate.year; make := candidate.make;
        model := candidate.model; vin := candidate.vin; status := candidate.status;
        sale_price := candidate.sale_price; current_value := candidate.current_value;
        relevance := candidate.relevance;
        RETURN NEXT;
        remaining_limit := remaining_limit - 1;
        IF remaining_limit = 0 THEN RETURN; END IF;
      END IF;
    END LOOP;
  END IF;

  -- 2+ tokens: trigram on make+model
  IF array_length(tokens, 1) >= 2 THEN
    FOR candidate IN
    SELECT v.id, v.year, v.make, v.model, v.vin, v.status, (CASE WHEN public.vehicle_sale_price_untrusted(v.id, v.sale_price::numeric) THEN NULL WHEN coalesce(v.sale_price_currency, 'USD') = 'USD' THEN v.sale_price ELSE round(v.sale_price_usd)::integer END)::integer AS sale_price, v.current_value,
      0.9::real AS relevance
    FROM public.vehicles v
    WHERE v.is_public = true
      AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
      AND v.year IS NOT NULL AND v.make IS NOT NULL AND v.model IS NOT NULL
      AND ((lower(v.make) || ' ' || lower(v.model)) ILIKE '%' || lower(raw_query) || '%' OR (cardinality(strong_ids) > 0 AND v.id = ANY(strong_ids)))
      -- One vehicle belongs to its highest-priority matching branch.
      AND NOT (has_year_prefix AND v.year = year_val
        AND ((lower(v.make) || ' ' || lower(v.model)) ILIKE '%' || lower(rest_text) || '%' OR (cardinality(strong_ids) > 0 AND v.id = ANY(strong_ids))))
      AND (NOT p_auto_only OR is_auto_vehicle(v.canonical_vehicle_type, v.make))
    ORDER BY (v.primary_image_url IS NOT NULL) DESC,
             COALESCE(v.image_count, 0) DESC,
             COALESCE(v.bat_view_count, v.view_count, 0) DESC,
             (CASE WHEN coalesce(v.sale_price_currency, 'USD') = 'USD' THEN v.sale_price::numeric ELSE v.sale_price_usd END) DESC NULLS LAST,
             v.year DESC, v.id
    LIMIT remaining_offset + remaining_limit
    LOOP
      IF remaining_offset > 0 THEN
        remaining_offset := remaining_offset - 1;
      ELSE
        id := candidate.id; year := candidate.year; make := candidate.make;
        model := candidate.model; vin := candidate.vin; status := candidate.status;
        sale_price := candidate.sale_price; current_value := candidate.current_value;
        relevance := candidate.relevance;
        RETURN NEXT;
        remaining_limit := remaining_limit - 1;
        IF remaining_limit = 0 THEN RETURN; END IF;
      END IF;
    END LOOP;
  END IF;
  -- Trailing candidate branch (confidence 0.35-0.8; strong_ids were served above).
  IF cardinality(k_ids) > 0 THEN
    FOR candidate IN
    SELECT v.id, v.year, v.make, v.model, v.vin, v.status, (CASE WHEN public.vehicle_sale_price_untrusted(v.id, v.sale_price::numeric) THEN NULL WHEN coalesce(v.sale_price_currency, 'USD') = 'USD' THEN v.sale_price ELSE round(v.sale_price_usd)::integer END)::integer AS sale_price, v.current_value,
      (0.85 + 0.04 * e.conf)::real AS relevance
    FROM unnest(k_ids, k_conf) e(vehicle_id, conf)
    JOIN public.vehicles v ON v.id = e.vehicle_id
    WHERE v.is_public = true
      AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
      AND v.year IS NOT NULL AND v.make IS NOT NULL AND v.model IS NOT NULL
      AND (NOT has_year_prefix OR v.year = year_val)
      AND NOT (cardinality(strong_ids) > 0 AND v.id = ANY(strong_ids))
      AND NOT (has_year_prefix AND v.year = year_val
               AND (lower(v.make) || ' ' || lower(v.model)) ILIKE '%' || lower(rest_text) || '%')
      AND NOT (array_length(tokens, 1) = 1
               AND (v.make = initcap(trim(tokens[1]))
                    OR (lower(v.make) || ' ' || lower(v.model)) ILIKE '%' || lower(trim(tokens[1])) || '%'))
      AND NOT (array_length(tokens, 1) >= 2
               AND (lower(v.make) || ' ' || lower(v.model)) ILIKE '%' || lower(raw_query) || '%')
      AND (NOT p_auto_only OR is_auto_vehicle(v.canonical_vehicle_type, v.make))
    ORDER BY e.conf DESC,
             (v.primary_image_url IS NOT NULL) DESC,
             COALESCE(v.image_count, 0) DESC,
             COALESCE(v.bat_view_count, v.view_count, 0) DESC,
             v.year DESC, v.id
    LIMIT remaining_offset + remaining_limit
    LOOP
      IF remaining_offset > 0 THEN
        remaining_offset := remaining_offset - 1;
      ELSE
        id := candidate.id; year := candidate.year; make := candidate.make;
        model := candidate.model; vin := candidate.vin; status := candidate.status;
        sale_price := candidate.sale_price; current_value := candidate.current_value;
        relevance := candidate.relevance;
        RETURN NEXT;
        remaining_limit := remaining_limit - 1;
        IF remaining_limit = 0 THEN RETURN; END IF;
      END IF;
    END LOOP;
  END IF;
END;
$function$;

-- Landing sweep every 10 minutes (new vehicles from any producer).
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'vic-sweep') THEN
    PERFORM cron.unschedule('vic-sweep');
  END IF;
  PERFORM cron.schedule('vic-sweep', '*/10 * * * *', $c$SELECT public.vic_sweep_v1(1000)$c$);
END $$;

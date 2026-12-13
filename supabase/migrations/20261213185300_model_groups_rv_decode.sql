-- R/V trucks of 1988-91 decoded from the VIN keep their generation and series.
-- gm-trucks (2026-12-13): the decoder emits series = chassis letter + suffix, so a 1989-91 crew cab or chassis cab on
-- the old platform is 'R3500' / 'V3500' (Chevrolet 1988 on, GMC all years). Generation was decided by name and year
-- only, so one whose title says just "Pickup" went to GMT400 by year, and its series had a rule for 1988 alone.
--   model_group_resolve()   a generation rule may list decoded series (qualifiers.series); a decode hit replaces the
--                           name hit on that axis, as it already does for series and body
--   vehicle_decode_rules    gm_ck_gen3 1988-1991 by decoded R/V series; the gm_ck_gmt400 1988-1991 rule superseded
--                           by one that also lists the decoded C/K 1500-3500 series; series rows R/V 1500-3500 for 1989-1991
-- A new rule row starts a new resolver pass by itself.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

INSERT INTO public.vehicle_decode_rules
  (rule_key, make, code, year_min, year_max, qualifiers, value, citation_url, citation_title, citation_locator, cited_on, citation_class)
SELECT 'model_group_member', r.make, r.code, r.year_min, r.year_max, r.qualifiers, jsonb_build_object('quoted', r.quoted),
       r.url, r.title, 'lead', DATE '2026-12-13', 'web_reference'
  FROM (VALUES
  ('Chevrolet', 'gm_ck_gen3', 1988, 1991, '{"series": ["R10", "R20", "R30", "R1500", "R2500", "R3500", "V10", "V20", "V30", "V1500", "V2500", "V3500"]}'::jsonb, 'the Rounded Line C/K was renamed the R/V series', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia'),
  ('Chevrolet', 'gm_ck_series_c10', 1989, 1991, '{"series": ["R1500"]}'::jsonb, 'the Rounded Line C/K was renamed the R/V series', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia'),
  ('Chevrolet', 'gm_ck_series_c20', 1989, 1991, '{"series": ["R2500"]}'::jsonb, 'the Rounded Line C/K was renamed the R/V series', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia'),
  ('Chevrolet', 'gm_ck_series_c30', 1989, 1991, '{"series": ["R3500"]}'::jsonb, 'the Rounded Line C/K was renamed the R/V series', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia'),
  ('Chevrolet', 'gm_ck_series_k10', 1989, 1991, '{"series": ["V1500"]}'::jsonb, 'the Rounded Line C/K was renamed the R/V series', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia'),
  ('Chevrolet', 'gm_ck_series_k20', 1989, 1991, '{"series": ["V2500"]}'::jsonb, 'the Rounded Line C/K was renamed the R/V series', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia'),
  ('Chevrolet', 'gm_ck_series_k30', 1989, 1991, '{"series": ["V3500"]}'::jsonb, 'the Rounded Line C/K was renamed the R/V series', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia'),
  ('GMC', 'gm_ck_gen3', 1988, 1991, '{"series": ["R10", "R20", "R30", "R1500", "R2500", "R3500", "V10", "V20", "V30", "V1500", "V2500", "V3500"]}'::jsonb, 'the Rounded Line C/K was renamed the R/V series', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia'),
  ('GMC', 'gm_ck_series_c10', 1989, 1991, '{"series": ["R1500"]}'::jsonb, 'the Rounded Line C/K was renamed the R/V series', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia'),
  ('GMC', 'gm_ck_series_c20', 1989, 1991, '{"series": ["R2500"]}'::jsonb, 'the Rounded Line C/K was renamed the R/V series', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia'),
  ('GMC', 'gm_ck_series_c30', 1989, 1991, '{"series": ["R3500"]}'::jsonb, 'the Rounded Line C/K was renamed the R/V series', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia'),
  ('GMC', 'gm_ck_series_k10', 1989, 1991, '{"series": ["V1500"]}'::jsonb, 'the Rounded Line C/K was renamed the R/V series', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia'),
  ('GMC', 'gm_ck_series_k20', 1989, 1991, '{"series": ["V2500"]}'::jsonb, 'the Rounded Line C/K was renamed the R/V series', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia'),
  ('GMC', 'gm_ck_series_k30', 1989, 1991, '{"series": ["V3500"]}'::jsonb, 'the Rounded Line C/K was renamed the R/V series', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)', 'Chevrolet C/K (third generation), Wikipedia')
  ) AS r(make, code, year_min, year_max, qualifiers, quoted, url, title)
 WHERE EXISTS (SELECT 1 FROM public.model_groups g WHERE g.group_key = r.code)
   AND NOT EXISTS (
   SELECT 1 FROM public.vehicle_decode_rules d
    WHERE d.rule_key = 'model_group_member' AND d.superseded_at IS NULL AND d.make = r.make AND d.code = r.code
      AND d.year_min = r.year_min AND d.year_max = r.year_max AND d.citation_url = r.url);

-- GMT400 1988-1991: the existing rule (a C/K 1500-3500 name) also takes the decoded series. Same citation, so the
-- row is superseded by one that carries both tests.
WITH old AS (
  UPDATE public.vehicle_decode_rules d SET superseded_at = now()
   WHERE d.rule_key = 'model_group_member' AND d.superseded_at IS NULL AND d.code = 'gm_ck_gmt400'
     AND d.year_min = 1988 AND d.year_max = 1991 AND NOT d.qualifiers ? 'series'
  RETURNING d.*
)
INSERT INTO public.vehicle_decode_rules
  (rule_key, make, code, year_min, year_max, qualifiers, value, citation_url, citation_title, citation_locator, cited_on, citation_class)
SELECT o.rule_key, o.make, o.code, o.year_min, o.year_max,
       o.qualifiers || '{"series": ["C1500", "C2500", "C3500", "K1500", "K2500", "K3500"]}'::jsonb,
       o.value, o.citation_url, o.citation_title, o.citation_locator, o.cited_on, o.citation_class
  FROM old o;


CREATE OR REPLACE FUNCTION public.model_group_resolve(p_batch integer DEFAULT 300, p_budget_ms integer DEFAULT 3000,
                                                      p_pass_hours integer DEFAULT 24)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_start timestamptz := clock_timestamp();
  v_pass integer; v_pass_start timestamptz; v_open boolean; v_rules_at timestamptz;
  u public.model_group_cursor;
  r record; m text;
  v_ids uuid[]; v_names text[]; v_units_no integer[]; v_total integer; v_got integer;
  v_batches integer := 0; v_seen integer := 0; v_written integer := 0; v_deleted integer := 0; v_conflicts integer := 0;
  v_orphans integer; n integer; v_done boolean := false;
BEGIN
  IF p_batch IS NULL OR p_batch NOT BETWEEN 1 AND 2000 OR p_budget_ms IS NULL OR p_budget_ms NOT BETWEEN 1 AND 20000
     OR p_pass_hours IS NULL OR p_pass_hours < 0 THEN
    RAISE EXCEPTION 'model_group_resolve: batch 1..2000, budget 1..20000 ms, pass hours >= 0';
  END IF;
  IF NOT pg_try_advisory_xact_lock(hashtext('model_group_resolve')) THEN
    RETURN jsonb_build_object('skipped', 'another run is resolving');
  END IF;
  -- A rule that names a group that does not exist is a broken link: stop.
  SELECT count(*) INTO v_orphans FROM public.vehicle_decode_rules d
   WHERE d.rule_key = 'model_group_member' AND d.superseded_at IS NULL
     AND NOT EXISTS (SELECT 1 FROM public.model_groups g WHERE g.group_key = d.code);
  IF v_orphans > 0 THEN
    RAISE EXCEPTION 'model_group_resolve: % model_group_member rules name a group_key that is not in model_groups', v_orphans;
  END IF;

  SELECT max(c.pass_no), min(c.started_at), coalesce(bool_or(c.finalized_at IS NULL), false)
    INTO v_pass, v_pass_start, v_open
    FROM public.model_group_cursor c;
  IF v_pass IS NULL THEN
    SELECT greatest(coalesce(max(e.pass_no), 0), coalesce((SELECT max(pass_no) FROM public.model_group_coverage), 0)) INTO v_pass
      FROM public.model_group_members e;
  END IF;

  IF NOT v_open THEN
    SELECT max(greatest(d.created_at, d.superseded_at)) INTO v_rules_at
      FROM public.vehicle_decode_rules d WHERE d.rule_key = 'model_group_member';
    IF v_pass_start IS NOT NULL AND v_pass_start > now() - make_interval(hours => p_pass_hours)
       AND (v_rules_at IS NULL OR v_rules_at <= v_pass_start) THEN
      RETURN jsonb_build_object('skipped', 'pass ' || v_pass || ' is done; the next starts ' || (v_pass_start + make_interval(hours => p_pass_hours))::text || ' or when a rule changes');
    END IF;
    -- New pass: list the names. mv_model_family_names is read by its (lower(make), model_l) index, one make at a time.
    v_pass := coalesce(v_pass, 0) + 1;
    DELETE FROM public.model_group_cursor;
    FOR m IN SELECT DISTINCT d.make FROM public.vehicle_decode_rules d
              WHERE d.rule_key = 'model_group_member' AND d.superseded_at IS NULL AND d.make IS NOT NULL ORDER BY 1
    LOOP
      INSERT INTO public.model_group_cursor (pass_no, kind, brand, make_l, model_l, family, expect)
      SELECT v_pass, 'name', m, nm.make_l, nm.model_l, nm.family, coalesce(nm.vehicles, 0)
        FROM public.mv_model_family_names nm
       WHERE lower(nm.make) = lower(m)
         AND nm.family IN (SELECT f.family FROM public.vehicle_decode_rules d
                            CROSS JOIN LATERAL jsonb_array_elements_text(coalesce(d.qualifiers -> 'families', '[]'::jsonb)) AS f(family)
                            WHERE d.rule_key = 'model_group_member' AND d.superseded_at IS NULL AND d.make = m)
       ORDER BY nm.make_l, nm.model_l
      ON CONFLICT DO NOTHING;
      FOR r IN SELECT DISTINCT d.qualifiers ->> 'name_pattern' AS pat
                 FROM public.vehicle_decode_rules d JOIN public.model_groups g ON g.group_key = d.code AND g.axis = 'platform'
                WHERE d.rule_key = 'model_group_member' AND d.superseded_at IS NULL AND d.make = m AND d.qualifiers ? 'name_pattern'
      LOOP
        INSERT INTO public.model_group_cursor (pass_no, kind, brand, make_l, model_l, family, expect)
        SELECT v_pass, 'name', m, nm.make_l, nm.model_l, nm.family, coalesce(nm.vehicles, 0)
          FROM public.mv_model_family_names nm
         WHERE lower(nm.make) = lower(m) AND nm.model_l ~ r.pat
         ORDER BY nm.make_l, nm.model_l
        ON CONFLICT DO NOTHING;
      END LOOP;
      INSERT INTO public.model_group_cursor (pass_no, kind, brand, make_l) VALUES (v_pass, 'nomenclature', m, lower(m));
    END LOOP;
    INSERT INTO public.model_group_market (group_id, vehicles, sold, usd) SELECT g.id, 0, 0, 0 FROM public.model_groups g ON CONFLICT (group_id) DO NOTHING;
    UPDATE public.model_group_market
       SET next_vehicles = 0, next_sold = 0, next_usd = 0, next_records = 0, next_public_records = 0, next_for_sale = 0
     WHERE next_vehicles <> 0 OR next_sold <> 0 OR next_usd <> 0 OR next_records <> 0 OR next_public_records <> 0
        OR next_for_sale <> 0;
    DELETE FROM public.model_group_families f WHERE f.pass_no >= v_pass;
    -- listing the names is this call's work; the next call starts resolving
    RETURN jsonb_build_object('pass', v_pass, 'units_listed', (SELECT count(*) FROM public.model_group_cursor),
                              'records_expected', (SELECT sum(expect) FROM public.model_group_cursor),
                              'ms', round(extract(epoch FROM clock_timestamp() - v_start) * 1000));
  END IF;

  CREATE TEMP TABLE IF NOT EXISTS mg_cand (
    id uuid PRIMARY KEY, brand text, family text, model_l text, year integer, sold_amount numeric,
    for_sale boolean, is_public boolean) ON COMMIT DROP;
  CREATE TEMP TABLE IF NOT EXISTS mg_hit (
    id uuid, platform_id uuid, axis text, group_id uuid, rule_id uuid, evidence text) ON COMMIT DROP;
  CREATE TEMP TABLE IF NOT EXISTS mg_edge (
    id uuid, platform_id uuid, axis text, group_ids uuid[], rule_ids uuid[], evidence text, fresh boolean) ON COMMIT DROP;

  LOOP
    SELECT * INTO u FROM public.model_group_cursor c WHERE c.done_at IS NULL ORDER BY c.unit_no LIMIT 1;
    IF NOT FOUND THEN v_done := true; EXIT; END IF;
    -- at least one batch a call, then the budget decides
    EXIT WHEN v_batches > 0 AND clock_timestamp() - v_start > make_interval(secs => p_budget_ms / 1000.0);

    TRUNCATE mg_cand, mg_hit, mg_edge;
    v_units_no := NULL; v_names := NULL;

    IF u.kind = 'nomenclature' THEN
      IF u.ids IS NULL THEN
        -- cars the per-vehicle decode places in scope, whatever their title or family says
        SELECT coalesce(array_agg(vn.vehicle_id ORDER BY vn.vehicle_id), '{}') INTO u.ids
          FROM public.vehicle_nomenclature vn
         WHERE to_jsonb(vn) ->> 'decode_scope' = 'in' AND lower(to_jsonb(vn) ->> 'make') = u.make_l;
        UPDATE public.model_group_cursor SET ids = u.ids, expect = cardinality(u.ids) WHERE unit_no = u.unit_no;
      END IF;
      v_total := cardinality(u.ids);
      IF u.pos >= v_total THEN
        UPDATE public.model_group_cursor SET done_at = now(), ids = NULL WHERE unit_no = u.unit_no;
        CONTINUE;
      END IF;
      v_ids := u.ids[u.pos + 1 : u.pos + p_batch];
      INSERT INTO mg_cand
      SELECT v.id, u.brand, nm.family, lower(v.model), v.year, o.sold_amount, coalesce(v.is_for_sale, false), coalesce(v.is_public, false)
        FROM public.vehicles v
        LEFT JOIN public.mv_family_outcomes o ON o.vehicle_id = v.id
        LEFT JOIN public.mv_model_family_names nm ON nm.make_l = lower(v.make) AND nm.model_l = lower(v.model)
       WHERE v.id = ANY (v_ids) AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL;
      v_got := cardinality(v_ids);
    ELSIF u.expect > p_batch OR u.last_id IS NOT NULL THEN
      -- one large name, p_batch ids at a time in id order
      INSERT INTO mg_cand
      SELECT v.id, u.brand, u.family, lower(v.model), v.year, o.sold_amount, coalesce(v.is_for_sale, false), coalesce(v.is_public, false)
        FROM (SELECT x.id FROM public.vehicles x
               WHERE lower(x.make) = u.make_l AND lower(x.model) = u.model_l
                 AND x.id > coalesce(u.last_id, '00000000-0000-0000-0000-000000000000'::uuid)
               ORDER BY x.id LIMIT p_batch) pick
        JOIN public.vehicles v ON v.id = pick.id
        LEFT JOIN public.mv_family_outcomes o ON o.vehicle_id = v.id;
      GET DIAGNOSTICS v_got = ROW_COUNT;
      SELECT array_agg(c.id ORDER BY c.id) INTO v_ids FROM mg_cand c;
      v_names := ARRAY[u.model_l];
      IF v_got < p_batch THEN
        UPDATE public.model_group_cursor SET done_at = now() WHERE unit_no = u.unit_no;
      ELSE
        UPDATE public.model_group_cursor SET last_id = v_ids[cardinality(v_ids)] WHERE unit_no = u.unit_no;
      END IF;
      -- deleted and merged rows are read (they hold the position) but are not records
      DELETE FROM mg_cand c USING public.vehicles v WHERE v.id = c.id AND (v.deleted_at IS NOT NULL OR v.merged_into_vehicle_id IS NOT NULL);
      IF v_ids IS NULL THEN CONTINUE; END IF;
    ELSE
      -- several small names of one make, until their expected vehicles reach p_batch
      SELECT array_agg(z.unit_no), array_agg(z.model_l) INTO v_units_no, v_names
        FROM (SELECT c.unit_no, c.model_l, sum(greatest(c.expect, 1)) OVER (ORDER BY c.unit_no) AS run
                FROM public.model_group_cursor c
               WHERE c.done_at IS NULL AND c.kind = 'name' AND c.make_l = u.make_l AND c.brand = u.brand
                 AND c.expect <= p_batch AND c.last_id IS NULL AND c.unit_no >= u.unit_no AND c.unit_no < u.unit_no + 400) z
       WHERE z.run <= p_batch OR z.unit_no = u.unit_no;
      INSERT INTO mg_cand
      SELECT v.id, u.brand, c.family, lower(v.model), v.year, o.sold_amount, coalesce(v.is_for_sale, false), coalesce(v.is_public, false)
        FROM public.vehicles v
        JOIN public.model_group_cursor c ON c.unit_no = ANY (v_units_no) AND c.model_l = lower(v.model)
        LEFT JOIN public.mv_family_outcomes o ON o.vehicle_id = v.id
       WHERE lower(v.make) = u.make_l AND lower(v.model) = ANY (v_names)
         AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
       LIMIT p_batch * 4 + 1;
      GET DIAGNOSTICS v_got = ROW_COUNT;
      IF v_got > p_batch * 4 THEN
        -- the names hold far more vehicles than mv_model_family_names said: read them one at a time by id instead
        UPDATE public.model_group_cursor SET expect = p_batch + 1 WHERE unit_no = ANY (v_units_no);
        CONTINUE;
      END IF;
      SELECT array_agg(c.id) INTO v_ids FROM mg_cand c;
      UPDATE public.model_group_cursor SET done_at = now() WHERE unit_no = ANY (v_units_no);
      IF v_ids IS NULL THEN CONTINUE; END IF;
    END IF;

    v_batches := v_batches + 1;
    SELECT count(*) INTO n FROM mg_cand; v_seen := v_seen + n;

    -- an in-scope decode whose series or body is one a rule of the platform lists puts the car on the platform by
    -- itself: the title does not have to say truck
    INSERT INTO mg_hit
    SELECT DISTINCT ON (c.id, g.platform_id) c.id, g.platform_id, 'platform', g.platform_id, d.id, 'nomenclature'
      FROM mg_cand c
      JOIN public.vehicle_nomenclature vn ON vn.vehicle_id = c.id
      JOIN public.vehicle_decode_rules d ON d.rule_key = 'model_group_member' AND d.superseded_at IS NULL
       AND d.make = c.brand AND c.year BETWEEN d.year_min AND d.year_max
      JOIN public.model_groups g ON g.group_key = d.code AND g.axis IN ('series', 'body')
     WHERE to_jsonb(vn) ->> 'decode_scope' = 'in'
       AND NOT coalesce((to_jsonb(vn) -> 'conflicts') ?| ARRAY['year', 'make'], false)
       AND ((g.axis = 'series' AND vn.series IS NOT NULL
             AND EXISTS (SELECT 1 FROM jsonb_array_elements_text(coalesce(d.qualifiers -> 'series', '[]'::jsonb)) x WHERE lower(x) = lower(btrim(vn.series))))
         OR (g.axis = 'body' AND vn.body_designation IS NOT NULL
             AND EXISTS (SELECT 1 FROM jsonb_array_elements_text(coalesce(d.qualifiers -> 'body', '[]'::jsonb)) x WHERE lower(x) = lower(btrim(vn.body_designation)))))
     ORDER BY c.id, g.platform_id, d.id;

    -- platform rules first; every other axis is only asked of that platform's members.
    -- A rule has years: a car with no year gets no edge.
    FOR r IN
      SELECT d.id AS rule_id, g.id AS group_id, g.platform_id, g.axis, d.make, d.year_min, d.year_max,
             ARRAY(SELECT jsonb_array_elements_text(coalesce(d.qualifiers -> 'families', '[]'::jsonb))) AS families,
             d.qualifiers ->> 'name_pattern' AS name_pattern, d.qualifiers ->> 'name_require' AS name_require,
             d.qualifiers ->> 'name_exclude' AS name_exclude
        FROM public.vehicle_decode_rules d
        JOIN public.model_groups g ON g.group_key = d.code
       WHERE d.rule_key = 'model_group_member' AND d.superseded_at IS NULL AND d.make = u.brand
         AND d.year_min IS NOT NULL AND d.year_max IS NOT NULL
         AND (d.qualifiers ? 'families' OR d.qualifiers ? 'name_pattern')
       ORDER BY (g.axis = 'platform') DESC, d.id
    LOOP
      INSERT INTO mg_hit
      SELECT c.id, r.platform_id, r.axis, r.group_id, r.rule_id, 'name+year'
        FROM mg_cand c
       WHERE c.brand = r.make AND c.year BETWEEN r.year_min AND r.year_max AND c.model_l IS NOT NULL
         AND (c.family = ANY (r.families) OR (r.name_pattern IS NOT NULL AND c.model_l ~ r.name_pattern))
         AND (r.name_require IS NULL OR c.model_l ~ r.name_require)
         AND (r.name_exclude IS NULL OR c.model_l !~ r.name_exclude)
         AND (r.axis = 'platform' OR EXISTS (SELECT 1 FROM mg_hit h WHERE h.id = c.id
                                                AND h.platform_id = r.platform_id AND h.axis = 'platform'));
    END LOOP;

    -- vehicle_nomenclature (per-vehicle facts, written by its own lane) decides series and body when it has them
    -- and the generation when a generation rule lists the decoded series (R/V trucks of 1988-91 stay on the 1973 platform)
    INSERT INTO mg_hit
    SELECT c.id, g.platform_id, g.axis, g.id, d.id, 'nomenclature'
      FROM mg_cand c
      JOIN public.vehicle_nomenclature vn ON vn.vehicle_id = c.id
      JOIN public.vehicle_decode_rules d ON d.rule_key = 'model_group_member' AND d.superseded_at IS NULL
       AND d.make = c.brand AND c.year BETWEEN d.year_min AND d.year_max
      JOIN public.model_groups g ON g.group_key = d.code AND g.axis IN ('series', 'body', 'generation')
     WHERE EXISTS (SELECT 1 FROM mg_hit h WHERE h.id = c.id AND h.platform_id = g.platform_id AND h.axis = 'platform')
       AND coalesce(to_jsonb(vn) ->> 'decode_scope', 'in') = 'in'
       AND NOT coalesce((to_jsonb(vn) -> 'conflicts') ?| ARRAY['year', 'make'], false)
       AND ((g.axis IN ('series', 'generation') AND vn.series IS NOT NULL
             AND EXISTS (SELECT 1 FROM jsonb_array_elements_text(coalesce(d.qualifiers -> 'series', '[]'::jsonb)) x WHERE lower(x) = lower(btrim(vn.series))))
         OR (g.axis = 'body' AND vn.body_designation IS NOT NULL
             AND EXISTS (SELECT 1 FROM jsonb_array_elements_text(coalesce(d.qualifiers -> 'body', '[]'::jsonb)) x WHERE lower(x) = lower(btrim(vn.body_designation)))));

    -- one row per car, platform and axis: nomenclature hits replace name hits on the same axis.
    -- fresh = this pass has not counted the car on this axis yet (a car is in one name unit and may be in a decode unit)
    INSERT INTO mg_edge
    SELECT h.id, h.platform_id, h.axis, array_agg(DISTINCT h.group_id), array_agg(DISTINCT h.rule_id), min(h.evidence),
           NOT EXISTS (SELECT 1 FROM public.model_group_members e WHERE e.vehicle_id = h.id AND e.platform_id = h.platform_id
                          AND e.axis = h.axis AND e.pass_no = v_pass)
      FROM mg_hit h
     WHERE h.evidence = 'nomenclature' OR h.axis = 'platform'   -- platform: evidence is name+year when the name says it too
        OR NOT EXISTS (SELECT 1 FROM mg_hit x WHERE x.id = h.id AND x.platform_id = h.platform_id
                          AND x.axis = h.axis AND x.evidence = 'nomenclature')
     GROUP BY h.id, h.platform_id, h.axis;

    DELETE FROM public.model_group_members e
     WHERE e.vehicle_id = ANY (v_ids)
       AND NOT EXISTS (SELECT 1 FROM mg_edge x WHERE x.id = e.vehicle_id AND x.platform_id = e.platform_id
                          AND x.axis = e.axis AND cardinality(x.group_ids) = 1);
    GET DIAGNOSTICS n = ROW_COUNT; v_deleted := v_deleted + n;
    INSERT INTO public.model_group_members AS e (group_id, vehicle_id, platform_id, axis, rule_id, evidence, pass_no)
    SELECT x.group_ids[1], x.id, x.platform_id, x.axis, x.rule_ids[1], x.evidence, v_pass
      FROM mg_edge x WHERE cardinality(x.group_ids) = 1
    ON CONFLICT (vehicle_id, platform_id, axis) DO UPDATE
      SET group_id = EXCLUDED.group_id, rule_id = EXCLUDED.rule_id, evidence = EXCLUDED.evidence, pass_no = EXCLUDED.pass_no,
          resolved_at = CASE WHEN e.group_id = EXCLUDED.group_id AND e.rule_id = EXCLUDED.rule_id THEN e.resolved_at ELSE now() END;
    GET DIAGNOSTICS n = ROW_COUNT; v_written := v_written + n;

    DELETE FROM public.model_group_conflicts k
     WHERE k.vehicle_id = ANY (v_ids)
       AND NOT EXISTS (SELECT 1 FROM mg_edge x WHERE x.id = k.vehicle_id AND x.platform_id = k.platform_id
                          AND x.axis = k.axis AND cardinality(x.group_ids) > 1);
    INSERT INTO public.model_group_conflicts AS k (vehicle_id, platform_id, axis, group_ids, rule_ids, pass_no)
    SELECT x.id, x.platform_id, x.axis, x.group_ids, x.rule_ids, v_pass FROM mg_edge x WHERE cardinality(x.group_ids) > 1
    ON CONFLICT (vehicle_id, platform_id, axis) DO UPDATE
      SET group_ids = EXCLUDED.group_ids, rule_ids = EXCLUDED.rule_ids, pass_no = EXCLUDED.pass_no, seen_at = now();
    GET DIAGNOSTICS n = ROW_COUNT; v_conflicts := v_conflicts + n;

    UPDATE public.model_group_market k
       SET next_records = k.next_records + a.records, next_public_records = k.next_public_records + a.public_records,
           next_vehicles = k.next_vehicles + a.records, next_sold = k.next_sold + a.sold, next_usd = k.next_usd + a.usd,
           next_for_sale = k.next_for_sale + a.for_sale
      FROM (SELECT x.group_ids[1] AS group_id, count(*) AS records, count(*) FILTER (WHERE c.is_public) AS public_records,
                   count(*) FILTER (WHERE c.sold_amount > 0) AS sold,
                   coalesce(sum(c.sold_amount) FILTER (WHERE c.sold_amount > 0), 0)::bigint AS usd,
                   count(*) FILTER (WHERE c.for_sale) AS for_sale
              FROM mg_edge x JOIN mg_cand c ON c.id = x.id
             WHERE cardinality(x.group_ids) = 1 AND x.fresh GROUP BY 1) a
     WHERE k.group_id = a.group_id;

    INSERT INTO public.model_group_families AS f (group_id, brand, family, pass_no, records, sold)
    SELECT x.group_ids[1], c.brand, coalesce(c.family, ''), v_pass, count(*), count(*) FILTER (WHERE c.sold_amount > 0)
      FROM mg_edge x JOIN mg_cand c ON c.id = x.id
     WHERE cardinality(x.group_ids) = 1 AND x.fresh
     GROUP BY 1, 2, 3
    ON CONFLICT (group_id, brand, family, pass_no) DO UPDATE SET records = f.records + EXCLUDED.records, sold = f.sold + EXCLUDED.sold;

    -- what each unit read and what became of it
    IF u.kind = 'nomenclature' THEN
      UPDATE public.model_group_cursor c
         SET pos = c.pos + v_got, vehicles = c.vehicles + s.read, platform_edges = c.platform_edges + s.plat,
             decode_only = c.decode_only + s.decode_only
        FROM (SELECT count(*) AS read,
                     count(*) FILTER (WHERE EXISTS (SELECT 1 FROM mg_edge x WHERE x.id = cc.id AND x.axis = 'platform' AND cardinality(x.group_ids) = 1)) AS plat,
                     count(*) FILTER (WHERE EXISTS (SELECT 1 FROM mg_edge x WHERE x.id = cc.id AND x.axis = 'platform' AND cardinality(x.group_ids) = 1
                                                       AND x.evidence = 'nomenclature')) AS decode_only
                FROM mg_cand cc) s
       WHERE c.unit_no = u.unit_no;
    ELSE
      UPDATE public.model_group_cursor c
         SET vehicles = c.vehicles + s.read, platform_edges = c.platform_edges + s.plat, no_year = c.no_year + s.no_year,
             excluded = c.excluded + s.excl, out_of_years = c.out_of_years + s.out_years
        FROM (SELECT cc.model_l, count(*) AS read,
                     count(*) FILTER (WHERE p.on_platform) AS plat,
                     count(*) FILTER (WHERE NOT p.on_platform AND cc.year IS NULL) AS no_year,
                     count(*) FILTER (WHERE NOT p.on_platform AND cc.year IS NOT NULL AND p.excluded) AS excl,
                     count(*) FILTER (WHERE NOT p.on_platform AND cc.year IS NOT NULL AND NOT p.excluded AND NOT p.in_years) AS out_years
                FROM mg_cand cc
               CROSS JOIN LATERAL (
                 SELECT EXISTS (SELECT 1 FROM mg_edge x WHERE x.id = cc.id AND x.axis = 'platform' AND cardinality(x.group_ids) = 1) AS on_platform,
                        EXISTS (SELECT 1 FROM public.vehicle_decode_rules d JOIN public.model_groups g ON g.group_key = d.code AND g.axis = 'platform'
                                 WHERE d.rule_key = 'model_group_member' AND d.superseded_at IS NULL AND d.make = cc.brand
                                   AND d.qualifiers ? 'name_exclude' AND cc.model_l ~ (d.qualifiers ->> 'name_exclude')) AS excluded,
                        EXISTS (SELECT 1 FROM public.vehicle_decode_rules d JOIN public.model_groups g ON g.group_key = d.code AND g.axis = 'platform'
                                 WHERE d.rule_key = 'model_group_member' AND d.superseded_at IS NULL AND d.make = cc.brand
                                   AND cc.year >= coalesce(g.year_from, cc.year) AND cc.year <= coalesce(g.year_to, cc.year)) AS in_years) p
               GROUP BY cc.model_l) s
       WHERE c.kind = 'name' AND c.make_l = u.make_l AND c.model_l = s.model_l;
    END IF;
  END LOOP;

  IF v_done THEN
    -- end of the pass: what it did not see goes, sums publish, coverage and the search rows are rewritten
    DELETE FROM public.model_group_members e WHERE e.pass_no < v_pass;
    GET DIAGNOSTICS n = ROW_COUNT; v_deleted := v_deleted + n;
    DELETE FROM public.model_group_conflicts k WHERE k.pass_no < v_pass;
    DELETE FROM public.model_group_families f WHERE f.pass_no < v_pass;
    UPDATE public.model_group_market
       SET records = next_records, public_records = next_public_records, vehicles = next_vehicles, sold = next_sold, usd = next_usd,
           for_sale = next_for_sale, as_of = now(),
           next_records = 0, next_public_records = 0, next_vehicles = 0, next_sold = 0, next_usd = 0, next_for_sale = 0;
    DELETE FROM public.model_group_coverage;
    INSERT INTO public.model_group_coverage (platform_id, brand, names, expected, records_read, on_platform, excluded, no_year,
                                             out_of_years, unresolved, by_decode_only, pass_no)
    SELECT p.id, c.brand, count(*) FILTER (WHERE c.kind = 'name'), coalesce(sum(c.expect) FILTER (WHERE c.kind = 'name'), 0),
           coalesce(sum(c.vehicles) FILTER (WHERE c.kind = 'name'), 0),
           coalesce(sum(c.platform_edges) FILTER (WHERE c.kind = 'name'), 0), coalesce(sum(c.excluded), 0), coalesce(sum(c.no_year), 0),
           coalesce(sum(c.out_of_years), 0),
           coalesce(sum(c.vehicles - c.platform_edges - c.excluded - c.no_year - c.out_of_years) FILTER (WHERE c.kind = 'name'), 0),
           coalesce(sum(c.decode_only), 0), v_pass
      FROM public.model_group_cursor c
      JOIN (SELECT DISTINCT d.make, g.platform_id AS id FROM public.vehicle_decode_rules d JOIN public.model_groups g ON g.group_key = d.code
             WHERE d.rule_key = 'model_group_member' AND d.superseded_at IS NULL) p ON p.make = c.brand
     GROUP BY p.id, c.brand;
    PERFORM public.model_group_suggest_refresh();
    UPDATE public.model_group_cursor SET finalized_at = now();
  END IF;

  RETURN jsonb_build_object('pass', v_pass, 'batches', v_batches, 'vehicles', v_seen,
                            'edges_written', v_written, 'edges_deleted', v_deleted, 'conflicts', v_conflicts,
                            'pass_done', v_done, 'ms', round(extract(epoch FROM clock_timestamp() - v_start) * 1000));
END;
$function$;

COMMIT;

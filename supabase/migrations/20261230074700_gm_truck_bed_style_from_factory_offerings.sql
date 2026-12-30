-- gm-truck-acceptance item 4 (price drivers as filterable facts) has failed since 2026-12-14: the least-read driver is
-- bed style, 3,667 of 52,610 trucks in scope on 2026-12-29 (gm_truck_acceptance_runs), and the rows left grew every day
-- (47,937 -> 48,943) because the walk adds trucks faster than listings name a box.
-- Measured 2026-12-30 on 3,000 in-scope pickups with no bed style: 24 hold a box word anywhere in vehicles text, 1,685
-- hold a description at all. The listings do not state the box; the decoder only reads a stated box.
-- But GM built the pre-1958 pickup with one box only, and the decoder already holds the year and body that say so:
--   1947-1957 pickups: step-side box only; the flush-side box came in 1958 as Chevrolet's Fleetside / GMC's Wideside,
--   replacing the Cameo Carrier / Suburban Pickup (Wikipedia, Chevrolet Task Force, "Differences" and "Cameo Carrier").
--   The Cameo is read from its own name by se_cameo and is never overridden.  2,962 such pickups had no box on 2026-12-30.
-- One cited truck_year_fact rule row, read by gm_truck_decode_v1 only when the record names no box and holds no dispute
-- over one; the fact is source 'derived' with its rule_id, confidence 60. The decoder reads any truck_year_fact bed row
-- with an optional qualifiers.when {fact: [values]} gate, so later rows (crew / bonus cab, dual rear wheels, 1988+ long
-- bed: flush box only) need only a citation that states it; the C/K page checked 2026-12-30 does not, so none is added.
-- This does not make item 4 pass: half of 52,610 is 26,305. 20,916 in-scope trucks have no body_designation (no
-- pickup-keyed rule reaches them) and 8,665 utility / suburban / panel trucks are counted for bed and cab facts.
-- The new row moves gm_truck_rules_version_v1's hash, so the fold re-reads every truck (12,432 sold candidates first,
-- then the walk); 'g1' -> 'g2' records the decoder change as the function says to.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '50s';

INSERT INTO public.vehicle_decode_rules (rule_key, make, code, year_min, year_max, qualifiers, value, citation_url, citation_title, cited_on, citation_class, source_kind)
SELECT r.rule_key, r.make, r.code, r.year_min, r.year_max, r.qualifiers, r.value, r.citation_url, r.citation_title, DATE '2026-12-30', 'web_reference', 'secondary'
  FROM (VALUES
    ('truck_year_fact', NULL::text, 'bed:pre_fleetside', 1947, 1957, '{"body": "pickup"}'::jsonb, '{"bed_style": "Stepside"}'::jsonb,
     'https://en.wikipedia.org/wiki/Chevrolet_Task_Force', 'Wikipedia: Chevrolet Task Force (Fleetside introduced 1958)')
  ) AS r(rule_key, make, code, year_min, year_max, qualifiers, value, citation_url, citation_title)
 WHERE NOT EXISTS (SELECT 1 FROM public.vehicle_decode_rules x
                    WHERE x.rule_key = r.rule_key AND x.code = r.code AND x.make IS NOT DISTINCT FROM r.make AND x.superseded_at IS NULL);

CREATE OR REPLACE FUNCTION public.gm_truck_decode_v1(p_year integer, p_make text, p_vin text, p_title text, p_text text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_mk text := CASE WHEN lower(btrim(p_make)) IN ('chevrolet', 'chevy') THEN 'Chevrolet' WHEN lower(btrim(p_make)) = 'gmc' THEN 'GMC' END;
  v_vin text := upper(regexp_replace(coalesce(p_vin, ''), '[^A-Za-z0-9]', '', 'g'));
  lt text := lower(translate(coalesce(p_title, ''), '×–—’', 'x--'''));
  ld text := lower(translate(coalesce(p_text, ''), '×–—’', 'x--'''));
  fmt record; v_vy int; v_div text; v_y int;
  cand jsonb; facts jsonb := '{}'; conflicts jsonb := '{}'; multi jsonb := '{}';
  v_excl text; v_scope text; v_reason text;
  v_letter text; v_wc text; v_body text; v_suffix text; v_series text; v_model text; v_top text;
  v_mods text[]; v_build text; r record; v_bed record;
BEGIN
  IF v_mk IS NULL THEN RETURN jsonb_build_object('scope', 'unclassified', 'scope_reason', 'make_not_chevrolet_or_gmc'); END IF;

  SELECT d.id, d.code, d.value INTO fmt
    FROM public.vehicle_decode_rules d
   WHERE d.rule_key = 'truck_vin_format' AND d.superseded_at IS NULL AND (d.make IS NULL OR d.make = v_mk)
     AND v_vin ~ (d.value ->> 'regex')
   ORDER BY d.code LIMIT 1;
  IF fmt.code IS NOT NULL THEN
    v_vy := (fmt.value -> 'year_chars' ->> substr(v_vin, (fmt.value #>> '{positions,year,0}')::int, (fmt.value #>> '{positions,year,1}')::int))::int;
    v_div := CASE WHEN fmt.value -> 'positions' ? 'division'
                  THEN substr(v_vin, (fmt.value #>> '{positions,division,0}')::int, (fmt.value #>> '{positions,division,1}')::int) END;
  END IF;
  v_y := coalesce(p_year, v_vy);
  IF v_y IS NULL OR v_y NOT BETWEEN 1947 AND 2006 THEN
    RETURN jsonb_build_object('scope', 'excluded', 'scope_reason', CASE WHEN v_y IS NULL THEN 'no_year' ELSE 'year_outside_1947_2006' END);
  END IF;

  -- every candidate statement: one row per (fact, value, source)
  WITH vch AS (
    SELECT k.key AS position, substr(v_vin, (k.value ->> 0)::int, (k.value ->> 1)::int) AS ch
      FROM jsonb_each(CASE WHEN fmt.code IS NOT NULL THEN fmt.value -> 'positions' ELSE '{}'::jsonb END) k),
  vhit AS (
    SELECT c.id, c.value, vch.ch
      FROM vch JOIN public.vehicle_decode_rules c
        ON c.rule_key = 'truck_vin_char' AND c.superseded_at IS NULL
       AND c.qualifiers ->> 'position' = vch.position AND c.qualifiers ->> 'char' = vch.ch
       AND c.qualifiers -> 'formats' ? fmt.code
       AND (c.year_min IS NULL OR v_vy >= c.year_min) AND (c.year_max IS NULL OR v_vy <= c.year_max)
       AND (NOT c.qualifiers ? 'division' OR c.qualifiers -> 'division' ? v_div)),
  tr AS (
    SELECT d.id, d.value, d.qualifiers ->> 'pattern' AS pat, coalesce(d.qualifiers ->> 'scope', 'text') AS scope,
           coalesce(d.qualifiers ->> 'description_pattern', d.qualifiers ->> 'pattern') AS dpat,
           coalesce((d.qualifiers ->> 'priority')::int, 0) AS pri
      FROM public.vehicle_decode_rules d
     WHERE d.rule_key = 'truck_text_token' AND d.superseded_at IS NULL AND (d.make IS NULL OR d.make = v_mk)
       AND (d.year_min IS NULL OR v_y >= d.year_min) AND (d.year_max IS NULL OR v_y <= d.year_max)),
  thit AS (
    SELECT tr.id, tr.value, 'title'::text AS src, tr.pri, regexp_substr(lt, tr.pat) AS m, regexp_instr(lt, tr.pat) AS pos
      FROM tr WHERE lt <> '' AND lt ~ tr.pat
    UNION ALL
    SELECT tr.id, tr.value, 'description', tr.pri, regexp_substr(ld, tr.dpat), regexp_instr(ld, tr.dpat)
      FROM tr WHERE tr.scope = 'text' AND ld <> '' AND ld ~ tr.dpat),
  allf AS (
    SELECT e.key AS fact, e.value AS val, 'vin'::text AS src, 100 AS pri, 1 AS len, 0 AS pos, h.id AS rule, h.ch AS m
      FROM vhit h, jsonb_each(h.value) e
    UNION ALL
    SELECT e.key, e.value, h.src, h.pri, length(h.m), h.pos, h.id, btrim(h.m)
      FROM thit h, jsonb_each(h.value) e)
  SELECT coalesce(jsonb_agg(to_jsonb(a)), '[]'::jsonb) INTO cand FROM allf a;

  -- scope
  SELECT string_agg(DISTINCT c ->> 'val', ',' ORDER BY c ->> 'val') INTO v_excl FROM jsonb_array_elements(cand) c WHERE c ->> 'fact' = 'exclude';
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(cand) c WHERE c ->> 'fact' = 'identity_conflict') THEN
    -- the record's own titles name two different vehicles: no fact is written from either
    v_scope := 'unclassified'; v_reason := v_excl;
  ELSIF EXISTS (SELECT 1 FROM jsonb_array_elements(cand) c WHERE c ->> 'fact' = 'exclude_hard') THEN
    v_scope := 'excluded'; v_reason := v_excl;
  ELSIF fmt.code IS NOT NULL THEN
    v_scope := 'in';
    IF v_excl IS NOT NULL THEN conflicts := conflicts || jsonb_build_object('scope', jsonb_build_object('vin', fmt.code, 'title', v_excl)); END IF;
  ELSIF v_excl IS NOT NULL THEN
    v_scope := 'excluded'; v_reason := v_excl;
  ELSIF EXISTS (SELECT 1 FROM jsonb_array_elements(cand) c
                 WHERE c ->> 'src' = 'title' AND c ->> 'fact' IN ('body_designation', 'weight_class', 'series_token', 'body_hint')) THEN
    v_scope := 'in';
  ELSE
    v_scope := 'unclassified'; v_reason := 'no_truck_token_or_vin';
  END IF;
  IF v_scope <> 'in' THEN RETURN jsonb_build_object('scope', v_scope, 'scope_reason', v_reason); END IF;

  -- statements that are not contradictions
  --  a cab-and-chassis VIN under a title that says pickup: the VIN is the factory body, the bed came later
  --  a four-door-cab VIN under a text that says crew or bonus cab: the text names which four-door cab
  --  the R / V letter of 1987-91 under a title that still says C / K: same driven wheels, the VIN letter stands
  SELECT coalesce(jsonb_agg(c), '[]'::jsonb) INTO cand
    FROM jsonb_array_elements(cand) c
   WHERE NOT (c ->> 'fact' = 'body_designation' AND c ->> 'src' <> 'vin' AND c ->> 'val' = 'pickup'
              AND EXISTS (SELECT 1 FROM jsonb_array_elements(cand) v WHERE v ->> 'fact' = 'body_designation' AND v ->> 'src' = 'vin'
                             AND v ->> 'val' IN ('chassis_cab', 'chassis_cowl', 'stake')))
     AND NOT (c ->> 'fact' = 'body_designation' AND c ->> 'src' <> 'vin' AND c ->> 'val' = 'chassis_cab'
              AND EXISTS (SELECT 1 FROM jsonb_array_elements(cand) v WHERE v ->> 'fact' = 'body_designation' AND v ->> 'src' = 'vin'
                             AND v ->> 'val' = 'pickup'))
     AND NOT (c ->> 'fact' = 'cab_style' AND c ->> 'src' = 'vin' AND c ->> 'val' = 'four_door'
              AND EXISTS (SELECT 1 FROM jsonb_array_elements(cand) v WHERE v ->> 'fact' = 'cab_style' AND v ->> 'src' <> 'vin'
                             AND v ->> 'val' IN ('crew', 'bonus')))
     AND NOT (c ->> 'fact' = 'drive_type' AND c ->> 'src' <> 'vin'
              AND EXISTS (SELECT 1 FROM jsonb_array_elements(cand) v WHERE v ->> 'fact' = 'drive_type' AND v ->> 'src' = 'vin'));

  -- collected facts
  SELECT coalesce(jsonb_object_agg(x.fact, x.vals), '{}'::jsonb) INTO multi
    FROM (SELECT c ->> 'fact' AS fact, jsonb_agg(DISTINCT c -> 'val') AS vals
            FROM jsonb_array_elements(cand) c WHERE c ->> 'fact' IN ('mods', 'special_edition', 'rpo') GROUP BY 1) x;

  -- single-valued facts: the best statement of each source, then the sources must agree
  FOR r IN
    WITH c AS (
      SELECT x ->> 'fact' AS fact, x -> 'val' AS val, x ->> 'src' AS src, (x ->> 'pri')::int AS pri, (x ->> 'len')::int AS len,
             (x ->> 'pos')::int AS pos, x ->> 'rule' AS rule, x ->> 'm' AS m
        FROM jsonb_array_elements(cand) x
       WHERE x ->> 'fact' NOT IN ('mods', 'special_edition', 'rpo', 'exclude', 'exclude_hard', 'identity_conflict', 'body_hint')),
    best AS (
      SELECT DISTINCT ON (c.fact, c.src) c.*
        FROM c
       ORDER BY c.fact, c.src,
                CASE WHEN c.fact IN ('engine_current', 'engine_current_ci', 'transmission_stated') THEN 0 ELSE c.pri END DESC,
                CASE WHEN c.fact IN ('engine_current', 'engine_current_ci') THEN -c.pos ELSE 0 END DESC,
                c.pri DESC, c.len DESC, c.pos, c.rule),
    agg AS (
      SELECT b.fact, count(DISTINCT b.val::text) AS n_vals, count(*) AS n_src,
             jsonb_object_agg(b.src, b.val) AS by_src,
             (array_agg(b.src ORDER BY CASE b.src WHEN 'vin' THEN 1 WHEN 'title' THEN 2 ELSE 3 END))[1] AS top_src
        FROM best b GROUP BY b.fact)
    SELECT a.fact, a.n_vals, a.n_src, a.by_src, a.top_src, b.val, b.rule, b.m
      FROM agg a JOIN best b ON b.fact = a.fact AND b.src = a.top_src
  LOOP
    IF r.n_vals > 1 THEN
      conflicts := conflicts || jsonb_build_object(r.fact, r.by_src);
    ELSE
      facts := facts || jsonb_build_object(r.fact, jsonb_build_object(
        'value', r.val, 'source', r.top_src, 'rule_id', r.rule, 'match', r.m, 'sources', r.n_src,
        'confidence', least(99, CASE r.top_src WHEN 'vin' THEN 95 WHEN 'title' THEN 85 ELSE 70 END + CASE WHEN r.n_src > 1 THEN 5 ELSE 0 END)));
    END IF;
  END LOOP;

  -- a dispute over the driven wheels or the weight takes the letter and the series with it
  IF conflicts ? 'driven_wheels' THEN facts := facts - 'drive_type'; END IF;
  IF v_vy IS NOT NULL AND p_year IS NOT NULL AND v_vy <> p_year THEN
    conflicts := conflicts || jsonb_build_object('year', jsonb_build_object('vin', v_vy, 'stored', p_year));
  END IF;
  IF facts ? 'vin_make' AND facts #>> '{vin_make,value}' <> v_mk THEN
    conflicts := conflicts || jsonb_build_object('make', jsonb_build_object('vin', facts #>> '{vin_make,value}', 'stored', v_mk));
  END IF;

  v_letter := facts #>> '{drive_type,value}';
  v_wc := facts #>> '{weight_class,value}';
  v_body := facts #>> '{body_designation,value}';

  -- the series as the maker named it that year
  IF facts ? 'series_token' THEN
    v_series := facts #>> '{series_token,value}';
  ELSIF v_letter IS NOT NULL AND v_wc IS NOT NULL THEN
    SELECT d.value ->> 'suffix' INTO v_suffix FROM public.vehicle_decode_rules d
     WHERE d.rule_key = 'truck_series_suffix' AND d.superseded_at IS NULL AND d.make = v_mk AND d.code = v_wc
       AND v_y BETWEEN d.year_min AND d.year_max LIMIT 1;
    v_series := v_letter || v_suffix;
  END IF;
  IF v_series IS NOT NULL THEN
    facts := facts || jsonb_build_object('series', jsonb_build_object('value', v_series, 'source', 'derived',
      'confidence', least(coalesce((facts #>> '{drive_type,confidence}')::int, (facts #>> '{series_token,confidence}')::int, 0),
                          coalesce((facts #>> '{weight_class,confidence}')::int, 0))));
  END IF;

  -- the model the body is sold as, and a utility's top by year
  IF NOT facts ? 'model' AND v_body IS NOT NULL THEN
    SELECT d.value ->> 'model' INTO v_model FROM public.vehicle_decode_rules d
     WHERE d.rule_key = 'truck_body_model' AND d.superseded_at IS NULL AND (d.make IS NULL OR d.make = v_mk) AND d.code = v_body
       AND v_y BETWEEN d.year_min AND d.year_max ORDER BY d.make NULLS LAST LIMIT 1;
    IF v_model IS NOT NULL THEN
      facts := facts || jsonb_build_object('model', jsonb_build_object('value', v_model, 'source', 'derived',
        'confidence', (facts #>> '{body_designation,confidence}')::int));
    END IF;
  END IF;
  IF v_body = 'utility' THEN
    SELECT d.value ->> 'top_style' INTO v_top FROM public.vehicle_decode_rules d
     WHERE d.rule_key = 'truck_year_fact' AND d.superseded_at IS NULL AND d.qualifiers ->> 'body' = 'utility'
       AND v_y BETWEEN d.year_min AND d.year_max LIMIT 1;
    IF v_top IS NOT NULL THEN
      facts := facts || jsonb_build_object('top_style', jsonb_build_object('value', v_top, 'source', 'derived',
        'confidence', (facts #>> '{body_designation,confidence}')::int));
    END IF;
  END IF;

  -- a pickup box the maker built only one way for this year, cab, rear axle or bed length: the box is that one, read from the
  -- facts already decoded, never over a box the record names (a stated box or a dispute over it stands)
  IF v_body = 'pickup' AND NOT facts ? 'bed_style' AND NOT conflicts ? 'bed_style' THEN
    SELECT d.id, d.value ->> 'bed_style' AS bed INTO v_bed FROM public.vehicle_decode_rules d
     WHERE d.rule_key = 'truck_year_fact' AND d.superseded_at IS NULL AND d.qualifiers ->> 'body' = 'pickup' AND d.value ? 'bed_style'
       AND (d.make IS NULL OR d.make = v_mk) AND v_y BETWEEN d.year_min AND d.year_max
       AND NOT EXISTS (SELECT 1 FROM jsonb_each(coalesce(d.qualifiers -> 'when', '{}'::jsonb)) w
                        WHERE NOT (w.value ? coalesce(facts #>> ARRAY[w.key, 'value'], '')))
     ORDER BY d.make NULLS LAST, d.code LIMIT 1;
    IF v_bed.bed IS NOT NULL THEN
      facts := facts || jsonb_build_object('bed_style', jsonb_build_object('value', v_bed.bed, 'source', 'derived', 'rule_id', v_bed.id,
        'confidence', least(60, coalesce((facts #>> '{body_designation,confidence}')::int, 60))));
    END IF;
  END IF;

  -- stock or modified
  SELECT array_agg(DISTINCT m #>> '{}' ORDER BY m #>> '{}') INTO v_mods FROM jsonb_array_elements(coalesce(multi -> 'mods', '[]'::jsonb)) m;
  IF (facts #>> '{engine_factory_ci,value}') IS NOT NULL AND (facts #>> '{engine_current_ci,value}') IS NOT NULL
     AND (facts #>> '{engine_factory_ci,value}') <> (facts #>> '{engine_current_ci,value}') THEN
    v_mods := array_append(coalesce(v_mods, '{}'), 'engine_differs_from_vin');
  END IF;
  v_build := CASE WHEN v_mods && ARRAY['ls_swap', 'engine_not_original', 'lifted', 'lowered', 'air_suspension', 'restomod', 'forced_induction',
                                      'modified_stated', 'engine_differs_from_vin'] THEN 'modified'
                  WHEN v_mods && ARRAY['numbers_matching_claim', 'survivor_claim'] THEN 'stock_claimed' END;

  RETURN jsonb_build_object('scope', 'in', 'vin_format', fmt.code, 'vin_year', v_vy, 'facts', facts, 'conflicts', conflicts,
                            'special_editions', coalesce(multi -> 'special_edition', '[]'::jsonb), 'rpo', coalesce(multi -> 'rpo', '[]'::jsonb),
                            'mods', to_jsonb(coalesce(v_mods, '{}')), 'build_class', v_build);
END $function$;

CREATE OR REPLACE FUNCTION public.gm_truck_rules_version_v1()
 RETURNS text
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  -- 'g2': decoder 20261230074700 (bed style from factory-only offerings). Change it when gm_truck_decode_v1 changes; a rule row change moves the hash by itself.
  SELECT md5('g2:' || coalesce(string_agg(d.id::text || ':' || d.qualifiers::text || ':' || d.value::text || ':' || coalesce(d.make, '')
                                 || ':' || coalesce(d.year_min, 0) || ':' || coalesce(d.year_max, 0), ',' ORDER BY d.id), ''))
    FROM public.vehicle_decode_rules d
   WHERE d.rule_key IN ('truck_vin_format', 'truck_vin_char', 'truck_text_token', 'truck_series_suffix', 'truck_body_model',
                        'truck_year_fact', 'truck_candidate') AND d.superseded_at IS NULL
$function$;

DO $$ DECLARE n int; BEGIN
  SELECT count(*) INTO n FROM public.vehicle_decode_rules WHERE rule_key = 'truck_year_fact' AND value ? 'bed_style' AND superseded_at IS NULL;
  IF n <> 1 THEN RAISE EXCEPTION 'gm truck bed rules: expected 1, found %', n; END IF;
  -- the derivation reads: a 1950 3100 pickup with no box word gets Stepside; a stated Sportside stands
  IF public.gm_truck_decode_v1(1950, 'Chevrolet', NULL, '1950 Chevrolet 3100 pickup', NULL) #>> '{facts,bed_style,value}' IS DISTINCT FROM 'Stepside' THEN
    RAISE EXCEPTION 'gm truck bed rules: 1950 3100 pickup did not read Stepside: %', public.gm_truck_decode_v1(1950, 'Chevrolet', NULL, '1950 Chevrolet 3100 pickup', NULL);
  END IF;
  IF public.gm_truck_decode_v1(1995, 'Chevrolet', NULL, '1995 Chevrolet K1500 pickup sportside', NULL) #>> '{facts,bed_style,value}' IS DISTINCT FROM 'Sportside' THEN
    RAISE EXCEPTION 'gm truck bed rules: a stated Sportside was overwritten';
  END IF;
  -- no cited row covers a later year: a 1985 crew cab and a 1995 pickup with no box word read no box
  IF public.gm_truck_decode_v1(1985, 'Chevrolet', NULL, '1985 Chevrolet C30 crew cab pickup', NULL) #> '{facts}' ? 'bed_style' THEN
    RAISE EXCEPTION 'gm truck bed rules: a 1985 crew cab with no box word was given a box';
  END IF;
  IF public.gm_truck_decode_v1(1995, 'Chevrolet', NULL, '1995 Chevrolet K1500 regular cab pickup long bed', NULL) #> '{facts}' ? 'bed_style' THEN
    RAISE EXCEPTION 'gm truck bed rules: a 1995 pickup with no box word was given a box';
  END IF;
  -- a 1950 Suburban (not a pickup) gets no box
  IF public.gm_truck_decode_v1(1950, 'Chevrolet', NULL, '1950 Chevrolet 3100 Suburban', NULL) #> '{facts}' ? 'bed_style' THEN
    RAISE EXCEPTION 'gm truck bed rules: a 1950 Suburban was given a box';
  END IF;
END $$;

COMMIT;

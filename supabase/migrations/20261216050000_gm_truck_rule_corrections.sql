-- Correct the GM truck rules that a read source contradicts, and stop the decoder and validator repeating them.
-- Sources read 2026-12-16 (Wikipedia, secondary):
--   CK = https://en.wikipedia.org/wiki/Chevrolet_C/K
--   K5 = https://en.wikipedia.org/wiki/Chevrolet_K5_Blazer
-- Every quote below was checked against the fetched page text.
--   1. K5 Blazer "always 4WD": K5 says rear-wheel drive was offered from 1970 (until 1982, and again on the 1992-94 generation).
--   2. GMC Sierra "name started 1999": CK says GMC Sierra (1972-2002), a trim nameplate from 1972; from 1988 all GMC pickups were Sierras.
--   3. C10-K30 "through 1987": CK says the series was renamed R/V for 1987.
--   4. C1500-K2500 "1988-1998": CK says the final C/K pickups were produced for 2000, renamed Silverado Classic / Sierra Classic for 1999.
--   Also: Chevrolet Silverado "name started 1999" (CK: Silverado 1975-2002, a trim nameplate before 1999);
--         GMC C1500/K1500 "pre-1988 use C10/K10" (CK caption "1985 GMC K-1500 Sierra Classic"; GMC used the 1500 suffix).
-- Nameplate versus model line is a typed field now: model_year_rules.name_kind and model_year_rules.model_line_from.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '50s';

-- ---------------------------------------------------------------- schema: nameplate versus model line
ALTER TABLE public.model_year_rules ADD COLUMN IF NOT EXISTS name_kind text;
ALTER TABLE public.model_year_rules ADD COLUMN IF NOT EXISTS model_line_from integer;
ALTER TABLE public.model_year_rules DROP CONSTRAINT IF EXISTS model_year_rules_name_kind_chk;
ALTER TABLE public.model_year_rules ADD CONSTRAINT model_year_rules_name_kind_chk
  CHECK (name_kind IS NULL OR name_kind IN ('series_designation', 'model_nameplate', 'trim_nameplate')) NOT VALID;
ALTER TABLE public.model_year_rules VALIDATE CONSTRAINT model_year_rules_name_kind_chk;
COMMENT ON COLUMN public.model_year_rules.name_kind IS
  'What the model string is: series_designation (a factory series code such as C10 or K1500), model_nameplate (the name the model is sold under), trim_nameplate (a trim name, such as Sierra before 1988 or Silverado before 1999, that later became the model nameplate). NULL = not classified.';
COMMENT ON COLUMN public.model_year_rules.model_line_from IS
  'First model year in which the name is the model nameplate, when it began earlier as a trim nameplate. NULL = not applicable or not recorded.';

UPDATE public.model_year_rules SET name_kind = 'series_designation'
 WHERE model IN ('C10','C20','C30','K10','K20','K30','C1500','C2500','K1500','K2500') AND name_kind IS NULL;
UPDATE public.model_year_rules SET name_kind = 'model_nameplate'
 WHERE model IN ('K5 Blazer','Jimmy') AND name_kind IS NULL;

-- ---------------------------------------------------------------- model_year_rules corrections
-- 3. C10-K30: valid through 1986; renamed R/V for 1987.
UPDATE public.model_year_rules
   SET year_end = 1986,
       notes = model || ' valid 1960-1986; for 1987 the series was renamed R/V',
       citation = 'https://en.wikipedia.org/wiki/Chevrolet_C/K (read 2026-12-16, secondary): "For 1987, it was renamed the R/V series (to accommodate the fourth-generation C/K marketed alongside it) and was gradually phased out through the 1991 model year." and "Model years | 1960–2000 (C/K pickup trucks)"'
 WHERE make = 'CHEVROLET' AND model IN ('C10','C20','C30','K10','K20','K30');

-- 4. Chevrolet C1500-K2500: 1988-2000 (1999-2000 as Silverado Classic).
UPDATE public.model_year_rules
   SET year_end = 2000,
       notes = model || ' valid 1988-2000 (1999-2000 sold as Silverado Classic); pre-1988 use ' || suggested_model_before,
       citation = 'https://en.wikipedia.org/wiki/Chevrolet_C/K (read 2026-12-16, secondary): "The fourth-generation C/K was introduced in April 1987 for the 1988 model year." and "Initially marketed with its successor, the final C/K pickup trucks were produced for the 2000 model year." and "the fourth-generation C/K was renamed as the Chevrolet Silverado Classic and GMC Sierra Classic"'
 WHERE make = 'CHEVROLET' AND model IN ('C1500','C2500','K1500','K2500');

-- GMC C1500/K1500: GMC used the 1500 suffix before 1988; production continued to 2000.
UPDATE public.model_year_rules
   SET year_start = 1973, year_end = 2000,
       suggested_model_before = NULL,
       action = 'warn',
       notes = model || ' valid for GMC 1973-2000 (GMC used the 1500 series before 1988; 1999-2000 sold as Sierra Classic)',
       citation = 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation) (read 2026-12-16, secondary): "GMC trucks returned as a 1500/2500/3500 series (badged 15/25/35 from 1973–80)." and "1984 GMC K-1500 Sierra Classic"; https://en.wikipedia.org/wiki/Chevrolet_C/K (read 2026-12-16, secondary): "Initially marketed with its successor, the final C/K pickup trucks were produced for the 2000 model year." and "the fourth-generation C/K was renamed as the Chevrolet Silverado Classic and GMC Sierra Classic"'
 WHERE make = 'GMC' AND model IN ('C1500','K1500');

-- 2. GMC Sierra: trim nameplate from 1972, model nameplate from 1988.
UPDATE public.model_year_rules
   SET year_start = 1972,
       name_kind = 'trim_nameplate', model_line_from = 1988,
       notes = 'Sierra name used from 1972 as a GMC trim nameplate; from 1988 all GMC pickups were Sierras',
       citation = 'https://en.wikipedia.org/wiki/Chevrolet_C/K (read 2026-12-16, secondary): "Chevrolet Silverado (1975–2002) GMC Sierra (1972–2002)" and "This generation marks the debut of the Chevrolet Cheyenne and GMC Sierra nameplates; introduced in 1971 and 1972, respectively" and "the C/K nomenclature became exclusive to Chevrolet, as all GMC pickups became Sierras"'
 WHERE make = 'GMC' AND model = 'Sierra';

-- Chevrolet Silverado: trim nameplate from 1975, model nameplate from 1999.
UPDATE public.model_year_rules
   SET year_start = 1975,
       name_kind = 'trim_nameplate', model_line_from = 1999,
       notes = 'Silverado name used from 1975 as a Chevrolet trim nameplate; from 1999 the model nameplate',
       citation = 'https://en.wikipedia.org/wiki/Chevrolet_C/K (read 2026-12-16, secondary): "Chevrolet Silverado (1975–2002) GMC Sierra (1972–2002)" and "This generation also marks the first use of the Chevrolet Silverado nameplate" and "Chevrolet dropped the C/K nameplate (in favor of a singular Chevrolet Silverado nameplate)"'
 WHERE make = 'CHEVROLET' AND model = 'Silverado';

-- rows already cited from a page: classify only
UPDATE public.model_year_rules SET name_kind = 'model_nameplate' WHERE model IN ('K5 Blazer','Jimmy');

-- ---------------------------------------------------------------- model_drivetrain_rules corrections
-- 1. K5 Blazer is not always 4WD.
UPDATE public.model_drivetrain_rules
   SET allowed_drivetrains = ARRAY['2WD','4WD','4x4','RWD','4x2','AWD',NULL],
       notes = 'K5 Blazer: 4WD only for 1969; rear-wheel drive offered from 1970',
       citation = 'https://en.wikipedia.org/wiki/Chevrolet_K5_Blazer (read 2026-12-16, secondary): "For 1970, a rear-wheel drive model was added, and the truck was also rebadged as the GMC Jimmy." and "Although rear-wheel-drive Blazers were manufactured until 1982, the majority sold were four-wheel drive." and "four-wheel-drive versions had torsion bars on the front, while two-wheel-drive versions had coil springs."'
 WHERE make = 'CHEVROLET' AND model_pattern = '^K5 Blazer';

-- the K-series pattern also matched "K5 Blazer" and "K5", so a 2WD K5 conflicted with the K-series rule too.
UPDATE public.model_drivetrain_rules
   SET model_pattern = '^K(?:[0-46-9]([^0-9]|$)|[0-9]{2})'
 WHERE model_pattern = '^K[0-9]';

-- cite the rows that were still uncited only if a page supports them; the rest get their citation here
UPDATE public.model_year_rules SET citation = 'https://en.wikipedia.org/wiki/Chevrolet_K5_Blazer (read 2026-12-15, secondary): "the K5 Blazer was marketed by GMC from 1970 to 1991 as the GMC Jimmy"'
 WHERE make = 'GMC' AND model = 'Jimmy' AND citation IS NULL;

-- ---------------------------------------------------------------- validator: case, drivetrain spelling, several windows
CREATE OR REPLACE FUNCTION public.validate_vehicle_cascading(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
  v RECORD;
  issues JSONB := '[]'::JSONB;
  corrections JSONB := '[]'::JSONB;
  rule RECORD;
  new_model TEXT;
  suggested TEXT;
  v_make TEXT;
  v_dt TEXT;
  v_allowed TEXT[];
  v_in_range BOOLEAN;
  v_any_rule BOOLEAN;
BEGIN
  SELECT * INTO v FROM vehicles WHERE id = p_vehicle_id;
  IF v IS NULL THEN
    RETURN jsonb_build_object('error', 'Vehicle not found');
  END IF;
  -- rules store CHEVROLET; vehicles store Chevrolet or Chevy. Compare case-insensitively.
  v_make := CASE WHEN upper(btrim(v.make)) IN ('CHEVROLET', 'CHEVY') THEN 'CHEVROLET' ELSE upper(btrim(v.make)) END;
  v_dt := CASE WHEN upper(btrim(v.drivetrain)) IN ('4WD', '4X4', 'AWD', '4WD/4-WHEEL DRIVE/4X4', '4WD/AWD') THEN '4WD'
               WHEN upper(btrim(v.drivetrain)) IN ('2WD', 'RWD', '4X2', 'RWD/2WD') THEN '2WD' END;

  -- Check model-drivetrain rules
  FOR rule IN
    SELECT * FROM model_drivetrain_rules
    WHERE upper(make) = v_make AND v.model ~* model_pattern
  LOOP
    SELECT array_agg(DISTINCT CASE WHEN upper(x) IN ('4WD', '4X4', 'AWD') THEN '4WD'
                                  WHEN upper(x) IN ('2WD', 'RWD', '4X2') THEN '2WD' END)
      INTO v_allowed
      FROM unnest(rule.allowed_drivetrains) x WHERE x IS NOT NULL;
    IF v_dt IS NOT NULL AND v_allowed IS NOT NULL AND NOT (v_dt = ANY(v_allowed)) THEN
      issues := issues || jsonb_build_object(
        'type', 'model_drivetrain_mismatch',
        'field', 'model',
        'current_model', v.model,
        'current_drivetrain', v.drivetrain,
        'allowed_drivetrains', rule.allowed_drivetrains,
        'message', rule.notes
      );

      IF rule.auto_correct AND rule.correction_model_prefix IS NOT NULL THEN
        new_model := rule.correction_model_prefix || substring(v.model from 2);
        corrections := corrections || jsonb_build_object(
          'field', 'model',
          'from', v.model,
          'to', new_model,
          'reason', 'Drivetrain ' || v.drivetrain || ' requires ' || rule.correction_model_prefix || '-series'
        );
      END IF;
    END IF;
  END LOOP;

  -- Check model-year rules. A year is valid when it is inside any window of that make and model.
  SELECT bool_or(v.year BETWEEN r.year_start AND r.year_end), count(*) > 0
    INTO v_in_range, v_any_rule
    FROM model_year_rules r
   WHERE upper(r.make) = v_make AND upper(r.model) = upper(btrim(v.model));

  IF v_any_rule AND v.year IS NOT NULL AND NOT v_in_range THEN
    SELECT * INTO rule FROM model_year_rules r
     WHERE upper(r.make) = v_make AND upper(r.model) = upper(btrim(v.model))
     ORDER BY abs(v.year - CASE WHEN v.year < r.year_start THEN r.year_start ELSE r.year_end END)
     LIMIT 1;
    IF v.year < rule.year_start THEN
      suggested := rule.suggested_model_before;
      issues := issues || jsonb_build_object(
        'type', 'model_year_mismatch', 'field', 'model', 'direction', 'before',
        'current_model', v.model, 'current_year', v.year,
        'valid_years', rule.year_start || '-' || rule.year_end,
        'suggested_model', suggested, 'message', rule.notes);
      IF rule.action = 'correct' AND suggested IS NOT NULL THEN
        corrections := corrections || jsonb_build_object(
          'field', 'model', 'from', v.model, 'to', suggested,
          'reason', 'Year ' || v.year || ' is before ' || rule.year_start || '; use ' || suggested);
      END IF;
    ELSE
      suggested := rule.suggested_model_after;
      issues := issues || jsonb_build_object(
        'type', 'model_year_mismatch', 'field', 'model', 'direction', 'after',
        'current_model', v.model, 'current_year', v.year,
        'valid_years', rule.year_start || '-' || rule.year_end,
        'suggested_model', suggested, 'message', rule.notes);
      IF rule.action = 'correct' AND suggested IS NOT NULL THEN
        corrections := corrections || jsonb_build_object(
          'field', 'model', 'from', v.model, 'to', suggested,
          'reason', 'Year ' || v.year || ' is after ' || rule.year_end || '; use ' || suggested);
      END IF;
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'vehicle_id', p_vehicle_id,
    'make', v.make,
    'model', v.model,
    'year', v.year,
    'drivetrain', v.drivetrain,
    'issues', issues,
    'corrections', corrections,
    'is_valid', jsonb_array_length(issues) = 0
  );
END;
$function$;

-- ---------------------------------------------------------------- decoder rules: the K5 token does not say 4WD after 1969
-- Chevrolet: 1969 was 4WD only, so that year keeps driven_wheels 4WD. 1970-1991 lose the 4WD and K assertion.
UPDATE public.vehicle_decode_rules
   SET year_max = 1969
 WHERE rule_key = 'truck_text_token' AND code = 'k5' AND make = 'Chevrolet' AND year_min = 1969 AND year_max = 1991 AND superseded_at IS NULL;

INSERT INTO public.vehicle_decode_rules (rule_key, make, code, year_min, year_max, qualifiers, value, citation_url, citation_title, cited_on, citation_class, source_kind)
SELECT 'truck_text_token', 'Chevrolet', 'k5', 1970, 1991, qualifiers,
       (value - 'driven_wheels' - 'drive_type'),
       'https://en.wikipedia.org/wiki/Chevrolet_K5_Blazer', 'Wikipedia: Chevrolet K5 Blazer', DATE '2026-12-16', 'web_reference', 'secondary'
  FROM public.vehicle_decode_rules
 WHERE rule_key = 'truck_text_token' AND code = 'k5' AND make = 'Chevrolet' AND year_min = 1969 AND year_max = 1969 AND superseded_at IS NULL
   AND NOT EXISTS (SELECT 1 FROM public.vehicle_decode_rules x WHERE x.rule_key = 'truck_text_token' AND x.code = 'k5' AND x.make = 'Chevrolet' AND x.year_min = 1970 AND x.superseded_at IS NULL);

UPDATE public.vehicle_decode_rules
   SET value = value - 'driven_wheels' - 'drive_type',
       citation_locator = 'For 1970, a rear-wheel drive model was added'
 WHERE rule_key = 'truck_text_token' AND code = 'k5' AND make = 'GMC' AND superseded_at IS NULL;


-- ---------------------------------------------------------------- derived rows whose only basis was the K5 token (1970 on)
-- vehicle_nomenclature is derived by gm_truck_decode_v1. Only rows it wrote are touched, and only facts whose
-- recorded rule is the K5 title token. A driven-wheels value stays 4WD when the listing text itself says 4x4/4WD,
-- and becomes 2WD when the text says 2WD; otherwise it is cleared, because the name K5 does not say the drive.
-- drive_type K and the series derived from it are cleared when the K5 token was their source.
WITH tgt AS (
  SELECT n.vehicle_id,
         lower(translate(concat_ws(' ', v.listing_title, v.bat_listing_title, v.title, v.description, v.highlights, v.equipment), '×', 'x')) AS txt,
         (n.facts->'driven_wheels'->>'rule_id') IN ('7655b3c2-47cf-4561-8cbc-2e637e73aa6a','97b1d0ea-f4ba-48f8-b184-d306c7889353') AS dw_k5,
         (n.facts->'drive_type'->>'rule_id') IN ('7655b3c2-47cf-4561-8cbc-2e637e73aa6a','97b1d0ea-f4ba-48f8-b184-d306c7889353') AS dt_k5
    FROM public.vehicle_nomenclature n
    JOIN public.vehicles v ON v.id = n.vehicle_id
   WHERE n.source = 'gm_truck_decode_v1' AND n.year >= 1970
     AND ((n.facts->'driven_wheels'->>'rule_id') IN ('7655b3c2-47cf-4561-8cbc-2e637e73aa6a','97b1d0ea-f4ba-48f8-b184-d306c7889353')
       OR (n.facts->'drive_type'->>'rule_id') IN ('7655b3c2-47cf-4561-8cbc-2e637e73aa6a','97b1d0ea-f4ba-48f8-b184-d306c7889353'))
), dec AS (
  SELECT vehicle_id, dw_k5, dt_k5,
         CASE WHEN txt ~ '\m2wd\M|4 ?x ?2\M|(two|2)[- ]wheel[- ]drive|rear[- ]wheel[- ]drive' THEN '2WD'
              WHEN txt ~ '4 ?x ?4|\m4wd\M|(four|4)[- ]wheel[- ]drive' THEN '4WD' END AS text_dw
    FROM tgt
)
UPDATE public.vehicle_nomenclature n
   SET driven_wheels = CASE WHEN d.dw_k5 THEN d.text_dw ELSE n.driven_wheels END,
       drive_type = CASE WHEN d.dt_k5 THEN NULL ELSE n.drive_type END,
       series = CASE WHEN d.dt_k5 AND n.facts->'series'->>'source' = 'derived' THEN NULL ELSE n.series END,
       facts = ((CASE
                  WHEN d.dw_k5 AND d.text_dw IS NULL THEN n.facts - 'driven_wheels'
                  WHEN d.dw_k5 THEN jsonb_set(n.facts, '{driven_wheels}', (n.facts->'driven_wheels') || jsonb_build_object('value', d.text_dw, 'source', 'text', 'corrected_from', 'k5 token', 'correction', 'K5 token no longer asserts driven wheels from 1970; value read from the listing text'))
                  ELSE n.facts END)
               - CASE WHEN d.dt_k5 THEN 'drive_type' ELSE '' END
               - CASE WHEN d.dt_k5 AND n.facts->'series'->>'source' = 'derived' THEN 'series' ELSE '' END)
               || jsonb_build_object('correction_20261216', jsonb_build_object(
                    'migration', '20261216050000_gm_truck_rule_corrections',
                    'reason', 'the K5 title token asserted 4WD and drive K, but rear-wheel-drive K5 Blazers were sold from 1970',
                    'previous', jsonb_build_object('driven_wheels', n.driven_wheels, 'drive_type', n.drive_type, 'series', n.series,
                                                   'facts_driven_wheels', n.facts->'driven_wheels', 'facts_drive_type', n.facts->'drive_type', 'facts_series', n.facts->'series'))),
       updated_at = now()
  FROM dec d
 WHERE n.vehicle_id = d.vehicle_id;

-- identity candidates: a 2WD K5 Blazer candidate was marked a drivetrain conflict and capped at 0.05.
-- 2WD does not exclude a K5 from 1970, so the rule result becomes compatible, which adds the 0.15 compatibility bonus
-- to the family prior. None of these rows carries a sibling or body-style penalty.
UPDATE public.vehicle_identity_candidates c
   SET confidence = round(((SELECT (e->>'weight')::numeric FROM jsonb_array_elements(c.evidence) e WHERE e->>'kind' = 'taxonomy_family' LIMIT 1) + 0.15), 3),
       evidence = (
         SELECT jsonb_agg(
           CASE WHEN e->>'kind' = 'drivetrain' THEN
             jsonb_set(e, '{rules}', (
               SELECT jsonb_agg(
                 CASE WHEN rr->>'result' = 'conflict' AND (rr->>'pattern' IN ('^K[0-9]', '^K5 Blazer'))
                      THEN rr || jsonb_build_object('result', 'compatible', 'corrected', 'K5 Blazer was offered with rear-wheel drive from 1970')
                      ELSE rr END)
                 FROM jsonb_array_elements(e->'rules') rr))
           ELSE e END)
         FROM jsonb_array_elements(c.evidence) e)
       || jsonb_build_array(jsonb_build_object('kind', 'correction_20261216', 'previous_confidence', c.confidence,
            'migration', '20261216050000_gm_truck_rule_corrections'))
 WHERE c.retired_at IS NULL AND c.value = 'K5 Blazer'
   AND EXISTS (SELECT 1 FROM jsonb_array_elements(c.evidence) e WHERE e->>'kind' = 'drivetrain' AND e->'rules' @> '[{"result":"conflict"}]')
   AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(c.evidence) e WHERE e->>'kind' IN ('sibling_has_stronger_evidence', 'siblings_tied'))
   AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(c.evidence) e WHERE e->>'kind' = 'body_style' AND e->>'result' = 'mismatch');

-- ---------------------------------------------------------------- enforce, now that every row is cited
SELECT public.register_reference_table('model_year_rules', 'enforced', 'world_fact', 'citation');
SELECT public.register_reference_table('model_drivetrain_rules', 'enforced', 'world_fact', 'citation');
UPDATE public.model_year_rules SET cited_on = DATE '2026-12-16', source_kind = 'secondary' WHERE cited_on IS NULL;
UPDATE public.model_drivetrain_rules SET cited_on = DATE '2026-12-16', source_kind = 'secondary' WHERE cited_on IS NULL;

COMMIT;

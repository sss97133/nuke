-- normalize_vehicle_model: a tie never falls to the order catalogue rows are stored in.
--
-- WHY. Each lookup ends in LIMIT 1. The exact lookup had no ORDER BY, and the partial one stopped at alias and name length, so
-- equal matches returned whichever row was stored first: a K1500 came out C1500, a 300SL E-Class, an R100 R90S. Rewriting one
-- catalogue row with the same content could rename cars. On 105,287 cars of five makes (2026-12-30), two stored orders of one
-- catalogue gave 1,543 of them different names; with this order, none.
-- The order: the row whose own name is in the text; on a whole-text match, a row with a stated start year (a 1995 "2500" is a Ram,
-- not a D-Series); the longest alias; the alias written first. Then, between rows of one name, one whose generation the text says
-- ("fzj80" is a J80), one whose generation has known years, one that claims no generation, one that states a series, id.
-- A GENERATION IS SAID ONLY IN ITS YEARS. "Squarebody" sat on a C10 row open from 1947 and "OBS" on a K1500 row open from 1960
-- (widened 2026-10-18 so the names match), so a 1968 C10 could read Squarebody. The label now has years of its own, read from the
-- cited rules in vehicle_decode_rules; the row's matching years stay as they are. No year on the car, no label.
-- Two aliases leave with it: 540K held "36/220", the 6.8-litre S-type of 1926-1928, which has a row of its own (680S), and XK held
-- "xke", the E-Type (model_body_engine_ref cites https://en.wikipedia.org/wiki/Jaguar_E-Type for it).
-- Chevrolet and GMC keep the older matching rule. No vehicle is rewritten here; a name changes when its row is next saved.
-- Revert: supabase/sql/revert_20261231004100_model_name_tie_order.sql
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

-- The body below was made from production's (read 2026-12-30), which no migration carried. Stop if it has changed since.
DO $guard$
DECLARE live text := (SELECT md5(prosrc) FROM pg_proc WHERE oid = to_regprocedure('public.normalize_vehicle_model(text,text,integer)'));
BEGIN
  IF live IS NOT NULL AND live NOT IN ('ab9e3c2d0ed7a72a4ec80207a19475d1', 'ccb9ca197de583b47eb74b908dc44bf0') THEN
    RAISE EXCEPTION 'normalize_vehicle_model is not the body this migration was made from: %', live;
  END IF;
END $guard$;

ALTER TABLE public.canonical_models
  ADD COLUMN IF NOT EXISTS generation_from integer,
  ADD COLUMN IF NOT EXISTS generation_to integer,
  ADD COLUMN IF NOT EXISTS generation_wording text,
  ADD COLUMN IF NOT EXISTS generation_wording_to integer,
  ADD COLUMN IF NOT EXISTS generation_source text;
COMMENT ON COLUMN public.canonical_models.generation_from IS 'First model year the generation label is true for. year_start is wider: it says which cars the row may name. NULL: the label has no years yet and is given to every car the row names.';
COMMENT ON COLUMN public.canonical_models.generation_to IS 'Last model year the generation label is true for.';
COMMENT ON COLUMN public.canonical_models.generation_wording IS 'Through generation_wording_to an older generation was still sold: the label needs lower-case model text matching this pattern.';
COMMENT ON COLUMN public.canonical_models.generation_wording_to IS 'Last model year generation_wording is needed for.';
COMMENT ON COLUMN public.canonical_models.generation_source IS 'Pages cited by the vehicle_decode_rules rows the years were read from.';
ALTER TABLE public.canonical_models DROP CONSTRAINT IF EXISTS canonical_models_generation_years;
ALTER TABLE public.canonical_models ADD CONSTRAINT canonical_models_generation_years CHECK (
  num_nonnulls(generation_from, generation_to, generation_source) IN (0, 3) AND generation_from <= generation_to
  AND (generation_wording IS NULL) = (generation_wording_to IS NULL)
  AND (generation_from IS NULL OR generation IS NOT NULL));

-- The years come from the cited rules model_group_resolve() already sorts these trucks by: model_group_alias says which group
-- "squarebody" and "obs" name, model_group_member gives its years by make and name. The rules for 1999 and 2000 also need a word
-- to be absent (Silverado and Sierra were already the next truck), which is no year range, so those years get no label.
-- OBS shared 1988-1991 with the old body: "the K5 Blazer, Suburban, and crew-cab trucks retained the earlier platform until 1991"
-- (Wikipedia, Chevrolet K5 Blazer), as did the R/V 3500 and its chassis cabs. So through 1991 the text must say C or K; or be a
-- 1500 that names none of those; or, for a 2500 or 3500, be an extended cab, which the new body had "for the first time"
-- (Wikipedia, Chevrolet C/K (fourth generation)).
WITH rule AS (
  SELECT r.make, r.code, r.year_min, r.year_max, r.qualifiers ->> 'name_pattern' AS pattern,
         r.qualifiers -> 'families' AS families, r.qualifiers ? 'name_exclude' AS conditional, r.citation_url
    FROM public.vehicle_decode_rules r
   WHERE r.rule_key = 'model_group_member' AND r.superseded_at IS NULL AND r.code IN ('gm_ck_gen3', 'gm_ck_gmt400')
), years AS (
  SELECT cm.id, min(r.year_min) AS y0, max(r.year_max) AS y1, string_agg(DISTINCT r.citation_url, ' ')
           || CASE WHEN r.code = 'gm_ck_gmt400' THEN ' https://en.wikipedia.org/wiki/Chevrolet_K5_Blazer' ELSE '' END AS src,
         CASE WHEN r.code <> 'gm_ck_gmt400' THEN NULL
              ELSE max(r.pattern) FILTER (WHERE r.pattern <> '.') ||
                CASE WHEN cm.canonical_model ~ '1500' THEN '|^(?!.*(?:' || (SELECT o.pattern FROM rule o
                  WHERE o.make = r.make AND o.code = 'gm_ck_gen3' AND o.pattern <> '.') || '|suburban|blazer|crew))'
                ELSE '|\mext(?:ended|\.)?[- ]?cab\M' END END AS wording,
         max(r.year_max) FILTER (WHERE r.code = 'gm_ck_gmt400' AND r.pattern <> '.') AS wording_to
    FROM public.canonical_models cm
    JOIN public.vehicle_decode_rules a ON a.rule_key = 'model_group_alias' AND a.superseded_at IS NULL
                                      AND a.value -> 'aliases' ? lower(cm.generation)
    JOIN rule r ON r.code = a.code AND lower(r.make) = lower(cm.make) AND NOT r.conditional
               AND (r.pattern = '.' OR r.families ? cm.canonical_model OR cm.canonical_model ~* r.pattern)
   GROUP BY cm.id, r.make, r.code
)
UPDATE public.canonical_models cm
   SET generation_from = y.y0, generation_to = y.y1, generation_wording = y.wording, generation_wording_to = y.wording_to,
       generation_source = y.src
  FROM years y
 WHERE y.id = cm.id
   AND (cm.generation_from, cm.generation_to, cm.generation_wording, cm.generation_wording_to, cm.generation_source)
       IS DISTINCT FROM (y.y0, y.y1, y.wording, y.wording_to, y.src);
DO $check$
BEGIN
  IF EXISTS (SELECT FROM public.canonical_models
              WHERE lower(make) IN ('chevrolet', 'gmc') AND generation IS NOT NULL AND generation_from IS NULL) THEN
    RAISE EXCEPTION 'a Chevrolet or GMC generation has no years: the cited rules changed or are missing';
  END IF;
END $check$;

CREATE OR REPLACE FUNCTION public.normalize_vehicle_model(p_make text, p_raw_model text, p_year integer DEFAULT NULL::integer)
 RETURNS TABLE(canonical_model text, canonical_series text, generation text, confidence integer)
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
  cleaned_model TEXT;
  bare_model TEXT;
  v_canonical_model TEXT;
  v_canonical_series TEXT;
  v_generation TEXT;
  v_confidence INT := 0;
  v_exact_make boolean := p_make IS NOT NULL
    AND position('%' IN p_make) = 0
    AND position('_' IN p_make) = 0
    AND position('\' IN p_make) = 0;
  -- Preserve the separately held GM truck lookup decisions and unqualified make requests.
  v_repaired_rules boolean := p_make IS NOT NULL
    AND lower(p_make) NOT IN ('chevrolet','gmc')
    AND position('%' IN p_make)=0 AND position('_' IN p_make)=0;
BEGIN
  IF p_raw_model IS NULL OR btrim(p_raw_model) = '' THEN
    RETURN QUERY SELECT NULL::TEXT, NULL::TEXT, NULL::TEXT, 0;
    RETURN;
  END IF;

  -- Clean the input: lowercase, trim, remove common junk
  cleaned_model := LOWER(TRIM(p_raw_model));
  -- Remove location suffixes like "in Roseville, California"
  cleaned_model := REGEXP_REPLACE(cleaned_model, '\s+in\s+[a-z]+.*$', '', 'i');
  -- Remove common noise words
  cleaned_model := REGEXP_REPLACE(cleaned_model, '\s+(truck|vehicle|car|for sale)$', '', 'i');
  -- Normalize spaces
  cleaned_model := REGEXP_REPLACE(cleaned_model, '\s+', ' ', 'g');
  bare_model := REGEXP_REPLACE(cleaned_model, '[^a-z0-9]', '', 'g');

  -- No LIMIT 1 below leaves a tie to the order rows are stored in. Equal matches go to the row whose own name is written
  -- in the text ("e350" is E-350, not Econoline; "custom" is a trim word, so it never counts as a name), then to the
  -- name whose alias is longest, then written first. Of several rows with one name: one whose generation has known years, one
  -- that claims no generation, one with a series. A generation with known years is given only to a car of those years; where
  -- an older one was still sold (through generation_wording_to), only if the text fits generation_wording.
  -- Try exact alias match first (sargable lower(make) when p_make has no LIKE wildcards)
  IF v_exact_make THEN
    SELECT cm.canonical_model, cm.canonical_series, CASE WHEN cm.generation_from IS NULL OR (p_year BETWEEN cm.generation_from AND cm.generation_to
      AND (cm.generation_wording_to IS NULL OR p_year > cm.generation_wording_to OR cleaned_model ~ cm.generation_wording)) THEN cm.generation END, 100
    INTO v_canonical_model, v_canonical_series, v_generation, v_confidence
    FROM canonical_models cm
    WHERE lower(cm.make) = lower(p_make)
      AND cleaned_model = ANY(cm.aliases)
      AND (p_year IS NULL OR ((cm.year_start <= p_year OR (v_repaired_rules AND cm.year_start IS NULL)) AND (cm.year_end IS NULL OR cm.year_end >= p_year)))
    ORDER BY (cm.canonical_model !~* '^custom$' AND position(regexp_replace(lower(cm.canonical_model), '[^a-z0-9]', '', 'g') IN bare_model) > 0) DESC,
             cm.year_start IS NULL, length(cm.canonical_model) DESC, coalesce(position(lower(cm.generation) IN bare_model) > 0, false) DESC, CASE WHEN cm.generation_from IS NOT NULL THEN 0 WHEN cm.generation IS NULL THEN 1 ELSE 2 END,
             cm.canonical_series IS NULL, cm.id
    LIMIT 1;
  ELSE
    SELECT cm.canonical_model, cm.canonical_series, CASE WHEN cm.generation_from IS NULL OR (p_year BETWEEN cm.generation_from AND cm.generation_to
      AND (cm.generation_wording_to IS NULL OR p_year > cm.generation_wording_to OR cleaned_model ~ cm.generation_wording)) THEN cm.generation END, 100
    INTO v_canonical_model, v_canonical_series, v_generation, v_confidence
    FROM canonical_models cm
    WHERE (cm.make ILIKE p_make OR p_make IS NULL)
      AND cleaned_model = ANY(cm.aliases)
      AND (p_year IS NULL OR ((cm.year_start <= p_year OR (v_repaired_rules AND cm.year_start IS NULL)) AND (cm.year_end IS NULL OR cm.year_end >= p_year)))
    ORDER BY (cm.canonical_model !~* '^custom$' AND position(regexp_replace(lower(cm.canonical_model), '[^a-z0-9]', '', 'g') IN bare_model) > 0) DESC,
             cm.year_start IS NULL, length(cm.canonical_model) DESC, coalesce(position(lower(cm.generation) IN bare_model) > 0, false) DESC, CASE WHEN cm.generation_from IS NOT NULL THEN 0 WHEN cm.generation IS NULL THEN 1 ELSE 2 END,
             cm.canonical_series IS NULL, cm.id
    LIMIT 1;
  END IF;

  IF v_canonical_model IS NOT NULL THEN
    RETURN QUERY SELECT v_canonical_model, v_canonical_series, v_generation, v_confidence;
    RETURN;
  END IF;

  -- Partial aliases are literal; adjacent digits cannot turn130 into1300 or911 into9110.
  -- Rank what actually matched, rather than an unrelated display-name length.
  IF v_exact_make THEN
    SELECT cm.canonical_model, cm.canonical_series, CASE WHEN cm.generation_from IS NULL OR (p_year BETWEEN cm.generation_from AND cm.generation_to
      AND (cm.generation_wording_to IS NULL OR p_year > cm.generation_wording_to OR cleaned_model ~ cm.generation_wording)) THEN cm.generation END, 75
    INTO v_canonical_model, v_canonical_series, v_generation, v_confidence
    FROM canonical_models cm
    CROSS JOIN LATERAL (
      SELECT max(length(alias)) AS alias_length,
        (array_agg(position(alias IN cleaned_model) ORDER BY length(alias) DESC, position(alias IN cleaned_model)))[1] AS alias_at
      FROM unnest(cm.aliases) alias
      WHERE (NOT v_repaired_rules AND cleaned_model LIKE '%' || alias || '%')
         OR (v_repaired_rules AND alias <> '' AND position(alias IN cleaned_model) > 0
           AND (left(alias,1) !~ '[0-9]' OR
                substr(cleaned_model,position(alias IN cleaned_model)-1,1) !~ '[0-9]')
           AND (right(alias,1) !~ '[0-9]' OR
                substr(cleaned_model,position(alias IN cleaned_model)+length(alias),1) !~ '[0-9]'))
    ) matched
    WHERE lower(cm.make) = lower(p_make)
      AND matched.alias_length IS NOT NULL
      AND (p_year IS NULL OR ((cm.year_start <= p_year OR (v_repaired_rules AND cm.year_start IS NULL)) AND (cm.year_end IS NULL OR cm.year_end >= p_year)))
    ORDER BY CASE WHEN v_repaired_rules THEN matched.alias_length ELSE length(cm.canonical_model) END DESC,
             length(cm.canonical_model) DESC,
             (cm.canonical_model !~* '^custom$' AND position(regexp_replace(lower(cm.canonical_model), '[^a-z0-9]', '', 'g') IN bare_model) > 0) DESC,
             max(matched.alias_length) OVER (PARTITION BY cm.canonical_model) DESC,
             min(matched.alias_at) OVER (PARTITION BY cm.canonical_model), coalesce(position(lower(cm.generation) IN bare_model) > 0, false) DESC, CASE WHEN cm.generation_from IS NOT NULL THEN 0 WHEN cm.generation IS NULL THEN 1 ELSE 2 END,
             cm.canonical_series IS NULL, cm.id
    LIMIT 1;
  ELSE
    SELECT cm.canonical_model, cm.canonical_series, CASE WHEN cm.generation_from IS NULL OR (p_year BETWEEN cm.generation_from AND cm.generation_to
      AND (cm.generation_wording_to IS NULL OR p_year > cm.generation_wording_to OR cleaned_model ~ cm.generation_wording)) THEN cm.generation END, 75
    INTO v_canonical_model, v_canonical_series, v_generation, v_confidence
    FROM canonical_models cm
    CROSS JOIN LATERAL (
      SELECT max(length(alias)) AS alias_length,
        (array_agg(position(alias IN cleaned_model) ORDER BY length(alias) DESC, position(alias IN cleaned_model)))[1] AS alias_at
      FROM unnest(cm.aliases) alias
      WHERE (NOT v_repaired_rules AND cleaned_model LIKE '%' || alias || '%')
         OR (v_repaired_rules AND alias <> '' AND position(alias IN cleaned_model) > 0
           AND (left(alias,1) !~ '[0-9]' OR
                substr(cleaned_model,position(alias IN cleaned_model)-1,1) !~ '[0-9]')
           AND (right(alias,1) !~ '[0-9]' OR
                substr(cleaned_model,position(alias IN cleaned_model)+length(alias),1) !~ '[0-9]'))
    ) matched
    WHERE (cm.make ILIKE p_make OR p_make IS NULL)
      AND matched.alias_length IS NOT NULL
      AND (p_year IS NULL OR ((cm.year_start <= p_year OR (v_repaired_rules AND cm.year_start IS NULL)) AND (cm.year_end IS NULL OR cm.year_end >= p_year)))
    ORDER BY CASE WHEN v_repaired_rules THEN matched.alias_length ELSE length(cm.canonical_model) END DESC,
             length(cm.canonical_model) DESC,
             (cm.canonical_model !~* '^custom$' AND position(regexp_replace(lower(cm.canonical_model), '[^a-z0-9]', '', 'g') IN bare_model) > 0) DESC,
             max(matched.alias_length) OVER (PARTITION BY cm.canonical_model) DESC,
             min(matched.alias_at) OVER (PARTITION BY cm.canonical_model), coalesce(position(lower(cm.generation) IN bare_model) > 0, false) DESC, CASE WHEN cm.generation_from IS NOT NULL THEN 0 WHEN cm.generation IS NULL THEN 1 ELSE 2 END,
             cm.canonical_series IS NULL, cm.id
    LIMIT 1;
  END IF;

  IF v_canonical_model IS NOT NULL THEN
    RETURN QUERY SELECT v_canonical_model, v_canonical_series, v_generation, v_confidence;
    RETURN;
  END IF;

  -- No match found
  RETURN QUERY SELECT NULL::TEXT, NULL::TEXT, NULL::TEXT, 0;
END;
$function$;

INSERT INTO public.canonical_model_alias_retirements (model_id, alias, word, basis, retired_by)
SELECT cm.id, x, w.word, w.basis, 'agent:model-name-tie-order'
  FROM (VALUES ('mercedes-benz', '540K', '36/220', 'the 6.8-litre S-type of 1926-1928, which has its own row (680S)'),
               ('jaguar', 'XK', 'xke', 'the E-Type, which has its own rows with this alias: https://en.wikipedia.org/wiki/Jaguar_E-Type')) w(make, model, word, basis)
  JOIN public.canonical_models cm ON lower(cm.make) = w.make AND cm.canonical_model = w.model
 CROSS JOIN LATERAL unnest(cm.aliases) x
 WHERE lower(btrim(x)) = w.word
   AND NOT EXISTS (SELECT 1 FROM public.canonical_model_alias_retirements p
                    WHERE p.model_id = cm.id AND lower(btrim(p.alias)) = w.word AND p.restored_at IS NULL);
UPDATE public.canonical_models SET aliases = array_remove(aliases, '36/220')
 WHERE lower(make) = 'mercedes-benz' AND canonical_model = '540K' AND '36/220' = ANY(aliases);
UPDATE public.canonical_models SET aliases = array_remove(aliases, 'xke')
 WHERE lower(make) = 'jaguar' AND canonical_model = 'XK' AND 'xke' = ANY(aliases);
COMMIT;

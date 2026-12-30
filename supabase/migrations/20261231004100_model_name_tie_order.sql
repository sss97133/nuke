-- normalize_vehicle_model: a tie never falls to the order catalogue rows are stored in.
--
-- WHY. Each lookup ends in LIMIT 1. The exact lookup had no ORDER BY, and the partial one stopped at alias and name length, so
-- equal matches returned whichever row was stored first: a K1500 came out C1500, a 300SL E-Class, an R100 R90S. Rewriting one
-- catalogue row with the same content could rename cars. On 105,287 cars of five makes (2026-12-30), two stored orders of one
-- catalogue gave 1,543 of them different names; with this order, none.
-- The order: the row whose own name is in the text, the longest alias, the alias written first. Then, between rows of one name,
-- one that claims no generation, one that states a series, id.
-- One alias leaves with it: 540K held "36/220", the 6.8-litre S-type of 1926-1928, which has a row of its own (680S).
-- Chevrolet and GMC keep the older matching rule. No vehicle is rewritten here; a name changes when its row is next saved.
-- Revert: supabase/sql/revert_20261231004100_model_name_tie_order.sql
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

-- The body below was made from production's (read 2026-12-30), which no migration carried. Stop if it has changed since.
DO $guard$
DECLARE live text := (SELECT md5(prosrc) FROM pg_proc WHERE oid = to_regprocedure('public.normalize_vehicle_model(text,text,integer)'));
BEGIN
  IF live IS NOT NULL AND live NOT IN ('ab9e3c2d0ed7a72a4ec80207a19475d1', 'bfeccf6898d0639a5455de53319f3253') THEN
    RAISE EXCEPTION 'normalize_vehicle_model is not the body this migration was made from: %', live;
  END IF;
END $guard$;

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
  -- name whose alias is longest, then written first. Of several rows with one name: one that claims no generation, then one
  -- that states a series.
  -- Try exact alias match first (sargable lower(make) when p_make has no LIKE wildcards)
  IF v_exact_make THEN
    SELECT cm.canonical_model, cm.canonical_series, cm.generation, 100
    INTO v_canonical_model, v_canonical_series, v_generation, v_confidence
    FROM canonical_models cm
    WHERE lower(cm.make) = lower(p_make)
      AND cleaned_model = ANY(cm.aliases)
      AND (p_year IS NULL OR ((cm.year_start <= p_year OR (v_repaired_rules AND cm.year_start IS NULL)) AND (cm.year_end IS NULL OR cm.year_end >= p_year)))
    ORDER BY (cm.canonical_model !~* '^custom$' AND position(regexp_replace(lower(cm.canonical_model), '[^a-z0-9]', '', 'g') IN bare_model) > 0) DESC,
             length(cm.canonical_model) DESC, cm.generation IS NOT NULL, cm.canonical_series IS NULL, cm.id
    LIMIT 1;
  ELSE
    SELECT cm.canonical_model, cm.canonical_series, cm.generation, 100
    INTO v_canonical_model, v_canonical_series, v_generation, v_confidence
    FROM canonical_models cm
    WHERE (cm.make ILIKE p_make OR p_make IS NULL)
      AND cleaned_model = ANY(cm.aliases)
      AND (p_year IS NULL OR ((cm.year_start <= p_year OR (v_repaired_rules AND cm.year_start IS NULL)) AND (cm.year_end IS NULL OR cm.year_end >= p_year)))
    ORDER BY (cm.canonical_model !~* '^custom$' AND position(regexp_replace(lower(cm.canonical_model), '[^a-z0-9]', '', 'g') IN bare_model) > 0) DESC,
             length(cm.canonical_model) DESC, cm.generation IS NOT NULL, cm.canonical_series IS NULL, cm.id
    LIMIT 1;
  END IF;

  IF v_canonical_model IS NOT NULL THEN
    RETURN QUERY SELECT v_canonical_model, v_canonical_series, v_generation, v_confidence;
    RETURN;
  END IF;

  -- Partial aliases are literal; adjacent digits cannot turn130 into1300 or911 into9110.
  -- Rank what actually matched, rather than an unrelated display-name length.
  IF v_exact_make THEN
    SELECT cm.canonical_model, cm.canonical_series, cm.generation, 75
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
             min(matched.alias_at) OVER (PARTITION BY cm.canonical_model), cm.generation IS NOT NULL, cm.canonical_series IS NULL, cm.id
    LIMIT 1;
  ELSE
    SELECT cm.canonical_model, cm.canonical_series, cm.generation, 75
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
             min(matched.alias_at) OVER (PARTITION BY cm.canonical_model), cm.generation IS NOT NULL, cm.canonical_series IS NULL, cm.id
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
SELECT cm.id, x, lower(btrim(x)), 'the 6.8-litre S-type of 1926-1928, which has its own row (680S)', 'agent:model-name-tie-order'
  FROM public.canonical_models cm CROSS JOIN LATERAL unnest(cm.aliases) x
 WHERE lower(cm.make) = 'mercedes-benz' AND cm.canonical_model = '540K' AND lower(btrim(x)) = '36/220'
   AND NOT EXISTS (SELECT 1 FROM public.canonical_model_alias_retirements p
                    WHERE p.model_id = cm.id AND lower(btrim(p.alias)) = '36/220' AND p.restored_at IS NULL);
UPDATE public.canonical_models SET aliases = array_remove(aliases, '36/220')
 WHERE lower(make) = 'mercedes-benz' AND canonical_model = '540K' AND '36/220' = ANY(aliases);
COMMIT;

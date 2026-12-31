-- normalize_vehicle_model: a Silverado or Sierra is named so in its own years, not C1500 or C2500.
--
-- WHY. The rows Silverado and Sierra had no start year, so for a car with a year they were read only when nothing else fit. C1500
-- (from 1947, no end) and C2500 fit every "1500" and "2500", so a 2024 Silverado 1500 became a C1500, a name Chevrolet had
-- dropped, and every save writes it.
-- THE YEARS. Read from name_from, which 20261231004200 filled from model_year_rules with its citation: Silverado 1999, Sierra 1988.
-- Silverado HD and Sierra HD (2001), Silverado LD and Sierra Limited (2019) get theirs too, so the narrower name keeps winning.
-- THE OLD BODY sold beside the new one until 2000, and VIN decoders write C1500 to this day. yields_to: a text that itself says C or K
-- 1500 (Chevrolet also 2500) is not a Silverado or Sierra to this function; the C/K row names it in every year. A one-ton code does
-- not count from 1999: C3500 ends in 1998 and K3500 has no row, so yielding would leave the truck with no name. "Sierra Classic" is
-- a trim on a 1988 Jimmy.
-- SIERRA'S ALIASES that do not say Sierra are retired: "denali" is also a Yukon, Envoy, Acadia, Terrain and Canyon, and "2500" and
-- "3500" also a Savana and Vandura. Undated, the row never got to use them.
-- No stored car changes here; the next save of one does.
-- Revert: supabase/sql/revert_20261231004400_silverado_sierra_first_year.sql
BEGIN;
SET LOCAL statement_timeout = '30s';
-- ADD COLUMN waits for every open write on vehicles (its name trigger reads this table). One such write ran 10.7 s on
-- 2026-12-31 and stopped 20261231004200 at 5 s.
SET LOCAL lock_timeout = '15s';

DO $guard$
DECLARE live text := (SELECT md5(prosrc) FROM pg_proc WHERE oid = to_regprocedure('public.normalize_vehicle_model(text,text,integer)'));
BEGIN
  IF live IS DISTINCT FROM '501c6a221a8c2d1ce40a438d4cfe3450' AND live IS DISTINCT FROM '5de57bbf5ac126d0747d0187a24a992d' THEN
    RAISE EXCEPTION 'normalize_vehicle_model is not the body of 20261231004200: %', live;
  END IF;
END $guard$;

ALTER TABLE public.canonical_models ADD COLUMN IF NOT EXISTS yields_to text;
COMMENT ON COLUMN public.canonical_models.yields_to IS 'Regular expression on the lower-case model text. normalize_vehicle_model does not give this row''s name to a text that fits it: the text states another name itself.';

INSERT INTO public.canonical_model_alias_retirements (model_id, alias, word, basis, retired_by)
SELECT cm.id, x, lower(btrim(x)), CASE WHEN x LIKE 'denali%' THEN 'a trim that Yukon, Envoy, Acadia, Terrain and Canyon carry too'
       ELSE 'a weight class that Savana and Vandura carry too' END, 'agent:silverado-sierra-first-year'
  FROM public.canonical_models cm CROSS JOIN LATERAL unnest(cm.aliases) x
 WHERE cm.make = 'GMC' AND cm.canonical_model = 'Sierra' AND lower(x) !~ 'sierra'
   AND NOT EXISTS (SELECT 1 FROM public.canonical_model_alias_retirements p
                    WHERE p.model_id = cm.id AND lower(btrim(p.alias)) = lower(btrim(x)) AND p.restored_at IS NULL);
UPDATE public.canonical_models cm SET aliases = ARRAY(SELECT x FROM unnest(cm.aliases) x WHERE lower(x) ~ 'sierra')
 WHERE cm.make = 'GMC' AND cm.canonical_model = 'Sierra' AND EXISTS (SELECT 1 FROM unnest(cm.aliases) x WHERE lower(x) !~ 'sierra');

UPDATE public.canonical_models SET name_from = v.y, name_source = v.src
  FROM (VALUES ('Chevrolet', 'Silverado HD', 2001, 'https://en.wikipedia.org/wiki/Chevrolet_Silverado_(first_generation) (read 2026-12-31, secondary): "with the new GMT800 Silverado/Sierra HD (Heavy Duty) released in model year 2001"'),
               ('GMC', 'Sierra HD', 2001, 'https://en.wikipedia.org/wiki/Chevrolet_Silverado_(first_generation) (read 2026-12-31, secondary): "with the new GMT800 Silverado/Sierra HD (Heavy Duty) released in model year 2001"'),
               ('Chevrolet', 'Silverado LD', 2019, 'https://en.wikipedia.org/wiki/GMC_Sierra (read 2026-12-31, secondary): "Sierra Limited (2019)" and "2019 (1500 LD)"'),
               ('GMC', 'Sierra Limited', 2019, 'https://en.wikipedia.org/wiki/GMC_Sierra (read 2026-12-31, secondary): "Sierra Limited (2019)" and "2019 (1500 LD)"')) v(mk, mo, y, src)
 WHERE make = v.mk AND canonical_model = v.mo AND year_start IS NULL AND name_from IS NULL;
UPDATE public.canonical_models SET year_start = name_from
 WHERE (make, canonical_model) IN (('Chevrolet', 'Silverado'), ('GMC', 'Sierra'), ('Chevrolet', 'Silverado HD'), ('GMC', 'Sierra HD'),
                                   ('Chevrolet', 'Silverado LD'), ('GMC', 'Sierra Limited'))
   AND year_start IS NULL AND name_from IS NOT NULL;
UPDATE public.canonical_models SET yields_to = v.re
  FROM (VALUES ('Chevrolet', 'Silverado', '(^|[^a-z0-9])[ck][ -]?(10|15|20|25)(00)?(hd)?($|[^a-z0-9])'),
               ('GMC', 'Sierra', '(^|[^a-z0-9])[ck][ -]?(10|15)(00)?($|[^a-z0-9])|jimmy')) v(mk, mo, re)
 WHERE make = v.mk AND canonical_model = v.mo AND yields_to IS DISTINCT FROM v.re;
DO $years$
BEGIN
  IF (SELECT count(*) FROM public.canonical_models WHERE yields_to IS NOT NULL AND (make, canonical_model, year_start) IN (('Chevrolet', 'Silverado', 1999), ('GMC', 'Sierra', 1988))) <> 2 THEN
    RAISE EXCEPTION 'Silverado 1999 and Sierra 1988 must be the two dated rows that yield';
  END IF;
END $years$;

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
      AND (cm.yields_to IS NULL OR cleaned_model !~ cm.yields_to)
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
      AND (cm.yields_to IS NULL OR cleaned_model !~ cm.yields_to)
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
      AND (cm.yields_to IS NULL OR cleaned_model !~ cm.yields_to)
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
      AND (cm.yields_to IS NULL OR cleaned_model !~ cm.yields_to)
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

  -- Chevrolet and GMC rows with no year_start are skipped above. No year_start means the years are unknown, not that the
  -- car is outside them, so those rows are read here, once no row with a stated start fits. Their years cannot be checked,
  -- so they answer only to an alias that carries their own name, as whole words, and from name_from when that is known.
  -- A name that is only a number or a code ("3500", "C4") says too little without one. "Pickup" is also a body, so it comes last. Two different names that match equally well give no name.
  IF p_year IS NOT NULL AND lower(p_make) IN ('chevrolet','gmc') THEN
    WITH hit AS (
      SELECT cm.canonical_model AS m, cm.canonical_series AS s, cm.id, matched.whole,
        CASE WHEN p_year BETWEEN cm.generation_from AND cm.generation_to THEN cm.generation END AS g,
        rank() OVER (ORDER BY matched.whole DESC, cm.canonical_model ~* '^pickup$', length(cm.canonical_model) DESC, matched.alias_length DESC) AS place
      FROM canonical_models cm
      CROSS JOIN LATERAL (
        SELECT max(length(alias)) AS alias_length, bool_or(alias = cleaned_model) AS whole FROM unnest(cm.aliases) alias
        WHERE alias <> '' AND position(alias IN cleaned_model) > 0
          AND position(regexp_replace(lower(cm.canonical_model), '[^a-z0-9]', '', 'g') IN regexp_replace(alias, '[^a-z0-9]', '', 'g')) > 0
          AND cleaned_model ~ ('(?<![a-z0-9])' || regexp_replace(alias, '([^a-z0-9 ])', '\\\1', 'g') || '(?![a-z0-9])')
      ) matched
      WHERE lower(cm.make) = lower(p_make) AND cm.year_start IS NULL AND matched.alias_length IS NOT NULL
        AND (cm.year_end IS NULL OR cm.year_end >= p_year) AND CASE WHEN cm.name_from IS NULL THEN cm.canonical_model !~* '^[a-z]?[0-9][0-9a-z/]*$' ELSE cm.name_from <= p_year END
    )
    SELECT min(m), (array_agg(s ORDER BY s IS NULL, id))[1], (array_agg(g ORDER BY g IS NULL, id))[1], CASE WHEN bool_or(whole) THEN 100 ELSE 75 END
    INTO v_canonical_model, v_canonical_series, v_generation, v_confidence
    FROM hit WHERE place = 1 HAVING count(DISTINCT m) = 1;
    IF v_canonical_model IS NOT NULL THEN
      RETURN QUERY SELECT v_canonical_model, v_canonical_series, v_generation, v_confidence;
      RETURN;
    END IF;
  END IF;

  -- No match found
  RETURN QUERY SELECT NULL::TEXT, NULL::TEXT, NULL::TEXT, 0;
END;
$function$;
COMMIT;

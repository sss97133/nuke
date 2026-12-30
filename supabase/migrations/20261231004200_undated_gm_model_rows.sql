-- normalize_vehicle_model: a Chevrolet or GMC catalogue row with no start year may name a car.
--
-- WHY. For these two makes a row was read only when year_start <= the car's year, and a missing year_start fails that test. 213 of
-- their 273 rows have none, so a 1964 Corvair and a 1957 Bel Air matched nothing. Every other make already reads such rows.
-- A missing year means the years are unknown, not that the car is outside them.
-- THE RULE. Nothing changes for a car that has a name today: a row with a stated start that fits still wins. Only when none does
-- are the rows without one read. Their years cannot be checked, so the name must be in the text: an alias counts if it carries
-- the row's own name, as whole words ("3500" does not make a truck a Sierra, "topkick" a Pickup, "10bolt" a Bolt). Two
-- different names that match equally well give no name, as today.
-- FIRST YEARS. model_year_rules says, with its source, that Silverado and Sierra were trims before 1999 and 1988. The rows get
-- that year as name_from. Chevrolet 3500 and 3500HD get 1988 from vehicle_decode_rules: until then Chevrolet's one-tons were
-- C30 and K30 (model_year_rules). A name that is only a number or a code is read only when it has a name_from, so "4500" names
-- nothing yet and a 1985 "c4", a Corvette, is no C4 truck. It is not year_start: that would also bring them into the older search, where they replace names.
-- THE HELD GM RULE STAYS HELD: Chevrolet and GMC keep the older matching (v_repaired_rules stays false for them).
-- TWO CARS WITHOUT A ROW. Nissan Pao was an alias of GT-R and of Figaro, Toyota Mega Cruiser of both Land Cruiser rows. Each gets
-- its own row with cited years, and those four aliases are retired.
-- Goes after 20261231004100. No vehicle is rewritten here; a name changes when its row is next saved.
-- Revert: supabase/sql/revert_20261231004200_undated_gm_model_rows.sql
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

-- The body below is 20261231004100's with one block added before "No match found". Stop on any other body.
DO $guard$
DECLARE live text := (SELECT md5(prosrc) FROM pg_proc WHERE oid = to_regprocedure('public.normalize_vehicle_model(text,text,integer)'));
BEGIN
  IF live IS DISTINCT FROM 'ccb9ca197de583b47eb74b908dc44bf0' AND live IS DISTINCT FROM '501c6a221a8c2d1ce40a438d4cfe3450' THEN
    RAISE EXCEPTION 'normalize_vehicle_model is not the body of 20261231004100: %', live;
  END IF;
END $guard$;

ALTER TABLE public.canonical_models
  ADD COLUMN IF NOT EXISTS name_from integer,
  ADD COLUMN IF NOT EXISTS name_source text;
COMMENT ON COLUMN public.canonical_models.name_from IS 'First model year the name was a model and not a trim, for a row with no year_start. NULL: not known. normalize_vehicle_model gives the name to no earlier car.';
COMMENT ON COLUMN public.canonical_models.name_source IS 'Where name_from was read: the citation of the model_year_rules or vehicle_decode_rules row, or the page itself.';
ALTER TABLE public.canonical_models DROP CONSTRAINT IF EXISTS canonical_models_name_from_cited;
ALTER TABLE public.canonical_models ADD CONSTRAINT canonical_models_name_from_cited CHECK ((name_from IS NULL) = (name_source IS NULL));

UPDATE public.canonical_models cm
   SET name_from = coalesce(r.model_line_from, r.year_start), name_source = r.citation
  FROM public.model_year_rules r
 WHERE lower(cm.make) IN ('chevrolet', 'gmc') AND cm.year_start IS NULL
   AND lower(r.make) = lower(cm.make) AND lower(r.model) = lower(cm.canonical_model) AND r.citation IS NOT NULL
   AND (cm.name_from, cm.name_source) IS DISTINCT FROM (coalesce(r.model_line_from, r.year_start), r.citation);
UPDATE public.canonical_models SET name_from = 1949, year_end = 1952,
       name_source = 'https://en.wikipedia.org/wiki/Chevrolet_Deluxe (read 2026-12-30, secondary): "In 1949, the Chevrolet lineup got its first postwar restyling." and "the new Styleline, a 3-box notchback" and "1952, the final year for this style"'
 WHERE make = 'Chevrolet' AND canonical_model = 'Styleline' AND year_start IS NULL AND name_from IS NULL;
UPDATE public.canonical_models cm SET name_from = r.year_min, name_source = r.citation_url
  FROM (SELECT DISTINCT ON (year_min) year_min, citation_url FROM public.vehicle_decode_rules
         WHERE rule_key = 'model_group_member' AND code = 'gm_ck_gmt400' AND make = 'Chevrolet' AND superseded_at IS NULL
           AND qualifiers ->> 'name_pattern' ~ '[|]3500' ORDER BY year_min LIMIT 1) r
 WHERE cm.make = 'Chevrolet' AND cm.canonical_model IN ('3500', '3500HD') AND cm.year_start IS NULL
   AND (cm.name_from, cm.name_source) IS DISTINCT FROM (r.year_min, r.citation_url);
DO $years$
BEGIN
  IF EXISTS (SELECT 1 FROM public.canonical_models WHERE year_start IS NULL AND name_from IS NULL
              AND (lower(make), canonical_model) IN (('chevrolet', 'Silverado'), ('gmc', 'Sierra'), ('chevrolet', '3500'), ('chevrolet', '3500HD'))) THEN
    RAISE EXCEPTION 'Silverado, Sierra, 3500 or 3500HD found no cited first year';
  END IF;
END $years$;

-- Retire first: the name collision guard refuses a row whose name is another row's alias.
WITH w(make, word, basis) AS (VALUES
  ('nissan', 'pao', 'the Nissan Pao, a model of its own: https://en.wikipedia.org/wiki/Nissan_Pao'),
  ('toyota', 'mega cruiser', 'the Toyota Mega Cruiser, not a Land Cruiser: https://en.wikipedia.org/wiki/Toyota_Mega_Cruiser'))
INSERT INTO public.canonical_model_alias_retirements (model_id, alias, word, basis, retired_by)
SELECT cm.id, x, w.word, w.basis, 'agent:undated-gm-model-rows'
  FROM w JOIN public.canonical_models cm ON lower(cm.make) = w.make AND lower(cm.canonical_model) <> w.word
 CROSS JOIN LATERAL unnest(cm.aliases) x
 WHERE lower(btrim(x)) = w.word
   AND NOT EXISTS (SELECT 1 FROM public.canonical_model_alias_retirements p
                    WHERE p.model_id = cm.id AND lower(btrim(p.alias)) = w.word AND p.restored_at IS NULL);
UPDATE public.canonical_models SET aliases = array_remove(aliases, 'pao')
 WHERE lower(make) = 'nissan' AND canonical_model <> 'Pao' AND 'pao' = ANY(aliases);
UPDATE public.canonical_models SET aliases = array_remove(aliases, 'mega cruiser')
 WHERE lower(make) = 'toyota' AND canonical_model <> 'Mega Cruiser' AND 'mega cruiser' = ANY(aliases);
INSERT INTO public.canonical_models (make, canonical_model, year_start, year_end, aliases, notes)
SELECT v.* FROM (VALUES
  ('Nissan', 'Pao', 1989, 1991, ARRAY['pao'],
   'https://en.wikipedia.org/wiki/Nissan_Pao (read 2026-12-30, secondary): "manufactured by Nissan for model years 1989–1991"'),
  ('Toyota', 'Mega Cruiser', 1995, 2002, ARRAY['mega cruiser'],
   'https://en.wikipedia.org/wiki/Toyota_Mega_Cruiser (read 2026-12-30, secondary): "Production began in late 1995"; "sales officially ended in 2002"')
) v(make, canonical_model, year_start, year_end, aliases, notes)
 WHERE NOT EXISTS (SELECT 1 FROM public.canonical_models c WHERE lower(c.make) = lower(v.make) AND lower(c.canonical_model) = lower(v.canonical_model));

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

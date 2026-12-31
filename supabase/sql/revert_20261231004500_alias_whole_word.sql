-- Reverts 20261231004500_alias_whole_word.sql: the body of 20261231004400, the added aliases and the 500K row out, the retired aliases back.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';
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

DELETE FROM public.canonical_models WHERE (make, canonical_model, year_start) IN (('Mercedes-Benz', '500K', 1934));
UPDATE public.canonical_models cm SET aliases = ARRAY(SELECT x FROM unnest(cm.aliases) x WHERE NOT x = ANY(v.more))
  FROM (VALUES
  ('bbb87858-cab0-4a54-8e1c-0c7f7476c9d3'::uuid, ARRAY['duettos']) /* Alfa Romeo Spider */,
  ('9fbd8d74-2aba-4849-b7e2-03e092be0bbf'::uuid, ARRAY['amv8']) /* Aston Martin V8 */,
  ('c775a2ad-439c-4391-8897-b8cad8a6cf4f'::uuid, ARRAY['ttrs']) /* Audi TT */,
  ('00000000-0000-4000-f000-000000000177'::uuid, ARRAY['650cic']) /* BMW 6 Series */,
  ('023c138f-2f9e-4023-a3c3-bbdc2e1c0b43'::uuid, ARRAY['ck 10', 'ck-10']) /* CHEVROLET K10 */,
  ('fd8e9087-23c3-49f7-8ef8-67d56b3317be'::uuid, ARRAY['ck1500', 'ck 1500', 'ck-1500']) /* CHEVROLET K1500 */,
  ('efb1f66b-f48e-467d-adb7-9901d1922f3b'::uuid, ARRAY['ck 20', 'ck-20']) /* CHEVROLET K20 */,
  ('6ba2c53b-4a05-49fd-9404-d0e8050121ed'::uuid, ARRAY['ck 30', 'ck-30']) /* CHEVROLET K30 */,
  ('8448e775-15cf-43e2-a93a-8b754ddcd0d0'::uuid, ARRAY['surburban', 'suburan', 'sububan', 'subrban', 'superburban']) /* CHEVROLET Suburban */,
  ('b517a0fa-b9af-4280-b12d-818bea50e193'::uuid, ARRAY['eldordo', 'eldoardo', 'eldorad']) /* Cadillac Eldorado */,
  ('00000000-0000-4000-f000-000000000010'::uuid, ARRAY['town country']) /* Chrysler Town & Country */,
  ('3d0dc720-4800-4fb7-9cec-ea0c7f8b59fd'::uuid, ARRAY['dw150']) /* Dodge W-Series */,
  ('00000000-0000-4000-f000-000000000587'::uuid, ARRAY['sm-ta']) /* Farmall Super M */,
  ('b06cf80c-d08e-4b44-a190-174d373cf130'::uuid, ARRAY['ecoline 150']) /* Ford E-150 */,
  ('608fe28b-05f5-49a4-baef-3f5dcc755136'::uuid, ARRAY['ecoline 250']) /* Ford E-250 */,
  ('0599e6d3-e5f1-44af-ae3b-71cbcbd1f1f1'::uuid, ARRAY['ecoline 350']) /* Ford E-350 */,
  ('d21850ce-09c0-4144-853f-5e3b528bd0cc'::uuid, ARRAY['f150 lariate']) /* Ford F-150 */,
  ('00000000-0000-4000-f000-000000000126'::uuid, ARRAY['electra', 'flt', 'flhs', 'flstci', 'flstni', 'flhtcutg', 'fle', 'flstsi', 'flhri', 'fltri', 'flstsci', 'flhrc', 'flstsc', 'flhtkl', 'flhpi', 'flhc', 'flhb', 'flhf', 'flhtgi', 'flhtcuse', 'flhtcuse3', 'flstfb', 'flstse', 'fltrxs', 'flhrp', 'flfbs']) /* Harley-Davidson FL */,
  ('832bb174-9d27-40ca-b545-490646bd3639'::uuid, ARRAY['crvexl']) /* Honda CR-V */,
  ('d9bf46ef-567b-448d-9632-20a05b56a43e'::uuid, ARRAY['xj-sc']) /* Jaguar XJ */,
  ('45f12c34-bc92-48e3-ac5b-293b0b29f104'::uuid, ARRAY['xks', 'xksc']) /* Jaguar XK */,
  ('00000000-0000-4000-f000-000000000201'::uuid, ARRAY['intercepter']) /* Jensen Interceptor */,
  ('00000000-0000-4000-f000-000000000745'::uuid, ARRAY['bn', 'bnh']) /* John Deere Model B */,
  ('5ff46a4a-e82d-4bca-be2e-c79765f4d028'::uuid, ARRAY['rangerover']) /* Land Rover Range Rover */,
  ('00000000-0000-4000-f000-000000000159'::uuid, ARRAY['series', 'iia', 'iii', 'ries i']) /* Land Rover Series */,
  ('83452072-15f7-471d-938e-b98ad9755ae9'::uuid, ARRAY['rxh']) /* Lexus RX */,
  ('054e8e83-5c08-4ab5-9b30-e7f657b053de'::uuid, ARRAY['mk iii']) /* Lincoln Continental */,
  ('23b3e06f-6bf3-4bdb-9ad6-e77608aff99b'::uuid, ARRAY['lse']) /* Lincoln LS */,
  ('d725c07b-0be0-4f00-bdb6-c8fe05bc2b77'::uuid, ARRAY['mgtd']) /* MG TD */,
  ('947b10e0-2c3c-422a-8636-d8e5ffe1a72e'::uuid, ARRAY['300 diesel']) /* Mercedes-Benz 300D */,
  ('7b43a268-0f28-47b9-aeb1-8573b231b994'::uuid, ARRAY['gtr rwd', 'gts amg']) /* Mercedes-Benz AMG GT */,
  ('e011d88f-3e38-4a14-a94c-34b0ad7bed06'::uuid, ARRAY['240 diesel', '300cdt', '300tdt']) /* Mercedes-Benz E-Class */,
  ('cb06a7fd-48b4-46a5-9f41-efaf9f2d974f'::uuid, ARRAY['ge280', 'ge300', 'ge500']) /* Mercedes-Benz G-Class */,
  ('48da78ba-2925-481d-9d2c-93193f86108d'::uuid, ARRAY['220 seb', '220 sec', '220sec', '350sel', '300sd', '380 se', '400 se']) /* Mercedes-Benz S-Class */,
  ('096b4744-499c-40d6-8c17-a7b4064f66c4'::uuid, ARRAY['190slr', '190 slr', '500slr']) /* Mercedes-Benz SL */,
  ('00000000-0000-4000-f000-000000000211'::uuid, ARRAY['grandmarquis', 'marquise']) /* Mercury Grand Marquis */,
  ('00000000-0000-4000-f000-000000000153'::uuid, ARRAY['metropoolitan', 'metropolitain', 'metropolain', 'metroplitan', 'metrololitan', 'metropolitian', 'metropoltan', 'metropolotan']) /* Nash Metropolitan */,
  ('9f887774-a443-434e-90eb-dbb2eef646ad'::uuid, ARRAY['300 zxt']) /* Nissan 300ZX */,
  ('00000000-0000-4000-f000-000000000306'::uuid, ARRAY['gts']) /* Opel GT */,
  ('20aec13b-a7d4-46f9-a6c5-da6e37860b69'::uuid, ARRAY['baracuda', 'baraccuda', 'barrucuda', 'barricuda', 'hemicuda']) /* Plymouth Barracuda */,
  ('00000000-0000-4000-f000-000000000143'::uuid, ARRAY['starlitecoupe']) /* Studebaker Commander */,
  ('00000000-0000-4000-f000-000000000218'::uuid, ARRAY['gsxrr']) /* Suzuki GSX-R */,
  ('aabfc39b-89ad-4fb1-a083-962ca33384ca'::uuid, ARRAY['gsx1300rx']) /* Suzuki Hayabusa */,
  ('00bf0d38-ac0e-48f4-a993-1135dbc4bbdb'::uuid, ARRAY['extracab']) /* Toyota Pickup */,
  ('6a7413ab-4104-4526-9141-c239f12fa0e2'::uuid, ARRAY['eurovan campervan']) /* Volkswagen EuroVan */,
  ('90881a01-bb43-44a1-86fb-b7ade0862a9f'::uuid, ARRAY['campervan']) /* Volkswagen Type 2 */,
  ('00000000-0000-4000-f000-000000000845'::uuid, ARRAY['gvx']) /* Yugo GV */
  ) v(id, more)
 WHERE cm.id = v.id AND v.more && cm.aliases;
UPDATE public.canonical_model_alias_retirements
   SET restored_at = now(), restored_by = 'agent:alias-whole-word', restore_basis = 'revert of 20261231004500_alias_whole_word'
 WHERE retired_by = 'agent:alias-whole-word' AND restored_at IS NULL;
UPDATE public.canonical_models cm SET aliases = cm.aliases || p.a
  FROM (SELECT model_id, array_agg(DISTINCT alias) a FROM public.canonical_model_alias_retirements WHERE retired_by = 'agent:alias-whole-word' GROUP BY 1) p
 WHERE p.model_id = cm.id AND NOT p.a <@ cm.aliases;
COMMIT;

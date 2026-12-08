-- Rollback for 20261208144000_search_vehicles_fts_relevance_bounded.sql: restores search_vehicles_fts as applied by
-- 20261201213000_vehicle_identity_candidates_v1.sql (prosrc md5 627393015df64f0300d233cc00229974).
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

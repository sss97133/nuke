-- search_vehicles_within, third version: when the words name a car, cars of that name come before cars whose text only
-- mentions it.
--
-- Cause (signed out, 2026-12-21): "Porsche 911 1970-1979" answered a 1971 Volkswagen bus first, and 16 of its first 101
-- cars were other makes; "mustang 1965-1968" 19, "Ford before 1980" 18. The function matched the words anywhere in
-- search_vector, descriptions included, and ordered only by ask, then sale, then id.
--
-- Change: when every word is in a make_model_profiles make and model (521 rows), each of the three parts (live asks,
-- recorded sales, the rest) is read first for cars whose year, make, model or trim carry every word, then for the others.
-- Order inside a part, the limits and the public gate are unchanged. Words that name no profiled car ("barn find",
-- "numbers matching") are answered exactly as before: reading every match to rank a name first took 10 s there.
--
-- Measured on production, read-only, alternating with the second version (first 101 rows, other makes in them):
--   Porsche 911 1970-1979  1.6 s, 16  ->  1.6-1.7 s, 0
--   mustang 1965-1968      1.4 s, 19  ->  1.4 s, 5 (Ford: Mustang is the model)
--   Ford, before 1980      1.3 s, 18  ->  1.3-1.6 s, 2
--   Chevrolet 1960-1979    1.3 s, 1   ->  1.3 s, 0
--
-- Replaces the body of one function; signature, grants and settings are kept. Reads public.vehicles and
-- public.make_model_profiles; writes nothing.

SET LOCAL lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.search_vehicles_within(
  p_words text,
  p_price_min numeric DEFAULT NULL,
  p_price_max numeric DEFAULT NULL,
  p_year_min integer DEFAULT NULL,
  p_year_max integer DEFAULT NULL,
  p_limit integer DEFAULT 100,
  p_offset integer DEFAULT 0
) RETURNS TABLE (vehicle_id uuid)
LANGUAGE plpgsql STABLE SECURITY INVOKER
SET search_path = pg_catalog, public
-- The halves come back in order only when one process reads them.
SET max_parallel_workers_per_gather = 0
AS $fn$
DECLARE
  v_words tsquery := plainto_tsquery('english', coalesce(p_words, ''));
  -- The words name a make or model Nuke profiles ("Porsche 911", "mustang"), not a phrase ("barn find").
  v_named boolean := EXISTS (SELECT FROM public.make_model_profiles p
    WHERE to_tsvector('english', p.canonical_make || ' ' || p.canonical_model) @@ v_words);
  v_min numeric := greatest(coalesce(p_price_min, 1), 1);
  v_max numeric := least(coalesce(p_price_max, 2147483647), 2147483647);
BEGIN
  IF numnode(v_words) = 0 OR v_min > v_max THEN RETURN; END IF;
  -- EXECUTE, so each call is planned for its own words and limits.
  -- When the words name a car, parts 1-3 hold the cars whose own year, make, model or trim carry every word, and parts
  -- 4-6 the cars whose text only mentions them. Each test sits outside its part (OFFSET 0), so the part keeps the plan it
  -- had: inside, its low estimate turned ordered index reads into full scans ("Chevrolet 1960-1979" timed out at 10 s).
  RETURN QUERY EXECUTE $q$
    SELECT z.id FROM (
      (SELECT p.id FROM (SELECT v.id, to_tsvector('english', v.year::text || ' ' || v.make || ' ' || v.model || ' ' || coalesce(v.trim, '')) @@ $1 AS named FROM public.vehicles v
        WHERE v.is_for_sale IS TRUE AND v.asking_price IS NOT NULL AND v.asking_price > 0
          AND v.asking_price BETWEEN $2 AND $3
          AND (v.sale_price IS NULL OR v.sale_price = 0)
          AND (v.current_value IS NULL OR v.current_value = 0 OR v.current_value BETWEEN $2 AND $3)
          AND v.is_public AND v.deleted_at IS NULL AND (v.listing_kind IS NULL OR v.listing_kind <> 'non_vehicle_item')
          AND v.make IS NOT NULL AND v.model IS NOT NULL AND v.year BETWEEN $4 AND $5
          AND v.search_vector @@ $1
        ORDER BY v.listing_updated_at DESC NULLS LAST
        OFFSET 0) p WHERE $9 IS NOT TRUE OR p.named)
      UNION ALL
      (SELECT p.id FROM (SELECT v.id, to_tsvector('english', v.year::text || ' ' || v.make || ' ' || v.model || ' ' || coalesce(v.trim, '')) @@ $1 AS named FROM public.vehicles v
        WHERE v.sale_price BETWEEN $2::integer AND $3::integer
          AND v.is_public AND v.deleted_at IS NULL AND (v.listing_kind IS NULL OR v.listing_kind <> 'non_vehicle_item')
          AND v.make IS NOT NULL AND v.model IS NOT NULL AND v.year BETWEEN $4 AND $5
          AND v.search_vector @@ $1
        ORDER BY v.sale_price DESC NULLS LAST
        OFFSET 0) p WHERE $9 IS NOT TRUE OR p.named)
      UNION ALL
      (SELECT p.id FROM (SELECT v.id, to_tsvector('english', v.year::text || ' ' || v.make || ' ' || v.model || ' ' || coalesce(v.trim, '')) @@ $1 AS named FROM public.vehicles v
        WHERE $8 AND coalesce(v.sale_price, 0) < 1
          AND (v.is_for_sale IS TRUE AND v.asking_price > 0 AND v.asking_price BETWEEN $2 AND $3
            AND (v.current_value IS NULL OR v.current_value = 0 OR v.current_value BETWEEN $2 AND $3)
            AND (v.sale_price IS NULL OR v.sale_price = 0)) IS NOT TRUE
          AND v.is_public AND v.deleted_at IS NULL AND (v.listing_kind IS NULL OR v.listing_kind <> 'non_vehicle_item')
          AND v.make IS NOT NULL AND v.model IS NOT NULL AND v.year BETWEEN $4 AND $5
          AND v.search_vector @@ $1
        ORDER BY v.id
        OFFSET 0) p WHERE $9 IS NOT TRUE OR p.named)
      UNION ALL
      (SELECT p.id FROM (SELECT v.id, to_tsvector('english', v.year::text || ' ' || v.make || ' ' || v.model || ' ' || coalesce(v.trim, '')) @@ $1 AS named FROM public.vehicles v
        WHERE v.is_for_sale IS TRUE AND v.asking_price IS NOT NULL AND v.asking_price > 0
          AND v.asking_price BETWEEN $2 AND $3
          AND (v.sale_price IS NULL OR v.sale_price = 0)
          AND (v.current_value IS NULL OR v.current_value = 0 OR v.current_value BETWEEN $2 AND $3)
          AND v.is_public AND v.deleted_at IS NULL AND (v.listing_kind IS NULL OR v.listing_kind <> 'non_vehicle_item')
          AND v.make IS NOT NULL AND v.model IS NOT NULL AND v.year BETWEEN $4 AND $5
          AND v.search_vector @@ $1
        ORDER BY v.listing_updated_at DESC NULLS LAST
        OFFSET 0) p WHERE $9 IS TRUE AND NOT p.named)
      UNION ALL
      (SELECT p.id FROM (SELECT v.id, to_tsvector('english', v.year::text || ' ' || v.make || ' ' || v.model || ' ' || coalesce(v.trim, '')) @@ $1 AS named FROM public.vehicles v
        WHERE v.sale_price BETWEEN $2::integer AND $3::integer
          AND v.is_public AND v.deleted_at IS NULL AND (v.listing_kind IS NULL OR v.listing_kind <> 'non_vehicle_item')
          AND v.make IS NOT NULL AND v.model IS NOT NULL AND v.year BETWEEN $4 AND $5
          AND v.search_vector @@ $1
        ORDER BY v.sale_price DESC NULLS LAST
        OFFSET 0) p WHERE $9 IS TRUE AND NOT p.named)
      UNION ALL
      (SELECT p.id FROM (SELECT v.id, to_tsvector('english', v.year::text || ' ' || v.make || ' ' || v.model || ' ' || coalesce(v.trim, '')) @@ $1 AS named FROM public.vehicles v
        WHERE $8 AND coalesce(v.sale_price, 0) < 1
          AND (v.is_for_sale IS TRUE AND v.asking_price > 0 AND v.asking_price BETWEEN $2 AND $3
            AND (v.current_value IS NULL OR v.current_value = 0 OR v.current_value BETWEEN $2 AND $3)
            AND (v.sale_price IS NULL OR v.sale_price = 0)) IS NOT TRUE
          AND v.is_public AND v.deleted_at IS NULL AND (v.listing_kind IS NULL OR v.listing_kind <> 'non_vehicle_item')
          AND v.make IS NOT NULL AND v.model IS NOT NULL AND v.year BETWEEN $4 AND $5
          AND v.search_vector @@ $1
        ORDER BY v.id
        OFFSET 0) p WHERE $9 IS TRUE AND NOT p.named)
    ) z LIMIT $6 OFFSET $7
  $q$ USING v_words, v_min, v_max, coalesce(p_year_min, 0), coalesce(p_year_max, 9999),
    least(greatest(coalesce(p_limit, 100), 1), 201), least(greatest(coalesce(p_offset, 0), 0), 10000),
    p_price_min IS NULL AND p_price_max IS NULL, v_named;
END
$fn$;

COMMENT ON FUNCTION public.search_vehicles_within(text, numeric, numeric, integer, integer, integer, integer) IS
  'Vehicles matching a search''s words inside its typed price and year limits. When the words name a profiled make or model, cars whose year, make, model or trim carry them come first, then cars whose text only mentions them. Within each: live asks newest first, then recorded sales dearest first, then, when no price limit is given, the rest by id. Called by the universal-search edge function (service key).';

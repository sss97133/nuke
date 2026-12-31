-- search_vehicles_within, second version: a search that gives years and no price also returns the cars without one.
--
-- "Porsche 911 1970-1979" matched the range as a word, found nothing, and fell back to a scan: 12.3 s on the first
-- read, 94 cars of any year, 13 left after the page's year filter (signed out, 2026-12-20). The edge function now sends
-- typed years here. 3,541 public cars match that search and 1,447 of them have a sale or a live ask; the first version
-- returned only those.
--
-- Change: when neither price limit is given, a third part follows the live asks and the recorded sales: every other
-- match, by id. It is read only once the first two run out. With a price limit the result is the same as before.
--
-- Replaces the body of one function; signature, grants and settings are kept. Reads public.vehicles; writes nothing.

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
  v_min numeric := greatest(coalesce(p_price_min, 1), 1);
  v_max numeric := least(coalesce(p_price_max, 2147483647), 2147483647);
BEGIN
  IF numnode(v_words) = 0 OR v_min > v_max THEN RETURN; END IF;
  -- EXECUTE, so each call is planned for its own words and limits.
  RETURN QUERY EXECUTE $q$
    SELECT z.id FROM (
      (SELECT v.id FROM public.vehicles v
        WHERE v.is_for_sale IS TRUE AND v.asking_price IS NOT NULL AND v.asking_price > 0
          AND v.asking_price BETWEEN $2 AND $3
          AND (v.sale_price IS NULL OR v.sale_price = 0)
          AND (v.current_value IS NULL OR v.current_value = 0 OR v.current_value BETWEEN $2 AND $3)
          AND v.is_public AND v.deleted_at IS NULL AND (v.listing_kind IS NULL OR v.listing_kind <> 'non_vehicle_item')
          AND v.make IS NOT NULL AND v.model IS NOT NULL AND v.year BETWEEN $4 AND $5
          AND v.search_vector @@ $1
        ORDER BY v.listing_updated_at DESC NULLS LAST)
      UNION ALL
      (SELECT v.id FROM public.vehicles v
        WHERE v.sale_price BETWEEN $2::integer AND $3::integer
          AND v.is_public AND v.deleted_at IS NULL AND (v.listing_kind IS NULL OR v.listing_kind <> 'non_vehicle_item')
          AND v.make IS NOT NULL AND v.model IS NOT NULL AND v.year BETWEEN $4 AND $5
          AND v.search_vector @@ $1
        ORDER BY v.sale_price DESC NULLS LAST)
      UNION ALL
      (SELECT v.id FROM public.vehicles v
        WHERE $8 AND coalesce(v.sale_price, 0) < 1
          AND (v.is_for_sale IS TRUE AND v.asking_price > 0 AND v.asking_price BETWEEN $2 AND $3
            AND (v.current_value IS NULL OR v.current_value = 0 OR v.current_value BETWEEN $2 AND $3)
            AND (v.sale_price IS NULL OR v.sale_price = 0)) IS NOT TRUE
          AND v.is_public AND v.deleted_at IS NULL AND (v.listing_kind IS NULL OR v.listing_kind <> 'non_vehicle_item')
          AND v.make IS NOT NULL AND v.model IS NOT NULL AND v.year BETWEEN $4 AND $5
          AND v.search_vector @@ $1
        ORDER BY v.id)
    ) z LIMIT $6 OFFSET $7
  $q$ USING v_words, v_min, v_max, coalesce(p_year_min, 0), coalesce(p_year_max, 9999),
    least(greatest(coalesce(p_limit, 100), 1), 201), least(greatest(coalesce(p_offset, 0), 0), 10000),
    p_price_min IS NULL AND p_price_max IS NULL;
END
$fn$;

COMMENT ON FUNCTION public.search_vehicles_within(text, numeric, numeric, integer, integer, integer, integer) IS
  'Vehicles matching a search''s words inside its typed price and year limits: live asks newest first, then recorded sales dearest first, then, when no price limit is given, the rest by id. Called by the universal-search edge function (service key).';

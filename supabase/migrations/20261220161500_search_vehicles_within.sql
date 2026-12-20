-- search_vehicles_within: the vehicles that match the words of a search inside its typed price limits.
--
-- Reader for universal-search. Before this, "Ford Bronco 1966-1977 under 25k" took a page of Broncos by price, dearest
-- first, and only then dropped the ones over budget: 94 returned, 0 left (signed out, 2026-12-20).
--
-- Order: cars for sale now with an ask inside the limits, newest listing first; then cars whose recorded sale price is
-- inside them, dearest first. Each half can be read in index order (idx_vehicles_active_asks, idx_vehicles_sale_price),
-- so a broad word stops once the page is full, and a rare word is found through vehicles_search_idx. Measured read-only
-- on production, 2026-12-20, 101 rows, first read: "mustang" under 20,000 88 ms, "ford mustang" 478 ms, "chevrolet"
-- under 15,000 567 ms, "ford bronco" 1966-1977 under 25,000 2,095 ms. One query sorted over every match passed the
-- 10 s limit for the first three.
--
-- A car with a recorded sale is judged on that sale, as the page shows it. A stored value outside the limits drops an
-- ask, because the page shows that value before the ask. Cars with an ask that are no longer for sale are not returned.
-- Ties keep index order: most live asks carry no listing_updated_at, and a tie-break would sort all of them.
--
-- Creates one function. Reads public.vehicles; writes nothing. The edge function calls it with the service key and
-- reads each row again through its own public filter.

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
    ) z LIMIT $6 OFFSET $7
  $q$ USING v_words, v_min, v_max, coalesce(p_year_min, 0), coalesce(p_year_max, 9999),
    least(greatest(coalesce(p_limit, 100), 1), 201), least(greatest(coalesce(p_offset, 0), 0), 10000);
END
$fn$;

COMMENT ON FUNCTION public.search_vehicles_within(text, numeric, numeric, integer, integer, integer, integer) IS
  'Vehicles matching a search''s words inside its typed price and year limits: live asks newest first, then recorded sales dearest first. Called by the universal-search edge function (service key).';

REVOKE ALL ON FUNCTION public.search_vehicles_within(text, numeric, numeric, integer, integer, integer, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.search_vehicles_within(text, numeric, numeric, integer, integer, integer, integer) TO service_role;

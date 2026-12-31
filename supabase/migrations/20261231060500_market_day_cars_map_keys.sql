-- The day's cars carry what the market map needs: dollars, and the make and family keys of market_slice(). With them one answer draws the
-- hours of a day, its map and its list, so the three cannot be about different sales.
--
-- Owner, 2026-12-30: "if im clicking to see the data change im expecting to see both visualizer change so i see the tree map of that segment
-- i just chose to inspect". Every period had that except today, because the map reads mv_family_sales, folded once a night.
--
-- Measured 2026-12-30 (read-only, signed out for the reader): the 645 sales of 23 to 29 December that the fold holds get the same make and
-- the same family key from market_slice_box() as in mv_family_sales, 645 of 645. The day's cars and the fold agree on the day and the price
-- of every car both have.

SET statement_timeout = '60s';
SET lock_timeout = '5s';

-- The box of the map a car belongs to, for a car the nightly fold has not seen: the rule of mv_family_outcomes and mv_family_sales.
-- Its model name is looked up under the make as shown, then under the make as written, and held to the family's own years, one either side.
-- No row when the name is not known or the map has no such box: the caller says 'other', as mv_family_sales does.
CREATE OR REPLACE FUNCTION public.market_slice_box(p_brand text, p_make text, p_model text, p_year integer)
 RETURNS TABLE (family_key text, family text)
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  WITH hit AS (
    SELECT DISTINCT ON (k.ord) k.ord, f.family_id, f.year_start, f.year_end
    FROM (VALUES (1, lower(p_brand)), (2, lower(p_make))) AS k(ord, make_k)
    JOIN public.mv_model_family_names f
      ON f.model_l = lower(btrim(coalesce(p_model, ''))) AND (f.make_l = k.make_k OR lower(f.make) = k.make_k)
    WHERE f.family_id IS NOT NULL
    ORDER BY k.ord, (f.make_l = k.make_k) DESC, f.vehicles DESC NULLS LAST, f.family_id
  ), one AS (
    SELECT (array_agg(family_id ORDER BY ord))[1] AS family_id,
           (array_agg(year_start ORDER BY ord) FILTER (WHERE year_start IS NOT NULL))[1] AS year_start,
           (array_agg(year_end ORDER BY ord) FILTER (WHERE year_end IS NOT NULL))[1] AS year_end
    FROM hit
  )
  SELECT m.family_key, m.family
  FROM one
  JOIN public.mv_family_market m ON m.brand = p_brand AND m.family_key = one.family_id::text
  WHERE (p_year IS NULL OR one.year_start IS NULL OR p_year >= one.year_start - 1)
    AND (p_year IS NULL OR one.year_end IS NULL OR p_year <= one.year_end + 1)
  ORDER BY m.family IS NULL, m.family
  LIMIT 1
$function$;
REVOKE ALL ON FUNCTION public.market_slice_box(text, text, text, integer) FROM PUBLIC, anon, authenticated;
COMMENT ON FUNCTION public.market_slice_box(text, text, text, integer) IS
  'The make-and-family box of market_slice() for a car the nightly fold has not seen. Same rule as mv_family_outcomes and mv_family_sales. Internal: read through market_day_cars().';

-- Same cars, letters, order and prices as before (20261230191500). New on each car: brand and family_key (the keys market_slice() uses),
-- family (its name), and usd, what a sale came to in dollars on its own day.
CREATE OR REPLACE FUNCTION public.market_day_cars(p_day date DEFAULT NULL)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
 SET statement_timeout TO '8s'
AS $function$
WITH b AS MATERIALIZED (
  SELECT d.day, d.day::timestamp AT TIME ZONE 'America/Los_Angeles' AS starts
  FROM (SELECT (now() AT TIME ZONE 'America/Los_Angeles')::date AS today) n
  CROSS JOIN LATERAL (SELECT coalesce(p_day, n.today) AS day) d
  WHERE d.day BETWEEN n.today - 30 AND n.today
), cars AS MATERIALIZED (
  -- The lots and letters of market_day_read(). s: sold, reserve met. u: did not sell. n: sold at no reserve. o: still open.
  -- q: still open at no reserve.
  SELECT a.id, a.auction_end_date AS ends, a.source, v.id AS vehicle_id, v.year, coalesce(cm.display_name, cm.canonical_name, v.make) AS make, v.model, v.title,
         v.primary_image_url AS image, coalesce(cm.display_name, initcap(v.make)) AS brand, v.make AS make_written, b.day,
         CASE WHEN a.outcome IN ('reserve_not_met', 'no_sale', 'bid_to') THEN 'u'
              WHEN a.outcome = 'sold' AND v.reserve_status = 'no_reserve' THEN 'n'
              WHEN a.outcome = 'sold' THEN 's'
              WHEN v.reserve_status = 'no_reserve' THEN 'q'
              ELSE 'o' END AS code,
         -- What it sold for, or the highest bid. Never one in place of the other: a sale without a price has none.
         CASE WHEN a.outcome = 'sold' THEN a.winning_bid ELSE a.high_bid END AS price,
         coalesce(nullif(upper(a.currency_code), ''), nullif(upper(v.origin_metadata->>'currency'), ''), 'USD') AS currency
  FROM public.auction_events_canonical a
  CROSS JOIN b
  JOIN public.vehicles v ON v.id = a.vehicle_id
  LEFT JOIN public.canonical_makes cm ON cm.id = v.canonical_make_id
  WHERE a.source IS NOT NULL
    AND a.duplicate_of IS NULL
    AND a.outcome IN ('sold', 'reserve_not_met', 'no_sale', 'bid_to', 'live', 'pending')
    AND a.auction_end_date >= b.starts AND a.auction_end_date < b.starts + interval '1 day'
    -- Only a car anyone may open, and nothing that isn't a vehicle.
    AND v.is_public AND v.deleted_at IS NULL
    AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
    AND coalesce(v.make, '') <> 'Parts And Automobilia'
)
SELECT jsonb_build_object(
  'v', 1,
  'as_of', now(),
  'day', (SELECT day FROM b),
  'cars', coalesce((SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
      'lot', c.id, 'ends', c.ends, 'code', c.code, 'source', c.source, 'id', c.vehicle_id, 'year', c.year, 'make', c.make, 'model', c.model,
      'title', CASE WHEN c.make IS NULL OR c.model IS NULL THEN c.title END, 'image', c.image,
      'price', CASE WHEN c.price > 0 THEN c.price END, 'currency', CASE WHEN c.price > 0 THEN c.currency END,
      'brand', c.brand, 'family_key', CASE WHEN c.brand IS NOT NULL THEN coalesce(box.family_key, 'other') END, 'family', box.family,
      -- Only a sale has dollars. A currency without a rate for the day has none either, rather than the wrong ones.
      'usd', CASE WHEN c.code IN ('s', 'n') AND c.price > 0
                  THEN round(CASE WHEN c.currency = 'USD' THEN c.price ELSE public.fx_to_usd(c.price, c.currency, c.day) END) END))
      ORDER BY c.ends, c.id)
    FROM cars c LEFT JOIN LATERAL public.market_slice_box(c.brand, c.make_written, c.model, c.year) box ON true), '[]'::jsonb)
)
$function$;

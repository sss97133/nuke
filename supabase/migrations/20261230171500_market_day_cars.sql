-- The cars behind a results day. market_day_read() gives each lot of the day as a time and a letter, so the app can draw the
-- day but not show what is closing. This gives the same lots with their car: name, picture, bid or price. The app shows them
-- under the finger, for today and for each of the 30 days before it.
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
  SELECT a.id, a.auction_end_date AS ends, a.source, v.id AS vehicle_id, v.year, coalesce(cm.canonical_name, v.make) AS make, v.model, v.title,
         v.primary_image_url AS image,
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
      'price', CASE WHEN c.price > 0 THEN c.price END, 'currency', CASE WHEN c.price > 0 THEN c.currency END)) ORDER BY c.ends, c.id) FROM cars c), '[]'::jsonb)
)
$function$;

COMMENT ON FUNCTION public.market_day_cars(date) IS
  'Public reader: the cars behind the lots of market_day_read(), for today or one of the 30 results days before it (Pacific). One object per lot, by closing time: code s, u, n, o, q as in market_day_read(); price is the sale price of a sold lot, else the highest bid. Public vehicles only.';
REVOKE ALL ON FUNCTION public.market_day_cars(date) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.market_day_cars(date) TO anon, authenticated, service_role;

-- worth_it_cars: the public reader behind /worth-it. One row per car that was bought on Bring a Trailer, worked on, and
-- sold there again, where the second listing states what the owner spent in between (reported_spend_statements).
--
-- Measured 2026-12-20, read only: reported_spend_statements holds 22 live rows, one per car, all BaT to BaT, read
-- 2026-12-17. 21 of the 22 cars pass the public visibility test (is_public AND deleted_at IS NULL); one is private and
-- is not returned, so the reader answers 21 rows: 3 at least $1,000 above purchase plus stated spend, 1 within $1,000,
-- 17 below. The page computes its counts and totals from these rows; nothing on it is typed in.
--
-- What it returns and what it does not. Winning bids (vehicle_events.final_price) at the buy and sell events the
-- statement names, their dates (coalesce(sold_at, ended_at)), the seller's stated spend floor (low_usd) with its kind
-- and witness class, the quoted sentence, both listing URLs, and result = sold - bought - low_usd. No vehicle id, VIN,
-- seller or buyer identity. Buyer's fees are not included on either side. A spend stated as "at least" is a floor.
--
-- Touches: creates public.worth_it_cars() (SECURITY DEFINER, STABLE, read only), EXECUTE to anon and authenticated.
-- No table, grant on a table, or row is written.
-- REVERT: DROP FUNCTION public.worth_it_cars();

BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.worth_it_cars()
RETURNS TABLE (
  slug text,
  year integer,
  make text,
  model text,
  bought_usd numeric,
  bought_on date,
  spend_usd numeric,
  spend_kind text,
  witness_class text,
  quote text,
  sold_usd numeric,
  sold_on date,
  result_usd numeric,
  buy_listing_url text,
  sell_listing_url text,
  statement_read_at timestamptz
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
  WITH rows AS (
    SELECT trim(BOTH '-' FROM regexp_replace(lower(concat_ws(' ', v.year::text, v.make, v.model)), '[^a-z0-9]+', '-', 'g')) AS base,
           v.year, v.make, v.model,
           b.final_price AS bought_usd, coalesce(b.sold_at, b.ended_at)::date AS bought_on,
           s.low_usd AS spend_usd, s.statement_kind AS spend_kind, s.witness_class, s.quote,
           e.final_price AS sold_usd, coalesce(e.sold_at, e.ended_at)::date AS sold_on,
           e.final_price - b.final_price - s.low_usd AS result_usd,
           b.source_url AS buy_listing_url, e.source_url AS sell_listing_url, s.read_at AS statement_read_at,
           s.id AS statement_id
      FROM public.reported_spend_statements s
      JOIN public.vehicles v ON v.id = s.vehicle_id
      JOIN public.vehicle_events b ON b.id = s.since_event_id AND b.vehicle_id = s.vehicle_id
      JOIN public.vehicle_events e ON e.id = s.sell_event_id AND e.vehicle_id = s.vehicle_id
     WHERE s.superseded_by IS NULL
       AND v.is_public = true AND v.deleted_at IS NULL
       AND b.final_price > 0 AND e.final_price > 0
       AND b.duplicate_of_event_id IS NULL AND e.duplicate_of_event_id IS NULL
  )
  SELECT CASE WHEN count(*) OVER (PARTITION BY base) = 1 THEN base
              ELSE base || '-' || row_number() OVER (PARTITION BY base ORDER BY sold_on, statement_id) END,
         year, make, model, bought_usd, bought_on, spend_usd, spend_kind, witness_class, quote,
         sold_usd, sold_on, result_usd, buy_listing_url, sell_listing_url, statement_read_at
    FROM rows
   ORDER BY result_usd DESC, base;
$fn$;

COMMENT ON FUNCTION public.worth_it_cars() IS
  'Public reader for /worth-it: cars bought and sold again on BaT with a seller-stated spend in between (reported_spend_statements, live rows, public vehicles only). result_usd = sold - bought - stated spend floor; winning bids, buyer fees excluded. 20261220204500.';

REVOKE ALL ON FUNCTION public.worth_it_cars() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.worth_it_cars() TO anon, authenticated, service_role;

COMMIT;

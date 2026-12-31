-- A lot settled by a cited correction stops being marked open.
--
-- Missing link: correct_vehicle_sale_provenance_batch writes sale_status and never auction_status. extract-bat-core reads a
-- Bring a Trailer page within a minute of its close and settles the car through this function; end_live_auctions_absent,
-- which would mark the lot ended, only takes rows whose sale_status is still 'auction_live'. So the mark stayed 'active'.
-- Measured 2026-12-30 17:07Z: 999 public and private rows with sale_status 'sold' and auction_status 'active' more than
-- three hours past their close (989 bringatrailer, 10 ebay-motors, closes 18 to 29 December). All 999 carry a sale_status
-- correction from this function.
--
-- Fix: the statement that writes a settled sale_status also ends an open mark whose close has passed. A car that is open in a
-- later auction has its close ahead, so correcting its older sale leaves the mark alone. Rows already settled are untouched.
SET lock_timeout = '5s';
SET statement_timeout = '30s';

DO $patch$
DECLARE
  body text := pg_get_functiondef('public.correct_vehicle_sale_provenance_batch(jsonb,text,text)'::regprocedure);
  was constant text := $a$      auction_outcome    = CASE WHEN v_set ? 'auction_outcome'    THEN  v_set ->> 'auction_outcome'            ELSE auction_outcome END,
$a$;
  add constant text := $b$      -- an open mark past its close ends with the settlement (20261230235400)
      auction_status     = CASE WHEN auction_status = 'active'
                                 AND (v_set ->> 'sale_status') IN ('sold', 'not_sold', 'unsold', 'bid_to', 'ended')
                                 AND CASE WHEN pg_input_is_valid(COALESCE(v_set ->> 'auction_end_date', auction_end_date), 'timestamptz')
                                          THEN COALESCE(v_set ->> 'auction_end_date', auction_end_date)::timestamptz <= now() ELSE false END
                                THEN 'ended' ELSE auction_status END,
$b$;
BEGIN
  IF strpos(body, '(20261230235400)') > 0 THEN RETURN; END IF;
  IF length(body) - length(replace(body, was, '')) <> length(was) THEN
    RAISE EXCEPTION 'correct_vehicle_sale_provenance_batch is not the body this migration was built on';
  END IF;
  EXECUTE replace(body, was, was || add);
END $patch$;

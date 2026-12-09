-- GB-15 round 3 (2026-12-08). card-county-fold reads sales per county inside the budgeted loop.
-- Applied to production by hand on 2026-12-08 (logged in the GB-15 audit log); recorded in recorded-applied-migrations.tsv.
-- r3_839_loop_sales forward patch of public.card_county_fold_run(integer) (guarded by md5 of the live body)
DO $gb15$
DECLARE d text; src text; n int;
BEGIN
  SELECT pg_get_functiondef('public.card_county_fold_run(integer)'::regprocedure), prosrc INTO d, src FROM pg_proc WHERE oid = 'public.card_county_fold_run(integer)'::regprocedure;
  IF md5(src) = 'de53180d756356b6a727f52c95c5a00d' THEN RAISE NOTICE 'r3_839_loop_sales: already applied'; RETURN; END IF;
  IF md5(src) <> 'f1c7786906494e7c61014b66b36be0c4' THEN RAISE EXCEPTION 'r3_839_loop_sales: live body md5 % is not the expected f1c7786906494e7c61014b66b36be0c4', md5(src); END IF;
  n := (length(d) - length(replace(d, $gbq$  -- Sales of the last 365 days for the cars located in this run's counties only. One price basis: gross_price
  -- (buyer-paid, stamped by price_basis_stamp_v1), never a mix of winning_bid and hammer_price. Automobilia, parts and
  -- other non-vehicle lots (auction_events.lot_category) are not car sales.
  DROP TABLE IF EXISTS _ccs;
  CREATE TEMP TABLE _ccs ON COMMIT DROP AS
    SELECT e.vehicle_id, e.gross_price AS price
      FROM (SELECT DISTINCT o.vehicle_id FROM public.vehicle_location_observations o
              JOIN _cct t ON t.county_fips = o.county_fips
             WHERE o.confidence >= 0.5 AND o.source_type <> 'sighting') lv
      JOIN public.auction_events e ON e.vehicle_id = lv.vehicle_id
     WHERE e.auction_end_date > now() - interval '365 days' AND e.auction_end_date <= now()
       AND e.duplicate_of IS NULL AND e.outcome = 'sold'
       AND e.gross_price > 0
       AND (e.lot_category IS NULL OR e.lot_category IN ('car', 'motorcycle'));
  CREATE INDEX ON _ccs (vehicle_id);
  ANALYZE _ccs;

$gbq$, ''))) / length($gbq$  -- Sales of the last 365 days for the cars located in this run's counties only. One price basis: gross_price
  -- (buyer-paid, stamped by price_basis_stamp_v1), never a mix of winning_bid and hammer_price. Automobilia, parts and
  -- other non-vehicle lots (auction_events.lot_category) are not car sales.
  DROP TABLE IF EXISTS _ccs;
  CREATE TEMP TABLE _ccs ON COMMIT DROP AS
    SELECT e.vehicle_id, e.gross_price AS price
      FROM (SELECT DISTINCT o.vehicle_id FROM public.vehicle_location_observations o
              JOIN _cct t ON t.county_fips = o.county_fips
             WHERE o.confidence >= 0.5 AND o.source_type <> 'sighting') lv
      JOIN public.auction_events e ON e.vehicle_id = lv.vehicle_id
     WHERE e.auction_end_date > now() - interval '365 days' AND e.auction_end_date <= now()
       AND e.duplicate_of IS NULL AND e.outcome = 'sold'
       AND e.gross_price > 0
       AND (e.lot_category IS NULL OR e.lot_category IN ('car', 'motorcycle'));
  CREATE INDEX ON _ccs (vehicle_id);
  ANALYZE _ccs;

$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r3_839_loop_sales: anchor found % times', n; END IF;
  d := replace(d, $gbq$  -- Sales of the last 365 days for the cars located in this run's counties only. One price basis: gross_price
  -- (buyer-paid, stamped by price_basis_stamp_v1), never a mix of winning_bid and hammer_price. Automobilia, parts and
  -- other non-vehicle lots (auction_events.lot_category) are not car sales.
  DROP TABLE IF EXISTS _ccs;
  CREATE TEMP TABLE _ccs ON COMMIT DROP AS
    SELECT e.vehicle_id, e.gross_price AS price
      FROM (SELECT DISTINCT o.vehicle_id FROM public.vehicle_location_observations o
              JOIN _cct t ON t.county_fips = o.county_fips
             WHERE o.confidence >= 0.5 AND o.source_type <> 'sighting') lv
      JOIN public.auction_events e ON e.vehicle_id = lv.vehicle_id
     WHERE e.auction_end_date > now() - interval '365 days' AND e.auction_end_date <= now()
       AND e.duplicate_of IS NULL AND e.outcome = 'sold'
       AND e.gross_price > 0
       AND (e.lot_category IS NULL OR e.lot_category IN ('car', 'motorcycle'));
  CREATE INDEX ON _ccs (vehicle_id);
  ANALYZE _ccs;

$gbq$, $gbq$  -- GB-15 r3: sales are read per county inside the loop (cars of this county -> their sold auction_events by the
  -- vehicle_id index), so the loop budget bounds the work. Building one table of every car with any observation in the
  -- run's 40 counties first took > 55 s on its own (big metro counties) and no county ever folded. Same filters and the
  -- same result: sold was always cars JOIN that table on vehicle_id.
$gbq$);
  n := (length(d) - length(replace(d, $gbq$    ), sold AS (
      SELECT c.make, s.price FROM cars c JOIN _ccs s ON s.vehicle_id = c.vehicle_id
    ),$gbq$, ''))) / length($gbq$    ), sold AS (
      SELECT c.make, s.price FROM cars c JOIN _ccs s ON s.vehicle_id = c.vehicle_id
    ),$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r3_839_loop_sales: anchor found % times', n; END IF;
  d := replace(d, $gbq$    ), sold AS (
      SELECT c.make, s.price FROM cars c JOIN _ccs s ON s.vehicle_id = c.vehicle_id
    ),$gbq$, $gbq$    ), sold AS (
      SELECT c.make, e.gross_price AS price
        FROM cars c JOIN public.auction_events e ON e.vehicle_id = c.vehicle_id
       WHERE e.auction_end_date > now() - interval '365 days' AND e.auction_end_date <= now()
         AND e.duplicate_of IS NULL AND e.outcome = 'sold'
         AND e.gross_price > 0
         AND (e.lot_category IS NULL OR e.lot_category IN ('car', 'motorcycle'))
    ),$gbq$);
  EXECUTE d;
END $gb15$;
SELECT cron.alter_job(j.jobid, command := $c$SET client_min_messages = error; SET statement_timeout = '55s'; SELECT public.card_county_fold_run(30000)$c$, schedule := '41-59/15 * * * *') FROM cron.job j WHERE j.jobname = 'card-county-fold';

-- r3_839_refresh_slice forward patch of public.card_county_fold_run(integer) (guarded by md5 of the live body)
DO $gb15$
DECLARE d text; src text; n int;
BEGIN
  SELECT pg_get_functiondef('public.card_county_fold_run(integer)'::regprocedure), prosrc INTO d, src FROM pg_proc WHERE oid = 'public.card_county_fold_run(integer)'::regprocedure;
  IF md5(src) = 'f1d839ba714a2fd21d0133d4c9f8445d' THEN RAISE NOTICE 'r3_839_refresh_slice: already applied'; RETURN; END IF;
  IF md5(src) <> 'de53180d756356b6a727f52c95c5a00d' THEN RAISE EXCEPTION 'r3_839_refresh_slice: live body md5 % is not the expected de53180d756356b6a727f52c95c5a00d', md5(src); END IF;
  n := (length(d) - length(replace(d, $gbq$PERFORM public.card_county_home_refresh(4000);$gbq$, ''))) / length($gbq$PERFORM public.card_county_home_refresh(4000);$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'r3_839_refresh_slice: anchor found % times', n; END IF;
  d := replace(d, $gbq$PERFORM public.card_county_home_refresh(4000);$gbq$, $gbq$PERFORM public.card_county_home_refresh(1000);   -- GB-15 r3: 1,000 per run re-probes all ~79k board cars within a day at */15$gbq$);
  EXECUTE d;
END $gb15$;

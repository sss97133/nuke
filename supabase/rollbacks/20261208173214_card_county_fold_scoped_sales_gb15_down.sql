-- card_county_fold_scoped_sales UNDO: inverse replace restores the exact previous body (md5 8abb4e30b38aa88f4288e5190c642b48)
DO $gb15$
DECLARE d text; src text; n int;
BEGIN
  SELECT pg_get_functiondef('public.card_county_fold_run(integer)'::regprocedure), prosrc INTO d, src FROM pg_proc WHERE oid = 'public.card_county_fold_run(integer)'::regprocedure;
  IF md5(src) = '8abb4e30b38aa88f4288e5190c642b48' THEN RAISE NOTICE 'card_county_fold_scoped_sales_undo: already applied'; RETURN; END IF;
  IF md5(src) <> '72d4fffc380ba20d4990c835da7d50fe' THEN RAISE EXCEPTION 'card_county_fold_scoped_sales_undo: live body md5 % is not the expected 72d4fffc380ba20d4990c835da7d50fe', md5(src); END IF;
  n := (length(d) - length(replace(d, $gbq$  -- GB-15 (2026-12-08): a run folds at most 40 counties, oldest first, so keep only those. Reading a whole year of
  -- sold auction_events before the loop took ~50 s and timed out 2 of 3 runs (0 counties ever folded).
  DELETE FROM _cct t WHERE t.county_fips NOT IN (
    SELECT t2.county_fips FROM _cct t2
      LEFT JOIN public.card_county_stats s ON s.county_fips = t2.county_fips AND s.make_key = ''
     ORDER BY s.folded_at NULLS FIRST, t2.cars DESC LIMIT 40);

  -- Sales of the last 365 days for the cars located in this run's counties only. One price basis: gross_price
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
$gbq$, ''))) / length($gbq$  -- GB-15 (2026-12-08): a run folds at most 40 counties, oldest first, so keep only those. Reading a whole year of
  -- sold auction_events before the loop took ~50 s and timed out 2 of 3 runs (0 counties ever folded).
  DELETE FROM _cct t WHERE t.county_fips NOT IN (
    SELECT t2.county_fips FROM _cct t2
      LEFT JOIN public.card_county_stats s ON s.county_fips = t2.county_fips AND s.make_key = ''
     ORDER BY s.folded_at NULLS FIRST, t2.cars DESC LIMIT 40);

  -- Sales of the last 365 days for the cars located in this run's counties only. One price basis: gross_price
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
$gbq$);
  IF n <> 1 THEN RAISE EXCEPTION 'card_county_fold_scoped_sales_undo: anchor found % times', n; END IF;
  d := replace(d, $gbq$  -- GB-15 (2026-12-08): a run folds at most 40 counties, oldest first, so keep only those. Reading a whole year of
  -- sold auction_events before the loop took ~50 s and timed out 2 of 3 runs (0 counties ever folded).
  DELETE FROM _cct t WHERE t.county_fips NOT IN (
    SELECT t2.county_fips FROM _cct t2
      LEFT JOIN public.card_county_stats s ON s.county_fips = t2.county_fips AND s.make_key = ''
     ORDER BY s.folded_at NULLS FIRST, t2.cars DESC LIMIT 40);

  -- Sales of the last 365 days for the cars located in this run's counties only. One price basis: gross_price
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
$gbq$, $gbq$  -- Sales of the last 365 days, read once for the run (one range scan instead of a probe per car per county).
  DROP TABLE IF EXISTS _ccs;
  CREATE TEMP TABLE _ccs ON COMMIT DROP AS
    SELECT e.vehicle_id, coalesce(e.winning_bid, e.hammer_price) AS price
      FROM public.auction_events e
     WHERE e.auction_end_date > now() - interval '365 days' AND e.auction_end_date <= now()
       AND e.duplicate_of IS NULL AND e.vehicle_id IS NOT NULL AND e.outcome = 'sold'
       AND coalesce(e.winning_bid, e.hammer_price) > 0;
$gbq$);
  EXECUTE d;
END $gb15$;
-- verify: SELECT md5(prosrc) = '8abb4e30b38aa88f4288e5190c642b48' FROM pg_proc WHERE oid = 'public.card_county_fold_run(integer)'::regprocedure;

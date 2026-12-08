-- Rollback for 20261208220500_card_county_home_gb15.sql (GB-15 r3). Disables rather than deletes; drops no data columns.
-- Undo GB-15 r3 839: restore the previous card_county_fold_run body; the side table and refresh function are left (derived data, no deletion).
CREATE OR REPLACE FUNCTION public.card_county_fold_run(p_budget_ms integer DEFAULT 40000)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  t0 timestamptz := clock_timestamp();
  v_run text := 'card-county-' || to_char(now() AT TIME ZONE 'UTC', 'YYYYMMDD"T"HH24MI');
  v_fips text;
  v_done integer := 0;
  v_stale integer;
BEGIN
  IF NOT pg_try_advisory_xact_lock(hashtext('card_county_fold_run')) THEN RETURN jsonb_build_object('skipped', 'locked'); END IF;

  -- The board's cars and their listing kinds (newest cohort row), and the counties they sit in.
  DROP TABLE IF EXISTS _ccb;
  CREATE TEMP TABLE _ccb ON COMMIT DROP AS
    SELECT DISTINCT ON (c.vehicle_id) c.vehicle_id, c.listing_kind
      FROM public.vehicle_card_cohort c
     ORDER BY c.vehicle_id, c.as_of DESC;
  ALTER TABLE _ccb ADD PRIMARY KEY (vehicle_id);

  DROP TABLE IF EXISTS _cct;
  CREATE TEMP TABLE _cct ON COMMIT DROP AS
    SELECT h.county_fips, count(*) AS cars
      FROM _ccb b
      CROSS JOIN LATERAL (
        SELECT o.county_fips FROM public.vehicle_location_observations o
         WHERE o.vehicle_id = b.vehicle_id AND o.county_fips ~ '^[0-9]{5}$' AND o.confidence >= 0.5 AND o.source_type <> 'sighting'
         ORDER BY (o.source_type = 'exif'), o.observed_at DESC NULLS LAST LIMIT 1) h
     GROUP BY h.county_fips;
  DELETE FROM _cct t USING public.card_county_stats s
   WHERE s.county_fips = t.county_fips AND s.make_key = '' AND s.folded_at > now() - interval '6 hours';
  SELECT count(*) INTO v_stale FROM _cct;
  IF v_stale = 0 THEN RETURN jsonb_build_object('stale', 0, 'folded', 0); END IF;

  -- GB-15 (2026-12-08): a run folds at most 40 counties, oldest first, so keep only those. Reading a whole year of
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
  CREATE INDEX ON _ccs (vehicle_id);
  ANALYZE _ccs;

  FOR v_fips IN
    SELECT t.county_fips FROM _cct t
      LEFT JOIN public.card_county_stats s ON s.county_fips = t.county_fips AND s.make_key = ''
     ORDER BY s.folded_at NULLS FIRST, t.cars DESC
  LOOP
    EXIT WHEN clock_timestamp() - t0 > make_interval(secs => p_budget_ms / 1000.0);
    DELETE FROM public.card_county_stats WHERE county_fips = v_fips;
    WITH located AS MATERIALIZED (
      SELECT DISTINCT ON (o.vehicle_id) o.vehicle_id,
             CASE WHEN btrim(o.postal_code) ~ '^[0-9]{5}(-[0-9]{4})?$' THEN substring(btrim(o.postal_code) FROM 1 FOR 5) END AS zip
        FROM public.vehicle_location_observations o
       WHERE o.county_fips = v_fips AND o.confidence >= 0.5 AND o.source_type <> 'sighting'
       ORDER BY o.vehicle_id, o.observed_at DESC NULLS LAST
    ), cars AS MATERIALIZED (
      SELECT l.vehicle_id, l.zip, coalesce(lower(nullif(btrim(v.make), '')), '') AS make
        FROM located l JOIN public.vehicles v ON v.id = l.vehicle_id
       WHERE v.is_public AND v.deleted_at IS NULL
         AND coalesce(v.status, '') NOT IN ('deleted', 'merged', 'rejected', 'duplicate')
    ), sold AS (
      SELECT c.make, s.price FROM cars c JOIN _ccs s ON s.vehicle_id = c.vehicle_id
    ), board AS (
      SELECT c.make, b.listing_kind FROM cars c JOIN _ccb b ON b.vehicle_id = c.vehicle_id
    ), g AS (
      SELECT CASE WHEN grouping(make) = 1 THEN '' ELSE make END AS make_key, count(*)::integer AS located
        FROM cars GROUP BY ROLLUP (make) HAVING grouping(make) = 1 OR make <> ''
    ), s AS (
      SELECT CASE WHEN grouping(make) = 1 THEN '' ELSE make END AS make_key, count(*)::integer AS n,
             percentile_cont(0.25) WITHIN GROUP (ORDER BY price) AS p25,
             percentile_cont(0.5)  WITHIN GROUP (ORDER BY price) AS p50,
             percentile_cont(0.75) WITHIN GROUP (ORDER BY price) AS p75
        FROM sold GROUP BY ROLLUP (make) HAVING grouping(make) = 1 OR make <> ''
    ), k AS (
      SELECT CASE WHEN grouping(make) = 1 THEN '' ELSE make END AS make_key,
             count(*) FILTER (WHERE listing_kind = 'live')::integer AS live,
             count(*) FILTER (WHERE listing_kind = 'ask')::integer AS asks
        FROM board GROUP BY ROLLUP (make) HAVING grouping(make) = 1 OR make <> ''
    )
    INSERT INTO public.card_county_stats (county_fips, make_key, located, sold_12m, sold_p25, sold_p50, sold_p75,
                                          live_now, asks_now, zips, folded_at, run_id)
    SELECT v_fips, g.make_key, g.located, coalesce(s.n, 0), round(s.p25::numeric), round(s.p50::numeric), round(s.p75::numeric),
           coalesce(k.live, 0), coalesce(k.asks, 0),
           CASE WHEN g.make_key = '' THEN (SELECT jsonb_object_agg(z.zip, z.n) FROM
                  (SELECT zip, count(*) AS n FROM cars WHERE zip IS NOT NULL GROUP BY zip) z) END,
           now(), v_run
      FROM g LEFT JOIN s USING (make_key) LEFT JOIN k USING (make_key);
    v_done := v_done + 1;
  END LOOP;

  RETURN jsonb_build_object('stale', v_stale, 'folded', v_done, 'run_id', v_run,
                            'ms', round(extract(epoch FROM clock_timestamp() - t0) * 1000));
END
$function$;
SELECT cron.alter_job(j.jobid, active := false) FROM cron.job j WHERE j.jobname = 'card-county-fold';

-- A copy of the live function body, read 2026-12-30 (AST). Not a migration: read the live function before changing it.
CREATE OR REPLACE FUNCTION public.card_county_fold_run(p_budget_ms integer DEFAULT 40000)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  t0 timestamptz := clock_timestamp();
  v_run text := 'card-county-' || to_char(now() AT TIME ZONE 'UTC', 'YYYYMMDD"T"HH24MI');
  v_done integer := 0;
  v_stale integer := 0;
  v_total_cars bigint := 0;
  v_use_ccb boolean := false;
  v_all_fips text[];
  v_chunk text[];
  v_idx integer := 1;
  v_chunk_size integer := 25;
BEGIN
  IF NOT pg_try_advisory_xact_lock(hashtext('card_county_fold_run')) THEN
    RETURN jsonb_build_object('skipped', 'locked');
  END IF;

  -- Refresh up to 1,000 missing/stale home records without scanning all 284k cohort rows.
  PERFORM public.card_county_home_refresh(1000, false);

  -- Find stale counties via recursive skip scan on card_county_vehicle_home_county_idx
  -- (~2,405 distinct counties) joined to materialized root card_county_stats, counting
  -- cars only for stale/missing counties instead of scanning all 123k rows (41x faster).
  DROP TABLE IF EXISTS _cct;
  CREATE TEMP TABLE _cct ON COMMIT DROP AS
    WITH RECURSIVE fips AS (
      (SELECT h.county_fips
         FROM public.card_county_vehicle_home h
        WHERE h.county_fips IS NOT NULL
        ORDER BY h.county_fips
        LIMIT 1)
      UNION ALL
      SELECT nxt.county_fips
        FROM fips f
        CROSS JOIN LATERAL (
          SELECT h.county_fips
            FROM public.card_county_vehicle_home h
           WHERE h.county_fips > f.county_fips
           ORDER BY h.county_fips
           LIMIT 1
        ) nxt
    ), stats_root AS MATERIALIZED (
      SELECT s.county_fips, s.folded_at
        FROM public.card_county_stats s
       WHERE s.make_key = ''
    ), stale_fips AS MATERIALIZED (
      SELECT f.county_fips, s.folded_at
        FROM fips f
        LEFT JOIN stats_root s ON s.county_fips = f.county_fips
       WHERE s.folded_at IS NULL OR s.folded_at <= now() - interval '24 hours'
    )
    SELECT sf.county_fips,
           (SELECT count(*) FROM public.card_county_vehicle_home h WHERE h.county_fips = sf.county_fips) AS cars,
           sf.folded_at
      FROM stale_fips sf;

  SELECT count(*) INTO v_stale FROM _cct;
  IF v_stale = 0 THEN
    RETURN jsonb_build_object('stale', 0, 'folded', 0);
  END IF;

  SELECT array_agg(county_fips ORDER BY folded_at NULLS FIRST, cars DESC),
         coalesce(sum(cars), 0)
    INTO v_all_fips, v_total_cars
    FROM (
      SELECT county_fips, cars, folded_at
        FROM _cct
       ORDER BY folded_at NULLS FIRST, cars DESC
       LIMIT 150
    ) top150;

  -- Build _ccb only when the stale batch is large (>= 10k cars); for small incremental
  -- batches, a LATERAL Index-Only Scan on vehicle_card_cohort_newest_kind is much cheaper.
  IF v_total_cars >= 10000 THEN
    v_use_ccb := true;
    DROP TABLE IF EXISTS _ccb;
    CREATE TEMP TABLE _ccb ON COMMIT DROP AS
      SELECT DISTINCT ON (c.vehicle_id) c.vehicle_id, c.listing_kind
        FROM public.vehicle_card_cohort c
       ORDER BY c.vehicle_id, c.as_of DESC;
    ALTER TABLE _ccb ADD PRIMARY KEY (vehicle_id);
  END IF;

  WHILE v_idx <= coalesce(array_length(v_all_fips, 1), 0) LOOP
    EXIT WHEN clock_timestamp() - t0 > make_interval(secs => p_budget_ms / 1000.0);
    v_chunk := v_all_fips[v_idx : least(v_idx + v_chunk_size - 1, array_length(v_all_fips, 1))];

    DELETE FROM public.card_county_stats WHERE county_fips = ANY(v_chunk);

    IF v_use_ccb THEN
      WITH cars AS MATERIALIZED (
        SELECT h.county_fips, h.vehicle_id, h.zip, coalesce(h.make_key, '') AS make
          FROM public.card_county_vehicle_home h
         WHERE h.county_fips = ANY(v_chunk)
           AND h.is_public_active IS TRUE
      ), sold AS (
        SELECT c.county_fips, c.make, e.gross_price AS price
          FROM cars c
          JOIN public.auction_events e ON e.vehicle_id = c.vehicle_id
         WHERE e.auction_end_date > now() - interval '365 days' AND e.auction_end_date <= now()
           AND e.duplicate_of IS NULL AND e.outcome = 'sold'
           AND e.gross_price > 0
           AND (e.lot_category IS NULL OR e.lot_category IN ('car', 'motorcycle'))
      ), board AS (
        SELECT c.county_fips, c.make, b.listing_kind
          FROM cars c
          JOIN _ccb b ON b.vehicle_id = c.vehicle_id
      ), g AS (
        SELECT county_fips,
               CASE WHEN grouping(make) = 1 THEN '' ELSE make END AS make_key,
               count(*)::integer AS located
          FROM cars
         GROUP BY county_fips, ROLLUP (make)
        HAVING grouping(make) = 1 OR make <> ''
      ), s AS (
        SELECT county_fips,
               CASE WHEN grouping(make) = 1 THEN '' ELSE make END AS make_key,
               count(*)::integer AS n,
               percentile_cont(0.25) WITHIN GROUP (ORDER BY price) AS p25,
               percentile_cont(0.5)  WITHIN GROUP (ORDER BY price) AS p50,
               percentile_cont(0.75) WITHIN GROUP (ORDER BY price) AS p75
          FROM sold
         GROUP BY county_fips, ROLLUP (make)
        HAVING grouping(make) = 1 OR make <> ''
      ), k AS (
        SELECT county_fips,
               CASE WHEN grouping(make) = 1 THEN '' ELSE make END AS make_key,
               count(*) FILTER (WHERE listing_kind = 'live')::integer AS live,
               count(*) FILTER (WHERE listing_kind = 'ask')::integer AS asks
          FROM board
         GROUP BY county_fips, ROLLUP (make)
        HAVING grouping(make) = 1 OR make <> ''
      ), zips_agg AS (
        SELECT county_fips, jsonb_object_agg(zip, n) AS zips
          FROM (SELECT county_fips, zip, count(*) AS n FROM cars WHERE zip IS NOT NULL GROUP BY county_fips, zip) z
         GROUP BY county_fips
      )
      INSERT INTO public.card_county_stats (county_fips, make_key, located, sold_12m, sold_p25, sold_p50, sold_p75,
                                            live_now, asks_now, zips, folded_at, run_id)
      SELECT g.county_fips, g.make_key, g.located, coalesce(s.n, 0),
             round(s.p25::numeric), round(s.p50::numeric), round(s.p75::numeric),
             coalesce(k.live, 0), coalesce(k.asks, 0),
             CASE WHEN g.make_key = '' THEN za.zips END,
             now(), v_run
        FROM g
        LEFT JOIN s USING (county_fips, make_key)
        LEFT JOIN k USING (county_fips, make_key)
        LEFT JOIN zips_agg za ON za.county_fips = g.county_fips AND g.make_key = '';
    ELSE
      WITH cars AS MATERIALIZED (
        SELECT h.county_fips, h.vehicle_id, h.zip, coalesce(h.make_key, '') AS make
          FROM public.card_county_vehicle_home h
         WHERE h.county_fips = ANY(v_chunk)
           AND h.is_public_active IS TRUE
      ), sold AS (
        SELECT c.county_fips, c.make, e.gross_price AS price
          FROM cars c
          JOIN public.auction_events e ON e.vehicle_id = c.vehicle_id
         WHERE e.auction_end_date > now() - interval '365 days' AND e.auction_end_date <= now()
           AND e.duplicate_of IS NULL AND e.outcome = 'sold'
           AND e.gross_price > 0
           AND (e.lot_category IS NULL OR e.lot_category IN ('car', 'motorcycle'))
      ), board AS (
        SELECT c.county_fips, c.make, vc.listing_kind
          FROM cars c
          JOIN LATERAL (
            SELECT vc2.listing_kind
              FROM public.vehicle_card_cohort vc2
             WHERE vc2.vehicle_id = c.vehicle_id
             ORDER BY vc2.as_of DESC
             LIMIT 1
          ) vc ON true
      ), g AS (
        SELECT county_fips,
               CASE WHEN grouping(make) = 1 THEN '' ELSE make END AS make_key,
               count(*)::integer AS located
          FROM cars
         GROUP BY county_fips, ROLLUP (make)
        HAVING grouping(make) = 1 OR make <> ''
      ), s AS (
        SELECT county_fips,
               CASE WHEN grouping(make) = 1 THEN '' ELSE make END AS make_key,
               count(*)::integer AS n,
               percentile_cont(0.25) WITHIN GROUP (ORDER BY price) AS p25,
               percentile_cont(0.5)  WITHIN GROUP (ORDER BY price) AS p50,
               percentile_cont(0.75) WITHIN GROUP (ORDER BY price) AS p75
          FROM sold
         GROUP BY county_fips, ROLLUP (make)
        HAVING grouping(make) = 1 OR make <> ''
      ), k AS (
        SELECT county_fips,
               CASE WHEN grouping(make) = 1 THEN '' ELSE make END AS make_key,
               count(*) FILTER (WHERE listing_kind = 'live')::integer AS live,
               count(*) FILTER (WHERE listing_kind = 'ask')::integer AS asks
          FROM board
         GROUP BY county_fips, ROLLUP (make)
        HAVING grouping(make) = 1 OR make <> ''
      ), zips_agg AS (
        SELECT county_fips, jsonb_object_agg(zip, n) AS zips
          FROM (SELECT county_fips, zip, count(*) AS n FROM cars WHERE zip IS NOT NULL GROUP BY county_fips, zip) z
         GROUP BY county_fips
      )
      INSERT INTO public.card_county_stats (county_fips, make_key, located, sold_12m, sold_p25, sold_p50, sold_p75,
                                            live_now, asks_now, zips, folded_at, run_id)
      SELECT g.county_fips, g.make_key, g.located, coalesce(s.n, 0),
             round(s.p25::numeric), round(s.p50::numeric), round(s.p75::numeric),
             coalesce(k.live, 0), coalesce(k.asks, 0),
             CASE WHEN g.make_key = '' THEN za.zips END,
             now(), v_run
        FROM g
        LEFT JOIN s USING (county_fips, make_key)
        LEFT JOIN k USING (county_fips, make_key)
        LEFT JOIN zips_agg za ON za.county_fips = g.county_fips AND g.make_key = '';
    END IF;

    v_done := v_done + array_length(v_chunk, 1);
    v_idx := v_idx + v_chunk_size;
  END LOOP;

  RETURN jsonb_build_object('stale', v_stale, 'folded', v_done, 'run_id', v_run,
                            'ms', round(extract(epoch FROM clock_timestamp() - t0) * 1000));
END;
$function$

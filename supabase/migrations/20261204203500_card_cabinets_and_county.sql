-- Card cabinets in the feed, and the card's county.
--
-- Skylar, 2026-12-04: "a card shop doesnt display ultra rares in the same cabinets as commons"; the location on a card
-- "should open a small map of that county with that county's analytics"; then "correct the last three make them super
-- nice" and "salvage what u can from the others".
--
-- Measured 2026-12-04 ~20:00Z (live reads):
--   * Newest vehicle_card_cohort rows touched in the last day: asks by cabinet 1..5 = 7, 125, 1,218, 3,318, 11,296; live
--     lots 0, 16, 112, 346, 469. The feed pages asks over 720 hours (ExploreFeedPaging.askHours): 52,363 asks in that
--     window, 15,962 with a cohort row, because card_cohort_fold_run folded only the 72-hour window.
--   * card-cohort-fold runs take 4-12 s (cron.job_run_details, last five).
--   * classified_ask_board as anon, 720 h, 40 rows: unfiltered 0.50 s; tier-filtered 0.92 s warm.
--   * County: vehicle_location_observations carries county_fips for 387 of 409 live lots and 1,515 of 2,252 asks in a
--     3,000-row sample of the newest cohort rows. map_zip_counts as anon: Erie NY 0.28 s, Clark NV 4.2 s, Los Angeles
--     12.2 s (and capped at 1,000 rows). A per-county read of located cars, 12-month sales and the board took 3 s for
--     Erie and timed out at 10 s for Clark (7,375 probes of auction_events by vehicle_id, 1.2 ms each, cold). So the
--     county's numbers are folded ahead, not read on tap.
--
--   classified_ask_board      + p_cabinet smallint: 1..5 keeps asks whose newest vehicle_card_cohort row is in that
--                             cabinet, 0 keeps asks with no row yet. Body otherwise the live body unchanged.
--   card_cohort_fold_run      asks window 72 h -> 720 h, the feed's window; cron args 1,500 -> 3,000 asks per run.
--   card_cabinets(p_hours, p_live_ids) new anon reader: per cabinet (card_dress_tiers), its label, live lots and asks on
--                             the board now, and the live lots' vehicle ids (the app passes its live board's ids).
--   card_county_stats         new fold table: per county (and per make in it) the located public cars, sales in the
--                             last 365 days (count, p25/p50/p75 of winning bid or hammer), live lots and asks on the board,
--                             and per-ZIP located counts.
--   card_county_fold_run      new job function (service only), cron 'card-county-fold' every 15 minutes: the counties of
--                             the board's cars, stalest first, refreshed every 6 hours, within a 40 s budget.
--   card_county(p_vehicle_id) new anon reader: the card's county (listing location first, never a photo's point) and its
--                             folded numbers, all makes and the car's make.
--
-- Tables touched: card_county_stats (new, derived, rewritten per county by its fold). No testimony table is written.
-- REVERT: SELECT cron.unschedule('card-county-fold'); DROP FUNCTION public.card_county(uuid),
--   public.card_county_fold_run(integer), public.card_cabinets(integer, uuid[]); DROP TABLE public.card_county_stats;
--   DROP FUNCTION public.classified_ask_board(integer,double precision,double precision,integer,integer,text,text,integer,
--   integer,text[],text[],timestamptz,uuid,timestamptz,smallint) and re-run its body before this migration; re-run
--   card_cohort_fold_run's body with interval '72 hours'; cron.alter_job back to card_cohort_fold_run(1500).

SET lock_timeout = '5s';
SET statement_timeout = '60s';

-- ── classified_ask_board: the cabinet filter ──────────────────────────────────────────────────────────────────────
DROP FUNCTION IF EXISTS public.classified_ask_board(integer, double precision, double precision, integer, integer, text,
  text, integer, integer, text[], text[], timestamp with time zone, uuid, timestamp with time zone);

CREATE OR REPLACE FUNCTION public.classified_ask_board(p_hours integer DEFAULT 24, p_lat double precision DEFAULT NULL::double precision, p_lng double precision DEFAULT NULL::double precision, p_radius_mi integer DEFAULT NULL::integer, p_min_taste integer DEFAULT NULL::integer, p_tier text DEFAULT NULL::text, p_sort text DEFAULT 'newest'::text, p_limit integer DEFAULT 60, p_offset integer DEFAULT 0, p_regions text[] DEFAULT NULL::text[], p_sources text[] DEFAULT NULL::text[], p_before_listed_at timestamp with time zone DEFAULT NULL::timestamp with time zone, p_before_id uuid DEFAULT NULL::uuid, p_new_since timestamp with time zone DEFAULT NULL::timestamp with time zone, p_cabinet smallint DEFAULT NULL::smallint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_hours integer := least(greatest(coalesce(p_hours, 24), 1), 2160);
  v_limit integer := least(greatest(coalesce(p_limit, 60), 1), 200);
  v_offset integer := least(greatest(coalesce(p_offset, 0), 0), 100000);
  v_since timestamptz := now() - make_interval(hours => least(greatest(coalesce(p_hours, 24), 1), 2160));
  v_sort text := coalesce(p_sort, 'newest');
  v_regions text[];
  v_band integer := 60;
  v_filtered boolean;
  v_pop jsonb; v_pop_as_of timestamptz; v_newest_at timestamptz; v_newest_seen_at timestamptz;
  v_page uuid[];
  v_matching bigint;
  v_new bigint;
  v_out jsonb;
BEGIN
  IF (p_lat IS NULL) <> (p_lng IS NULL) OR abs(p_lat) > 90 OR abs(p_lng) > 180 THEN
    RAISE EXCEPTION 'p_lat and p_lng come together, as degrees' USING ERRCODE = '22023';
  END IF;
  IF p_radius_mi IS NOT NULL AND (p_lat IS NULL OR p_radius_mi < 1 OR p_radius_mi > 3000) THEN
    RAISE EXCEPTION 'p_radius_mi needs a point and is 1..3000 miles' USING ERRCODE = '22023';
  END IF;
  IF p_tier IS NOT NULL AND p_tier NOT IN ('under_5k', '5k_15k', '15k_40k', '40k_100k', '100k_plus') THEN
    RAISE EXCEPTION 'unknown tier %', p_tier USING ERRCODE = '22023';
  END IF;
  IF v_sort NOT IN ('newest', 'nearest', 'band', 'price', 'position', 'merit') OR (v_sort = 'nearest' AND p_lat IS NULL) THEN
    RAISE EXCEPTION 'p_sort is newest, nearest (with a point), band, price, position or merit' USING ERRCODE = '22023';
  END IF;
  IF (p_before_listed_at IS NULL) <> (p_before_id IS NULL) OR (p_before_listed_at IS NOT NULL AND v_sort <> 'newest') THEN
    RAISE EXCEPTION 'p_before_listed_at and p_before_id come together, with the newest sort' USING ERRCODE = '22023';
  END IF;
  IF p_cabinet IS NOT NULL AND p_cabinet NOT BETWEEN 0 AND 5 THEN
    RAISE EXCEPTION 'p_cabinet is 1..5 (card_dress_tiers.cabinet), or 0 for asks with no card_cohort row yet' USING ERRCODE = '22023';
  END IF;
  SELECT array_agg(DISTINCT upper(btrim(r))) INTO v_regions FROM unnest(p_regions) r WHERE btrim(r) <> '';
  v_filtered := p_tier IS NOT NULL OR p_min_taste IS NOT NULL OR p_radius_mi IS NOT NULL OR v_regions IS NOT NULL
                OR p_sources IS NOT NULL OR p_cabinet IS NOT NULL;

  -- The window's population, as the fold job stored it (refreshed every run), or live when not stored or stale.
  SELECT p.population, p.as_of, p.newest_at, p.newest_seen_at INTO v_pop, v_pop_as_of, v_newest_at, v_newest_seen_at
  FROM public.classified_ask_board_population p
  WHERE p.window_hours = v_hours AND p.as_of > now() - interval '15 minutes';
  IF v_pop IS NULL THEN
    SELECT c->'population', now(), (c->>'newest_at')::timestamptz, (c->>'newest_seen_at')::timestamptz
      INTO v_pop, v_pop_as_of, v_newest_at, v_newest_seen_at
    FROM (SELECT public.classified_ask_board_population_of(v_hours) AS c) x;
  END IF;

  IF NOT v_filtered AND v_sort = 'newest' THEN
    -- Unfiltered newest: the page straight from the listed_at index.
    v_page := ARRAY(
      SELECT f.vehicle_id FROM public.classified_asks_live f
      WHERE f.seen_at >= v_since AND f.live_until > now()
        AND (p_before_listed_at IS NULL OR (f.listed_at, f.event_id) < (p_before_listed_at, p_before_id))
      ORDER BY f.listed_at DESC, f.event_id DESC
      LIMIT v_limit OFFSET v_offset);
    v_matching := (v_pop->>'asks')::bigint;
    IF p_new_since IS NOT NULL THEN
      SELECT count(*) INTO v_new FROM public.classified_asks_live f
      WHERE f.seen_at >= v_since AND f.seen_at > p_new_since AND f.live_until > now();
    END IF;
  ELSE
    WITH base AS MATERIALIZED (
      SELECT f.vehicle_id, f.event_id, f.source_platform, f.current_price, f.tier, f.seen_at, f.listed_at,
        f.region_code, f.taste, f.position_share, f.exit7,
        CASE WHEN p_lat IS NOT NULL AND f.latitude IS NOT NULL THEN
          round((3958.8 * 2 * asin(least(1.0, sqrt(
            power(sin(radians(f.latitude - p_lat) / 2), 2)
            + cos(radians(p_lat)) * cos(radians(f.latitude)) * power(sin(radians(f.longitude - p_lng) / 2), 2)))))::numeric)
        END AS distance_mi
      FROM public.classified_asks_live f
      WHERE f.seen_at >= v_since AND f.live_until > now()
        -- A degree of latitude is at least 68.7 miles: the band holds every row inside the radius.
        AND (p_radius_mi IS NULL OR f.latitude BETWEEN p_lat - p_radius_mi / 68.0 AND p_lat + p_radius_mi / 68.0)
        AND (p_tier IS NULL OR f.tier = p_tier)
        AND (p_min_taste IS NULL OR f.taste >= p_min_taste)
    ), shelf AS MATERIALIZED (
      -- The card's cabinet: its newest vehicle_card_cohort row (card_cohort_fold_run); read only when a cabinet is asked.
      SELECT DISTINCT ON (c.vehicle_id) c.vehicle_id, c.cabinet
        FROM public.vehicle_card_cohort c
       WHERE p_cabinet IS NOT NULL
       ORDER BY c.vehicle_id, c.as_of DESC
    ), picked AS MATERIALIZED (
      SELECT b.* FROM base b
      LEFT JOIN shelf s ON s.vehicle_id = b.vehicle_id
      WHERE (p_radius_mi IS NULL OR b.distance_mi <= p_radius_mi)
        AND (p_cabinet IS NULL OR coalesce(s.cabinet, 0) = p_cabinet)
        AND (v_regions IS NULL OR upper(b.region_code) = ANY (v_regions))
        -- A source names either a raw platform or its canonical slug (resolve_platform_slug, source_alias_mapping).
        AND (p_sources IS NULL OR b.source_platform IN (
          SELECT r.source_platform FROM public.classified_ask_sources r
          WHERE r.source_platform = ANY (p_sources) OR public.resolve_platform_slug(r.source_platform) = ANY (p_sources)))
    ), page AS (
      SELECT p.vehicle_id, row_number() OVER (ORDER BY
        CASE WHEN v_sort = 'merit' THEN p.exit7 END DESC NULLS LAST,
        CASE WHEN v_sort = 'position' THEN p.position_share END ASC NULLS LAST,
        CASE WHEN v_sort = 'nearest' THEN p.distance_mi END ASC NULLS LAST,
        CASE WHEN v_sort = 'band' THEN p.taste END DESC NULLS LAST,
        CASE WHEN v_sort = 'price' THEN p.current_price END ASC NULLS LAST,
        p.listed_at DESC, p.event_id DESC) AS rn
      FROM picked p
      WHERE p_before_listed_at IS NULL OR (p.listed_at, p.event_id) < (p_before_listed_at, p_before_id)
      ORDER BY rn
      LIMIT v_limit OFFSET v_offset
    )
    SELECT ARRAY(SELECT page.vehicle_id FROM page ORDER BY page.rn),
           (SELECT count(*) FROM picked),
           CASE WHEN p_new_since IS NOT NULL THEN (SELECT count(*) FROM picked WHERE seen_at > p_new_since) END
      INTO v_page, v_matching, v_new;
  END IF;

  WITH page AS MATERIALIZED (
    SELECT f.vehicle_id, f.event_id, f.source_platform, f.current_price, f.year, f.listed_at, f.taste, f.family_id,
      f.position_share, f.exit7, f.observation_id, f.card, u.ord,
      CASE WHEN p_lat IS NOT NULL AND f.latitude IS NOT NULL THEN
        round((3958.8 * 2 * asin(least(1.0, sqrt(
          power(sin(radians(f.latitude - p_lat) / 2), 2)
          + cos(radians(p_lat)) * cos(radians(f.latitude)) * power(sin(radians(f.longitude - p_lng) / 2), 2)))))::numeric)
      END AS distance_mi
    FROM unnest(v_page) WITH ORDINALITY AS u(vid, ord)
    JOIN public.classified_asks_live f ON f.vehicle_id = u.vid
  ), told AS (
    -- What the listing itself says, for the page's rows only, read under the caller's row security (as 20261015080000).
    SELECT page.*, o.listing_mileage, o.odometer, o.title_status, o.condition,
      (page.card->>'mileage')::integer AS mileage
    FROM page
    LEFT JOIN LATERAL (
      SELECT CASE WHEN vo.structured_data->>'mileage' ~ '^[0-9]{1,7}$' THEN (vo.structured_data->>'mileage')::integer END AS listing_mileage,
             CASE WHEN vo.structured_data->>'odometer_broken' = 'true' THEN 'broken'
                  WHEN vo.structured_data->>'odometer_rolled_over' = 'true' THEN 'rolled_over' END AS odometer,
             nullif(lower(btrim(vo.structured_data->>'title_status')), '') AS title_status,
             nullif(lower(btrim(vo.structured_data->>'condition')), '') AS condition
      FROM public.vehicle_observations vo
      WHERE vo.id = page.observation_id AND vo.vehicle_id = page.vehicle_id
    ) o ON true
  ), milage AS (
    -- Where the listing's miles sit among the family-year's odometer readings (mv_family_year_prices.miles, 10 or more).
    SELECT told.*, mi.miles AS read_miles,
      CASE WHEN mi.miles IS NOT NULL AND fs.n_miles >= 10 THEN width_bucket(mi.miles, fs.miles) END AS sold_miles_below,
      CASE WHEN mi.miles IS NOT NULL AND fa.n_miles >= 10 THEN width_bucket(mi.miles, fa.miles) END AS asked_miles_below
    FROM told
    CROSS JOIN LATERAL (
      SELECT CASE WHEN told.odometer IS NULL AND coalesce(told.listing_mileage, told.mileage) > 0
                       AND coalesce(told.listing_mileage, told.mileage) < 2000000
                  THEN coalesce(told.listing_mileage, told.mileage) END AS miles
    ) mi
    LEFT JOIN public.mv_family_year_prices fs ON fs.family_id = told.family_id AND fs.year = told.year AND fs.basis = 'sold'
    LEFT JOIN public.mv_family_year_prices fa ON fa.family_id = told.family_id AND fa.year = told.year AND fa.basis = 'asked'
  ), carded AS (
    SELECT m.ord, m.listed_at, m.event_id,
      (CASE WHEN jsonb_typeof(c1 #> '{position,asked,miles}') = 'object'
            THEN jsonb_set(c1, '{position,asked,miles,at_or_below}', coalesce(to_jsonb(m.asked_miles_below), 'null'::jsonb))
            ELSE c1 END) AS row_json
    FROM milage m
    LEFT JOIN LATERAL (SELECT public.resolve_platform_slug(m.source_platform) AS slug) sl ON true
    CROSS JOIN LATERAL (
      SELECT CASE WHEN jsonb_typeof(m.card #> '{position,sold,miles}') = 'object'
                  THEN jsonb_set(m.card, '{position,sold,miles,at_or_below}', coalesce(to_jsonb(m.sold_miles_below), 'null'::jsonb))
                  ELSE m.card END
             || jsonb_build_object('distance_mi', m.distance_mi, 'listing_mileage', m.listing_mileage,
                  'odometer', m.odometer, 'title_status', m.title_status, 'condition', m.condition,
                  'read_miles', m.read_miles,
                  -- The canonical slug (source_alias_mapping) for filters and toggles; 'source' stays the raw platform
                  -- that clients key their link rules on.
                  'source_slug', coalesce(sl.slug, m.source_platform)) AS c1
    ) c
  )
  SELECT jsonb_build_object(
    'as_of', now(),
    'since', v_since,
    'newest_at', v_newest_at,
    'newest_seen_at', v_newest_seen_at,
    'merit_model', (SELECT jsonb_build_object('version', m.version, 'horizon_days', m.horizon_days, 'base_rate', m.base_rate)
                    FROM public.listing_exit_models m WHERE m.active LIMIT 1),
    'window_hours', v_hours,
    'band_min_taste', v_band,
    'population', v_pop,
    'population_as_of', v_pop_as_of,
    'matching', v_matching,
    'new_since', v_new,
    'next', CASE WHEN v_sort = 'newest' AND cardinality(v_page) = v_limit
                 THEN (SELECT jsonb_build_object('listed_at', c.listed_at, 'id', c.event_id) FROM carded c ORDER BY c.ord DESC LIMIT 1) END,
    'rows', coalesce((SELECT jsonb_agg(c.row_json ORDER BY c.ord) FROM carded c), '[]'::jsonb)
  ) INTO v_out;
  RETURN v_out;
END
$function$
;

GRANT EXECUTE ON FUNCTION public.classified_ask_board(integer, double precision, double precision, integer, integer, text,
  text, integer, integer, text[], text[], timestamp with time zone, uuid, timestamp with time zone, smallint)
  TO anon, authenticated, service_role;

-- ── card_cohort_fold_run: the feed's whole ask window ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.card_cohort_fold_run(p_asks integer DEFAULT 1500)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  q public.card_market_price_quantiles;
  t0 timestamptz := clock_timestamp();
  now_ts timestamptz := now();
  chunk uuid[];
  n_live integer; n_asks integer; n_written integer;
BEGIN
  IF NOT pg_try_advisory_xact_lock(hashtext('card_cohort_fold_run')) THEN RETURN jsonb_build_object('skipped', 'locked'); END IF;

  -- The market's quantiles, refreshed once a day.
  SELECT * INTO q FROM public.card_market_price_quantiles ORDER BY as_of DESC LIMIT 1;
  IF q.as_of IS NULL OR q.as_of < now_ts - interval '1 day' THEN
    INSERT INTO public.card_market_price_quantiles (as_of, n, p50, p75, p90, p97, p99, reader)
    SELECT now_ts, s.n, s.x[1], s.x[2], s.x[3], s.x[4], s.x[5],
           'clean_vehicle_prices: is_sold and best_price > 0, every source and year'
      FROM (SELECT count(*)::integer AS n,
                   percentile_disc(ARRAY[0.5,0.75,0.9,0.97,0.99]) WITHIN GROUP (ORDER BY best_price) AS x
              FROM public.clean_vehicle_prices WHERE is_sold AND best_price > 0) s
    RETURNING * INTO q;
  END IF;

  CREATE TEMP TABLE IF NOT EXISTS _cc (
    vehicle_id uuid PRIMARY KEY, kind text, price numeric, price_basis text, family_resolved boolean,
    watchers integer, produced integer, rarity text, production_url text) ON COMMIT DROP;
  TRUNCATE _cc;

  -- Live lots: the price is the similar-sales median when the band rests on 5 or more sales, else the current bid.
  INSERT INTO _cc (vehicle_id, kind, price, price_basis, family_resolved)
  SELECT DISTINCT ON (id) id, 'live',
         CASE WHEN p50 IS NOT NULL AND comps >= 5 THEN p50 WHEN bid > 0 THEN bid END,
         CASE WHEN p50 IS NOT NULL AND comps >= 5 THEN 'market_pulse_live band_p50 (' || comps || ' similar sales)'
              WHEN bid > 0 THEN 'market_pulse_live current_bid' ELSE 'none' END,
         true
    FROM (SELECT (a->>0)::uuid id, nullif(a->>4,'')::numeric bid, nullif(a->>13,'')::numeric p50,
                 nullif(a->>16,'')::integer comps
            FROM jsonb_array_elements(public.market_pulse_live()->'auctions') a
           WHERE pg_input_is_valid(a->>0, 'uuid')) l;
  GET DIAGNOSTICS n_live = ROW_COUNT;

  -- Asks in the feed's 720-hour window (ExploreFeedPaging.askHours), the ones folded longest ago first: the asking price is the car's own price.
  INSERT INTO _cc (vehicle_id, kind, price, price_basis, family_resolved)
  SELECT a.vehicle_id, 'ask', a.current_price,
         CASE WHEN a.current_price IS NOT NULL THEN 'classified_asks_live current_price (' || a.source_platform || ')' ELSE 'none' END,
         a.family_id IS NOT NULL
    FROM public.classified_asks_live a
    LEFT JOIN LATERAL (SELECT max(c.as_of) AS last FROM public.vehicle_card_cohort c WHERE c.vehicle_id = a.vehicle_id) f ON true
   WHERE a.seen_at > now_ts - interval '720 hours' AND a.live_until > now_ts
   ORDER BY f.last NULLS FIRST, a.listed_at DESC
   LIMIT greatest(0, least(p_asks, 5000))
  ON CONFLICT (vehicle_id) DO NOTHING;
  GET DIAGNOSTICS n_asks = ROW_COUNT;

  -- The open lot's own watchers (auction_events_canonical), never vehicles.bat_watchers: a relisted car keeps its
  -- first listing's counts there (see 20261204141500).
  UPDATE _cc SET watchers = (
      SELECT nullif(ev.watchers, 0) FROM public.auction_events_canonical ev
       WHERE ev.vehicle_id = _cc.vehicle_id AND ev.source = 'bat'
         AND (ev.outcome = 'live' OR ev.auction_end_date > now_ts)
       ORDER BY ev.auction_end_date DESC NULLS LAST LIMIT 1)
   WHERE _cc.kind = 'live';

  -- Production rarity, 200 ids a read.
  FOR chunk IN
    SELECT array_agg(vehicle_id) FROM (SELECT vehicle_id, (row_number() OVER () - 1) / 200 AS g FROM _cc) s GROUP BY g
  LOOP
    UPDATE _cc SET produced = s.produced, rarity = s.tier, production_url = s.source_url
      FROM public.vehicle_card_scarcity(chunk) s WHERE s.vehicle_id = _cc.vehicle_id;
  END LOOP;

  WITH base AS (
    SELECT c.*, v.year, v.make, v.model, initcap(lower(v.canonical_body_style)) AS body,
           pp.bucket_key, pp.label AS bucket_label,
           CASE WHEN c.price IS NULL THEN 'no_price'
                WHEN c.price >= q.p99 THEN 'p99_plus' WHEN c.price >= q.p97 THEN 'p97_p99'
                WHEN c.price >= q.p90 THEN 'p90_p97' WHEN c.price >= q.p75 THEN 'p75_p90'
                WHEN c.price >= q.p50 THEN 'p50_p75' ELSE 'below_p50' END AS price_case,
           CASE WHEN v.year IS NULL THEN 'under_25'
                WHEN v.year < 1975 THEN 'pre_1975'
                WHEN extract(year FROM now_ts)::int - v.year >= 25 THEN 'classic_25' ELSE 'under_25' END AS age_case,
           coalesce(c.rarity, 'unrated') AS rarity_case,
           CASE WHEN cs.percentile_within_ymm IS NULL THEN 'not_witnessed'
                WHEN cs.percentile_within_ymm >= 75 THEN 'witnessed_top'
                WHEN cs.percentile_within_ymm <= 25 THEN 'witnessed_bottom' ELSE 'not_witnessed' END AS condition_case,
           CASE WHEN c.kind = 'ask' AND NOT c.family_resolved THEN 'unresolved' ELSE 'resolved' END AS identity_case
      FROM _cc c
      JOIN public.vehicles v ON v.id = c.vehicle_id AND v.deleted_at IS NULL
      LEFT JOIN public.card_price_points pp ON c.price >= pp.lo AND (pp.hi IS NULL OR c.price < pp.hi)
      LEFT JOIN LATERAL (SELECT s.percentile_within_ymm FROM public.vehicle_condition_scores s
                          WHERE s.vehicle_id = c.vehicle_id ORDER BY s.computed_at DESC LIMIT 1) cs ON true
  ), eng AS (
    SELECT b.*,
           CASE WHEN b.kind <> 'live' OR b.watchers IS NULL THEN 'none'
                WHEN percent_rank() OVER (PARTITION BY b.kind, b.bucket_key, (b.watchers IS NULL) ORDER BY b.watchers) >= 0.75 THEN 'top_quartile'
                WHEN percent_rank() OVER (PARTITION BY b.kind, b.bucket_key, (b.watchers IS NULL) ORDER BY b.watchers) <= 0.25 THEN 'bottom_quartile'
                ELSE 'middle' END AS engagement_case
      FROM base b
  ), pts AS (
    SELECT e.*,
           jsonb_build_object(
             'price',      jsonb_build_object('case', e.price_case,      'points', pp.points, 'basis', e.price_basis),
             'age',        jsonb_build_object('case', e.age_case,        'points', pa.points, 'basis', 'vehicles.year ' || coalesce(e.year::text, 'unknown')),
             'rarity',     jsonb_build_object('case', e.rarity_case,     'points', pr.points, 'basis', coalesce(e.produced::text || ' built', 'no production row'), 'url', e.production_url),
             'engagement', jsonb_build_object('case', e.engagement_case, 'points', pe.points, 'basis', CASE WHEN e.watchers IS NULL THEN 'no watcher count' ELSE e.watchers || ' watching (the open lot''s page, auction_events_canonical) against open lots in ' || coalesce(e.bucket_label, 'the same bucket') END),
             'condition',  jsonb_build_object('case', e.condition_case,  'points', pc.points, 'basis', 'vehicle_condition_scores (photo readings); seller claims excluded'),
             'identity',   jsonb_build_object('case', e.identity_case,   'points', pi.points, 'basis', CASE WHEN e.kind = 'ask' THEN 'classified_asks_live.family_id' ELSE 'auction house lot' END)
           ) AS points,
           (pp.points + pa.points + pr.points + pe.points + pc.points + pi.points)::smallint AS total
      FROM eng e
      JOIN public.card_dress_points pp ON pp.axis = 'price'      AND pp.case_key = e.price_case
      JOIN public.card_dress_points pa ON pa.axis = 'age'        AND pa.case_key = e.age_case
      JOIN public.card_dress_points pr ON pr.axis = 'rarity'     AND pr.case_key = e.rarity_case
      JOIN public.card_dress_points pe ON pe.axis = 'engagement' AND pe.case_key = e.engagement_case
      JOIN public.card_dress_points pc ON pc.axis = 'condition'  AND pc.case_key = e.condition_case
      JOIN public.card_dress_points pi ON pi.axis = 'identity'   AND pi.case_key = e.identity_case
  ), dressed AS (
    SELECT p.*, t.tier_key, t.cabinet, t.parallel_tier,
           t.frames[1 + ((hashtext(lower(coalesce(p.make,'')) || '|' || split_part(lower(coalesce(p.model,'')), ' ', 1))::bigint & 2147483647) % cardinality(t.frames))::int] AS frame_key,
           CASE WHEN p.year IS NOT NULL THEN (p.year / 10 * 10)::text || 's' END AS decade
      FROM pts p
      CROSS JOIN LATERAL (SELECT * FROM public.card_dress_tiers t WHERE t.min_points <= p.total
                           ORDER BY t.min_points DESC LIMIT 1) t
  ), final AS (
    SELECT d.*,
           concat_ws('|', coalesce(d.bucket_key, 'no_price'), coalesce(d.decade, 'no_year'), coalesce(lower(d.body), 'no_body')) AS cohort_key,
           concat_ws(' · ', coalesce(d.bucket_label, 'No price'), d.decade, d.body) AS cohort_label
      FROM dressed d
  ), changed AS (
    SELECT f.* FROM final f
    LEFT JOIN LATERAL (SELECT c.cohort_key, c.dress_tier, c.price, c.points_total, c.watchers, c.engagement_case
                         FROM public.vehicle_card_cohort c
                        WHERE c.vehicle_id = f.vehicle_id ORDER BY c.as_of DESC LIMIT 1) last ON true
     WHERE last.cohort_key IS NULL
        OR last.cohort_key <> f.cohort_key OR last.dress_tier <> f.tier_key
        OR last.price IS DISTINCT FROM f.price OR last.points_total <> f.total
        -- A row's basis cites its inputs: a new watcher count or engagement case is a new row, even at the same score.
        OR last.watchers IS DISTINCT FROM f.watchers OR last.engagement_case IS DISTINCT FROM f.engagement_case
  )
  INSERT INTO public.vehicle_card_cohort (vehicle_id, as_of, listing_kind, price, price_basis, price_bucket, market_quantiles,
    decade, body, cohort_key, cohort_label, produced, rarity_tier, production_url, watchers, engagement_case,
    condition_case, identity_case, points, points_total, dress_tier, cabinet, frame_key, parallel_tier)
  SELECT vehicle_id, now_ts, kind, price, price_basis, bucket_key, q.as_of, decade, body, cohort_key, cohort_label,
         produced, rarity_case, production_url, watchers, engagement_case, condition_case, identity_case, points, total,
         tier_key, cabinet, frame_key, parallel_tier
    FROM changed
  ON CONFLICT (vehicle_id, as_of) DO NOTHING;
  GET DIAGNOSTICS n_written = ROW_COUNT;

  RETURN jsonb_build_object('live', n_live, 'asks', n_asks, 'written', n_written, 'quantiles_as_of', q.as_of,
                            'ms', round(extract(epoch FROM clock_timestamp() - t0) * 1000));
END
$function$
;

DO $$
DECLARE j bigint;
BEGIN
  SELECT jobid INTO j FROM cron.job WHERE jobname = 'card-cohort-fold';
  IF j IS NOT NULL THEN
    PERFORM cron.alter_job(j, command =>
      $c$SET client_min_messages = error; SET statement_timeout = '50s'; SELECT public.card_cohort_fold_run(3000)$c$);
  END IF;
END $$;

-- ── card_cabinets: the cabinets on the board now ──────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.card_cabinets(p_hours integer DEFAULT 720, p_live_ids uuid[] DEFAULT NULL)
 RETURNS TABLE(cabinet smallint, cabinet_label text, tier_key text, live integer, asks integer, live_ids uuid[])
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET statement_timeout TO '15s'
AS $function$
  WITH shelf AS MATERIALIZED (
    SELECT DISTINCT ON (c.vehicle_id) c.vehicle_id, c.cabinet
      FROM public.vehicle_card_cohort c
     ORDER BY c.vehicle_id, c.as_of DESC
  ), live AS (
    -- The lots the caller's live board holds, else every open lot on record (auction_events closing in the next 30
    -- days; idx_auction_events_end_date, ~0.2 s, where market_pulse_live takes ~2 s).
    SELECT DISTINCT x AS vehicle_id FROM unnest(p_live_ids) x WHERE x IS NOT NULL
    UNION
    SELECT e.vehicle_id
      FROM public.auction_events e
     WHERE p_live_ids IS NULL AND e.duplicate_of IS NULL AND e.vehicle_id IS NOT NULL
       AND e.auction_end_date > now() AND e.auction_end_date < now() + interval '30 days'
  ), asks AS (
    SELECT DISTINCT f.vehicle_id
      FROM public.classified_asks_live f
     WHERE f.seen_at >= now() - make_interval(hours => least(greatest(coalesce(p_hours, 720), 1), 2160))
       AND f.live_until > now()
  ), board AS (
    SELECT coalesce(s.cabinet, 0)::smallint AS cabinet, 'live' AS kind, l.vehicle_id FROM live l LEFT JOIN shelf s USING (vehicle_id)
    UNION ALL
    SELECT coalesce(s.cabinet, 0)::smallint, 'ask', a.vehicle_id FROM asks a LEFT JOIN shelf s USING (vehicle_id)
  ), cabinets AS (
    (SELECT DISTINCT ON (t.cabinet) t.cabinet, t.cabinet_label, t.tier_key FROM public.card_dress_tiers t ORDER BY t.cabinet, t.min_points DESC)
    UNION ALL
    SELECT 0::smallint, 'Not shelved yet', NULL
  )
  SELECT c.cabinet, c.cabinet_label, c.tier_key,
         count(*) FILTER (WHERE b.kind = 'live')::integer AS live,
         count(*) FILTER (WHERE b.kind = 'ask')::integer AS asks,
         coalesce(array_agg(b.vehicle_id) FILTER (WHERE b.kind = 'live'), '{}') AS live_ids
    FROM cabinets c
    LEFT JOIN board b ON b.cabinet = c.cabinet
   GROUP BY c.cabinet, c.cabinet_label, c.tier_key
   ORDER BY CASE WHEN c.cabinet = 0 THEN 9 ELSE c.cabinet END
$function$;

COMMENT ON FUNCTION public.card_cabinets(integer, uuid[]) IS
  'The feed''s cabinets (card_dress_tiers.cabinet; 0 = no card_cohort row yet): per cabinet, the live lots (p_live_ids, the caller''s live board, else auction_events closing in the next 30 days) and the asks of classified_asks_live in the window on the board now, and the live lots'' vehicle ids. 20261204203500.';
GRANT EXECUTE ON FUNCTION public.card_cabinets(integer, uuid[]) TO anon, authenticated, service_role;

-- ── card_county_stats: the county's numbers, folded ahead ─────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.card_county_stats (
  county_fips text NOT NULL CHECK (county_fips ~ '^[0-9]{5}$'),
  make_key    text NOT NULL DEFAULT '',
  located     integer NOT NULL,
  sold_12m    integer NOT NULL DEFAULT 0,
  sold_p25    numeric,
  sold_p50    numeric,
  sold_p75    numeric,
  live_now    integer NOT NULL DEFAULT 0,
  asks_now    integer NOT NULL DEFAULT 0,
  zips        jsonb,
  folded_at   timestamptz NOT NULL DEFAULT now(),
  run_id      text NOT NULL,
  PRIMARY KEY (county_fips, make_key)
);
COMMENT ON TABLE public.card_county_stats IS
  'Fold (card_county_fold_run): one row per county with make_key '''' for every make, and one per lower(btrim(vehicles.make)) located there. located = public vehicles whose newest vehicle_location_observations row in the county has confidence >= 0.5 and is not a sighting; sold_* = auction_events outcome sold, not a duplicate, ended in the last 365 days, coalesce(winning_bid, hammer_price) > 0; live_now / asks_now = the newest vehicle_card_cohort row''s listing_kind for cars on the board (market_pulse_live, classified_asks_live 720 h); zips = located per 5-digit ZIP on the all-makes row. Rewritten per county by its fold.';
REVOKE ALL ON public.card_county_stats FROM anon, authenticated;
GRANT SELECT ON public.card_county_stats TO anon, authenticated;
GRANT ALL ON public.card_county_stats TO service_role;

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

  -- Sales of the last 365 days, read once for the run (one range scan instead of a probe per car per county).
  DROP TABLE IF EXISTS _ccs;
  CREATE TEMP TABLE _ccs ON COMMIT DROP AS
    SELECT e.vehicle_id, coalesce(e.winning_bid, e.hammer_price) AS price
      FROM public.auction_events e
     WHERE e.auction_end_date > now() - interval '365 days' AND e.auction_end_date <= now()
       AND e.duplicate_of IS NULL AND e.vehicle_id IS NOT NULL AND e.outcome = 'sold'
       AND coalesce(e.winning_bid, e.hammer_price) > 0;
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

COMMENT ON FUNCTION public.card_county_fold_run(integer) IS
  'Job (cron card-county-fold): refolds card_county_stats for the counties of the board''s cars, stalest first, each at most every 6 hours, within p_budget_ms. 20261204203500.';
REVOKE ALL ON FUNCTION public.card_county_fold_run(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.card_county_fold_run(integer) TO service_role;

-- ── card_county: the card's county and its numbers ────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.card_county(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  WITH v AS (
    SELECT v.id, lower(nullif(btrim(v.make), '')) AS make_key, nullif(btrim(v.make), '') AS make
      FROM public.vehicles v
     WHERE v.id = p_vehicle_id AND v.is_public AND v.deleted_at IS NULL
  ), h AS (
    -- The listing's own place first; a photo's GPS gives the county only, never its ZIP.
    SELECT o.county_fips, o.county_name, o.region_code, o.source_platform, o.source_type, o.observed_at,
           CASE WHEN o.source_type <> 'exif' AND btrim(o.postal_code) ~ '^[0-9]{5}(-[0-9]{4})?$'
                THEN substring(btrim(o.postal_code) FROM 1 FOR 5) END AS zip
      FROM public.vehicle_location_observations o, v
     WHERE o.vehicle_id = v.id AND o.county_fips ~ '^[0-9]{5}$' AND o.confidence >= 0.5 AND o.source_type <> 'sighting'
     ORDER BY (o.source_type = 'exif'), o.observed_at DESC NULLS LAST
     LIMIT 1
  )
  SELECT jsonb_build_object(
    'vehicle_id', v.id,
    'county_fips', h.county_fips,
    'county_name', h.county_name,
    'region_code', h.region_code,
    'zip', h.zip,
    'located_by', h.source_platform,
    'located_kind', h.source_type,
    'located_at', h.observed_at,
    'make', v.make,
    'all_makes', (SELECT to_jsonb(a) - 'county_fips' - 'make_key' - 'run_id' FROM public.card_county_stats a
                   WHERE a.county_fips = h.county_fips AND a.make_key = ''),
    'same_make', (SELECT to_jsonb(m) - 'county_fips' - 'make_key' - 'run_id' - 'zips' FROM public.card_county_stats m
                   WHERE m.county_fips = h.county_fips AND m.make_key = v.make_key)
  )
  FROM v LEFT JOIN h ON true
$function$;

COMMENT ON FUNCTION public.card_county(uuid) IS
  'The card''s county (vehicle_location_observations: the listing''s place first, a photo''s GPS for the county only) and its card_county_stats rows: every make, and the car''s make. NULL county when none is recorded; NULL numbers until the county is folded. 20261204203500.';
GRANT EXECUTE ON FUNCTION public.card_county(uuid) TO anon, authenticated, service_role;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'card-county-fold') THEN
    PERFORM cron.schedule('card-county-fold', '11-59/15 * * * *',
      $c$SET client_min_messages = error; SET statement_timeout = '55s'; SELECT public.card_county_fold_run(40000)$c$);
  END IF;
END $$;

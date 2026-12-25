-- Six readers a signed-out visitor can call stop answering for deleted cars.
--
-- Read on production 2026-12-25, signed out: a deleted car can keep is_public = true, and these functions run as their
-- owner, so row level security does not hide it. Each tested is_public alone:
--   search_vehicles_fuzzy, search_vehicles_smart, vehicles_by_filters   returned deleted cars with their photo address
--   search_vehicles_by_partial_vin   has the same condition (read in its source; a signed-out call times out)
--   market_pulse_filtered            showed a deleted car's photo, and about 5,900 of the 73,700 cars it counted for one
--                                    make were deleted; price_histogram, on the same screen, already leaves them out
--   get_daily_work_receipt           answered for a deleted car with its VIN and the day's photos and work
--
-- After: the first five skip deleted cars. The work receipt follows vehicle_publicly_readable(), the test the vehicles
-- policy uses, so the old links of a merged car still answer; the people tied to a car keep its receipts either way.
-- One condition per read changes. Names, arguments, columns, settings and grants stay.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

-- Refuse if one of them is neither the version this was written from nor this one.
DO $$
DECLARE
  r record;
BEGIN
  FOR r IN
    SELECT f.sig, f.was, f.becomes, md5(p.prosrc) AS now_md5
      FROM (VALUES
             ('public.search_vehicles_fuzzy(text,integer)', '3c9a3b5811766d85d3a264e6fb61c40d', '8f13c0f9a2529413a11de9ecdc4a1852'),
             ('public.search_vehicles_smart(text,integer,integer)', '64126b5f7cc7f6d22cb20cb77ab94b3e', 'd910f486549c8ffbd18ada6f123a5536'),
             ('public.search_vehicles_by_partial_vin(text,integer)', '5192eacce392c8615deab25f55baabeb', '2f00ce218947c9df8f1ea4b8421f1637'),
             ('public.vehicles_by_filters(jsonb,integer)', 'b9efe36deb880abe929db4fd4baf660f', '4537a1550e6780ebdfaa21af33d63c25'),
             ('public.market_pulse_filtered(text,jsonb,integer)', '657efc2ea29abd331199fcfcdde06024', 'b6f36b3fd5a60ff8310388271a24d83f'),
             ('public.get_daily_work_receipt(uuid,date)', 'f60ee60a375f6bd9ed9e746616e8a248', '5184c60b2921a73d07374da670b50e63')
           ) f(sig, was, becomes)
      LEFT JOIN pg_proc p ON p.oid = to_regprocedure(f.sig)
  LOOP
    IF r.now_md5 IS NULL OR r.now_md5 NOT IN (r.was, r.becomes) THEN
      RAISE EXCEPTION '% changed since 2026-12-25 (md5 %): rebuild this migration on its live body', r.sig, r.now_md5;
    END IF;
  END LOOP;
END $$;

CREATE OR REPLACE FUNCTION public.search_vehicles_fuzzy(p_query text, p_limit integer DEFAULT 10)
 RETURNS TABLE(vehicle_id uuid, year smallint, make text, model text, vin text, primary_image_url text, sale_price bigint, relevance real, match_source text, snippet text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_q text := lower(trim(p_query));
BEGIN
  IF trim(p_query) = '' THEN RETURN; END IF;

  -- Every public vehicle of one make and model scores the same, so rank the distinct names, keep the best p_limit,
  -- then read their current public vehicles through idx_vehicles_lower_make_model. The old body ranked every vehicle.
  RETURN QUERY
  WITH names AS (
    SELECT d.make_l, d.model_l, similarity(d.name_l, v_q) AS sim
    FROM public.mv_vehicle_name_dictionary d
    WHERE similarity(d.name_l, v_q) > 0.25
    ORDER BY sim DESC
    LIMIT p_limit
  )
  SELECT h.id, h.year::smallint, h.make, h.model, h.vin, h.primary_image_url, h.sale_price::bigint,
         (h.sim * 0.8)::real, 'fuzzy'::text, ''::text
  FROM (
    SELECT x.id, x.year, x.make, x.model, x.vin, x.primary_image_url, x.sale_price, n.sim
    FROM names n
    CROSS JOIN LATERAL (
      SELECT v.id, v.year, v.make, v.model, v.vin, v.primary_image_url, v.sale_price
      FROM public.vehicles v
      WHERE lower(v.make) = n.make_l AND lower(v.model) = n.model_l AND v.is_public = true AND v.deleted_at IS NULL
      LIMIT p_limit
    ) x
    WHERE n.model_l <> ''
    UNION ALL
    SELECT x.id, x.year, x.make, x.model, x.vin, x.primary_image_url, x.sale_price, n.sim
    FROM names n
    CROSS JOIN LATERAL (
      SELECT v.id, v.year, v.make, v.model, v.vin, v.primary_image_url, v.sale_price
      FROM public.vehicles v
      WHERE lower(v.make) = n.make_l AND (lower(v.model) IS NULL OR lower(v.model) = '') AND v.is_public = true AND v.deleted_at IS NULL
      LIMIT p_limit
    ) x
    WHERE n.model_l = ''
  ) h
  ORDER BY h.sim DESC
  LIMIT p_limit;
END;
$function$;

CREATE OR REPLACE FUNCTION public.search_vehicles_smart(p_query text, p_limit integer DEFAULT 50, p_offset integer DEFAULT 0)
 RETURNS TABLE(id uuid, year integer, make text, model text, vin text, status text, source text, sold_price integer, primary_image_url text, relevance double precision)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_query TEXT;
  v_make TEXT;
  v_model TEXT;
  v_tokens TEXT[];
  v_total_found INT := 0;
  v_batch_count INT := 0;
  v_tsquery tsquery;
BEGIN
  v_query := trim(p_query);
  IF v_query IS NULL OR v_query = '' THEN RETURN; END IF;

  v_tokens := string_to_array(v_query, ' ');

  -- Strategy 1: Exact make match
  RETURN QUERY
    SELECT v.id, v.year, v.make, v.model, v.vin, v.status, v.source,
           v.sold_price, v.primary_image_url, 0.95::FLOAT AS relevance
    FROM vehicles v
    WHERE v.is_public = true AND v.deleted_at IS NULL AND lower(v.make) = lower(v_query)
      AND (v.canonical_vehicle_type IS NULL OR v.canonical_vehicle_type IN ('CAR','TRUCK','SUV','VAN','MINIVAN'))
    ORDER BY v.sold_price DESC NULLS LAST, v.year DESC
    LIMIT p_limit OFFSET p_offset;
  GET DIAGNOSTICS v_batch_count = ROW_COUNT;
  v_total_found := v_total_found + v_batch_count;
  IF v_total_found >= p_limit THEN RETURN; END IF;

  -- Strategy 2: Make+model split
  IF array_length(v_tokens, 1) >= 2 THEN
    v_make := v_tokens[1];
    v_model := array_to_string(v_tokens[2:], ' ');
    RETURN QUERY
      SELECT v.id, v.year, v.make, v.model, v.vin, v.status, v.source,
             v.sold_price, v.primary_image_url, 0.90::FLOAT AS relevance
      FROM vehicles v
      WHERE v.is_public = true AND v.deleted_at IS NULL
        AND lower(v.make) = lower(v_make)
        AND lower(v.model) LIKE '%' || lower(v_model) || '%'
        AND (v.canonical_vehicle_type IS NULL OR v.canonical_vehicle_type IN ('CAR','TRUCK','SUV','VAN','MINIVAN'))
      ORDER BY v.sold_price DESC NULLS LAST, v.year DESC
      LIMIT p_limit - v_total_found
      OFFSET GREATEST(0, p_offset - v_total_found);
    GET DIAGNOSTICS v_batch_count = ROW_COUNT;
    v_total_found := v_total_found + v_batch_count;
    IF v_total_found >= p_limit THEN RETURN; END IF;
  END IF;

  -- Strategy 3: FTS via search_vector
  BEGIN
    v_tsquery := plainto_tsquery('english', v_query);
    IF v_tsquery IS NOT NULL AND v_tsquery::TEXT <> '' THEN
      RETURN QUERY
        SELECT v.id, v.year, v.make, v.model, v.vin, v.status, v.source,
               v.sold_price, v.primary_image_url,
               ts_rank(v.search_vector, v_tsquery)::FLOAT AS relevance
        FROM vehicles v
        WHERE v.is_public = true AND v.deleted_at IS NULL AND v.search_vector @@ v_tsquery
          AND (v.canonical_vehicle_type IS NULL OR v.canonical_vehicle_type IN ('CAR','TRUCK','SUV','VAN','MINIVAN'))
        ORDER BY relevance DESC, v.year DESC
        LIMIT p_limit - v_total_found
        OFFSET GREATEST(0, p_offset - v_total_found);
      GET DIAGNOSTICS v_batch_count = ROW_COUNT;
      v_total_found := v_total_found + v_batch_count;
    END IF;
  EXCEPTION WHEN OTHERS THEN
    NULL;
  END;

  -- Strategy 4: Trigram fallback (only if <5 results)
  IF v_total_found < 5 THEN
    RETURN QUERY
      SELECT v.id, v.year, v.make, v.model, v.vin, v.status, v.source,
             v.sold_price, v.primary_image_url,
             (0.7 * similarity(lower(v.make) || ' ' || lower(v.model), lower(v_query)))::FLOAT AS relevance
      FROM vehicles v
      WHERE v.is_public = true AND v.deleted_at IS NULL AND v.make IS NOT NULL AND v.model IS NOT NULL
        AND similarity(lower(v.make) || ' ' || lower(v.model), lower(v_query)) > 0.3
        AND (v.canonical_vehicle_type IS NULL OR v.canonical_vehicle_type IN ('CAR','TRUCK','SUV','VAN','MINIVAN'))
      ORDER BY relevance DESC, v.year DESC
      LIMIT p_limit - v_total_found
      OFFSET GREATEST(0, p_offset - v_total_found);
  END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION public.search_vehicles_by_partial_vin(partial_vin text, row_limit integer DEFAULT 10)
 RETURNS TABLE(id uuid, year integer, make text, model text, "trim" text, series text, vin text, mileage integer, color text, interior_color text, transmission text, engine_type text, drivetrain text, body_style text, sale_price numeric, is_public boolean, created_at timestamp with time zone, updated_at timestamp with time zone, primary_image_url text, discovery_url text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
AS $function$
  SELECT
    v.id, v.year, v.make, v.model, v.trim, v.series, v.vin, v.mileage,
    v.color, v.interior_color, v.transmission, v.engine_type,
    v.drivetrain, v.body_style, v.sale_price, v.is_public,
    v.created_at, v.updated_at, v.primary_image_url, v.discovery_url
  FROM vehicles v
  WHERE lower(v.vin) LIKE lower('%' || partial_vin || '%')
    AND v.is_public = true AND v.deleted_at IS NULL
  LIMIT row_limit;
$function$;

CREATE OR REPLACE FUNCTION public.vehicles_by_filters(p_filters jsonb DEFAULT '{}'::jsonb, p_limit integer DEFAULT 60)
 RETURNS TABLE(id uuid, year integer, make text, model text, "trim" text, primary_image_url text, city text, state text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  RETURN QUERY EXECUTE $query$
    WITH v AS (
      SELECT id, trim AS trm, make, model, year, city, state, sale_date, color_family, mileage,
             bat_watchers AS watchers,
             COALESCE(sale_price, sold_price, (CASE WHEN canonical_outcome IN ('sold', 'for_sale') THEN canonical_sold_price END)) AS price,
             primary_image_url AS img,
             CASE WHEN canonical_platform IN ('bat','cars-and-bids','barrett-jackson','mecum','bonhams','classiccars-com','gooding','rm-sothebys','broad-arrow') THEN 0 ELSE 1 END AS plat_rank
      FROM public.vehicles WHERE is_public AND deleted_at IS NULL AND primary_image_url IS NOT NULL AND primary_image_url <> ''
    )
    SELECT id, year, make, model, trm, img, city, state
    FROM v
    WHERE TRUE
      AND (NOT ($1 ? 'make') OR (make) = $1->>'make')
      AND (NOT ($1 ? 'model') OR (model) = $1->>'model')
      AND (NOT ($1 ? 'year') OR (year::text) = $1->>'year')
      AND (NOT ($1 ? 'metro') OR (city||', '||state) = $1->>'metro')
      AND (NOT ($1 ? 'dow') OR (to_char(sale_date,'Dy')) = $1->>'dow')
      AND (NOT ($1 ? 'color') OR (color_family) = $1->>'color')
      AND (NOT ($1 ? 'price') OR (CASE WHEN price IS NULL THEN NULL WHEN price<10000 THEN '<$10k' WHEN price<25000 THEN '$10-25k' WHEN price<50000 THEN '$25-50k' WHEN price<100000 THEN '$50-100k' WHEN price<250000 THEN '$100-250k' WHEN price<1000000 THEN '$250k-1M' ELSE '$1M+' END) = $1->>'price')
      AND (NOT ($1 ? 'mileage') OR (CASE WHEN mileage IS NULL THEN NULL WHEN mileage<1000 THEN 'Under 1k mi' WHEN mileage<10000 THEN '1-10k mi' WHEN mileage<50000 THEN '10-50k mi' WHEN mileage<100000 THEN '50-100k mi' WHEN mileage<150000 THEN '100-150k mi' ELSE '150k+ mi' END) = $1->>'mileage')
      AND (NOT ($1 ? 'popularity') OR (CASE WHEN watchers IS NULL THEN NULL WHEN watchers>=500 THEN '500+ watching' WHEN watchers>=200 THEN '200-499 watching' WHEN watchers>=100 THEN '100-199 watching' WHEN watchers>=50 THEN '50-99 watching' WHEN watchers>=10 THEN '10-49 watching' ELSE 'Under 10 watching' END) = $1->>'popularity')
    ORDER BY plat_rank, (price IS NULL), price DESC NULLS LAST
    LIMIT $2
  $query$ USING p_filters, p_limit;
END;
$function$;

CREATE OR REPLACE FUNCTION public.market_pulse_filtered(p_group_by text, p_filters jsonb DEFAULT '{}'::jsonb, p_limit integer DEFAULT 40)
 RETURNS TABLE(name text, count bigint, value bigint, median_price bigint, avg_year integer, image_url text, sell_through integer, total_value bigint, p25 bigint, p50 bigint, p75 bigint, price_n integer, watch_sum bigint, watch_n integer, auction_med bigint, market_med bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_filters jsonb := COALESCE(p_filters, '{}'::jsonb);
  v_grp_col text;
  v_pre_where text := 'is_public AND deleted_at IS NULL';
  v_post_where text := 'grp IS NOT NULL AND grp <> ''''';
  v_sql text;
  v_f_make text := v_filters->>'make';
  v_f_model text := v_filters->>'model';
  v_f_year text := v_filters->>'year';
  v_f_metro text := v_filters->>'metro';
  v_f_dow text := v_filters->>'dow';
  v_f_color text := v_filters->>'color';
  v_f_price text := v_filters->>'price';
  v_f_mileage text := v_filters->>'mileage';
  v_f_pop text := v_filters->>'popularity';
  c_price_bucket constant text :=
    'CASE WHEN price IS NULL THEN NULL WHEN price<10000 THEN ''<$10k'' WHEN price<25000 THEN ''$10-25k'' WHEN price<50000 THEN ''$25-50k'' WHEN price<100000 THEN ''$50-100k'' WHEN price<250000 THEN ''$100-250k'' WHEN price<1000000 THEN ''$250k-1M'' ELSE ''$1M+'' END';
  c_mileage_bucket constant text :=
    'CASE WHEN mileage IS NULL THEN NULL WHEN mileage<1000 THEN ''Under 1k mi'' WHEN mileage<10000 THEN ''1-10k mi'' WHEN mileage<50000 THEN ''10-50k mi'' WHEN mileage<100000 THEN ''50-100k mi'' WHEN mileage<150000 THEN ''100-150k mi'' ELSE ''150k+ mi'' END';
  c_pop_bucket constant text :=
    'CASE WHEN watchers IS NULL THEN NULL WHEN watchers>=500 THEN ''500+ watching'' WHEN watchers>=200 THEN ''200-499 watching'' WHEN watchers>=100 THEN ''100-199 watching'' WHEN watchers>=50 THEN ''50-99 watching'' WHEN watchers>=10 THEN ''10-49 watching'' ELSE ''Under 10 watching'' END';
BEGIN
  CASE p_group_by
    WHEN 'make' THEN
      v_grp_col := 'make';
      v_pre_where := v_pre_where || ' AND make IS NOT NULL AND make <> ''''';
    WHEN 'model' THEN
      v_grp_col := 'model';
      v_pre_where := v_pre_where || ' AND model IS NOT NULL AND model <> ''''';
    WHEN 'year' THEN
      v_grp_col := 'year::text';
      v_pre_where := v_pre_where || ' AND year IS NOT NULL';
    WHEN 'metro' THEN
      v_grp_col := '(city || '', '' || state)';
      v_pre_where := v_pre_where || ' AND city IS NOT NULL AND state IS NOT NULL';
    WHEN 'dow' THEN
      v_grp_col := 'to_char(sale_date, ''Dy'')';
      v_pre_where := v_pre_where || ' AND sale_date IS NOT NULL';
    WHEN 'color' THEN
      v_grp_col := 'color_family';
      v_pre_where := v_pre_where || ' AND color_family IS NOT NULL AND color_family <> ''''';
    WHEN 'price' THEN
      v_grp_col := c_price_bucket;
    WHEN 'mileage' THEN
      v_grp_col := c_mileage_bucket;
    WHEN 'popularity' THEN
      v_grp_col := c_pop_bucket;
    ELSE
      RETURN;
  END CASE;

  IF v_filters ? 'make' THEN
    v_pre_where := v_pre_where || ' AND make = $1';
  END IF;
  IF v_filters ? 'model' THEN
    v_pre_where := v_pre_where || ' AND model = $2';
  END IF;
  IF v_filters ? 'year' THEN
    IF v_f_year ~ '^[0-9]+$' THEN
      v_pre_where := v_pre_where || ' AND year = ($3)::integer';
    ELSE
      v_pre_where := v_pre_where || ' AND year::text = $3';
    END IF;
  END IF;
  IF v_filters ? 'metro' THEN
    v_pre_where := v_pre_where || ' AND (city || '', '' || state) = $4';
  END IF;
  IF v_filters ? 'dow' THEN
    v_pre_where := v_pre_where || ' AND to_char(sale_date, ''Dy'') = $5';
  END IF;
  IF v_filters ? 'color' THEN
    v_pre_where := v_pre_where || ' AND color_family = $6';
  END IF;
  IF v_filters ? 'price' THEN
    v_post_where := v_post_where || ' AND (' || c_price_bucket || ') = $7';
  END IF;
  IF v_filters ? 'mileage' THEN
    v_post_where := v_post_where || ' AND (' || c_mileage_bucket || ') = $8';
  END IF;
  IF v_filters ? 'popularity' THEN
    v_post_where := v_post_where || ' AND (' || c_pop_bucket || ') = $9';
  END IF;

  v_sql := format($q$
    WITH base AS (
      SELECT make, model, year, city, state, sale_date, color_family, mileage,
             bat_watchers AS watchers,
             (sale_status = 'sold' OR auction_status = 'sold') AS is_sold,
             COALESCE(sale_price, sold_price, (CASE WHEN canonical_outcome IN ('sold', 'for_sale') THEN canonical_sold_price END)) AS price,
             primary_image_url AS img,
             CASE WHEN canonical_platform IN ('bat','cars-and-bids','barrett-jackson','mecum','bonhams','classiccars-com','gooding','rm-sothebys','broad-arrow') THEN 0 ELSE 1 END AS plat_rank,
             lower(source) = ANY (ARRAY[
               'bat','bring_a_trailer','bringatrailer','mecum','barrett-jackson','cars_and_bids',
               'bonhams','rm-sothebys','gooding','leake','silver-auctions','kruse','auctions-america',
               'mccormicks','russo-and-steele','pcarmarket','gaa-classic-cars','palm-springs-exotic',
               'themarket-bonhams','h-and-h','coys','worldwide-auctioneers','shannons','broad_arrow',
               'artcurial','collecting_cars','branson-auctions','midamerica','gpk-auctions','historics',
               'hollywood-car-auction','sbx-cars','grand-prix-classics','carlisle']) AS is_auction,
             lower(source) = ANY (ARRAY[
               'facebook_marketplace','facebook-marketplace','facebook-saved','classiccars-com',
               'classiccars.com','craigslist','ksl','jamesedition','erclassics','hemmings','ebay',
               'classic-com','dealer_website','barnfinds','classic-driver','dupont registry',
               'autotrader','cars_com']) AS is_marketplace
      FROM public.vehicles
      WHERE %s
    ),
    v AS (
      SELECT (%s) AS grp, year, watchers, is_sold, price, img, plat_rank, is_auction, is_marketplace, mileage
      FROM base
    ),
    agg AS (
      SELECT
        grp AS name,
        count(*)::bigint AS cnt,
        percentile_cont(ARRAY[0.25, 0.5, 0.75]) WITHIN GROUP (ORDER BY price) AS pcts,
        round(avg(year))::integer AS avg_year,
        min(
          CASE WHEN img IS NOT NULL AND img <> '' THEN
            (CASE WHEN plat_rank = 0 THEN '0' ELSE '1' END) || ':' ||
            CASE
              WHEN price IS NULL THEN '2:000000000000000000'
              WHEN price >= 0 THEN '0:' || lpad((999999999999999999::numeric - least(round(price * 100), 999999999999999999::numeric))::bigint::text, 18, '0')
              ELSE '1:' || lpad(least(round(-price * 100), 999999999999999999::numeric)::bigint::text, 18, '0')
            END || ':' || img
          END
        ) AS best_img_key,
        round(100.0 * count(*) FILTER (WHERE is_sold) / count(*))::integer AS sell_through,
        sum(price) FILTER (WHERE price IS NOT NULL)::bigint AS total_value,
        count(*) FILTER (WHERE price IS NOT NULL)::integer AS price_n,
        sum(watchers) FILTER (WHERE watchers IS NOT NULL)::bigint AS watch_sum,
        count(*) FILTER (WHERE watchers IS NOT NULL)::integer AS watch_n,
        percentile_cont(0.5) WITHIN GROUP (ORDER BY price) FILTER (WHERE is_auction)::bigint AS auction_med,
        percentile_cont(0.5) WITHIN GROUP (ORDER BY price) FILTER (WHERE is_marketplace)::bigint AS market_med
      FROM v
      WHERE %s
      GROUP BY grp
      ORDER BY count(*) DESC
      LIMIT $10
    )
    SELECT
      name,
      cnt AS count,
      cnt AS value,
      pcts[2]::bigint AS median_price,
      avg_year,
      substr(best_img_key, 24) AS image_url,
      sell_through,
      total_value,
      pcts[1]::bigint AS p25,
      pcts[2]::bigint AS p50,
      pcts[3]::bigint AS p75,
      price_n,
      watch_sum,
      watch_n,
      auction_med,
      market_med
    FROM agg
  $q$, v_pre_where, v_grp_col, v_post_where);

  RETURN QUERY EXECUTE v_sql
    USING v_f_make, v_f_model, v_f_year, v_f_metro, v_f_dow, v_f_color, v_f_price, v_f_mileage, v_f_pop, p_limit;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_daily_work_receipt(p_vehicle_id uuid, p_date date DEFAULT CURRENT_DATE)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  result jsonb;
  v_uid uuid := auth.uid();
  v_money boolean := false;
  v_visible boolean := false;
  v_session_id uuid;
  v_vehicle_info jsonb;
  v_photos jsonb;
  v_receipts jsonb;
  v_events jsonb;
  v_line_items jsonb;
  v_session_info jsonb;
BEGIN
  -- Get vehicle info
  SELECT jsonb_build_object(
    'id', v.id,
    'year', v.year,
    'make', v.make,
    'model', v.model,
    'vin', v.vin,
    'trim', v.trim
  ) INTO v_vehicle_info
  FROM vehicles v WHERE v.id = p_vehicle_id;

  IF v_vehicle_info IS NULL THEN
    RETURN jsonb_build_object('error', 'Vehicle not found');
  END IF;

  -- Money is the owner's (owner rule, 2026-09-28): costs, receipts and line-item prices reach the
  -- signed-in owner, uploader or a contributor with access; every other caller gets the same record
  -- with its money masked. A private or deleted vehicle reads as NULL for anyone its policies exclude.
  SELECT v_uid IS NOT NULL AND (v.user_id = v_uid OR v.owner_id = v_uid OR v.uploaded_by = v_uid
           OR public.vehicle_user_has_access(v.id, v_uid)),
         public.vehicle_publicly_readable(v.is_public, v.deleted_at, v.merged_into_vehicle_id)
    INTO v_money, v_visible
  FROM vehicles v WHERE v.id = p_vehicle_id;
  IF NOT (coalesce(v_visible, false) OR coalesce(v_money, false)) THEN
    RETURN NULL;
  END IF;

  -- Get work session for this date (if exists)
  SELECT id INTO v_session_id
  FROM work_sessions
  WHERE vehicle_id = p_vehicle_id
  AND session_date = p_date
  LIMIT 1;

  -- Get session info
  SELECT jsonb_build_object(
    'id', ws.id,
    'title', ws.title,
    'session_date', ws.session_date,
    'start_time', ws.start_time,
    'end_time', ws.end_time,
    'duration_minutes', ws.duration_minutes,
    'work_type', ws.work_type,
    'work_description', ws.work_description,
    'status', ws.status,
    'total_parts_cost', ws.total_parts_cost,
    'total_labor_cost', ws.total_labor_cost,
    'total_job_cost', ws.total_job_cost,
    'image_count', ws.image_count
  ) INTO v_session_info
  FROM work_sessions ws
  WHERE ws.id = v_session_id;

  -- Get photos for this date (with thumbnails)
  -- FILTER: exclude gate-rejected, personal, duplicate, and superseded images.
  SELECT COALESCE(jsonb_agg(
    jsonb_build_object(
      'id', vi.id,
      'image_url', vi.image_url,
      'thumbnail_url', COALESCE(vi.thumbnail_url, vi.image_url),
      'taken_at', vi.taken_at,
      'source', vi.source,
      'file_name', vi.file_name,
      'area', vi.area,
      'part', vi.part,
      'operation', vi.operation,
      'fabrication_stage', vi.fabrication_stage,
      'image_type', vi.image_type,
      'category', vi.category,
      'caption', vi.caption
    ) ORDER BY vi.taken_at
  ), '[]'::jsonb) INTO v_photos
  FROM vehicle_images vi
  WHERE vi.vehicle_id = p_vehicle_id
  AND vi.taken_at::date = p_date
  AND (vi.vision_gate_status IS NULL OR vi.vision_gate_status::text NOT IN ('rejected_personal', 'rejected_misattributed'))
  AND vi.is_duplicate IS NOT TRUE
  AND vi.is_superseded IS NOT TRUE
  -- A sensitive photo (a document, a private thread photo) reaches only the tied viewers (20261202221500).
  AND (vi.is_sensitive IS NOT TRUE OR v_money);

  -- Get receipts/parts for this date
  SELECT COALESCE(jsonb_agg(
    jsonb_build_object(
      'id', r.id,
      'vendor_name', r.vendor_name,
      'receipt_date', r.receipt_date,
      'total', r.total,
      'total_amount', r.total_amount,
      'items', r.raw_json->'items',
      'order_number', COALESCE(r.raw_json->>'order_number', r.invoice_number),
      'payment_method', r.payment_method
    ) ORDER BY r.vendor_name
  ), '[]'::jsonb) INTO v_receipts
  FROM receipts r
  WHERE r.vehicle_id = p_vehicle_id
  AND r.receipt_date = p_date;

  -- Get component events for this date
  SELECT COALESCE(jsonb_agg(
    jsonb_build_object(
      'id', ce.id,
      'event_type', ce.event_type,
      'event_date', ce.event_date,
      'description', ce.description,
      'component_table', ce.component_table,
      'cost_cents', ce.cost_cents,
      'work_order_id', ce.work_order_id
    ) ORDER BY ce.event_date
  ), '[]'::jsonb) INTO v_events
  FROM component_events ce
  WHERE ce.work_order_id IN (
    SELECT wo.id FROM work_orders wo WHERE wo.vehicle_id = p_vehicle_id
  )
  AND ce.event_date = p_date;

  -- Get work order line items that are relevant to this date's events
  SELECT COALESCE(jsonb_agg(
    jsonb_build_object(
      'line_number', li.line_number,
      'task_type', li.task_type,
      'task_description', li.task_description,
      'hours_labor', li.hours_labor,
      'parts_cost_cents', li.parts_cost_cents,
      'total_cost_cents', li.total_cost_cents,
      'status', li.status,
      'notes', li.notes
    ) ORDER BY li.line_number
  ), '[]'::jsonb) INTO v_line_items
  FROM work_order_line_items li
  WHERE li.component_event_id IN (
    SELECT ce.id FROM component_events ce
    WHERE ce.work_order_id IN (
      SELECT wo.id FROM work_orders wo WHERE wo.vehicle_id = p_vehicle_id
    )
    AND ce.event_date = p_date
  );

  -- Build the final receipt
  result := jsonb_build_object(
    'receipt_date', p_date,
    'vehicle', v_vehicle_info,
    'work_session', COALESCE(v_session_info, 'null'::jsonb),
    'photos', v_photos,
    'photo_count', jsonb_array_length(v_photos),
    'receipts', v_receipts,
    'parts_count', (
      SELECT COALESCE(sum(jsonb_array_length(r.raw_json->'items')), 0)
      FROM receipts r
      WHERE r.vehicle_id = p_vehicle_id AND r.receipt_date = p_date AND NOT public.receipt_doc_kind_quoted(r.document_kind)
    ),
    'parts_total', (
      SELECT COALESCE(sum(r.total::numeric), 0)
      FROM receipts r
      WHERE r.vehicle_id = p_vehicle_id AND r.receipt_date = p_date AND NOT public.receipt_doc_kind_quoted(r.document_kind)
    ),
    'component_events', v_events,
    'line_items', v_line_items,
    'summary', jsonb_build_object(
      'has_photos', jsonb_array_length(v_photos) > 0,
      'has_parts', jsonb_array_length(v_receipts) > 0,
      'has_events', jsonb_array_length(v_events) > 0,
      'has_session', v_session_id IS NOT NULL,
      'activity_level', CASE
        WHEN jsonb_array_length(v_photos) > 20 THEN 'heavy'
        WHEN jsonb_array_length(v_photos) > 5 THEN 'moderate'
        WHEN jsonb_array_length(v_photos) > 0 THEN 'light'
        WHEN jsonb_array_length(v_receipts) > 0 THEN 'parts_only'
        ELSE 'no_activity'
      END
    )
  );

  IF NOT coalesce(v_money, false) THEN
    result := public.jsonb_mask_money(result);
  END IF;
  RETURN result || jsonb_build_object('money_masked', NOT coalesce(v_money, false));
END;
$function$;

COMMIT;

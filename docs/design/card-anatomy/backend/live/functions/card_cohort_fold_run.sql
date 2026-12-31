-- A copy of the live function body, read 2026-12-30 (AST). Not a migration: read the live function before changing it.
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

  -- W78C (2026-12-23): Prevent Parallel Hash from duplicating the 302k-row vehicle_card_cohort Unique scan
  -- across leader + worker (loops=2 -> loops=1 cuts dirty-asks scan from 131.7k -> 68.7k buffers, 3.75s -> 0.36s).
  PERFORM set_config('max_parallel_workers_per_gather', '0', true);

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
    watchers integer, produced integer, rarity text, production_url text,
    own_price numeric, own_price_basis text,
    v_loaded boolean DEFAULT false,
    year integer, make text, model text, normalized_model text,
    canonical_make_id uuid, canonical_body_style text,
    is_public boolean, merged_into_vehicle_id uuid, listing_kind text) ON COMMIT DROP;
  TRUNCATE _cc;

  -- Live lots: the price is the similar-sales median when the band rests on 5 or more sales, else the current bid.
  INSERT INTO _cc (vehicle_id, kind, price, price_basis, family_resolved, own_price, own_price_basis)
  SELECT DISTINCT ON (id) id, 'live',
         CASE WHEN p50 IS NOT NULL AND comps >= 5 THEN p50 WHEN bid > 0 THEN bid END,
         CASE WHEN p50 IS NOT NULL AND comps >= 5 THEN 'market_pulse_live band_p50 (' || comps || ' similar sales)'
              WHEN bid > 0 THEN 'market_pulse_live current_bid' ELSE 'none' END,
         true,
         -- The lot's own price is its current bid; the cohort price above is the similar-sales median, kept for bucketing.
         CASE WHEN bid > 0 THEN bid END,
         CASE WHEN bid > 0 THEN 'market_pulse_live current_bid' END
    FROM (SELECT (a->>0)::uuid id, nullif(a->>4,'')::numeric bid, nullif(a->>13,'')::numeric p50,
                 nullif(a->>16,'')::integer comps
            FROM jsonb_array_elements(public.market_pulse_live()->'auctions') a
           WHERE pg_input_is_valid(a->>0, 'uuid')) l;
  GET DIAGNOSTICS n_live = ROW_COUNT;

  -- Asks in the feed's 720-hour window (ExploreFeedPaging.askHours): select only dirty asks (never folded,
  -- or price / identity_case / listing_kind / condition_case drifted from latest vehicle_card_cohort row)
  -- using covering index idx_vehicle_card_cohort_vid_asof_dirty_cov. Eliminates the Dec-4 starvation loop
  -- where unchanged oldest-as_of asks were re-evaluated forever while drifted asks were never reached.
  WITH latest_cohort AS (
    SELECT DISTINCT ON (c.vehicle_id)
           c.vehicle_id, c.as_of, c.price, c.identity_case, c.listing_kind, c.condition_case
      FROM public.vehicle_card_cohort c
     ORDER BY c.vehicle_id, c.as_of DESC
  ),
  latest_cond AS (
    SELECT DISTINCT ON (s.vehicle_id) s.vehicle_id,
           CASE WHEN s.percentile_within_ymm IS NULL THEN 'not_witnessed'
                WHEN s.percentile_within_ymm >= 75 THEN 'witnessed_top'
                WHEN s.percentile_within_ymm <= 25 THEN 'witnessed_bottom' ELSE 'not_witnessed' END AS cond_case
      FROM public.vehicle_condition_scores s
     ORDER BY s.vehicle_id, s.computed_at DESC
  )
  INSERT INTO _cc (vehicle_id, kind, price, price_basis, family_resolved, own_price, own_price_basis)
  SELECT a.vehicle_id, 'ask', a.current_price,
         CASE WHEN a.current_price IS NOT NULL THEN 'classified_asks_live current_price (' || a.source_platform || ')' ELSE 'none' END,
         a.family_id IS NOT NULL,
         a.current_price,
         CASE WHEN a.current_price IS NOT NULL THEN 'classified_asks_live current_price (' || a.source_platform || ')' END
    FROM public.classified_asks_live a
    LEFT JOIN latest_cohort f ON f.vehicle_id = a.vehicle_id
    LEFT JOIN latest_cond lc ON lc.vehicle_id = a.vehicle_id
   WHERE a.seen_at > now_ts - interval '720 hours' AND a.live_until > now_ts
     AND (f.as_of IS NULL
          OR a.current_price IS DISTINCT FROM f.price
          OR (CASE WHEN a.family_id IS NOT NULL THEN 'resolved' ELSE 'unresolved' END) IS DISTINCT FROM f.identity_case
          OR f.listing_kind IS DISTINCT FROM 'ask'
          OR coalesce(lc.cond_case, 'not_witnessed') IS DISTINCT FROM f.condition_case)
   ORDER BY (f.as_of IS NOT NULL), f.as_of NULLS FIRST, a.listed_at DESC
   LIMIT greatest(0, least(p_asks, 5000))
  ON CONFLICT (vehicle_id) DO NOTHING;
  GET DIAGNOSTICS n_asks = ROW_COUNT;

  -- Hydrate vehicles columns in a single pass (avoids joining public.vehicles twice in scarcity + base).
  UPDATE _cc c
     SET v_loaded = true,
         year = v.year,
         make = v.make,
         model = v.model,
         normalized_model = v.normalized_model,
         canonical_make_id = v.canonical_make_id,
         canonical_body_style = v.canonical_body_style,
         is_public = v.is_public,
         merged_into_vehicle_id = v.merged_into_vehicle_id,
         listing_kind = v.listing_kind
    FROM public.vehicles v
   WHERE v.id = c.vehicle_id AND v.deleted_at IS NULL;
  DELETE FROM _cc WHERE NOT v_loaded;

  -- The open lot's own watchers (auction_events_canonical), never vehicles.bat_watchers: a relisted car keeps its
  -- first listing's counts there (see 20261204141500). Set-based DISTINCT ON instead of per-row correlated subquery.
  UPDATE _cc c
     SET watchers = w.watchers
    FROM (
      SELECT DISTINCT ON (ev.vehicle_id) ev.vehicle_id, nullif(ev.watchers, 0) AS watchers
        FROM public.auction_events_canonical ev
       WHERE ev.vehicle_id IN (SELECT vehicle_id FROM _cc WHERE kind = 'live')
         AND ev.source = 'bat'
         AND (ev.outcome = 'live' OR ev.auction_end_date > now_ts)
       ORDER BY ev.vehicle_id, ev.auction_end_date DESC NULLS LAST
    ) w
   WHERE c.vehicle_id = w.vehicle_id AND c.kind = 'live';

  -- Production rarity, 200 ids a read: prefilter to vehicles matching (make, year, model_key) in
  -- card_production_scope_reviews (exact necessary condition of vehicle_card_production_evidence).
  FOR chunk IN
    WITH scope_keys AS (
      SELECT DISTINCT lower(m.canonical_name) AS make_l, m.id AS make_id, r.model_year, r.model_key
        FROM private.card_production_scope_reviews r
        JOIN public.canonical_makes m ON m.id = r.make_id AND m.is_active
    ),
    elig AS (
      SELECT c.vehicle_id, (row_number() OVER () - 1) / 200 AS g
        FROM _cc c
       WHERE c.is_public IS TRUE
         AND c.merged_into_vehicle_id IS NULL
         AND c.listing_kind IS DISTINCT FROM 'non_vehicle_item'
         AND EXISTS (
           SELECT 1 FROM scope_keys sk
            WHERE sk.make_l = lower(btrim(c.make))
              AND (c.canonical_make_id IS NULL OR c.canonical_make_id = sk.make_id)
              AND sk.model_year = c.year
              AND (lower(btrim(c.model)) = sk.model_key
                   OR NULLIF(lower(btrim(c.normalized_model)), '') = sk.model_key
                   OR starts_with(lower(btrim(c.model)), sk.model_key || ' '))
         )
    )
    SELECT array_agg(vehicle_id) FROM elig GROUP BY g
  LOOP
    UPDATE _cc SET produced = s.produced, rarity = s.tier, production_url = s.source_url
      FROM public.vehicle_card_scarcity(chunk) s WHERE s.vehicle_id = _cc.vehicle_id;
  END LOOP;

  WITH latest_cond AS (
    SELECT DISTINCT ON (s.vehicle_id) s.vehicle_id, s.percentile_within_ymm
      FROM public.vehicle_condition_scores s
     ORDER BY s.vehicle_id, s.computed_at DESC
  ),
  base AS (
    SELECT c.vehicle_id, c.kind, c.price, c.price_basis, c.family_resolved,
           c.watchers, c.produced, c.rarity, c.production_url, c.own_price, c.own_price_basis,
           c.year, c.make, c.model, initcap(lower(c.canonical_body_style)) AS body,
           pp.bucket_key, pp.label AS bucket_label,
           CASE WHEN c.price IS NULL THEN 'no_price'
                WHEN c.price >= q.p99 THEN 'p99_plus' WHEN c.price >= q.p97 THEN 'p97_p99'
                WHEN c.price >= q.p90 THEN 'p90_p97' WHEN c.price >= q.p75 THEN 'p75_p90'
                WHEN c.price >= q.p50 THEN 'p50_p75' ELSE 'below_p50' END AS price_case,
           CASE WHEN c.year IS NULL THEN 'under_25'
                WHEN c.year < 1975 THEN 'pre_1975'
                WHEN extract(year FROM now_ts)::int - c.year >= 25 THEN 'classic_25' ELSE 'under_25' END AS age_case,
           coalesce(c.rarity, 'unrated') AS rarity_case,
           CASE WHEN cs.percentile_within_ymm IS NULL THEN 'not_witnessed'
                WHEN cs.percentile_within_ymm >= 75 THEN 'witnessed_top'
                WHEN cs.percentile_within_ymm <= 25 THEN 'witnessed_bottom' ELSE 'not_witnessed' END AS condition_case,
           CASE WHEN c.kind = 'ask' AND NOT c.family_resolved THEN 'unresolved' ELSE 'resolved' END AS identity_case
      FROM _cc c
      LEFT JOIN public.card_price_points pp ON c.price >= pp.lo AND (pp.hi IS NULL OR c.price < pp.hi)
      LEFT JOIN latest_cond cs ON cs.vehicle_id = c.vehicle_id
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
    LEFT JOIN LATERAL (SELECT c.cohort_key, c.dress_tier, c.price, c.points_total, c.watchers, c.engagement_case,
                              c.produced, c.rarity_tier, c.production_url, c.identity_case, c.listing_kind, c.condition_case
                         FROM public.vehicle_card_cohort c
                        WHERE c.vehicle_id = f.vehicle_id ORDER BY c.as_of DESC LIMIT 1) last ON true
     WHERE last.cohort_key IS NULL
        OR last.cohort_key <> f.cohort_key OR last.dress_tier <> f.tier_key
        OR last.price IS DISTINCT FROM f.price OR last.points_total <> f.total
        -- A row's basis cites its inputs: a new watcher count or engagement case is a new row, even at the same score.
        OR last.watchers IS DISTINCT FROM f.watchers OR last.engagement_case IS DISTINCT FROM f.engagement_case
        OR last.produced IS DISTINCT FROM f.produced OR last.rarity_tier IS DISTINCT FROM f.rarity_case
        OR last.production_url IS DISTINCT FROM f.production_url
        OR last.identity_case IS DISTINCT FROM f.identity_case
        OR last.listing_kind IS DISTINCT FROM f.kind
        OR last.condition_case IS DISTINCT FROM f.condition_case
  )
  INSERT INTO public.vehicle_card_cohort (vehicle_id, as_of, listing_kind, price, price_basis, price_bucket, market_quantiles,
    decade, body, cohort_key, cohort_label, produced, rarity_tier, production_url, watchers, engagement_case,
    condition_case, identity_case, points, points_total, dress_tier, cabinet, frame_key, parallel_tier,
    own_price, own_price_basis)
  SELECT vehicle_id, now_ts, kind, price, price_basis, bucket_key, q.as_of, decade, body, cohort_key, cohort_label,
         produced, rarity_case, production_url, watchers, engagement_case, condition_case, identity_case, points, total,
         tier_key, cabinet, frame_key, parallel_tier, own_price, own_price_basis
    FROM changed
  ON CONFLICT (vehicle_id, as_of) DO NOTHING;
  GET DIAGNOSTICS n_written = ROW_COUNT;

  RETURN jsonb_build_object('live', n_live, 'asks', n_asks, 'written', n_written, 'quantiles_as_of', q.as_of,
                            'ms', round(extract(epoch FROM clock_timestamp() - t0) * 1000));
END
$function$

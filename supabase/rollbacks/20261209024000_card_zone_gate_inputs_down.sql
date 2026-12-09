-- Reverts 20261209024000_card_zone_gate_inputs.sql: the fold and readiness bodies go back, the alias rows and columns go.
BEGIN;
SET LOCAL lock_timeout = '5s';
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
    LEFT JOIN LATERAL (SELECT c.cohort_key, c.dress_tier, c.price, c.points_total, c.watchers, c.engagement_case, c.produced, c.rarity_tier, c.production_url
                         FROM public.vehicle_card_cohort c
                        WHERE c.vehicle_id = f.vehicle_id ORDER BY c.as_of DESC LIMIT 1) last ON true
     WHERE last.cohort_key IS NULL
        OR last.cohort_key <> f.cohort_key OR last.dress_tier <> f.tier_key
        OR last.price IS DISTINCT FROM f.price OR last.points_total <> f.total
        -- A row's basis cites its inputs: a new watcher count or engagement case is a new row, even at the same score.
        OR last.watchers IS DISTINCT FROM f.watchers OR last.engagement_case IS DISTINCT FROM f.engagement_case
        OR last.produced IS DISTINCT FROM f.produced OR last.rarity_tier IS DISTINCT FROM f.rarity_case
        OR last.production_url IS DISTINCT FROM f.production_url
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
CREATE OR REPLACE FUNCTION public.card_zone_readiness(p_vehicle_ids uuid[])
RETURNS TABLE (vehicle_id uuid, zone_key text, status text, absence_action text, missing text[])
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $fn$
WITH v AS (
  SELECT x.id, x.year, x.make, coalesce(nullif(btrim(x.normalized_model),''), btrim(x.model)) AS model_line, x.model_source,
         x.canonical_make_id, x.horsepower,
         CASE WHEN x.auction_end_date ~ '^\d{4}-\d{2}-\d{2}' THEN left(x.auction_end_date, 10)::date END AS ends_on, x.auction_status, x.sale_status,
         coalesce(nullif(btrim(x.listing_location),''), nullif(btrim(concat_ws(', ', nullif(btrim(x.city),''), nullif(btrim(x.state),''))),'')) AS place,
         lower(regexp_replace(coalesce(x.listing_source, x.auction_source, x.platform_source, x.source, ''), '[^A-Za-z0-9]', '', 'g')) AS source_key
  FROM public.vehicles x
  WHERE x.id = ANY (p_vehicle_ids[1:500]) AND x.deleted_at IS NULL
),
mk AS (
  SELECT v.id, m.canonical_name, m.display_name
  FROM v JOIN public.canonical_makes m ON m.id = v.canonical_make_id
),
tax AS (   -- the exact model line in the taxonomy for that make and model year
  SELECT DISTINCT ON (v.id) v.id, cm.id AS canonical_model_id, cm.canonical_model
  FROM v JOIN mk ON mk.id = v.id
  JOIN public.canonical_models cm
    ON lower(cm.make) IN (lower(mk.canonical_name), lower(coalesce(mk.display_name, mk.canonical_name)))
   AND v.year BETWEEN coalesce(cm.year_start, 0) AND coalesce(cm.year_end, 9999)
   AND (lower(v.model_line) = lower(cm.canonical_model)
        OR lower(v.model_line) = lower(btrim(cm.canonical_model || ' ' || coalesce(cm.canonical_series, '')))
        OR lower(v.model_line) = ANY (SELECT lower(a) FROM unnest(coalesce(cm.aliases, '{}'::text[])) a))
  ORDER BY v.id, (cm.year_end IS NULL), (coalesce(cm.year_end, 9999) - coalesce(cm.year_start, 0))
),
lettering AS (  -- the brand's own model lettering, where the brand's lettering for that model is recorded
  SELECT v.id,
         bool_or(true) AS recorded,
         bool_or(im.vetted AND im.svg_markup IS NOT NULL AND v.year BETWEEN im.year_start AND coalesce(im.year_end, 9999)) AS covers_year
  FROM v JOIN mk ON mk.id = v.id JOIN tax ON tax.id = v.id
  JOIN public.vehicle_identity_marks im
    ON lower(im.brand) IN (lower(mk.canonical_name), lower(coalesce(mk.display_name, mk.canonical_name)))
   AND im.mark_kind = 'model_wordmark' AND lower(im.family) = lower(tax.canonical_model)
  GROUP BY v.id
),
make_mark AS (  -- a period-correct vector make mark for that model year (brand_marks; no current-only mark for an older car)
  SELECT v.id,
         EXISTS (SELECT 1 FROM public.brand_marks b
                 WHERE b.usable AND b.is_vector AND b.mark_role IN ('make', 'emblem')
                   AND lower(b.brand) IN (lower(mk.canonical_name), lower(coalesce(mk.display_name, mk.canonical_name)))
                   AND ((b.era_basis = 'evidenced' AND v.year BETWEEN coalesce(b.era_from, 0) AND coalesce(b.era_to, 9999))
                     OR (b.era_basis = 'current_at_pin' AND v.year >= b.era_from))) AS ok
  FROM v JOIN mk ON mk.id = v.id
),
art AS (
  SELECT v.id,
         count(i.id) FILTER (WHERE i.frame_read_at IS NOT NULL) AS read_n,
         count(i.id) FILTER (WHERE i.shot_type = 'whole_vehicle' AND i.people_present IS FALSE AND i.bbox IS NOT NULL
                               AND coalesce(i.is_sensitive, false) = false) AS gate_n
  FROM v LEFT JOIN public.vehicle_images i ON i.vehicle_id = v.id
  GROUP BY v.id
),
ff AS (SELECT DISTINCT ON (f.vehicle_id) f.* FROM public.vehicle_card_face_fold f WHERE f.vehicle_id = ANY (p_vehicle_ids[1:500]) ORDER BY f.vehicle_id, f.folded_at DESC NULLS LAST),
co AS (SELECT DISTINCT ON (c.vehicle_id) c.* FROM public.vehicle_card_cohort c WHERE c.vehicle_id = ANY (p_vehicle_ids[1:500]) ORDER BY c.vehicle_id, c.as_of DESC NULLS LAST),
num AS (SELECT DISTINCT ON (n.vehicle_id) n.vehicle_id, n.n FROM public.vehicle_card_numbers n WHERE n.vehicle_id = ANY (p_vehicle_ids[1:500]) ORDER BY n.vehicle_id, n.numbered_at DESC NULLS LAST),
sc AS (SELECT DISTINCT ON (s.vehicle_id) s.* FROM public.vehicle_card_scarcity(p_vehicle_ids[1:500]) s ORDER BY s.vehicle_id, (s.produced IS NOT NULL AND s.source_url IS NOT NULL) DESC),
eng AS (SELECT DISTINCT ON (e.vehicle_id) e.* FROM public.card_lot_engagement(p_vehicle_ids[1:500]) e ORDER BY e.vehicle_id, greatest(e.thread_read_at, e.page_read_at) DESC NULLS LAST),
cal AS (SELECT DISTINCT ON (a.vehicle_id) a.vehicle_id, a.source_platform, a.sold_positioned, a.seen_at FROM public.classified_asks_live a WHERE a.vehicle_id = ANY (p_vehicle_ids[1:500]) ORDER BY a.vehicle_id, a.seen_at DESC NULLS LAST),
est AS (SELECT DISTINCT (r ->> 0)::uuid AS vehicle_id FROM jsonb_array_elements(coalesce(public.live_finish_estimates(p_vehicle_ids[1:500]) -> 'rows', '[]'::jsonb)) r),
checks AS (
  SELECT v.id, z.zone_key, z.missing
  FROM v
  LEFT JOIN mk ON mk.id = v.id LEFT JOIN tax ON tax.id = v.id LEFT JOIN lettering l ON l.id = v.id
  LEFT JOIN make_mark mm ON mm.id = v.id LEFT JOIN art ON art.id = v.id
  LEFT JOIN ff ON ff.vehicle_id = v.id LEFT JOIN co ON co.vehicle_id = v.id LEFT JOIN num ON num.vehicle_id = v.id
  LEFT JOIN sc ON sc.vehicle_id = v.id LEFT JOIN eng ON eng.vehicle_id = v.id
  LEFT JOIN cal ON cal.vehicle_id = v.id LEFT JOIN est ON est.vehicle_id = v.id
  CROSS JOIN LATERAL (SELECT coalesce(nullif(lower(regexp_replace(coalesce(cal.source_platform, ''), '[^A-Za-z0-9]', '', 'g')), ''), v.source_key) AS skey) sk
  CROSS JOIN LATERAL (VALUES
    ('name', array_remove(ARRAY[
        CASE WHEN v.year IS NULL THEN 'year' END,
        CASE WHEN v.model_line IS NULL THEN 'model' END,
        CASE WHEN mk.id IS NULL THEN 'canonical_make' END,
        CASE WHEN v.model_line IS NOT NULL AND mk.id IS NOT NULL AND tax.id IS NULL THEN 'model_line_in_taxonomy_for_year' END,
        CASE WHEN v.model_source IS NULL THEN 'model_provenance' END,
        CASE WHEN l.recorded AND NOT coalesce(l.covers_year, false) THEN 'period_model_lettering' END], NULL)),
    ('make', array_remove(ARRAY[
        CASE WHEN mk.id IS NULL THEN 'canonical_make' END,
        CASE WHEN mk.id IS NOT NULL AND NOT coalesce(mm.ok, false)
             THEN 'period_make_mark:' || mk.canonical_name || ' ' || coalesce((v.year / 10 * 10)::text || 's', 'year?') END], NULL)),
    ('art', array_remove(ARRAY[
        CASE WHEN coalesce(art.read_n, 0) = 0 THEN 'art_frame_not_read'
             WHEN coalesce(art.gate_n, 0) = 0 THEN 'whole_vehicle_photo_without_people' END], NULL)),
    ('state', array_remove(ARRAY[
        CASE WHEN co.vehicle_id IS NULL AND v.auction_status IS NULL AND v.sale_status IS NULL THEN 'listing_status' END,
        CASE WHEN co.listing_kind = 'live' AND v.ends_on IS NULL THEN 'clock_ends_at' END,
        CASE WHEN co.vehicle_id IS NOT NULL AND co.as_of < now() - interval '48 hours'
              AND NOT (v.ends_on IS NOT NULL AND v.ends_on < current_date) THEN 'status_stale_48h' END], NULL)),
    ('price', array_remove(ARRAY[
        CASE WHEN co.price IS NULL THEN 'price' END,
        CASE WHEN co.price IS NOT NULL AND (co.price_basis IS NULL OR co.price_basis = 'none') THEN 'price_basis' END,
        CASE WHEN co.price IS NOT NULL AND co.listing_kind = 'live' AND co.price_basis ILIKE '%band_p50%' THEN 'current_bid (price is the band median)' END,
        CASE WHEN co.price IS NOT NULL AND co.as_of < now() - interval '7 days' THEN 'price_stale_7d' END], NULL)),
    ('analysis', array_remove(ARRAY[
        CASE WHEN est.vehicle_id IS NULL
              AND NOT (co.listing_kind = 'live' AND co.price_basis ~ 'band_p50 \(\d+ similar sales\)')
              AND cal.sold_positioned IS NULL THEN 'estimate_or_similar_sales_band' END], NULL)),
    ('engagement', array_remove(ARRAY[
        CASE WHEN eng.vehicle_id IS NULL OR (eng.thread_read_at IS NULL AND eng.page_read_at IS NULL) THEN 'thread_or_page_counts' END], NULL)),
    ('figure', array_remove(ARRAY[
        CASE WHEN coalesce(ff.horsepower, v.horsepower, 0) <= 0 THEN 'horsepower' END], NULL)),
    ('specs', array_remove(ARRAY[
        CASE WHEN ff.vehicle_id IS NULL THEN 'face_fold' WHEN jsonb_typeof(ff.stats) <> 'array' OR jsonb_array_length(ff.stats) = 0 THEN 'specs' END], NULL)),
    ('set', array_remove(ARRAY[
        CASE WHEN num.vehicle_id IS NULL THEN 'card_number' END,
        CASE WHEN sc.produced IS NULL OR sc.source_url IS NULL THEN 'cited_production' END,
        CASE WHEN sc.tier IS NULL OR NOT EXISTS (SELECT 1 FROM public.card_production_rarity_scale r WHERE r.tier = sc.tier) THEN 'rarity_tier_mark' END], NULL)),
    ('source', array_remove(ARRAY[
        CASE WHEN sk.skey = '' THEN 'source_label'
             WHEN NOT EXISTS (SELECT 1 FROM public.card_venue_marks vm WHERE vm.label_key = sk.skey AND vm.retired_at IS NULL)
             THEN 'venue_mark:' || sk.skey END], NULL)),
    ('location', array_remove(ARRAY[CASE WHEN v.place IS NULL THEN 'location' END], NULL)),
    ('imprint', array_remove(ARRAY[CASE WHEN NOT EXISTS (SELECT 1 FROM public.card_design_imprints) THEN 'design_imprint' END], NULL)),
    ('credit', array_remove(ARRAY[CASE WHEN coalesce(art.gate_n, 0) = 0 THEN 'gated_photo' END,
        CASE WHEN sk.skey = '' THEN 'photo_source' END], NULL)),
    ('counts', array_remove(ARRAY[CASE WHEN ff.vehicle_id IS NULL OR ff.photos IS NULL OR ff.seen IS NULL OR ff.vin_confidence IS NULL THEN 'photos_seen_vin_confidence' END], NULL)),
    ('seller', array_remove(ARRAY[CASE WHEN ff.seller_type IS NULL THEN 'seller_type' END], NULL)),
    ('title', array_remove(ARRAY[CASE WHEN ff.title_status IS NULL THEN 'title_status' END], NULL)),
    ('cylinders', array_remove(ARRAY[CASE WHEN ff.cylinders IS NULL THEN 'cylinders' END], NULL)),
    ('flavor', array_remove(ARRAY[CASE WHEN ff.claim_observation_id IS NULL THEN 'listing_claim_observation' END], NULL))
  ) AS z(zone_key, missing)
)
SELECT c.id AS vehicle_id, c.zone_key,
       CASE WHEN cardinality(c.missing) = 0 THEN 'ready' ELSE 'absent' END AS status,
       CASE WHEN cardinality(c.missing) = 0 THEN NULL ELSE coalesce(d.absence, 'omit') END AS absence_action,
       c.missing
FROM checks c LEFT JOIN public.card_zone_doctrine d ON d.zone_key = c.zone_key AND d.retired_at IS NULL

$fn$;
DELETE FROM public.source_alias_mapping WHERE raw_value IN ('drain-no-ai', 'gateway_classics', 'gr_auto_gallery') AND notes IN ('extractor name (scripts/drain-queue-no-ai.mjs), not a venue; the venue is auction_source', 'card source label');
ALTER TABLE public.vehicle_card_cohort DROP COLUMN IF EXISTS own_price, DROP COLUMN IF EXISTS own_price_basis;
COMMIT;

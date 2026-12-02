-- pricing deal gate (20261202010100): deal flags only from a calibrated, channel-adjusted value.
--
-- WHY. The feed flagged a private ask as a deal whenever it sat under an auction-hammer median
-- (v1 / v1-bulk). Private asks run far below hammers for the same family and year (learned in
-- pricing_channel_adjustments), most private rows have no mileage, and stale v1-bulk rows (last
-- run 2026-02) still fed the score. High-mileage, rough Suburbans read as "underpriced".
--
-- WHAT.
-- 1. Supersede every live v1-bulk estimate (nuke_estimate_supersessions, append-only; nuke_estimates
--    untouched). The feed stops using a superseded row's value and deal score.
-- 2. Rebuild public.vehicle_valuation_feed. All existing columns keep their names, types and order;
--    six are appended: estimate_model, channel, channel_value, channel_value_low, channel_value_high,
--    deal_gate_reason. Estimate = nuke_estimates_v2 for pricing_config.active_v2_run when
--    active_estimate_model = 'v2', else the v1 row unless superseded.
--    deal_score / plus labels only when ALL hold (else deal_gate_reason says why):
--      an active ask > 0 (for sale, not sold, not a live auction bid); a mapped non-auction channel
--      with a learned channel ratio; a v2 estimate (v1 confidence is not calibrated); ask >= 500;
--      known mileage (placeholders such as 999999 / 123456 count as unknown); calibrated confidence
--      >= pricing_config.deal_min_confidence; and for plus labels ask < channel_value_low.
--    fair / minus labels are kept when the only gate is low_confidence. feed_rank_score is unchanged
--    except that it reads the gated deal_score.
--    Built as vehicle_valuation_feed_next and swapped in, so the old view is locked only for the swap.
-- 3. hero_deals() reads the gated feed labels instead of vehicles.deal_score.
-- 4. Cron pricing-v2-score: pricing_v2_score_next(1000) every 10 minutes (for-sale first, then the rest).
--    Cron refresh-feed-mv keeps its schedule; its statement_timeout goes 300s -> 600s for the wider view.
-- REVERT: supabase/rollbacks/20261202010100_pricing_deal_gate_down.sql

begin;
set local lock_timeout = '10s';
set local statement_timeout = '900s';
set local work_mem = '256MB';

-- 1. supersede live v1-bulk rows: one pass over nuke_estimates (append-only marker table; ~150k small rows).
INSERT INTO public.nuke_estimate_supersessions (estimate_id, vehicle_id, model_version, reason, run_id)
SELECT ne.id, ne.vehicle_id, ne.model_version,
       'v1-bulk estimate (last bulk run 2026-02) retired from the feed by the deal gate', 'deal-gate-20261202'
FROM public.nuke_estimates ne
JOIN public.vehicles v ON v.id = ne.vehicle_id  -- orphan estimates never reach the feed
WHERE ne.model_version LIKE 'v1-bulk%' AND ne.is_stale IS NOT TRUE
ON CONFLICT (estimate_id) DO NOTHING;

-- 2. feed (planner settings as cron refresh-feed-mv uses for this view)
set local enable_indexscan = off;
set local enable_bitmapscan = off;
set local enable_nestloop = off;
set local max_parallel_workers_per_gather = 0;
DROP MATERIALIZED VIEW IF EXISTS public.vehicle_valuation_feed_next;
CREATE MATERIALIZED VIEW public.vehicle_valuation_feed_next AS
WITH cfg AS (
         SELECT COALESCE(max(pricing_config.value) FILTER (WHERE pricing_config.key = 'active_estimate_model'), 'v1') AS model,
                COALESCE(NULLIF(max(pricing_config.value) FILTER (WHERE pricing_config.key = 'active_v2_run'), ''),
                         NULLIF(max(pricing_config.value) FILTER (WHERE pricing_config.key = 'scoring_v2_run'), '')) AS v2_run,
                COALESCE(max(pricing_config.value) FILTER (WHERE pricing_config.key = 'deal_min_confidence'), '0.6')::double precision AS min_conf
           FROM pricing_config
        )
 SELECT v.id AS vehicle_id,
    v.year,
    COALESCE(cm.canonical_name, v.make) AS make,
    v.model,
    v.series,
    v."trim",
    v.transmission,
    v.drivetrain,
    v.body_style,
    v.canonical_body_style,
    v.mileage,
    v.vin,
    v.is_for_sale,
    v.sale_status,
    v.sale_date,
    v.created_at,
    v.updated_at,
    ae.auction_end_at,
    COALESCE(v.sale_date::timestamp with time zone, ae.auction_end_at, v.created_at) AS event_at,
    v.discovery_url,
    COALESCE(v.platform_source, v.discovery_source) AS discovery_source,
    v.profile_origin,
    v.origin_organization_id,
    v.city,
    v.state,
    v.listing_location,
    v.canonical_vehicle_type,
    v.has_photos,
    v.primary_image_url,
    NULL::text AS thumbnail_url,
    NULL::text AS medium_url,
    v.primary_image_url AS full_image_url,
    NULL::text AS description_snippet,
    COALESCE(v.observation_count, 0)::bigint AS observation_count,
    NULL::bigint AS source_count,
    NULL::bigint AS photo_count,
    cvp.best_price AS display_price,
    cvp.price_source,
    cvp.is_sold,
    v.asking_price,
        CASE
            WHEN uu.vehicle_id IS NOT NULL THEN NULL::numeric
            WHEN COALESCE(v.sale_price_currency, 'USD'::text) = 'USD'::text THEN v.sale_price::numeric
            ELSE round(v.sale_price_usd)
        END::integer AS sale_price,
    v.current_value,
    est.value AS nuke_estimate,
    est.value_low AS nuke_estimate_low,
    est.value_high AS nuke_estimate_high,
    est.confidence_int AS nuke_estimate_confidence,
    est.price_tier,
    dl.deal_score,
    dl.deal_score_label,
    ne.heat_score,
    ne.heat_score_label,
    est.model_version,
    est.calculated_at AS valuation_calculated_at,
        CASE
            WHEN rp.record_vehicle_id = v.id THEN true
            ELSE false
        END AS is_record_price,
    rp.record_price AS segment_record_price,
    COALESCE(dl.deal_score, 50::numeric) *
        CASE
            WHEN COALESCE(v.sale_date::timestamp with time zone, ae.auction_end_at, v.created_at) > (now() - '1 day'::interval) THEN 1.0
            WHEN COALESCE(v.sale_date::timestamp with time zone, ae.auction_end_at, v.created_at) > (now() - '3 days'::interval) THEN 0.95
            WHEN COALESCE(v.sale_date::timestamp with time zone, ae.auction_end_at, v.created_at) > (now() - '7 days'::interval) THEN 0.85
            WHEN COALESCE(v.sale_date::timestamp with time zone, ae.auction_end_at, v.created_at) > (now() - '30 days'::interval) THEN 0.50
            ELSE 0.30
        END + COALESCE(ne.heat_score, 0::numeric) * 0.3 +
        CASE
            WHEN v.sale_status = 'auction_live'::text THEN 200
            WHEN v.is_for_sale = true THEN 80
            ELSE 0
        END::numeric +
        CASE
            WHEN COALESCE(v.platform_source, v.discovery_source) = ANY (ARRAY['bringatrailer'::text, 'bat'::text]) THEN 100
            WHEN COALESCE(v.platform_source, v.discovery_source) = ANY (ARRAY['cars-and-bids'::text, 'cars_and_bids'::text, 'collecting-cars'::text, 'collecting_cars'::text, 'mecum'::text, 'barrett-jackson'::text, 'barrett_jackson'::text, 'rmsothebys'::text, 'gooding'::text, 'bonhams'::text]) THEN 80
            WHEN COALESCE(v.platform_source, v.discovery_source) = ANY (ARRAY['pcarmarket'::text, 'hagerty'::text, 'hemmings'::text]) THEN 60
            WHEN COALESCE(v.platform_source, v.discovery_source) = ANY (ARRAY['facebook_marketplace'::text, 'facebook'::text]) THEN '-30'::integer
            ELSE 20
        END::numeric +
        CASE
            WHEN v.has_photos THEN 20
            ELSE 0
        END::numeric AS feed_rank_score,
    est.estimate_model,
    est.channel,
    est.channel_value,
    est.channel_value_low,
    est.channel_value_high,
    g.deal_gate_reason
   FROM vehicles v
     CROSS JOIN LATERAL ( SELECT
                CASE
                    WHEN v.auction_end_date IS NULL THEN NULL::timestamp with time zone
                    ELSE safe_to_timestamptz(v.auction_end_date)
                END AS auction_end_at) ae
     LEFT JOIN canonical_makes cm ON v.canonical_make_id = cm.id
     LEFT JOIN vehicle_sale_price_untrusted_ids uu ON uu.vehicle_id = v.id
     LEFT JOIN clean_vehicle_prices cvp ON cvp.vehicle_id = v.id
     LEFT JOIN nuke_estimates ne ON ne.vehicle_id = v.id
     LEFT JOIN nuke_estimate_supersessions ns ON ns.estimate_id = ne.id
     CROSS JOIN cfg
     LEFT JOIN nuke_estimates_v2 e2 ON e2.vehicle_id = v.id AND e2.run_id = cfg.v2_run AND cfg.model = 'v2'
     LEFT JOIN pricing_channel_map chm ON chm.source = COALESCE(v.platform_source, v.discovery_source)
     LEFT JOIN pricing_channel_adjustments ca1 ON ca1.run_id = cfg.v2_run AND ca1.channel = chm.channel
           AND ca1.band = pricing_price_band(ne.estimated_value)
     CROSS JOIN LATERAL ( SELECT
                CASE WHEN e2.vehicle_id IS NOT NULL THEN 'v2'::text
                     WHEN ne.id IS NOT NULL AND ns.estimate_id IS NULL AND ne.estimated_value > 0::numeric THEN 'v1'::text
                END AS estimate_model) sel
     CROSS JOIN LATERAL ( SELECT
                sel.estimate_model,
                CASE sel.estimate_model WHEN 'v2' THEN e2.value_auction WHEN 'v1' THEN ne.estimated_value END AS value,
                CASE sel.estimate_model WHEN 'v2' THEN e2.value_low WHEN 'v1' THEN ne.value_low END AS value_low,
                CASE sel.estimate_model WHEN 'v2' THEN e2.value_high WHEN 'v1' THEN ne.value_high END AS value_high,
                CASE sel.estimate_model WHEN 'v2' THEN round(e2.confidence * 100::numeric)::integer WHEN 'v1' THEN ne.confidence_score END AS confidence_int,
                CASE sel.estimate_model WHEN 'v2' THEN e2.confidence END AS confidence_calibrated,
                CASE sel.estimate_model WHEN 'v1' THEN ne.price_tier END AS price_tier,
                CASE sel.estimate_model WHEN 'v2' THEN 'v2:'::text || e2.run_id WHEN 'v1' THEN ne.model_version END AS model_version,
                CASE sel.estimate_model WHEN 'v2' THEN e2.computed_at WHEN 'v1' THEN ne.calculated_at END AS calculated_at,
                chm.channel,
                CASE WHEN chm.channel = 'auction' THEN 1::double precision
                     WHEN sel.estimate_model = 'v2' AND e2.terms ->> 'channel_band_ratio_source' = 'pricing_channel_adjustments' THEN e2.channel_ratio
                     WHEN sel.estimate_model = 'v1' THEN ca1.ratio
                END AS channel_ratio,
                CASE sel.estimate_model WHEN 'v2' THEN e2.value_channel WHEN 'v1' THEN round(ne.estimated_value * ca1.ratio::numeric) END AS channel_value,
                CASE sel.estimate_model WHEN 'v2' THEN e2.value_channel_low WHEN 'v1' THEN round(ne.value_low * ca1.ratio::numeric) END AS channel_value_low,
                CASE sel.estimate_model WHEN 'v2' THEN e2.value_channel_high WHEN 'v1' THEN round(ne.value_high * ca1.ratio::numeric) END AS channel_value_high) est
     CROSS JOIN LATERAL ( SELECT
                CASE WHEN (v.is_for_sale OR v.sale_status = 'for_sale'::text)
                       AND v.sale_status IS DISTINCT FROM 'sold'::text AND v.sale_status IS DISTINCT FROM 'auction_live'::text
                       AND v.asking_price > 0::numeric THEN v.asking_price END AS ask,
                CASE WHEN COALESCE(v.mileage, v.mileage_normalized_miles) BETWEEN 1 AND 1999999
                       AND COALESCE(v.mileage, v.mileage_normalized_miles) <> ALL (ARRAY[999999, 99999, 123456, 111111, 1234567])
                     THEN COALESCE(v.mileage, v.mileage_normalized_miles) END AS miles) a
     CROSS JOIN LATERAL ( SELECT
                CASE WHEN a.ask IS NULL THEN 'no_active_ask'::text
                     WHEN est.estimate_model IS NULL THEN 'no_estimate'::text
                     WHEN est.channel IS NULL THEN 'unknown_channel'::text
                     WHEN est.channel = 'auction' THEN 'auction_bid_not_ask'::text
                     WHEN est.channel_ratio IS NULL OR est.channel_value IS NULL OR est.channel_value_low IS NULL THEN 'no_channel_adjustment'::text
                     WHEN est.estimate_model = 'v1' THEN 'v1_uncalibrated'::text
                     WHEN a.ask < 500::numeric THEN 'implausible_ask'::text
                     WHEN a.miles IS NULL THEN 'mileage_unknown'::text
                     WHEN est.confidence_calibrated IS NULL OR est.confidence_calibrated < cfg.min_conf THEN 'low_confidence'::text
                END AS deal_gate_reason) g
     CROSS JOIN LATERAL ( SELECT
                CASE WHEN g.deal_gate_reason IS NULL AND est.channel_value > 0::numeric
                     THEN round((est.channel_value - a.ask) / est.channel_value * 100::numeric, 2) END AS deal_score,
                CASE WHEN g.deal_gate_reason IS DISTINCT FROM 'low_confidence'::text AND g.deal_gate_reason IS NOT NULL THEN NULL::text
                     WHEN NOT est.channel_value > 0::numeric THEN NULL::text
                     WHEN a.ask < est.channel_value_low THEN
                        CASE WHEN g.deal_gate_reason IS NOT NULL THEN NULL::text
                             WHEN (est.channel_value - a.ask) / est.channel_value >= 0.25 THEN 'plus_3'::text
                             WHEN (est.channel_value - a.ask) / est.channel_value >= 0.15 THEN 'plus_2'::text
                             ELSE 'plus_1'::text END
                     WHEN a.ask <= est.channel_value_high THEN 'fair'::text
                     WHEN (a.ask - est.channel_value) / est.channel_value >= 0.25 THEN 'minus_3'::text
                     WHEN (a.ask - est.channel_value) / est.channel_value >= 0.15 THEN 'minus_2'::text
                     ELSE 'minus_1'::text
                END AS deal_score_label) dl
     LEFT JOIN record_prices rp ON COALESCE(cm.canonical_name, v.make) = rp.make AND v.model = rp.model AND v.year >= rp.year_start AND v.year <= rp.year_end
  WHERE v.deleted_at IS NULL AND (v.status <> ALL (ARRAY['deleted'::text, 'merged'::text, 'duplicate'::text])) AND (ne.is_stale IS NOT TRUE OR ne.id IS NULL) AND v.year IS NOT NULL AND v.make IS NOT NULL AND NOT (upper(COALESCE(cm.canonical_name, v.make)) IN ( SELECT upper(non_auto_makes_excluded.make) AS upper
           FROM non_auto_makes_excluded));

CREATE UNIQUE INDEX idx_vvf_vehicle_id_next ON public.vehicle_valuation_feed_next USING btree (vehicle_id);
CREATE INDEX idx_vvf_created_next ON public.vehicle_valuation_feed_next USING btree (created_at DESC);
CREATE INDEX idx_vvf_display_price_next ON public.vehicle_valuation_feed_next USING btree (display_price);
CREATE INDEX idx_vvf_feed_rank_next ON public.vehicle_valuation_feed_next USING btree (feed_rank_score DESC);
CREATE INDEX idx_vvf_feed_rank_vid_next ON public.vehicle_valuation_feed_next USING btree (feed_rank_score DESC, vehicle_id);
CREATE INDEX idx_vvf_has_photos_next ON public.vehicle_valuation_feed_next USING btree (has_photos);
CREATE INDEX idx_vvf_make_next ON public.vehicle_valuation_feed_next USING btree (make);
CREATE INDEX idx_vvf_source_next ON public.vehicle_valuation_feed_next USING btree (discovery_source);
CREATE INDEX idx_vvf_updated_next ON public.vehicle_valuation_feed_next USING btree (updated_at DESC);
CREATE INDEX idx_vvf_vehicle_type_next ON public.vehicle_valuation_feed_next USING btree (canonical_vehicle_type);
CREATE INDEX idx_vvf_year_next ON public.vehicle_valuation_feed_next USING btree (year);
CREATE INDEX idx_vvf_event_at_next ON public.vehicle_valuation_feed_next USING btree (event_at DESC, vehicle_id);
CREATE INDEX idx_vvf_deals_next ON public.vehicle_valuation_feed_next USING btree (deal_score DESC)
  WHERE deal_score_label IN ('plus_1', 'plus_2', 'plus_3') AND deal_gate_reason IS NULL;

reset enable_indexscan;
reset enable_bitmapscan;
reset enable_nestloop;
reset max_parallel_workers_per_gather;

DROP MATERIALIZED VIEW public.vehicle_valuation_feed;
ALTER MATERIALIZED VIEW public.vehicle_valuation_feed_next RENAME TO vehicle_valuation_feed;
ALTER INDEX public.idx_vvf_vehicle_id_next RENAME TO idx_vvf_vehicle_id;
ALTER INDEX public.idx_vvf_created_next RENAME TO idx_vvf_created;
ALTER INDEX public.idx_vvf_display_price_next RENAME TO idx_vvf_display_price;
ALTER INDEX public.idx_vvf_feed_rank_next RENAME TO idx_vvf_feed_rank;
ALTER INDEX public.idx_vvf_feed_rank_vid_next RENAME TO idx_vvf_feed_rank_vid;
ALTER INDEX public.idx_vvf_has_photos_next RENAME TO idx_vvf_has_photos;
ALTER INDEX public.idx_vvf_make_next RENAME TO idx_vvf_make;
ALTER INDEX public.idx_vvf_source_next RENAME TO idx_vvf_source;
ALTER INDEX public.idx_vvf_updated_next RENAME TO idx_vvf_updated;
ALTER INDEX public.idx_vvf_vehicle_type_next RENAME TO idx_vvf_vehicle_type;
ALTER INDEX public.idx_vvf_year_next RENAME TO idx_vvf_year;
ALTER INDEX public.idx_vvf_event_at_next RENAME TO idx_vvf_event_at;
ALTER INDEX public.idx_vvf_deals_next RENAME TO idx_vvf_deals;
GRANT ALL ON public.vehicle_valuation_feed TO anon, authenticated, service_role;
COMMENT ON COLUMN public.vehicle_valuation_feed.deal_gate_reason IS
  'Why this row has no deal score (null = scored). 20261202010100. Threshold: pricing_config.deal_min_confidence.';

-- 3. hero_deals from gated labels
CREATE OR REPLACE FUNCTION public.hero_deals()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
 SET statement_timeout TO '10s'
AS $function$
  WITH deal_vehicles AS (
    SELECT f.vehicle_id AS id, f.year, COALESCE(f.make, 'Unknown') AS make, f.model,
           f.deal_score, f.deal_score_label, f.asking_price AS price,
           f.channel_value AS nuke_estimate, f.primary_image_url AS thumbnail
    FROM public.vehicle_valuation_feed f
    JOIN public.vehicles v ON v.id = f.vehicle_id
    WHERE f.deal_score_label IN ('plus_1', 'plus_2', 'plus_3') AND f.deal_gate_reason IS NULL
      AND v.is_public = true AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
  ),
  top_deals AS (SELECT * FROM deal_vehicles ORDER BY deal_score DESC LIMIT 30),
  deal_by_make AS (
    SELECT make, count(*) AS cnt, max(deal_score) AS best_score
    FROM deal_vehicles GROUP BY make ORDER BY cnt DESC LIMIT 20
  ),
  price_vs_estimate AS (
    SELECT id, price, nuke_estimate,
           ROUND(((nuke_estimate - price) / NULLIF(nuke_estimate, 0)) * 100) AS discount_pct
    FROM deal_vehicles ORDER BY deal_score DESC LIMIT 50
  )
  SELECT jsonb_build_object(
    'total_deals', (SELECT count(*) FROM deal_vehicles),
    'top_deals', (SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'id', id, 'year', year, 'make', make, 'model', model, 'deal_score', deal_score,
      'deal_label', deal_score_label, 'price', price, 'nuke_estimate', nuke_estimate, 'thumbnail', thumbnail
    )), '[]'::jsonb) FROM top_deals),
    'deal_by_make', (SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'make', make, 'count', cnt, 'best_score', best_score
    )), '[]'::jsonb) FROM deal_by_make),
    'price_vs_estimate', (SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'id', id, 'price', price, 'estimate', nuke_estimate, 'discount_pct', discount_pct
    )), '[]'::jsonb) FROM price_vs_estimate)
  );
$function$;
GRANT EXECUTE ON FUNCTION public.hero_deals() TO PUBLIC, anon, authenticated, service_role;

-- 4. crons
DO $cron$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    PERFORM cron.unschedule(j.jobid) FROM cron.job j WHERE j.jobname = 'pricing-v2-score';
    PERFORM cron.schedule(
      'pricing-v2-score',
      '4-59/10 * * * *',
      $cmd$SET client_min_messages = error; SET statement_timeout = '240s'; SET lock_timeout = '5s'; SELECT public.pricing_v2_score_next(1000) WHERE NOT public.auction_close_yield('pricing-v2-score');$cmd$
    );
    PERFORM cron.alter_job(j.jobid, command := replace(j.command, 'statement_timeout = ''300s''', 'statement_timeout = ''600s'''))
    FROM cron.job j WHERE j.jobname = 'refresh-feed-mv';
  END IF;
END
$cron$;

commit;

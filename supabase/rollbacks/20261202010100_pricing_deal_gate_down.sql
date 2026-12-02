-- Revert 20261202010100: the pre-gate feed, hero_deals and crons. Supersession markers from this
-- migration are removed (nuke_estimates itself was never changed).
begin;
set local lock_timeout = '10s';
set local statement_timeout = '900s';
set local work_mem = '256MB';
DROP MATERIALIZED VIEW IF EXISTS public.vehicle_valuation_feed;
CREATE MATERIALIZED VIEW public.vehicle_valuation_feed AS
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
    ne.estimated_value AS nuke_estimate,
    ne.value_low AS nuke_estimate_low,
    ne.value_high AS nuke_estimate_high,
    ne.confidence_score AS nuke_estimate_confidence,
    ne.price_tier,
    ne.deal_score,
    ne.deal_score_label,
    ne.heat_score,
    ne.heat_score_label,
    ne.model_version,
    ne.calculated_at AS valuation_calculated_at,
        CASE
            WHEN rp.record_vehicle_id = v.id THEN true
            ELSE false
        END AS is_record_price,
    rp.record_price AS segment_record_price,
    COALESCE(ne.deal_score, 50::numeric) *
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
        END::numeric AS feed_rank_score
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
     LEFT JOIN record_prices rp ON COALESCE(cm.canonical_name, v.make) = rp.make AND v.model = rp.model AND v.year >= rp.year_start AND v.year <= rp.year_end
  WHERE v.deleted_at IS NULL AND (v.status <> ALL (ARRAY['deleted'::text, 'merged'::text, 'duplicate'::text])) AND (ne.is_stale IS NOT TRUE OR ne.id IS NULL) AND v.year IS NOT NULL AND v.make IS NOT NULL AND NOT (upper(COALESCE(cm.canonical_name, v.make)) IN ( SELECT upper(non_auto_makes_excluded.make) AS upper
           FROM non_auto_makes_excluded));
CREATE UNIQUE INDEX idx_vvf_vehicle_id ON public.vehicle_valuation_feed USING btree (vehicle_id);
CREATE INDEX idx_vvf_created ON public.vehicle_valuation_feed USING btree (created_at DESC);
CREATE INDEX idx_vvf_display_price ON public.vehicle_valuation_feed USING btree (display_price);
CREATE INDEX idx_vvf_feed_rank ON public.vehicle_valuation_feed USING btree (feed_rank_score DESC);
CREATE INDEX idx_vvf_feed_rank_vid ON public.vehicle_valuation_feed USING btree (feed_rank_score DESC, vehicle_id);
CREATE INDEX idx_vvf_has_photos ON public.vehicle_valuation_feed USING btree (has_photos);
CREATE INDEX idx_vvf_make ON public.vehicle_valuation_feed USING btree (make);
CREATE INDEX idx_vvf_source ON public.vehicle_valuation_feed USING btree (discovery_source);
CREATE INDEX idx_vvf_updated ON public.vehicle_valuation_feed USING btree (updated_at DESC);
CREATE INDEX idx_vvf_vehicle_type ON public.vehicle_valuation_feed USING btree (canonical_vehicle_type);
CREATE INDEX idx_vvf_year ON public.vehicle_valuation_feed USING btree (year);
CREATE INDEX idx_vvf_event_at ON public.vehicle_valuation_feed USING btree (event_at DESC, vehicle_id);
GRANT ALL ON public.vehicle_valuation_feed TO anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.hero_deals()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET statement_timeout TO '10s'
AS $function$
  WITH deal_vehicles AS (
    SELECT
      v.id,
      v.year,
      COALESCE(v.make, 'Unknown') AS make,
      v.model,
      v.deal_score,
      COALESCE(
        NULLIF(v.sale_price, 0)::numeric,
        NULLIF(v.asking_price, 0::numeric),
        NULLIF(v.current_value, 0::numeric)
      ) AS price,
      v.nuke_estimate,
      v.primary_image_url AS thumbnail,
      v.is_for_sale
    FROM vehicles v
    WHERE v.deal_score IS NOT NULL
      AND v.deal_score > 0
      AND v.is_for_sale = true
      AND v.is_public = true AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
  ),
  top_deals AS (
    SELECT id, year, make, model, deal_score, price, nuke_estimate, thumbnail
    FROM deal_vehicles
    ORDER BY deal_score DESC
    LIMIT 30
  ),
  deal_by_make AS (
    SELECT make, count(*) AS cnt, max(deal_score) AS best_score
    FROM deal_vehicles
    WHERE deal_score > 50
    GROUP BY make
    ORDER BY cnt DESC
    LIMIT 20
  ),
  price_vs_estimate AS (
    SELECT
      id, price, nuke_estimate,
      ROUND(((nuke_estimate - price) / NULLIF(nuke_estimate, 0)) * 100) AS discount_pct
    FROM deal_vehicles
    WHERE price IS NOT NULL AND price > 0
      AND nuke_estimate IS NOT NULL AND nuke_estimate > 0
    ORDER BY deal_score DESC
    LIMIT 50
  )
  SELECT jsonb_build_object(
    'total_deals', (SELECT count(*) FROM deal_vehicles WHERE deal_score > 50),
    'top_deals', (SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'id', id, 'year', year, 'make', make, 'model', model,
      'deal_score', deal_score, 'price', price, 'nuke_estimate', nuke_estimate,
      'thumbnail', thumbnail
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

DELETE FROM public.nuke_estimate_supersessions WHERE run_id = 'deal-gate-20261202';

DO $cron$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    PERFORM cron.unschedule(j.jobid) FROM cron.job j WHERE j.jobname = 'pricing-v2-score';
    PERFORM cron.alter_job(j.jobid, command := replace(j.command, 'statement_timeout = ''600s''', 'statement_timeout = ''300s'''))
    FROM cron.job j WHERE j.jobname = 'refresh-feed-mv';
  END IF;
END
$cron$;
commit;

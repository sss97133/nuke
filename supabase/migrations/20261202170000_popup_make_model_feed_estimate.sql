-- popup_model_intel / popup_make_intel: estimate from the gated feed row (20261202170000).
--
-- WHY. #4217 (20261202010100) superseded 108,960 v1-bulk estimates and made vehicle_valuation_feed
-- pick the active model (v2 when scored, else v1 unless superseded). These two popup readers still
-- read vehicles.nuke_estimate, so superseded v1-bulk values and unscored-v2 gaps still show as "est."
-- beside sales and asks.
--
-- WHAT. Only the nuke_estimate column of each listed row changes: it is now the feed row's
-- nuke_estimate, read by vehicle_id (unique index idx_vvf_vehicle_id) per output row. Keys, filters,
-- ordering and limits are unchanged. Measured on Ferrari / 308 GTS (explain analyze, warm, 2026-12-02):
-- make 762 -> 739 ms, model 18 -> 14 ms. Tables read: vehicles, vehicle_valuation_feed. No writes.
-- REVERT: re-run the prior bodies (md5 in the guards below).

begin;
set local lock_timeout = '10s';
set local statement_timeout = '60s';

do $guard$
begin
  if md5(pg_get_functiondef('public.popup_model_intel(text,text)'::regprocedure)) <> 'b669ea781e4d141844455acbbc7cdba5' then
    raise exception 'popup_model_intel(text,text) drifted from the inspected definition; rebuild on the live body';
  end if;
  if md5(pg_get_functiondef('public.popup_make_intel(text)'::regprocedure)) <> 'f7a30b0eab0996f6649c0e3e3eaab29d' then
    raise exception 'popup_make_intel(text) drifted from the inspected definition; rebuild on the live body';
  end if;
end
$guard$;

CREATE OR REPLACE FUNCTION public.popup_model_intel(p_make text, p_model text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET statement_timeout TO '10s'
AS $function$
  SELECT jsonb_build_object(
    'total', (SELECT count(*) FROM vehicles WHERE make = p_make AND model = p_model AND is_public = true),
    'for_sale', (SELECT count(*) FROM vehicles WHERE make = p_make AND model = p_model AND is_public = true AND is_for_sale = true),
    'recent_sales', (
      SELECT COALESCE(jsonb_agg(row_to_json(sub)::jsonb ORDER BY sub.sale_date DESC NULLS LAST), '[]'::jsonb)
      FROM (
        SELECT id, year, make, model, coalesce(sale_price_usd, sale_price) AS sale_price, sale_date,
               primary_image_url, mileage, (SELECT f.nuke_estimate FROM public.vehicle_valuation_feed f WHERE f.vehicle_id = vehicles.id) AS nuke_estimate
        FROM vehicles
        WHERE make = p_make AND model = p_model AND is_public = true
          AND sale_price > 0 AND (NOT EXISTS (SELECT 1 FROM public.vehicle_events g WHERE g.vehicle_id = vehicles.id AND g.price_verification IS NOT NULL) OR NOT public.vehicle_sale_price_untrusted(vehicles.id, vehicles.sale_price))
        ORDER BY sale_date DESC NULLS LAST
        LIMIT 6
      ) sub
    ),
    'live_now', (
      SELECT COALESCE(jsonb_agg(row_to_json(sub)::jsonb), '[]'::jsonb)
      FROM (
        SELECT id, year, make, model,
               COALESCE(asking_price, current_value) as sale_price,
               primary_image_url, mileage, (SELECT f.nuke_estimate FROM public.vehicle_valuation_feed f WHERE f.vehicle_id = vehicles.id) AS nuke_estimate
        FROM vehicles
        WHERE make = p_make AND model = p_model AND is_public = true AND is_for_sale = true
        ORDER BY created_at DESC
        LIMIT 4
      ) sub
    ),
    'price_scatter', COALESCE((
      SELECT jsonb_agg(jsonb_build_object('y', year, 'p', sale_price))
      FROM (
        SELECT year, coalesce(sale_price_usd, sale_price) AS sale_price
        FROM vehicles
        WHERE make = p_make AND model = p_model AND is_public = true
          AND sale_price > 0 AND (NOT EXISTS (SELECT 1 FROM public.vehicle_events g WHERE g.vehicle_id = vehicles.id AND g.price_verification IS NOT NULL) OR NOT public.vehicle_sale_price_untrusted(vehicles.id, vehicles.sale_price)) AND year > 1900
        ORDER BY random()
        LIMIT 100
      ) sub
    ), '[]'::jsonb),
    'year_range', (
      SELECT jsonb_build_object(
        'min', min(year),
        'max', max(year)
      )
      FROM vehicles
      WHERE make = p_make AND model = p_model AND is_public = true AND year > 1900
    ),
    'sources', (
      SELECT COALESCE(jsonb_agg(row_to_json(sub)::jsonb ORDER BY sub.cnt DESC), '[]'::jsonb)
      FROM (
        SELECT platform_source as label, count(*) as cnt
        FROM vehicles
        WHERE make = p_make AND model = p_model AND is_public = true AND platform_source IS NOT NULL
        GROUP BY platform_source
        ORDER BY count(*) DESC
        LIMIT 6
      ) sub
    )
  );
$function$;

CREATE OR REPLACE FUNCTION public.popup_make_intel(p_make text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET statement_timeout TO '10s'
AS $function$
  SELECT jsonb_build_object(
    'total', (SELECT count(*) FROM vehicles WHERE make = p_make AND is_public = true),
    'for_sale', (SELECT count(*) FROM vehicles WHERE make = p_make AND is_public = true AND is_for_sale = true),
    'recent_sales', (
      SELECT COALESCE(jsonb_agg(row_to_json(sub)::jsonb ORDER BY sub.sale_date DESC NULLS LAST), '[]'::jsonb)
      FROM (
        SELECT id, year, model, coalesce(sale_price_usd, sale_price) AS sale_price, sale_date,
               primary_image_url as thumbnail, mileage,
               (SELECT f.nuke_estimate FROM public.vehicle_valuation_feed f WHERE f.vehicle_id = vehicles.id) AS nuke_estimate, heat_score
        FROM vehicles
        WHERE make = p_make AND is_public = true
          AND sale_price > 0 AND (NOT EXISTS (SELECT 1 FROM public.vehicle_events g WHERE g.vehicle_id = vehicles.id AND g.price_verification IS NOT NULL) OR NOT public.vehicle_sale_price_untrusted(vehicles.id, vehicles.sale_price))
          AND sale_date > now() - interval '90 days'
        ORDER BY sale_date DESC NULLS LAST
        LIMIT 8
      ) sub
    ),
    'live_now', (
      SELECT COALESCE(jsonb_agg(row_to_json(sub)::jsonb), '[]'::jsonb)
      FROM (
        SELECT id, year, model, 
               COALESCE(asking_price, current_value) as price,
               primary_image_url as thumbnail,
               discovery_source as source
        FROM vehicles
        WHERE make = p_make AND is_public = true AND is_for_sale = true
        ORDER BY created_at DESC
        LIMIT 4
      ) sub
    ),
    'top_models', (
      SELECT COALESCE(jsonb_agg(row_to_json(sub)::jsonb ORDER BY sub.cnt DESC), '[]'::jsonb)
      FROM (
        SELECT model as label, count(*) as cnt,
               round(avg(coalesce(sale_price_usd, sale_price)) FILTER (WHERE sale_price > 0 AND (NOT EXISTS (SELECT 1 FROM public.vehicle_events g WHERE g.vehicle_id = vehicles.id AND g.price_verification IS NOT NULL) OR NOT public.vehicle_sale_price_untrusted(vehicles.id, vehicles.sale_price))))::int as avg_price,
               count(*) FILTER (WHERE is_for_sale = true) as for_sale
        FROM vehicles
        WHERE make = p_make AND is_public = true AND model IS NOT NULL
        GROUP BY model
        ORDER BY count(*) DESC
        LIMIT 12
      ) sub
    ),
    'sources', (
      SELECT COALESCE(jsonb_agg(row_to_json(sub)::jsonb ORDER BY sub.cnt DESC), '[]'::jsonb)
      FROM (
        SELECT platform_source as label, count(*) as cnt
        FROM vehicles
        WHERE make = p_make AND is_public = true AND platform_source IS NOT NULL
        GROUP BY platform_source
        ORDER BY count(*) DESC
        LIMIT 6
      ) sub
    ),
    'price_scatter', COALESCE((
      SELECT jsonb_agg(jsonb_build_object('y', year, 'p', sale_price))
      FROM (
        SELECT year, coalesce(sale_price_usd, sale_price) AS sale_price
        FROM vehicles
        WHERE make = p_make AND is_public = true
          AND sale_price > 0 AND (NOT EXISTS (SELECT 1 FROM public.vehicle_events g WHERE g.vehicle_id = vehicles.id AND g.price_verification IS NOT NULL) OR NOT public.vehicle_sale_price_untrusted(vehicles.id, vehicles.sale_price)) AND year > 1900
        ORDER BY random()
        LIMIT 200
      ) sub
    ), '[]'::jsonb)
  );
$function$;

commit;

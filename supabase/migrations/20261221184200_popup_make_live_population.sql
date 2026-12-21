-- Public make totals and live examples must use the same population.
-- Use the sale-price verdict only when current for this vehicle and amount.
-- Keep the existing verification test and use the live rule on a dirty or
-- missing verdict. The public RPC needs no access to the private trust store.
BEGIN;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '2s';

DO $guard$
BEGIN
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid='public.popup_make_stats_refresh(integer,integer,integer)'::regprocedure)
      NOT IN ('1ba4f2e015653ffdfa100d84e79a49fa','9dfc3e97b8b4af23e916864f42eda5a0','2be0150d2e5c0cabaa506123363b2ff7')
     OR (SELECT md5(prosrc) FROM pg_proc WHERE oid='public.popup_make_intel(text)'::regprocedure)
      NOT IN ('b3a22bffec78eddcafb8c793f3cc72e6','7419d11f0fdab8696c44d1db6d1b0fad') THEN
    RAISE EXCEPTION 'Make popup definitions changed since review';
  END IF;
END
$guard$;

CREATE OR REPLACE FUNCTION public.popup_make_stats_refresh(p_limit integer DEFAULT 10, p_min_vehicles integer DEFAULT 500, p_budget_seconds integer DEFAULT 120)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_make text;
  v_done integer := 0;
  v_start timestamptz := clock_timestamp();
begin
  perform set_config('work_mem', '64MB', true);

  if not exists (select 1 from public.popup_make_stats where listed_at > now() - interval '1 day') then
    insert into public.popup_make_stats (make, vehicle_count, listed_at)
    select make, count(*)::int, now()
    from public.vehicles
    where is_public = true and deleted_at is null and listing_kind is distinct from 'non_vehicle_item'
      and make is not null
    group by make
    having count(*) >= p_min_vehicles
    on conflict (make) do update set vehicle_count = excluded.vehicle_count, listed_at = excluded.listed_at;
  end if;

  -- Materialize the compact set of vehicles that have any price_verification row once per run
  -- instead of running a correlated EXISTS per vehicle per make.
  create temp table if not exists _pms_verified_ve (
    vehicle_id uuid primary key
  ) on commit drop;
  truncate table pg_temp._pms_verified_ve;
  insert into pg_temp._pms_verified_ve (vehicle_id)
  select distinct vehicle_id
  from public.vehicle_events
  where price_verification is not null and vehicle_id is not null;

  for v_make in
    select make from public.popup_make_stats order by computed_at nulls first, vehicle_count desc limit p_limit
  loop
    with base as materialized (
      select v.model, v.year, v.platform_source, v.is_for_sale,
             coalesce(v.sale_price_usd, v.sale_price) as price,
             case when v.sale_price > 0 then
               case
                 when t.vehicle_id is not null and not t.untrusted then true
                 when t.vehicle_id is not null and t.untrusted then (vv.vehicle_id is null)
                 else (vv.vehicle_id is null or not public.vehicle_sale_price_untrusted(v.id, v.sale_price))
               end
             else false end as trusted_priced
      from public.vehicles v
      left join public.vehicle_sale_price_trust t
        on t.vehicle_id = v.id and t.sale_price = v.sale_price
       and not exists (select from public.vehicle_sale_price_trust_dirty d where d.vehicle_id=t.vehicle_id)
      left join pg_temp._pms_verified_ve vv
        on vv.vehicle_id = v.id
      where v.make = v_make and v.is_public = true and v.deleted_at is null
        and v.listing_kind is distinct from 'non_vehicle_item'
    )
    update public.popup_make_stats s set
      total = (select count(*) from base),
      for_sale = (select count(*) from base where is_for_sale = true),
      top_models = (
        select coalesce(jsonb_agg(row_to_json(sub)::jsonb order by sub.cnt desc), '[]'::jsonb)
        from (
          select model as label, count(*) as cnt,
                 round(avg(price) filter (where trusted_priced))::int as avg_price,
                 count(*) filter (where is_for_sale = true) as for_sale
          from base where model is not null
          group by model order by count(*) desc limit 12
        ) sub),
      sources = (
        select coalesce(jsonb_agg(row_to_json(sub)::jsonb order by sub.cnt desc), '[]'::jsonb)
        from (
          select platform_source as label, count(*) as cnt
          from base where platform_source is not null
          group by platform_source order by count(*) desc limit 6
        ) sub),
      price_scatter = coalesce((
        select jsonb_agg(jsonb_build_object('y', year, 'p', price))
        from (select year, price from base where trusted_priced and year > 1900 order by random() limit 200) sub
      ), '[]'::jsonb),
      computed_at = now()
    where s.make = v_make;
    v_done := v_done + 1;
    exit when clock_timestamp() - v_start > make_interval(secs => p_budget_seconds);
  end loop;
  return v_done;
end
$function$;

CREATE OR REPLACE FUNCTION public.popup_make_intel(p_make text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET statement_timeout TO '10s'
AS $function$
  SELECT jsonb_build_object(
    'total', COALESCE((SELECT s.total FROM public.popup_make_stats s WHERE s.make = p_make AND s.computed_at IS NOT NULL),
      (SELECT count(*) FROM vehicles WHERE make = p_make AND is_public = true AND deleted_at IS NULL AND listing_kind IS DISTINCT FROM 'non_vehicle_item')),
    'for_sale', COALESCE((SELECT s.for_sale FROM public.popup_make_stats s WHERE s.make = p_make AND s.computed_at IS NOT NULL),
      (SELECT count(*) FROM vehicles WHERE make = p_make AND is_public = true AND deleted_at IS NULL AND listing_kind IS DISTINCT FROM 'non_vehicle_item' AND is_for_sale = true)),
    'recent_sales', (
      SELECT COALESCE(jsonb_agg(row_to_json(sub)::jsonb ORDER BY sub.sale_date DESC NULLS LAST), '[]'::jsonb)
      FROM (
        SELECT id, year, model, coalesce(sale_price_usd, sale_price) AS sale_price, sale_date,
               primary_image_url as thumbnail, mileage,
               (SELECT f.nuke_estimate FROM public.vehicle_valuation_feed f WHERE f.vehicle_id = vehicles.id) AS nuke_estimate, heat_score
        FROM vehicles
        WHERE make = p_make AND is_public = true AND deleted_at IS NULL AND listing_kind IS DISTINCT FROM 'non_vehicle_item'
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
        WHERE make = p_make AND is_public = true AND deleted_at IS NULL AND listing_kind IS DISTINCT FROM 'non_vehicle_item' AND is_for_sale = true
        ORDER BY created_at DESC
        LIMIT 4
      ) sub
    ),
    'top_models', COALESCE((SELECT s.top_models FROM public.popup_make_stats s WHERE s.make = p_make AND s.computed_at IS NOT NULL),
      (
      SELECT COALESCE(jsonb_agg(row_to_json(sub)::jsonb ORDER BY sub.cnt DESC), '[]'::jsonb)
      FROM (
        SELECT model as label, count(*) as cnt,
               round(avg(coalesce(sale_price_usd, sale_price)) FILTER (WHERE sale_price > 0 AND (NOT EXISTS (SELECT 1 FROM public.vehicle_events g WHERE g.vehicle_id = vehicles.id AND g.price_verification IS NOT NULL) OR NOT public.vehicle_sale_price_untrusted(vehicles.id, vehicles.sale_price))))::int as avg_price,
               count(*) FILTER (WHERE is_for_sale = true) as for_sale
        FROM vehicles
        WHERE make = p_make AND is_public = true AND deleted_at IS NULL AND listing_kind IS DISTINCT FROM 'non_vehicle_item' AND model IS NOT NULL
        GROUP BY model
        ORDER BY count(*) DESC
        LIMIT 12
      ) sub
    )),
    'sources', COALESCE((SELECT s.sources FROM public.popup_make_stats s WHERE s.make = p_make AND s.computed_at IS NOT NULL),
      (
      SELECT COALESCE(jsonb_agg(row_to_json(sub)::jsonb ORDER BY sub.cnt DESC), '[]'::jsonb)
      FROM (
        SELECT platform_source as label, count(*) as cnt
        FROM vehicles
        WHERE make = p_make AND is_public = true AND deleted_at IS NULL AND listing_kind IS DISTINCT FROM 'non_vehicle_item' AND platform_source IS NOT NULL
        GROUP BY platform_source
        ORDER BY count(*) DESC
        LIMIT 6
      ) sub
    )),
    'price_scatter', COALESCE((SELECT s.price_scatter FROM public.popup_make_stats s WHERE s.make = p_make AND s.computed_at IS NOT NULL),
      COALESCE((
      SELECT jsonb_agg(jsonb_build_object('y', year, 'p', sale_price))
      FROM (
        SELECT year, coalesce(sale_price_usd, sale_price) AS sale_price
        FROM vehicles
        WHERE make = p_make AND is_public = true AND deleted_at IS NULL AND listing_kind IS DISTINCT FROM 'non_vehicle_item'
          AND sale_price > 0 AND (NOT EXISTS (SELECT 1 FROM public.vehicle_events g WHERE g.vehicle_id = vehicles.id AND g.price_verification IS NOT NULL) OR NOT public.vehicle_sale_price_untrusted(vehicles.id, vehicles.sale_price)) AND year > 1900
        ORDER BY random()
        LIMIT 200
      ) sub
    ), '[]'::jsonb))
  );
$function$;

COMMIT;

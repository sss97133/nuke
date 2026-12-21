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
      NOT IN ('1ba4f2e015653ffdfa100d84e79a49fa','ecb126ad50f03fd4409064cc86aff6c8')
     OR (SELECT md5(prosrc) FROM pg_proc WHERE oid='public.popup_make_intel(text)'::regprocedure)
      NOT IN ('b3a22bffec78eddcafb8c793f3cc72e6','7419d11f0fdab8696c44d1db6d1b0fad') THEN
    RAISE EXCEPTION 'Make popup definitions changed since review';
  END IF;
END
$guard$;

create or replace function public.popup_make_stats_refresh(p_limit integer default 10, p_min_vehicles integer default 500, p_budget_seconds integer default 150)
returns integer
language plpgsql
security definer
set search_path = public, pg_temp
as $fn$
declare
  v_make text;
  v_done integer := 0;
  v_start timestamptz := clock_timestamp();
begin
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

  for v_make in
    select make from public.popup_make_stats order by computed_at nulls first, vehicle_count desc limit p_limit
  loop
    -- A refresh can exceed the soft budget by one whole make. Reserve
    -- headroom for the largest makes by starting them on their own tick.
    exit when v_done > 0 and exists (select from public.popup_make_stats
                                  where make = v_make and vehicle_count >= 50000);
    -- One pass over the make's public rows; the trust filter runs once per priced row. Each
    -- aggregate below matches the live popup expression it replaces (same filters, limits, order).
    with base as materialized (
      select v.model, v.year, v.platform_source, v.is_for_sale,
             coalesce(v.sale_price_usd, v.sale_price) as price,
             case when v.sale_price > 0
                  then (not exists (select 1 from public.vehicle_events g
                                    where g.vehicle_id = v.id and g.price_verification is not null)
                        or not coalesce((
                          select t.untrusted from public.vehicle_sale_price_trust t
                          where t.vehicle_id = v.id and t.sale_price = v.sale_price
                            and not exists (select from public.vehicle_sale_price_trust_dirty d
                                            where d.vehicle_id = t.vehicle_id)
                        ), public.vehicle_sale_price_untrusted(v.id, v.sale_price)))
                  else false end as trusted_priced
      from public.vehicles v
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
$fn$;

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

-- Refresh in the established oldest-first rotation. Do not evict the cache
-- en masse: that would send every reader through the expensive fallback.
DO $resume$
DECLARE
  g public.job_registry%ROWTYPE;
  actor constant text := 'migration 20261221184200';
  why constant text := 'Dec 16: two timeout failures in five runs. Reuse clean price verdicts, avoid starting a large make mid-batch. Same budgets.';
BEGIN
  SELECT * INTO STRICT g FROM public.job_registry WHERE jobname='popup-make-stats-refresh' FOR UPDATE;
  IF g.status='paused_by_governor' AND g.paused_reason='budget breach: failure_rate'
     AND g.paused_at=timestamptz '2026-12-16 23:00:00.623021+00'
     AND EXISTS (SELECT FROM cron.job WHERE jobname=g.jobname AND NOT active
       AND schedule='5 * * * *' AND md5(command)='7174fb8f9947aae82235df715df03f5b' FOR UPDATE) THEN
    PERFORM public.job_registry_set_budget(g.jobname,g.max_runtime_ms,g.max_runs_per_hour,g.max_failure_rate,
      g.failure_window,g.max_daily_db_share,why || ' Prior basis: ' || g.budget_basis,actor);
    PERFORM public.job_governor_resume(g.jobname,actor,why);
  END IF;
END
$resume$;
COMMIT;

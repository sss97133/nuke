-- popup_make_stats: folded make-level aggregates for popup_make_intel (20261202180000).
--
-- WHY. popup_make_intel(text) recomputes five whole-make aggregates on every click: two count(*),
-- top_models with the price-trust filter inside an aggregate FILTER, sources, and a random 200-row
-- price scatter. Logged out (anon, statement_timeout 15s) on 2026-12-02 after #4278:
--   Ferrari 200 4.5s, Porsche 200 5.6-8.8s, Chevrolet 500 15.0s, Ford 500 15.1s (57014 timeout).
-- 78 of 16,444 makes have >= 1,000 public vehicles; small makes are fast live.
--
-- WHAT.
-- 1. Table popup_make_stats (make PK): the five aggregates for makes with >= 500 public vehicles,
--    computed by the exact expressions of the live popup body, with computed_at.
-- 2. popup_make_stats_refresh(p_limit, p_min_vehicles, p_budget_seconds): adds makes crossing the
--    threshold (one group-by over public vehicles, ~8.8 s measured, at most daily), then recomputes
--    the stalest rows, one materialized pass per make, stopping after the time budget (150 s).
--    Chevrolet (~225K public rows) costs ~45 s per cold scan, so one pass instead of five.
--    SECURITY DEFINER, executable by service_role only.
-- 3. Cron popup-make-stats-refresh every 10 min, 10 makes per run, yields to auction close.
-- 4. popup_make_intel(text): each folded key reads the fold row when computed, else computes live
--    as before (COALESCE does not evaluate the live branch when the fold answers).
--    recent_sales and live_now stay live (LIMIT 8 / 4).
-- Tables: new popup_make_stats (public read of aggregates over public vehicles). Reads vehicles,
-- vehicle_events, vehicle_valuation_feed. No writes to existing tables.
-- REVERT: select cron.unschedule('popup-make-stats-refresh'); re-run the prior popup body (md5 in
--         the guard); drop function popup_make_stats_refresh(int,int,int); drop table popup_make_stats;

begin;
set local lock_timeout = '10s';
set local statement_timeout = '60s';

do $guard$
begin
  -- 3b755f6f...: the inspected pre-fold body. 81899020...: this file's own body (live since the 2026-12-02 17:57Z
  -- apply), so a re-apply by a deploy that diffed from an older base is a no-op instead of a refusal.
  if md5(pg_get_functiondef('public.popup_make_intel(text)'::regprocedure))
     not in ('3b755f6f302120f74d2bd062f00ddf07', '81899020b0753bd707c670015173cc9c') then
    raise exception 'popup_make_intel(text) drifted from the inspected definition; rebuild on the live body';
  end if;
end
$guard$;

create table if not exists public.popup_make_stats (
  make text primary key,
  vehicle_count integer not null,
  listed_at timestamptz not null default now(),
  computed_at timestamptz,
  total bigint,
  for_sale bigint,
  top_models jsonb,
  sources jsonb,
  price_scatter jsonb
);
comment on table public.popup_make_stats is
  'Fold of popup_make_intel aggregates for makes with >= 500 public vehicles. Writer: popup_make_stats_refresh (cron popup-make-stats-refresh). Reader: popup_make_intel.';
create index if not exists popup_make_stats_computed_idx on public.popup_make_stats (computed_at nulls first);

alter table public.popup_make_stats enable row level security;
revoke all on public.popup_make_stats from anon, authenticated;
grant select on public.popup_make_stats to anon, authenticated;
drop policy if exists popup_make_stats_read on public.popup_make_stats;
create policy popup_make_stats_read on public.popup_make_stats for select to anon, authenticated using (true);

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
    where is_public = true and make is not null
    group by make
    having count(*) >= p_min_vehicles
    on conflict (make) do update set vehicle_count = excluded.vehicle_count, listed_at = excluded.listed_at;
  end if;

  for v_make in
    select make from public.popup_make_stats order by computed_at nulls first, vehicle_count desc limit p_limit
  loop
    -- One pass over the make's public rows; the trust filter runs once per priced row. Each
    -- aggregate below matches the live popup expression it replaces (same filters, limits, order).
    with base as materialized (
      select v.model, v.year, v.platform_source, v.is_for_sale,
             coalesce(v.sale_price_usd, v.sale_price) as price,
             case when v.sale_price > 0
                  then (not exists (select 1 from public.vehicle_events g
                                    where g.vehicle_id = v.id and g.price_verification is not null)
                        or not public.vehicle_sale_price_untrusted(v.id, v.sale_price))
                  else false end as trusted_priced
      from public.vehicles v
      where v.make = v_make and v.is_public = true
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
revoke all on function public.popup_make_stats_refresh(integer, integer, integer) from public, anon, authenticated;
grant execute on function public.popup_make_stats_refresh(integer, integer, integer) to service_role;

CREATE OR REPLACE FUNCTION public.popup_make_intel(p_make text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET statement_timeout TO '10s'
AS $function$
  SELECT jsonb_build_object(
    'total', COALESCE((SELECT s.total FROM public.popup_make_stats s WHERE s.make = p_make AND s.computed_at IS NOT NULL),
      (SELECT count(*) FROM vehicles WHERE make = p_make AND is_public = true)),
    'for_sale', COALESCE((SELECT s.for_sale FROM public.popup_make_stats s WHERE s.make = p_make AND s.computed_at IS NOT NULL),
      (SELECT count(*) FROM vehicles WHERE make = p_make AND is_public = true AND is_for_sale = true)),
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
    'top_models', COALESCE((SELECT s.top_models FROM public.popup_make_stats s WHERE s.make = p_make AND s.computed_at IS NOT NULL),
      (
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
    )),
    'sources', COALESCE((SELECT s.sources FROM public.popup_make_stats s WHERE s.make = p_make AND s.computed_at IS NOT NULL),
      (
      SELECT COALESCE(jsonb_agg(row_to_json(sub)::jsonb ORDER BY sub.cnt DESC), '[]'::jsonb)
      FROM (
        SELECT platform_source as label, count(*) as cnt
        FROM vehicles
        WHERE make = p_make AND is_public = true AND platform_source IS NOT NULL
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
        WHERE make = p_make AND is_public = true
          AND sale_price > 0 AND (NOT EXISTS (SELECT 1 FROM public.vehicle_events g WHERE g.vehicle_id = vehicles.id AND g.price_verification IS NOT NULL) OR NOT public.vehicle_sale_price_untrusted(vehicles.id, vehicles.sale_price)) AND year > 1900
        ORDER BY random()
        LIMIT 200
      ) sub
    ), '[]'::jsonb))
  );
$function$;

do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(j.jobid) from cron.job j where j.jobname = 'popup-make-stats-refresh';
    perform cron.schedule(
      'popup-make-stats-refresh',
      '7-59/10 * * * *',
      $cmd$SET client_min_messages = error; SET statement_timeout = '290s'; SET lock_timeout = '5s'; SELECT public.popup_make_stats_refresh(10) WHERE NOT public.auction_close_yield('popup-make-stats-refresh');$cmd$
    );
  end if;
end
$cron$;

commit;

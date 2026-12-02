-- market_stats_cache: folded answers for the vehicle header's year and make popovers (20261202203000).
--
-- WHY. useVehicleHeaderData.ts calls get_year_market_stats(year) and get_make_market_stats(make) when a visitor
-- opens the header's year or make popover. Both aggregate every priced row of the year or make with the price-trust
-- filter. Logged out on 2026-12-02 (after #4288 granted sale_price_currency): get_year_market_stats(1973) HTTP 200
-- in 14.9 s (anon statement_timeout 15 s); get_make_market_stats('Ferrari') HTTP 500 at 16.3 s (57014).
--
-- WHAT.
-- 1. Table market_stats_cache (reader, key) -> result jsonb, computed_at. Public read.
-- 2. get_make_market_stats_compute / get_year_market_stats_compute: the live bodies with is_public = true added to
--    the vehicles scan, so a value computed by the job equals what anon sees (anon's vehicles policies reduce to
--    is_public = true). Not granted to anon or authenticated.
-- 3. market_stats_cache_refresh(p_budget_seconds): stalest first over the makes in popup_make_stats (>= 500 public
--    vehicles, lower(make)) and every year 1885..next year. Starts no new key after 100 s; the cron statement_timeout
--    is 290 s. A key cancelled by that timeout (Porsche measured 24 s warm, > 58 s cold; Chevrolet larger) keeps its
--    previous answer, is marked failed_at and goes last for a day; keys finished earlier in the run stay committed.
--    Cron every 10 min, yields to auction close.
-- 4. get_make_market_stats / get_year_market_stats return the cached answer when under 2 days old; otherwise the
--    live body runs exactly as before (small makes, cold cache).
-- Tables: new market_stats_cache. Reads vehicles, vehicle_events, market_trends. Writes only the new table.
-- REVERT: select cron.unschedule('market-stats-cache-refresh'); re-run the prior bodies (md5 in the guard);
--         drop the three new functions and the table.

begin;
set local lock_timeout = '10s';
set local statement_timeout = '60s';

do $guard$
declare d text;
begin
  -- Accept the inspected prior body, or a body that already reads the cache (an identical re-run).
  d := pg_get_functiondef('public.get_make_market_stats(text)'::regprocedure);
  if md5(d) <> '48ac7ea836eab68e5b9af52bb49bcdf7' and position('market_stats_cache' in d) = 0 then
    raise exception 'get_make_market_stats(text) drifted from the inspected definition; rebuild on the live body';
  end if;
  d := pg_get_functiondef('public.get_year_market_stats(integer)'::regprocedure);
  if md5(d) <> '4ac8a0d9bd24cd90bd4b0698e0b365a5' and position('market_stats_cache' in d) = 0 then
    raise exception 'get_year_market_stats(integer) drifted from the inspected definition; rebuild on the live body';
  end if;
end
$guard$;

create table if not exists public.market_stats_cache (
  reader text not null,
  key text not null,
  result jsonb,
  computed_at timestamptz,
  failed_at timestamptz,
  primary key (reader, key)
);
comment on table public.market_stats_cache is
  'Folded answers of get_make_market_stats (reader make, key lower(make)) and get_year_market_stats (reader year, key year) over public vehicles. Writer: market_stats_cache_refresh (cron market-stats-cache-refresh).';
alter table public.market_stats_cache enable row level security;
revoke all on public.market_stats_cache from anon, authenticated;
grant select on public.market_stats_cache to anon, authenticated;
drop policy if exists market_stats_cache_read on public.market_stats_cache;
create policy market_stats_cache_read on public.market_stats_cache for select to anon, authenticated using (true);

CREATE OR REPLACE FUNCTION public.get_make_market_stats_compute(p_make text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
  result jsonb;
  trend_row record;
BEGIN
  WITH make_vehicles AS (
    SELECT (CASE WHEN coalesce(sale_price_currency, 'USD') = 'USD' THEN sale_price ELSE sale_price_usd END) AS sale_price, coalesce(normalized_model, model) as mdl, auction_outcome, sale_status
    FROM vehicles
    WHERE is_public = true AND lower(make) = lower(p_make) AND (CASE WHEN coalesce(sale_price_currency, 'USD') = 'USD' THEN sale_price ELSE sale_price_usd END) > 0 AND NOT public.vehicle_sale_price_untrusted(vehicles.id, vehicles.sale_price)
  ),
  stats AS (
    SELECT
      count(*) as total_listings,
      round(avg(sale_price)) as avg_price,
      percentile_cont(0.5) WITHIN GROUP (ORDER BY sale_price) as median_price,
      count(*) FILTER (WHERE sale_status = 'sold' OR auction_outcome = 'sold') as sold_count
    FROM make_vehicles
  ),
  -- Normalize model names: group by base model family, case-insensitive
  top_models AS (
    SELECT
      initcap(CASE 
        WHEN lower(mdl) ~ '^(bel air|el camino|monte carlo|k5 blazer|grand prix|grand sport|grand national|super sport|land cruiser|town car)' 
        THEN split_part(lower(mdl), ' ', 1) || ' ' || split_part(lower(mdl), ' ', 2)
        ELSE split_part(lower(mdl), ' ', 1)
      END) as model,
      count(*) as count,
      round(avg(sale_price)) as avg_price
    FROM make_vehicles
    WHERE mdl IS NOT NULL AND mdl != ''
      AND lower(mdl) NOT IN ('custom', 'pickup', 'other', 'unknown', 'custom deluxe', 'n/a', 'none', 'truck')
    GROUP BY 1
    ORDER BY count DESC
    LIMIT 15
  )
  SELECT jsonb_build_object(
    'make', p_make,
    'total_listings', s.total_listings,
    'avg_price', s.avg_price,
    'median_price', round(s.median_price::numeric),
    'sell_through_pct', CASE WHEN s.total_listings > 0
      THEN round(s.sold_count::numeric / s.total_listings, 2)
      ELSE NULL END,
    'top_models', coalesce((SELECT jsonb_agg(jsonb_build_object('model', tm.model, 'count', tm.count, 'avg_price', tm.avg_price)) FROM top_models tm), '[]'::jsonb)
  ) INTO result
  FROM stats s;

  -- Blend in market_trends sentiment if available
  SELECT INTO trend_row
    avg_sentiment_score, demand_high_pct, price_rising_pct
  FROM market_trends
  WHERE lower(make) = lower(p_make) AND model IS NULL
  ORDER BY calculated_at DESC NULLS LAST
  LIMIT 1;

  IF trend_row IS NOT NULL AND trend_row.avg_sentiment_score IS NOT NULL THEN
    result := result || jsonb_build_object(
      'sentiment_score', round(trend_row.avg_sentiment_score, 2),
      'demand_high_pct', round(trend_row.demand_high_pct, 1)
    );
  END IF;

  RETURN coalesce(result, jsonb_build_object('make', p_make));
END;
$function$;
revoke all on function public.get_make_market_stats_compute(text) from public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.get_year_market_stats_compute(p_year integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
  result jsonb;
BEGIN
  WITH year_vehicles AS (
    SELECT (CASE WHEN coalesce(sale_price_currency, 'USD') = 'USD' THEN sale_price ELSE sale_price_usd END) AS sale_price, make, auction_outcome, sale_status
    FROM vehicles
    WHERE is_public = true AND year = p_year AND (CASE WHEN coalesce(sale_price_currency, 'USD') = 'USD' THEN sale_price ELSE sale_price_usd END) > 0 AND NOT public.vehicle_sale_price_untrusted(vehicles.id, vehicles.sale_price)
  ),
  stats AS (
    SELECT
      count(*) as total_listings,
      round(avg(sale_price)) as avg_price,
      percentile_cont(0.5) WITHIN GROUP (ORDER BY sale_price) as median_price,
      count(*) FILTER (WHERE sale_status = 'sold' OR auction_outcome = 'sold') as sold_count
    FROM year_vehicles
  ),
  top_makes AS (
    SELECT make, count(*) as count
    FROM year_vehicles
    WHERE make IS NOT NULL AND make != ''
    GROUP BY make
    ORDER BY count DESC
    LIMIT 5
  )
  SELECT jsonb_build_object(
    'year', p_year,
    'total_listings', s.total_listings,
    'avg_price', s.avg_price,
    'median_price', round(s.median_price::numeric),
    'sell_through_pct', CASE WHEN s.total_listings > 0
      THEN round(s.sold_count::numeric / s.total_listings, 2)
      ELSE NULL END,
    'top_makes', coalesce((SELECT jsonb_agg(jsonb_build_object('make', tm.make, 'count', tm.count)) FROM top_makes tm), '[]'::jsonb)
  ) INTO result
  FROM stats s;

  RETURN coalesce(result, jsonb_build_object('year', p_year));
END;
$function$;
revoke all on function public.get_year_market_stats_compute(integer) from public, anon, authenticated;

create or replace function public.market_stats_cache_refresh(p_budget_seconds integer default 100)
returns integer
language plpgsql
set search_path = public, pg_temp
as $fn$
declare
  v_start timestamptz := clock_timestamp();
  v_done integer := 0;
  r record;
begin
  for r in
    with want as (
      select 'make'::text as reader, k as key
      from (select distinct lower(make) as k from public.popup_make_stats) m
      union all
      select 'year', y::text from generate_series(1885, extract(year from now())::int + 1) y
    )
    select w.reader, w.key from want w
    left join public.market_stats_cache c on c.reader = w.reader and c.key = w.key
    order by (c.failed_at is not null and c.failed_at > now() - interval '1 day'), c.computed_at nulls first
  loop
    exit when clock_timestamp() - v_start > make_interval(secs => p_budget_seconds);
    begin
      insert into public.market_stats_cache (reader, key, result, computed_at, failed_at)
      values (r.reader, r.key,
              case r.reader when 'make' then public.get_make_market_stats_compute(r.key)
                            else public.get_year_market_stats_compute(r.key::int) end,
              now(), null)
      on conflict (reader, key) do update set result = excluded.result, computed_at = excluded.computed_at, failed_at = null;
      v_done := v_done + 1;
    exception when query_canceled then
      -- The job's statement_timeout fired inside this key: keep its previous answer, mark it so the next runs take
      -- other keys first (for a day), and stop; keys finished earlier in this run stay committed.
      insert into public.market_stats_cache (reader, key, failed_at) values (r.reader, r.key, now())
      on conflict (reader, key) do update set failed_at = now();
      exit;
    end;
  end loop;
  return v_done;
end
$fn$;
revoke all on function public.market_stats_cache_refresh(integer) from public, anon, authenticated;
grant execute on function public.market_stats_cache_refresh(integer) to service_role;

CREATE OR REPLACE FUNCTION public.get_make_market_stats(p_make text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
  result jsonb;
  v_cached jsonb;
  trend_row record;
BEGIN
  -- Folded answer (market_stats_cache, refreshed by cron market-stats-cache-refresh) when fresh;
  -- else the live computation below, unchanged.
  SELECT c.result INTO v_cached FROM public.market_stats_cache c
   WHERE c.reader = 'make' AND c.key = lower(p_make) AND c.computed_at > now() - interval '2 days';
  IF v_cached IS NOT NULL THEN
    RETURN v_cached;
  END IF;
  WITH make_vehicles AS (
    SELECT (CASE WHEN coalesce(sale_price_currency, 'USD') = 'USD' THEN sale_price ELSE sale_price_usd END) AS sale_price, coalesce(normalized_model, model) as mdl, auction_outcome, sale_status
    FROM vehicles
    WHERE lower(make) = lower(p_make) AND (CASE WHEN coalesce(sale_price_currency, 'USD') = 'USD' THEN sale_price ELSE sale_price_usd END) > 0 AND NOT public.vehicle_sale_price_untrusted(vehicles.id, vehicles.sale_price)
  ),
  stats AS (
    SELECT
      count(*) as total_listings,
      round(avg(sale_price)) as avg_price,
      percentile_cont(0.5) WITHIN GROUP (ORDER BY sale_price) as median_price,
      count(*) FILTER (WHERE sale_status = 'sold' OR auction_outcome = 'sold') as sold_count
    FROM make_vehicles
  ),
  -- Normalize model names: group by base model family, case-insensitive
  top_models AS (
    SELECT
      initcap(CASE 
        WHEN lower(mdl) ~ '^(bel air|el camino|monte carlo|k5 blazer|grand prix|grand sport|grand national|super sport|land cruiser|town car)' 
        THEN split_part(lower(mdl), ' ', 1) || ' ' || split_part(lower(mdl), ' ', 2)
        ELSE split_part(lower(mdl), ' ', 1)
      END) as model,
      count(*) as count,
      round(avg(sale_price)) as avg_price
    FROM make_vehicles
    WHERE mdl IS NOT NULL AND mdl != ''
      AND lower(mdl) NOT IN ('custom', 'pickup', 'other', 'unknown', 'custom deluxe', 'n/a', 'none', 'truck')
    GROUP BY 1
    ORDER BY count DESC
    LIMIT 15
  )
  SELECT jsonb_build_object(
    'make', p_make,
    'total_listings', s.total_listings,
    'avg_price', s.avg_price,
    'median_price', round(s.median_price::numeric),
    'sell_through_pct', CASE WHEN s.total_listings > 0
      THEN round(s.sold_count::numeric / s.total_listings, 2)
      ELSE NULL END,
    'top_models', coalesce((SELECT jsonb_agg(jsonb_build_object('model', tm.model, 'count', tm.count, 'avg_price', tm.avg_price)) FROM top_models tm), '[]'::jsonb)
  ) INTO result
  FROM stats s;

  -- Blend in market_trends sentiment if available
  SELECT INTO trend_row
    avg_sentiment_score, demand_high_pct, price_rising_pct
  FROM market_trends
  WHERE lower(make) = lower(p_make) AND model IS NULL
  ORDER BY calculated_at DESC NULLS LAST
  LIMIT 1;

  IF trend_row IS NOT NULL AND trend_row.avg_sentiment_score IS NOT NULL THEN
    result := result || jsonb_build_object(
      'sentiment_score', round(trend_row.avg_sentiment_score, 2),
      'demand_high_pct', round(trend_row.demand_high_pct, 1)
    );
  END IF;

  RETURN coalesce(result, jsonb_build_object('make', p_make));
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_year_market_stats(p_year integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
  result jsonb;
  v_cached jsonb;
BEGIN
  -- Folded answer (market_stats_cache, refreshed by cron market-stats-cache-refresh) when fresh;
  -- else the live computation below, unchanged.
  SELECT c.result INTO v_cached FROM public.market_stats_cache c
   WHERE c.reader = 'year' AND c.key = p_year::text AND c.computed_at > now() - interval '2 days';
  IF v_cached IS NOT NULL THEN
    RETURN v_cached;
  END IF;
  WITH year_vehicles AS (
    SELECT (CASE WHEN coalesce(sale_price_currency, 'USD') = 'USD' THEN sale_price ELSE sale_price_usd END) AS sale_price, make, auction_outcome, sale_status
    FROM vehicles
    WHERE year = p_year AND (CASE WHEN coalesce(sale_price_currency, 'USD') = 'USD' THEN sale_price ELSE sale_price_usd END) > 0 AND NOT public.vehicle_sale_price_untrusted(vehicles.id, vehicles.sale_price)
  ),
  stats AS (
    SELECT
      count(*) as total_listings,
      round(avg(sale_price)) as avg_price,
      percentile_cont(0.5) WITHIN GROUP (ORDER BY sale_price) as median_price,
      count(*) FILTER (WHERE sale_status = 'sold' OR auction_outcome = 'sold') as sold_count
    FROM year_vehicles
  ),
  top_makes AS (
    SELECT make, count(*) as count
    FROM year_vehicles
    WHERE make IS NOT NULL AND make != ''
    GROUP BY make
    ORDER BY count DESC
    LIMIT 5
  )
  SELECT jsonb_build_object(
    'year', p_year,
    'total_listings', s.total_listings,
    'avg_price', s.avg_price,
    'median_price', round(s.median_price::numeric),
    'sell_through_pct', CASE WHEN s.total_listings > 0
      THEN round(s.sold_count::numeric / s.total_listings, 2)
      ELSE NULL END,
    'top_makes', coalesce((SELECT jsonb_agg(jsonb_build_object('make', tm.make, 'count', tm.count)) FROM top_makes tm), '[]'::jsonb)
  ) INTO result
  FROM stats s;

  RETURN coalesce(result, jsonb_build_object('year', p_year));
END;
$function$;

do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(j.jobid) from cron.job j where j.jobname = 'market-stats-cache-refresh';
    perform cron.schedule(
      'market-stats-cache-refresh',
      '3-59/10 * * * *',
      $cmd$SET client_min_messages = error; SET statement_timeout = '290s'; SET lock_timeout = '5s'; SELECT public.market_stats_cache_refresh(100) WHERE NOT public.auction_close_yield('market-stats-cache-refresh');$cmd$
    );
  end if;
end
$cron$;

commit;

SET lock_timeout = '3s';
SET statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.fx_fill_vehicle_events(p_limit integer DEFAULT 5000)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_run text := 'fx_fill_events_auto_' || to_char(now() at time zone 'UTC','YYYYMMDD'); n_fp int; n_hb int;
begin
  -- final_price: native currency is currency_code; rate = latest ECB rate on/before the sale date (<= 7 days back)
  with c as (
    select e.id, r.rate, r.source || ' (' || r.rate_date || '); ' || v_run src
    from vehicle_events e
    cross join lateral (select f.rate, f.source, f.rate_date from fx_rates f
       where f.base_currency = upper(e.currency_code) and f.quote_currency='USD' and f.provider='ecb'
         and f.rate_date <= coalesce(e.sold_at, e.ended_at)::date and f.rate_date > coalesce(e.sold_at, e.ended_at)::date - 8
       order by f.rate_date desc limit 1) r
    where e.currency_code is not null and upper(e.currency_code) <> 'USD' and e.final_price > 0
      and e.fx_to_usd is null and coalesce(e.sold_at, e.ended_at) is not null
    limit p_limit)
  update vehicle_events e set fx_to_usd = c.rate, fx_to_usd_source = c.src from c where e.id = c.id;
  get diagnostics n_fp = row_count;
  -- high_bid: native currency is high_bid_currency, else currency_code
  with c as (
    select e.id, r.rate, r.source || ' (' || r.rate_date || '); ' || v_run src, upper(coalesce(e.high_bid_currency, e.currency_code)) cur
    from vehicle_events e
    cross join lateral (select f.rate, f.source, f.rate_date from fx_rates f
       where f.base_currency = upper(coalesce(e.high_bid_currency, e.currency_code)) and f.quote_currency='USD' and f.provider='ecb'
         and f.rate_date <= coalesce(e.sold_at, e.ended_at)::date and f.rate_date > coalesce(e.sold_at, e.ended_at)::date - 8
       order by f.rate_date desc limit 1) r
    where coalesce(e.high_bid_currency, e.currency_code) is not null and upper(coalesce(e.high_bid_currency, e.currency_code)) <> 'USD'
      and e.high_bid > 0 and e.high_bid_fx_to_usd is null and coalesce(e.sold_at, e.ended_at) is not null
    limit p_limit)
  update vehicle_events e set high_bid_currency = coalesce(e.high_bid_currency, c.cur), high_bid_fx_to_usd = c.rate,
    high_bid_usd = round(e.high_bid * c.rate, 2), high_bid_fx_source = c.src from c where e.id = c.id;
  get diagnostics n_hb = row_count;
  return jsonb_build_object('run_id', v_run, 'final_price_filled', n_fp, 'high_bid_filled', n_hb);
end $function$;

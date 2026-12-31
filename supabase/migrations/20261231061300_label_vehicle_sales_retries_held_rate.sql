-- fx_label_vehicle_sales (daily job): also puts back a sale that was held because no dollar rate existed for its day.
--
-- vehicles_sale_currency_guard (20261230235910) keeps a non-USD sale off the car when fx_rates holds nothing within 7 days
-- before it, names the gap in sale_price_fx_source and leaves the amount on the event. Nothing tried again. This job already
-- runs each weekday at 17:10 UTC, after the day's rates (16:45), so the retry is one more step in it: at most 40 cars a run,
-- through correct_vehicle_sale_provenance_batch, which refuses to write over a sale that arrived meanwhile.
-- Cost, read 2026-12-31 00:01 UTC with no car held yet: 6.8 s for the 21,489 foreign sold events. The job took 19 to 44 s on
-- its last three runs and may take 120.
-- Not covered: a car that kept an earlier sale. The guard leaves that row whole, so nothing on it says a later one is waiting.
--
-- The function was in no migration. The body below is production's (md5(prosrc) a9c992991da73ab221bd08c996eaf17a, read
-- 2026-12-31 00:02 UTC) plus the step marked held_rate_retry_v1 and its two variables.
-- Contract: supabase/sql/test_label_vehicle_sales_retries_held_rate.sql.
-- Undo: supabase/rollbacks/20261231061300_label_vehicle_sales_retries_held_rate_down.sql
SET lock_timeout = '2s';
SET statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.fx_label_vehicle_sales(p_limit integer DEFAULT 2000)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_run text := 'fx_label_vehicles_auto_' || to_char(now() at time zone 'UTC','YYYYMMDD'); n int; v_held jsonb; v_res jsonb;
begin
  -- Fill-only: label vehicles.sale_price currency/usd from the single cited sold vehicle_event carrying the same price
  -- in a non-USD currency whose fx_to_usd was filled from an ECB fx_rates row. Never touches sale_price itself.
  create temp table if not exists _fxl(vid uuid, eid uuid, cur text, sd date, fx numeric, fxs text, fxd date) on commit drop;
  truncate _fxl;
  insert into _fxl
  select distinct on (v.id) v.id, e.id, upper(e.currency_code), e.sold_at::date, e.fx_to_usd, e.fx_to_usd_source,
    coalesce((regexp_match(e.fx_to_usd_source,'\((\d{4}-\d{2}-\d{2})\)'))[1]::date, e.sold_at::date)
  from vehicles v join vehicle_events e on e.vehicle_id = v.id
  where v.sale_price_currency is null and v.sale_price > 0
    and e.currency_code is not null and upper(e.currency_code) <> 'USD'
    and e.final_price = v.sale_price and e.duplicate_of_event_id is null and e.sale_outcome::text = 'sold'
    and e.sold_at is not null and e.fx_to_usd is not null and e.fx_to_usd <> 1
    and coalesce(e.fx_to_usd_source,'') not ilike 'identity%'
    and (v.sale_date is null or v.sale_date = e.sold_at::date)
    and not exists (select 1 from vehicle_events e2 where e2.vehicle_id = v.id and e2.final_price = v.sale_price
                    and e2.duplicate_of_event_id is null and upper(coalesce(e2.currency_code,'USD')) <> upper(e.currency_code))
  order by v.id, e.sold_at desc
  limit p_limit;
  insert into backup_currency_fx_v2_20261023(tbl, id, row_data, batch_id, backed_up_at)
  select 'vehicles', v.id, to_jsonb(v), v_run, now() from vehicles v where v.id in (select vid from _fxl);
  update vehicles v set sale_date = coalesce(v.sale_date, t.sd), sale_price_currency = t.cur,
    sale_price_usd = round(v.sale_price * t.fx, 2), sale_price_fx_rate = t.fx, sale_price_fx_date = t.fxd,
    sale_price_fx_source = t.fxs || '; from cited sale event ' || t.eid || '; ' || v_run
  from _fxl t where v.id = t.vid and v.sale_price_currency is null;
  get diagnostics n = row_count;
  -- held_rate_retry_v1: a sale vehicles_sale_currency_guard kept off the car because no rate was held for its day. The guard
  -- wrote 'currency_guard: EUR 72000 not written, ...' on the car; the amount stands on the event. Once a rate within 7 days
  -- is held, the correction writer puts the sale back, cited to that event. Same day, amount and currency, or nothing.
  select coalesce(jsonb_agg(jsonb_build_object('vehicle_id', h.vid, 'reason', 'a dollar rate for the day of this sale is now held',
      'source', jsonb_build_object('type', 'house_event', 'ref', h.ref, 'event_id', h.eid),
      'corrections', jsonb_build_object('sale_price', jsonb_build_object('value', h.amount, 'expected', null),
        'sale_price_currency', jsonb_build_object('value', h.cur, 'expected', null),
        'sale_date', jsonb_build_object('value', h.day)))), '[]'::jsonb)
    into v_held
  from (
    select distinct on (v.id) v.id vid, e.id eid, upper(e.currency_code) cur, d.day, a.amount, coalesce(e.source_url, 'vehicle_events/' || e.id) ref
    from vehicle_events e join vehicles v on v.id = e.vehicle_id
    cross join lateral (select (coalesce(e.sold_at, e.ended_at) at time zone 'UTC')::date as day) d
    cross join lateral (select substring(v.sale_price_fx_source from '^currency_guard: [A-Z]{3} ([0-9]+) not written')::integer as amount) a
    where e.final_price > 0 and e.currency_code is not null and upper(e.currency_code) <> 'USD'
      and e.event_status = 'sold' and e.duplicate_of_event_id is null
      and v.sale_price is null and v.sale_status = 'sold' and v.deleted_at is null
      and starts_with(v.sale_price_fx_source, 'currency_guard: ' || upper(e.currency_code) || ' ')
      and a.amount in (e.final_price, e.hammer_price) and (v.sale_date is null or v.sale_date = d.day)
      and exists (select 1 from fx_rates f where f.base_currency = upper(e.currency_code) and f.quote_currency = 'USD'
                    and f.rate_date between d.day - 7 and d.day)
    order by v.id, d.day desc
    limit 40) h;
  if jsonb_array_length(v_held) > 0 then
    v_res := correct_vehicle_sale_provenance_batch(v_held, 'fx_label_vehicle_sales', 'held sale retried: a rate for its day is now held');
  end if;
  return jsonb_build_object('run_id', v_run, 'vehicles_labeled', n, 'held_sales_retried', jsonb_array_length(v_held), 'writer', v_res);
end $function$;
REVOKE ALL ON FUNCTION public.fx_label_vehicle_sales(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fx_label_vehicle_sales(integer) TO service_role;

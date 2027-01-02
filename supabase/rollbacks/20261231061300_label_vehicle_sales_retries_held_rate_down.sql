-- Undo 20261231061300: fx_label_vehicle_sales as production ran it before (md5(prosrc) a9c992991da73ab221bd08c996eaf17a).
SET lock_timeout = '2s';
SET statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.fx_label_vehicle_sales(p_limit integer DEFAULT 2000)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_run text := 'fx_label_vehicles_auto_' || to_char(now() at time zone 'UTC','YYYYMMDD'); n int;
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
  return jsonb_build_object('run_id', v_run, 'vehicles_labeled', n);
end $function$;

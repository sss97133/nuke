-- The 19:05 UTC refresh ran before the public-vehicle rule deployed at
-- 19:30 UTC. Bring those rows into the normal oldest-first queue even
-- inside the 24-hour window. Retain the deployed verification pre-join,
-- early exit and budget. No synchronous rebuild or change to the job.
BEGIN;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '1s';

DO $guard$
BEGIN
  IF (SELECT md5(prosrc) FROM pg_proc
      WHERE oid='public.popup_make_stats_refresh(integer,integer,integer)'::regprocedure)
      NOT IN ('2be0150d2e5c0cabaa506123363b2ff7', -- prior tracked version
              'e5af917a734b3586a7dfbf4b151dbe95', -- running worker
              'c5c7ac6c6f9a260e826f218849d50ac7') THEN
    RAISE EXCEPTION 'Make refresh changed since review';
  END IF;
END
$guard$;

CREATE OR REPLACE FUNCTION public.popup_make_stats_refresh(p_limit integer DEFAULT 10, p_min_vehicles integer DEFAULT 500, p_budget_seconds integer DEFAULT 45)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  -- Keep serving the last fold until its scheduled replacement. A recent
  -- computation under the older inclusion rule is still due. The ordinary
  -- daily cutoff takes over automatically one day after the rule changed.
  v_due_before constant timestamptz := greatest(
    now() - interval '24 hours', timestamptz '2026-12-21 19:30:00+00');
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

  -- Avoid building the verification set when no makes are due.
  if not exists (
    select 1 from public.popup_make_stats
    where computed_at is null or computed_at < v_due_before
  ) then
    return 0;
  end if;

  -- Materialize the compact set of vehicles that have any price_verification row,
  -- pre-joined to vehicle_sale_price_trust (excluding dirty rows) ONCE per run.
  drop table if exists pg_temp._pms_verified_ve;
  create temp table _pms_verified_ve (
    vehicle_id uuid primary key,
    trust_sale_price numeric,
    untrusted boolean
  ) on commit drop;

  insert into pg_temp._pms_verified_ve (vehicle_id, trust_sale_price, untrusted)
  select v.vehicle_id, t.sale_price, t.untrusted
  from (
    select distinct vehicle_id
    from public.vehicle_events
    where price_verification is not null and vehicle_id is not null
  ) v
  left join public.vehicle_sale_price_trust t
    on t.vehicle_id = v.vehicle_id
   and not exists (select 1 from public.vehicle_sale_price_trust_dirty d where d.vehicle_id = t.vehicle_id);

  analyze pg_temp._pms_verified_ve;

  for v_make in
    select make
    from public.popup_make_stats
    where computed_at is null or computed_at < v_due_before
    order by computed_at nulls first, vehicle_count desc
    limit p_limit
  loop
    with base as materialized (
      select v.model, v.year, v.platform_source, v.is_for_sale,
             coalesce(v.sale_price_usd, v.sale_price) as price,
             case when v.sale_price > 0 then
               case
                 when vv.vehicle_id is null then true
                 when vv.trust_sale_price = v.sale_price then not vv.untrusted
                 else not public.vehicle_sale_price_untrusted(v.id, v.sale_price)
               end
             else false end as trusted_priced
      from public.vehicles v
      left join pg_temp._pms_verified_ve vv
        on vv.vehicle_id = v.id
      where lower(v.make) = lower(v_make)
        and (v.make || '') = v_make
        and v.is_public = true
        and v.deleted_at is null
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

COMMIT;

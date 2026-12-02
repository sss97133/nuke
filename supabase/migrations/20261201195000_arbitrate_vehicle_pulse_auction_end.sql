-- Function-only change: vehicle_pulse.ends_at prefers auction_events.auction_end_date
-- (full timestamptz) over a date-truncated vehicle_events.ended_at, which had moved
-- a live countdown to midnight UTC. bid_count is no longer coalesced to 0.
-- No table or column changes. Revert: restore the previous
-- public.arbitrate_vehicle_pulse body.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

CREATE OR REPLACE FUNCTION public.arbitrate_vehicle_pulse(p_vehicle_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  r record;
  v_now timestamptz := now();
  v_secs numeric;
  v_live boolean;
  v_end timestamptz;
begin
  if p_vehicle_id is null then return; end if;
  perform pg_advisory_xact_lock(hashtext('vehicle_pulse:' || p_vehicle_id::text));
  select ve.* into r from public.vehicle_events ve
   where ve.vehicle_id = p_vehicle_id and ve.event_type in ('auction','listing')
   order by (ve.event_status in ('active','live','bid-goes-on')) desc,
            coalesce(ve.ended_at, ve.sold_at, ve.created_at) desc
   limit 1;
  if r.id is null then return; end if;

  -- Prefer the same lot's auction_events close, then any live event on the vehicle,
  -- then vehicle_events. A date-only ended_at must not win over a timed auction_end_date.
  select ae.auction_end_date into v_end
    from public.auction_events ae
   where ae.vehicle_id = p_vehicle_id
     and ae.auction_end_date is not null
     and (
       r.source_url is null
       or ae.source_url is not distinct from r.source_url
       or ae.canonical_listing_url is not distinct from r.source_url
     )
   order by (ae.outcome in ('live', 'active')) desc, ae.updated_at desc nulls last
   limit 1;

  if v_end is null then
    select ae.auction_end_date into v_end
      from public.auction_events ae
     where ae.vehicle_id = p_vehicle_id
       and ae.auction_end_date is not null
     order by (ae.outcome in ('live', 'active')) desc, ae.updated_at desc nulls last
     limit 1;
  end if;

  v_end := coalesce(v_end, r.ended_at, r.sold_at);

  v_live := (r.event_status in ('active','live','bid-goes-on')
             and v_end >= v_now - interval '2 seconds');
  v_secs := greatest(1, extract(epoch from (v_end - v_now)));

  insert into public.vehicle_pulse as vp (
    vehicle_id, mode, headline_kind, headline_label, headline_amount,
    is_live, live_state, liveness, urgency_pulse_ms, ends_at, live_bid, bid_count, source_platform, updated_at)
  values (
    p_vehicle_id,
    case when v_live then 'auction_live' when r.event_status='sold' then 'sold'
         when r.event_type='listing' then 'listed' else 'sold' end,
    case when v_live then 'live_bid' when r.event_status='sold' then 'sale' else 'asking' end,
    case when v_live then 'Current Bid' when r.event_status='sold' then 'Sold' else 'Asking' end,
    coalesce(r.current_price, r.final_price, r.buy_now_price, r.starting_price),
    v_live,
    case when v_live then 'live' else 'ended' end,
    case when v_live then least(greatest(1 - ln(v_secs)/ln(86400), 0.30), 1.0) else 0 end,
    case when not v_live then null when v_secs<=30 then 500 when v_secs<=300 then 900
         when v_secs<=3600 then 1600 when v_secs<=86400 then 2800 else 4200 end,
    v_end,
    case when v_live then r.current_price end,
    r.bid_count,
    r.source_platform,
    v_now)
  on conflict (vehicle_id) do update set
    mode=excluded.mode, headline_kind=excluded.headline_kind, headline_label=excluded.headline_label,
    headline_amount=excluded.headline_amount, is_live=excluded.is_live, live_state=excluded.live_state,
    liveness=excluded.liveness, urgency_pulse_ms=excluded.urgency_pulse_ms, ends_at=excluded.ends_at,
    live_bid=greatest(coalesce(vp.live_bid,0), coalesce(excluded.live_bid,0)),
    bid_count=greatest(vp.bid_count, excluded.bid_count),
    source_platform=excluded.source_platform, updated_at=now();
end;
$function$;

COMMIT;

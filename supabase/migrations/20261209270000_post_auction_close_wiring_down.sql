-- Down for 20261209270000_post_auction_close_wiring.sql. Keeps run/backup tables (receipts are history).
BEGIN;
SELECT cron.unschedule(jobid) FROM cron.job WHERE jobname = 'post-auction-close-sweep';
DROP TRIGGER IF EXISTS vehicle_events_rearbitrate_pulse ON public.vehicle_events;
DROP FUNCTION IF EXISTS public.vehicle_events_rearbitrate_pulse();
DROP FUNCTION IF EXISTS public.post_auction_close_sweep_v1(integer);
DROP FUNCTION IF EXISTS public.post_auction_restate_v1(uuid, uuid, text, text, boolean, text);
DROP FUNCTION IF EXISTS public.post_auction_restate_revert_v1(text);
-- Previous trg_resolve_canonical_columns body (reserve_not_met -> high bid, ended -> best available).
CREATE OR REPLACE FUNCTION public.trg_resolve_canonical_columns()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
DECLARE
  raw_source TEXT;
  best_price NUMERIC;
  price_type TEXT;
  sale_basis TEXT;
BEGIN
  -- 1. canonical_platform: resolve from first non-null source column
  raw_source := COALESCE(NEW.source, NEW.listing_source, NEW.discovery_source, NEW.auction_source);
  IF raw_source IS NOT NULL THEN
    NEW.canonical_platform := resolve_platform_slug(raw_source);
  ELSE
    NEW.canonical_platform := 'unknown';
  END IF;

  -- 2. canonical_outcome: a consummated sale is a STATUS, or (pre-2026-09-27 rows only) the
  --    platform's own sale marker. A price alone is a bid, an ask or an estimate
  --    (2026-09-27: 30,612 unsold BaT lots, 4,612 Mecum bid-goes-on lots, 6,155 Cars & Bids
  --    reserve-not-met lots and 82 RM Sotheby's low estimates were all sitting in sale_price).
  sale_basis := vehicle_sale_basis(NEW.sale_status, NEW.auction_outcome, NEW.canonical_platform,
                                   NEW.listing_url, NEW.discovery_url, NEW.sale_price::numeric,
                                   NEW.notes, NEW.import_metadata, NEW.created_at);
  IF sale_basis IS NOT NULL THEN
    NEW.canonical_outcome := 'sold';
  ELSIF NEW.sale_status IN ('not_sold', 'unsold', 'bid_to') OR NEW.reserve_status = 'reserve_not_met'
        OR NEW.auction_outcome IN ('reserve_not_met', 'no_sale') THEN
    NEW.canonical_outcome := 'reserve_not_met';
  ELSIF NEW.sale_status IN ('auction_live', 'upcoming') THEN
    NEW.canonical_outcome := 'active';
  ELSIF NEW.sale_status = 'for_sale' OR (COALESCE(NEW.asking_price, 0) > 0 AND COALESCE(NEW.sale_status, 'available') NOT IN ('ended')) THEN
    NEW.canonical_outcome := 'for_sale';
  ELSIF NEW.sale_status = 'ended' THEN
    NEW.canonical_outcome := 'ended';
  ELSIF NEW.sale_status = 'available' AND (COALESCE(NEW.high_bid, 0) > 0 OR COALESCE(NEW.winning_bid, 0) > 0) THEN
    NEW.canonical_outcome := 'ended';
  ELSE
    NEW.canonical_outcome := 'unknown';
  END IF;

  -- 3. canonical_sold_price: a transaction price, or an ask for a for-sale car. Never a bid.
  CASE NEW.canonical_outcome
    WHEN 'sold' THEN
      best_price := COALESCE(
        NULLIF(NEW.sale_price, 0)::NUMERIC,
        NULLIF(NEW.winning_bid, 0)::NUMERIC,
        NULLIF(NEW.bat_sold_price, 0),
        NULLIF(NEW.sold_price, 0)::NUMERIC,
        NULLIF(NEW.high_bid, 0)::NUMERIC,
        NULLIF(NEW.price, 0)::NUMERIC
      );
    WHEN 'active' THEN
      -- T7 (2026-11-14): a live or upcoming lot has no sold price.
      best_price := NULL;
    WHEN 'for_sale' THEN
      best_price := COALESCE(
        NULLIF(NEW.asking_price, 0),
        NULLIF(NEW.price, 0)::NUMERIC
      );
    WHEN 'reserve_not_met' THEN
      best_price := COALESCE(
        NULLIF(NEW.high_bid, 0)::NUMERIC,
        NULLIF(NEW.winning_bid, 0)::NUMERIC,
        NULLIF(NEW.bat_sold_price, 0),
        NULLIF(NEW.price, 0)::NUMERIC
      );
    ELSE
      best_price := COALESCE(
        NULLIF(NEW.sale_price, 0)::NUMERIC,
        NULLIF(NEW.bat_sold_price, 0),
        NULLIF(NEW.sold_price, 0)::NUMERIC,
        NULLIF(NEW.winning_bid, 0)::NUMERIC,
        NULLIF(NEW.high_bid, 0)::NUMERIC,
        NULLIF(NEW.asking_price, 0),
        NULLIF(NEW.price, 0)::NUMERIC
      );
  END CASE;

  NEW.canonical_sold_price := best_price;
  RETURN NEW;
END;
$function$;
-- Previous arbitrate_vehicle_pulse body (20261201195000).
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

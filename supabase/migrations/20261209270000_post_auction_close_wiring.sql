-- FIR-15: post-auction close wiring. An auction is a time-boxed market event with its own
-- outcome row (auction_events). Its close must move every derived "live" surface and must
-- never turn a high bid into a price. Before this migration:
--   * vehicle_pulse had no runtime writer (arbitrate_vehicle_pulse was only called by hand),
--     so a pulse row written while a lot was live stayed is_live = true after the close.
--   * listing_exports (the owner's own "I listed this" record) had no closer, so it stayed
--     'active' after the lot ended.
--   * trg_resolve_canonical_columns copied high_bid into canonical_sold_price for
--     reserve_not_met and ended lots, and price readers that coalesce canonical_sold_price
--     counted those bids as prices.
--   * nothing asked the owner what the car's state is after a no-sale.
--
-- This migration (no bulk rewrite of existing rows):
--   0. arbitrate_vehicle_pulse: a closed, unsold auction reads mode 'ended' / 'High Bid' (it read
--      'sold' / 'Asking'), and live_bid is cleared once the pulse is not live.
--   1. vehicle_events trigger: re-arbitrates an EXISTING vehicle_pulse row when an auction or
--      listing event's status / end / sale fields change. It never creates pulse rows.
--   2. post_auction_close_sweep_v1(): every 5 minutes, (a) re-arbitrates pulse rows still live
--      15+ minutes past ends_at, (b) closes owner listing_exports whose lot has a terminal
--      auction_events outcome (sold -> 'sold', anything else -> 'expired'), recording the
--      outcome in metadata, and (c) opens one owner question per unsold owned lot asking for
--      the car's next state. Receipts land in post_auction_close_runs.
--   3. trg_resolve_canonical_columns: reserve_not_met and ended outcomes carry NO
--      canonical_sold_price. The bid stays in vehicles.high_bid and auction_events.high_bid.
--      Existing rows change only when they are next written.
--   4. post_auction_restate_v1 / post_auction_restate_revert_v1: versioned, revert-by-run
--      producer that restates one owner-held vehicle after a no-sale (backup first). Created
--      here, NOT run here.
-- Down: 20261209270000_post_auction_close_wiring_down.sql

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '120s';

-- 0. Pulse arbiter: closed no-sale lots read 'ended' / 'High Bid'; a stale live bid is cleared --------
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
    -- FIR-15: a closed auction without a sale is 'ended' with a High Bid headline, never 'sold'/'Asking'.
    case when v_live then 'auction_live' when r.event_status='sold' then 'sold'
         when r.event_type='listing' then 'listed' else 'ended' end,
    case when v_live then 'live_bid' when r.event_status='sold' then 'sale'
         when r.event_type='listing' then 'asking' else 'high_bid' end,
    case when v_live then 'Current Bid' when r.event_status='sold' then 'Sold'
         when r.event_type='listing' then 'Asking' else 'High Bid' end,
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
    live_bid=case when excluded.is_live then greatest(coalesce(vp.live_bid,0), coalesce(excluded.live_bid,0)) end,
    bid_count=greatest(vp.bid_count, excluded.bid_count),
    source_platform=excluded.source_platform, updated_at=now();
end;
$function$;

-- 1. Pulse re-arbitration on event change -------------------------------------------------
CREATE OR REPLACE FUNCTION public.vehicle_events_rearbitrate_pulse()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF NEW.vehicle_id IS NULL OR NEW.event_type NOT IN ('auction', 'listing') THEN
    RETURN NULL;
  END IF;
  -- Only vehicles that already carry a pulse row; this trigger never seeds one.
  IF EXISTS (SELECT 1 FROM public.vehicle_pulse p WHERE p.vehicle_id = NEW.vehicle_id) THEN
    PERFORM public.arbitrate_vehicle_pulse(NEW.vehicle_id);
  END IF;
  RETURN NULL;
END;
$function$;

DROP TRIGGER IF EXISTS vehicle_events_rearbitrate_pulse ON public.vehicle_events;
CREATE TRIGGER vehicle_events_rearbitrate_pulse
  AFTER INSERT OR UPDATE OF event_status, ended_at, sold_at, current_price, final_price
  ON public.vehicle_events
  FOR EACH ROW EXECUTE FUNCTION public.vehicle_events_rearbitrate_pulse();

-- 2. Close sweep -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.post_auction_close_runs (
  run_id text PRIMARY KEY,
  started_at timestamptz NOT NULL DEFAULT now(),
  finished_at timestamptz,
  receipt jsonb
);
ALTER TABLE public.post_auction_close_runs ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.post_auction_close_runs FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON public.post_auction_close_runs TO service_role;
COMMENT ON TABLE public.post_auction_close_runs IS
  'One tick of post_auction_close_sweep_v1: pulse rows re-arbitrated, exports closed, owner next-state questions opened. 20261209270000.';

CREATE OR REPLACE FUNCTION public.post_auction_close_sweep_v1(p_limit integer DEFAULT 200)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_run text := 'post_auction_close_sweep_v1:' || to_char(clock_timestamp() AT TIME ZONE 'UTC', 'YYYYMMDD"T"HH24MISS.US');
  v_pulse int := 0;
  v_exports int := 0;
  v_questions int := 0;
  r record;
BEGIN
  INSERT INTO public.post_auction_close_runs (run_id) VALUES (v_run);

  -- (a) pulse rows still live after their end (BaT soft close extends in 2-minute steps,
  --     and auction_events.auction_end_date follows the extension).
  FOR r IN
    SELECT p.vehicle_id FROM public.vehicle_pulse p
     WHERE p.is_live AND p.ends_at < now() - interval '15 minutes'
     LIMIT p_limit
  LOOP
    PERFORM public.arbitrate_vehicle_pulse(r.vehicle_id);
    -- No event still claims it is live: the end is authoritative.
    UPDATE public.vehicle_pulse
       SET is_live = false, live_state = 'ended', liveness = 0, urgency_pulse_ms = NULL,
           mode = CASE WHEN mode = 'auction_live' THEN 'ended' ELSE mode END,
           headline_kind = CASE WHEN headline_kind = 'live_bid' THEN 'high_bid' ELSE headline_kind END,
           headline_label = CASE WHEN headline_label = 'Current Bid' THEN 'High Bid' ELSE headline_label END,
           live_bid = NULL, updated_at = now()
     WHERE vehicle_id = r.vehicle_id AND is_live AND ends_at < now() - interval '15 minutes';
    v_pulse := v_pulse + 1;
  END LOOP;

  -- (b) owner exports whose lot closed. Matching: same vehicle, and the export URL equals the
  --     lot URL when both are present.
  FOR r IN
    SELECT le.id AS export_id, ae.id AS auction_event_id, ae.outcome, ae.high_bid, ae.winning_bid,
           ae.auction_end_date
      FROM public.listing_exports le
      JOIN LATERAL (
        SELECT a.* FROM public.auction_events a
         WHERE a.vehicle_id = le.vehicle_id
           AND a.outcome IN ('sold', 'reserve_not_met', 'no_sale', 'bid_to', 'cancelled')
           AND a.auction_end_date IS NOT NULL AND a.auction_end_date < now()
           AND (le.external_listing_url IS NULL
                OR rtrim(lower(a.source_url), '/') = rtrim(lower(le.external_listing_url), '/')
                OR rtrim(lower(a.canonical_listing_url), '/') = rtrim(lower(le.external_listing_url), '/'))
         ORDER BY a.auction_end_date DESC
         LIMIT 1) ae ON true
     WHERE le.status IN ('submitted', 'active')
       AND (le.activated_at IS NULL OR ae.auction_end_date >= le.activated_at)
     LIMIT p_limit
  LOOP
    UPDATE public.listing_exports
       SET status = CASE WHEN r.outcome = 'sold' THEN 'sold' ELSE 'expired' END,
           ended_at = r.auction_end_date,
           sold_at = CASE WHEN r.outcome = 'sold' THEN r.auction_end_date ELSE sold_at END,
           sold_price_cents = CASE WHEN r.outcome = 'sold' AND r.winning_bid > 0
                                   THEN (r.winning_bid * 100)::bigint ELSE sold_price_cents END,
           metadata = coalesce(metadata, '{}'::jsonb) || jsonb_build_object(
             'closed_by', 'post_auction_close_sweep_v1', 'closed_run_id', v_run,
             'auction_event_id', r.auction_event_id, 'auction_outcome', r.outcome,
             'high_bid_unsold', CASE WHEN r.outcome <> 'sold' THEN r.high_bid END),
           updated_at = now()
     WHERE id = r.export_id;
    v_exports := v_exports + 1;
  END LOOP;

  -- (c) one open owner question per owned, unsold, closed lot in the last 30 days.
  INSERT INTO public.owner_questions (vehicle_id, auction_event_id, listing_url, topic, question, question_key, status, asked_at)
  SELECT ae.vehicle_id, ae.id, coalesce(ae.canonical_listing_url, ae.source_url), 'general',
         'The auction closed without a sale (' || replace(ae.outcome, '_', ' ') || '). What is the car''s state now: '
         || 'still for sale, in talks with the high bidder, sold after the auction, relisting, sold elsewhere, or kept?',
         'post_auction_next_state:' || ae.id::text, 'open', now()
    FROM public.auction_events ae
    JOIN public.vehicles v ON v.id = ae.vehicle_id
   WHERE ae.outcome IN ('reserve_not_met', 'no_sale', 'bid_to')
     AND ae.auction_end_date BETWEEN now() - interval '30 days' AND now()
     AND v.user_id IS NOT NULL AND v.deleted_at IS NULL
     AND EXISTS (SELECT 1 FROM public.listing_exports le WHERE le.vehicle_id = v.id)
     AND NOT EXISTS (SELECT 1 FROM public.owner_questions q
                      WHERE q.vehicle_id = ae.vehicle_id
                        AND q.question_key = 'post_auction_next_state:' || ae.id::text)
  ON CONFLICT (vehicle_id, topic) WHERE status = 'open' DO NOTHING;
  GET DIAGNOSTICS v_questions = ROW_COUNT;

  UPDATE public.post_auction_close_runs
     SET finished_at = now(),
         receipt = jsonb_build_object('pulse_closed', v_pulse, 'exports_closed', v_exports, 'owner_questions_opened', v_questions)
   WHERE run_id = v_run;
  RETURN jsonb_build_object('run_id', v_run, 'pulse_closed', v_pulse, 'exports_closed', v_exports,
                            'owner_questions_opened', v_questions);
END;
$function$;
REVOKE ALL ON FUNCTION public.post_auction_close_sweep_v1(integer) FROM PUBLIC, anon, authenticated;

SELECT cron.unschedule(jobid) FROM cron.job WHERE jobname = 'post-auction-close-sweep';
SELECT cron.schedule('post-auction-close-sweep', '*/5 * * * *',
  $$SET statement_timeout = '50s'; SET lock_timeout = '5s'; SELECT public.post_auction_close_sweep_v1(200);$$);

-- 3. A high bid is not a sold price ---------------------------------------------------------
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
      -- FIR-15 (2026-12-09): an unsold lot has no sold price. Its high bid stays in
      -- vehicles.high_bid and auction_events.high_bid (price_kind 'high_bid_unsold').
      best_price := NULL;
    WHEN 'ended' THEN
      -- FIR-15: ended without a sale marker is not a sale either.
      best_price := NULL;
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

-- 4. Owner restatement after a no-sale (created, not run) ------------------------------------
CREATE TABLE IF NOT EXISTS public.post_auction_restate_runs (
  run_id text PRIMARY KEY,
  dry_run boolean NOT NULL,
  started_at timestamptz NOT NULL DEFAULT now(),
  finished_at timestamptz,
  reverted_at timestamptz,
  receipt jsonb
);
CREATE TABLE IF NOT EXISTS public.post_auction_restate_backup (
  run_id text NOT NULL REFERENCES public.post_auction_restate_runs (run_id),
  table_name text NOT NULL,
  row_id uuid NOT NULL,
  old_row jsonb NOT NULL,
  PRIMARY KEY (run_id, table_name, row_id)
);
ALTER TABLE public.post_auction_restate_runs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.post_auction_restate_backup ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.post_auction_restate_runs, public.post_auction_restate_backup FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON public.post_auction_restate_runs, public.post_auction_restate_backup TO service_role;
COMMENT ON TABLE public.post_auction_restate_runs IS
  'One run of post_auction_restate_v1. Revert with post_auction_restate_revert_v1(run_id). 20261209270000.';

-- p_state: 'for_sale' (still available after a no-sale) or 'not_for_sale' (kept / withdrawn).
-- p_basis: where the owner said it (e.g. 'owner_statement:chat:2026-12-08'); required.
CREATE OR REPLACE FUNCTION public.post_auction_restate_v1(
  p_vehicle_id uuid, p_auction_event_id uuid, p_state text, p_basis text,
  p_dry_run boolean DEFAULT true, p_run_id text DEFAULT NULL)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_run text := coalesce(nullif(p_run_id, ''), 'post_auction_restate_v1:' || p_vehicle_id::text || ':' ||
                to_char(clock_timestamp() AT TIME ZONE 'UTC', 'YYYYMMDD"T"HH24MISS'));
  v vehicles%ROWTYPE;
  a auction_events%ROWTYPE;
  v_after jsonb;
BEGIN
  IF p_state NOT IN ('for_sale', 'not_for_sale') THEN
    RAISE EXCEPTION 'post_auction_restate_v1: p_state must be for_sale or not_for_sale';
  END IF;
  IF coalesce(btrim(p_basis), '') = '' THEN
    RAISE EXCEPTION 'post_auction_restate_v1: p_basis (where the owner stated it) is required';
  END IF;
  SELECT * INTO v FROM vehicles WHERE id = p_vehicle_id FOR UPDATE;
  SELECT * INTO a FROM auction_events WHERE id = p_auction_event_id AND vehicle_id = p_vehicle_id FOR UPDATE;
  IF v.id IS NULL OR a.id IS NULL THEN
    RAISE EXCEPTION 'post_auction_restate_v1: vehicle/auction pair not found';
  END IF;
  IF a.outcome NOT IN ('reserve_not_met', 'no_sale', 'bid_to') OR a.auction_end_date > now() THEN
    RAISE EXCEPTION 'post_auction_restate_v1: lot % is not a closed no-sale (outcome %)', a.id, a.outcome;
  END IF;

  IF p_dry_run THEN
    RETURN jsonb_build_object('run_id', v_run, 'dry_run', true,
      'vehicle_before', jsonb_build_object('is_for_sale', v.is_for_sale, 'sale_status', v.sale_status,
                                           'canonical_sold_price', v.canonical_sold_price, 'high_bid', v.high_bid),
      'vehicle_after', jsonb_build_object('is_for_sale', p_state = 'for_sale', 'sale_status', p_state,
                                          'canonical_sold_price', NULL, 'high_bid', v.high_bid),
      'auction_after', jsonb_build_object('outcome', a.outcome, 'high_bid', a.high_bid, 'price_kind', 'high_bid_unsold'));
  END IF;

  INSERT INTO post_auction_restate_runs (run_id, dry_run) VALUES (v_run, false);
  INSERT INTO post_auction_restate_backup VALUES (v_run, 'vehicles', v.id, to_jsonb(v));
  INSERT INTO post_auction_restate_backup VALUES (v_run, 'auction_events', a.id, to_jsonb(a));

  UPDATE auction_events
     SET price_kind = 'high_bid_unsold',
         price_kind_source = 'post_auction_restate_v1:' || v_run
   WHERE id = a.id;

  UPDATE vehicles
     SET is_for_sale = (p_state = 'for_sale'),
         sale_status = p_state,
         canonical_sold_price = NULL
   WHERE id = v.id;

  INSERT INTO timeline_events (vehicle_id, event_type, source, title, description, event_date,
                               source_type, event_category, metadata, data_source, confidence_score)
  VALUES (v.id, 'milestone', 'owner',
          CASE p_state WHEN 'for_sale' THEN 'Still for sale after auction' ELSE 'Kept after auction' END,
          'Auction closed without a sale; owner declared the car ' || replace(p_state, '_', ' ') || '.',
          current_date, 'user_input', 'ownership',
          jsonb_build_object('kind', 'market_state_declared', 'run_id', v_run, 'auction_event_id', a.id, 'auction_outcome', a.outcome,
                             'state', p_state, 'basis', p_basis),
          'post_auction_restate_v1', 80);

  SELECT jsonb_build_object('is_for_sale', is_for_sale, 'sale_status', sale_status,
                            'canonical_outcome', canonical_outcome, 'canonical_sold_price', canonical_sold_price)
    INTO v_after FROM vehicles WHERE id = v.id;
  IF (v_after->>'canonical_sold_price') IS NOT NULL THEN
    RAISE EXCEPTION 'post_auction_restate_v1: canonical_sold_price was re-derived (%); trigger change not applied', v_after;
  END IF;

  UPDATE post_auction_restate_runs SET finished_at = now(), receipt = jsonb_build_object('vehicle_after', v_after)
   WHERE run_id = v_run;
  RETURN jsonb_build_object('run_id', v_run, 'dry_run', false, 'vehicle_after', v_after);
END;
$function$;

CREATE OR REPLACE FUNCTION public.post_auction_restate_revert_v1(p_run_id text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  b record;
  n int := 0;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM post_auction_restate_runs WHERE run_id = p_run_id AND NOT dry_run AND reverted_at IS NULL) THEN
    RAISE EXCEPTION 'post_auction_restate_revert_v1: no unreverted run %', p_run_id;
  END IF;
  FOR b IN SELECT * FROM post_auction_restate_backup WHERE run_id = p_run_id LOOP
    IF b.table_name = 'vehicles' THEN
      UPDATE vehicles SET is_for_sale = (b.old_row->>'is_for_sale')::boolean,
                          sale_status = b.old_row->>'sale_status'
       WHERE id = b.row_id;
    ELSIF b.table_name = 'auction_events' THEN
      UPDATE auction_events SET price_kind = b.old_row->>'price_kind',
                                price_kind_source = b.old_row->>'price_kind_source'
       WHERE id = b.row_id;
    END IF;
    n := n + 1;
  END LOOP;
  -- The declared-state timeline row is kept as history and marked reverted, not deleted.
  UPDATE timeline_events SET metadata = metadata || jsonb_build_object('reverted_at', now())
   WHERE data_source = 'post_auction_restate_v1' AND metadata->>'run_id' = p_run_id;
  UPDATE post_auction_restate_runs SET reverted_at = now() WHERE run_id = p_run_id;
  RETURN jsonb_build_object('run_id', p_run_id, 'rows_restored', n);
END;
$function$;
REVOKE ALL ON FUNCTION public.post_auction_restate_v1(uuid, uuid, text, text, boolean, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.post_auction_restate_revert_v1(text) FROM PUBLIC, anon, authenticated;

COMMIT;

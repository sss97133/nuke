BEGIN;
-- FIR-15 fleet cleanup: clear canonical_sold_price on vehicles whose linked auction confirms NO SALE.
-- A high bid is not a sold price (the trigger stopped copying it in 20261209283000; this clears rows
-- written before that). Producer + revert-by-run + backup, drained in small batches by a cron that
-- yields during auction_close_yield, self-stops when no eligible rows remain, and pauses with
--   UPDATE public.producer_drain_control SET paused = true WHERE job_name = 'no-sale-price-clear-drain';
--
-- Eligible: canonical_outcome in (reserve_not_met, ended), canonical_sold_price not null, status in the
-- partial-index set, AND some auction_events row for the vehicle has outcome reserve_not_met / no_sale /
-- bid_to / cancelled, AND NO auction_events row for it is 'sold', AND no sale evidence on the vehicle row
-- (sale_price, sold_price, bat_sold_price, winning_bid, sale_status sold, auction_outcome sold).
-- Never touched: any confirmed sale, any row with no linked no-sale auction outcome.
-- Down: supabase/rollbacks/20261209284000_no_sale_price_clear_down.sql

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '120s';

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

  -- A revert-by-run restore (no_sale_price_clear_revert_v1) sets canonical_sold_price explicitly and says so.
  IF current_setting('app.canonical_price_restore', true) = 'on' AND TG_OP = 'UPDATE' THEN
    RETURN NEW;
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

CREATE TABLE IF NOT EXISTS public.no_sale_price_clear_runs (
  run_id text PRIMARY KEY,
  dry_run boolean NOT NULL,
  started_at timestamptz NOT NULL DEFAULT now(),
  finished_at timestamptz,
  reverted_at timestamptz,
  receipt jsonb
);
CREATE TABLE IF NOT EXISTS public.no_sale_price_clear_backup (
  run_id text NOT NULL REFERENCES public.no_sale_price_clear_runs (run_id),
  vehicle_id uuid NOT NULL REFERENCES public.vehicles (id) ON DELETE CASCADE,
  old_canonical_sold_price numeric,
  old_canonical_outcome text,
  evidence jsonb,
  PRIMARY KEY (run_id, vehicle_id)
);
ALTER TABLE public.no_sale_price_clear_runs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.no_sale_price_clear_backup ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.no_sale_price_clear_runs, public.no_sale_price_clear_backup FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON public.no_sale_price_clear_runs, public.no_sale_price_clear_backup TO service_role;
COMMENT ON TABLE public.no_sale_price_clear_backup IS
  'Old canonical_sold_price per vehicle for one run of no_sale_price_clear_v1. Revert with no_sale_price_clear_revert_v1(run_id). 20261209284000.';

CREATE OR REPLACE FUNCTION public.no_sale_price_clear_v1(p_dry_run boolean DEFAULT true, p_limit integer DEFAULT 300, p_run_id text DEFAULT NULL)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_run text := coalesce(nullif(p_run_id, ''), 'no_sale_price_clear_v1:' || to_char(clock_timestamp() AT TIME ZONE 'UTC', 'YYYYMMDD"T"HH24MISS.US'));
  v_ids uuid[];
  v_n int := 0;
  v_still int := 0;
BEGIN
  IF p_limit < 1 OR p_limit > 2000 THEN RAISE EXCEPTION 'no_sale_price_clear_v1: p_limit 1..2000'; END IF;
  SELECT coalesce(array_agg(x.id), '{}') INTO v_ids FROM (
    SELECT v.id FROM public.vehicles v
     WHERE v.deleted_at IS NULL
       AND v.canonical_outcome IN ('reserve_not_met', 'ended')
       AND v.canonical_sold_price IS NOT NULL
       AND v.status = ANY (ARRAY['active', 'sold', 'pending', 'discovered'])
       AND v.sale_price IS NULL AND v.sold_price IS NULL AND v.bat_sold_price IS NULL AND v.winning_bid IS NULL
       AND coalesce(v.sale_status, '') <> 'sold' AND coalesce(v.auction_outcome, '') <> 'sold'
       AND EXISTS (SELECT 1 FROM public.auction_events a WHERE a.vehicle_id = v.id
                    AND a.outcome IN ('reserve_not_met', 'no_sale', 'bid_to', 'cancelled'))
       AND NOT EXISTS (SELECT 1 FROM public.auction_events a WHERE a.vehicle_id = v.id AND a.outcome = 'sold')
     LIMIT p_limit) x;

  IF p_dry_run THEN
    RETURN jsonb_build_object('run_id', v_run, 'dry_run', true, 'would_clear', cardinality(v_ids));
  END IF;
  IF cardinality(v_ids) = 0 THEN
    RETURN jsonb_build_object('run_id', v_run, 'dry_run', false, 'cleared', 0, 'eligible_before', 0);
  END IF;

  INSERT INTO public.no_sale_price_clear_runs (run_id, dry_run) VALUES (v_run, false)
    ON CONFLICT (run_id) DO NOTHING;
  INSERT INTO public.no_sale_price_clear_backup (run_id, vehicle_id, old_canonical_sold_price, old_canonical_outcome, evidence)
  SELECT v_run, v.id, v.canonical_sold_price, v.canonical_outcome,
         (SELECT jsonb_agg(jsonb_build_object('auction_event_id', a.id, 'source', a.source, 'outcome', a.outcome, 'high_bid', a.high_bid))
            FROM public.auction_events a WHERE a.vehicle_id = v.id)
    FROM public.vehicles v WHERE v.id = ANY (v_ids)
  ON CONFLICT (run_id, vehicle_id) DO NOTHING;

  UPDATE public.vehicles SET canonical_sold_price = NULL WHERE id = ANY (v_ids);
  GET DIAGNOSTICS v_n = ROW_COUNT;
  SELECT count(*) INTO v_still FROM public.vehicles WHERE id = ANY (v_ids) AND canonical_sold_price IS NOT NULL;

  UPDATE public.no_sale_price_clear_runs SET finished_at = now(),
         receipt = jsonb_build_object('cleared', v_n, 'recomputed_non_null', v_still)
   WHERE run_id = v_run;
  RETURN jsonb_build_object('run_id', v_run, 'dry_run', false, 'cleared', v_n, 'recomputed_non_null', v_still, 'eligible_before', cardinality(v_ids));
END;
$function$;

CREATE OR REPLACE FUNCTION public.no_sale_price_clear_revert_v1(p_run_id text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE n int;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.no_sale_price_clear_runs WHERE run_id = p_run_id AND NOT dry_run AND reverted_at IS NULL) THEN
    RAISE EXCEPTION 'no_sale_price_clear_revert_v1: no unreverted run %', p_run_id;
  END IF;
  PERFORM set_config('app.canonical_price_restore', 'on', true);
  UPDATE public.vehicles v SET canonical_sold_price = b.old_canonical_sold_price
    FROM public.no_sale_price_clear_backup b
   WHERE b.run_id = p_run_id AND v.id = b.vehicle_id AND v.canonical_sold_price IS NULL;
  GET DIAGNOSTICS n = ROW_COUNT;
  PERFORM set_config('app.canonical_price_restore', 'off', true);
  UPDATE public.no_sale_price_clear_runs SET reverted_at = now() WHERE run_id = p_run_id;
  RETURN jsonb_build_object('run_id', p_run_id, 'restored', n);
END;
$function$;

-- Drain: small batches, yields to auction close, pause switch, self-stops when nothing is eligible.
INSERT INTO public.producer_drain_control (job_name, paused, note)
VALUES ('no-sale-price-clear-drain', false,
  'Pause: UPDATE public.producer_drain_control SET paused = true WHERE job_name = ''no-sale-price-clear-drain''; Resume: SET paused = false, stopped_at = NULL and re-schedule with the command in 20261209284000.')
ON CONFLICT (job_name) DO NOTHING;

CREATE OR REPLACE FUNCTION public.no_sale_price_clear_drain_v1(p_batch integer DEFAULT 300)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  ctl public.producer_drain_control%ROWTYPE;
  r jsonb;
  v_run text;
BEGIN
  IF NOT pg_try_advisory_xact_lock(hashtext('no_sale_price_clear_drain_v1')) THEN
    RETURN jsonb_build_object('ok', true, 'status', 'already_running');
  END IF;
  SELECT c.* INTO ctl FROM public.producer_drain_control c WHERE c.job_name = 'no-sale-price-clear-drain' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'no_sale_price_clear_drain_v1: missing producer_drain_control row'; END IF;
  IF ctl.paused THEN
    UPDATE public.producer_drain_control SET last_tick_at = clock_timestamp(), last_result = jsonb_build_object('status', 'paused') WHERE job_name = ctl.job_name;
    RETURN jsonb_build_object('ok', true, 'status', 'paused');
  END IF;
  IF ctl.stopped_at IS NOT NULL THEN RETURN jsonb_build_object('ok', true, 'status', 'stopped'); END IF;
  IF to_regprocedure('public.auction_close_yield(text)') IS NOT NULL AND public.auction_close_yield('no-sale-price-clear-drain') THEN
    UPDATE public.producer_drain_control SET last_tick_at = clock_timestamp(), last_result = jsonb_build_object('status', 'yielded') WHERE job_name = ctl.job_name;
    RETURN jsonb_build_object('ok', true, 'status', 'yielded');
  END IF;

  v_run := 'no_sale_price_clear_v1:drain:' || to_char(clock_timestamp() AT TIME ZONE 'UTC', 'YYYYMMDD"T"HH24MISS.US');
  r := public.no_sale_price_clear_v1(false, p_batch, v_run);
  IF coalesce((r->>'eligible_before')::int, 0) = 0 THEN
    UPDATE public.producer_drain_control SET last_tick_at = clock_timestamp(), stopped_at = clock_timestamp(),
           last_result = r || jsonb_build_object('status', 'drained') WHERE job_name = ctl.job_name;
    PERFORM cron.unschedule(j.jobid) FROM cron.job j WHERE j.jobname = 'no-sale-price-clear-drain';
    RETURN r || jsonb_build_object('ok', true, 'status', 'drained');
  END IF;
  UPDATE public.producer_drain_control SET last_tick_at = clock_timestamp(),
         last_result = r || jsonb_build_object('status', 'ticked') WHERE job_name = ctl.job_name;
  RETURN r || jsonb_build_object('ok', true, 'status', 'ticked');
END;
$function$;
REVOKE ALL ON FUNCTION public.no_sale_price_clear_v1(boolean, integer, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.no_sale_price_clear_revert_v1(text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.no_sale_price_clear_drain_v1(integer) FROM PUBLIC, anon, authenticated;

-- Schedule: command used to (re)schedule after a self-stop.
SELECT cron.unschedule(jobid) FROM cron.job WHERE jobname = 'no-sale-price-clear-drain';
SELECT cron.schedule('no-sale-price-clear-drain', '*/2 * * * *',
  $$SET client_min_messages = error; SET statement_timeout = '90s'; SET lock_timeout = '5s'; SELECT public.no_sale_price_clear_drain_v1(300) WHERE NOT public.auction_close_yield('no-sale-price-clear-drain');$$);

COMMIT;

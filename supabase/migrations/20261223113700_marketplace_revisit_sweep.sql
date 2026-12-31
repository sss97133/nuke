-- Marketplace revisit sweep: record the other two thirds of the pulse.
--
-- Measured live 2026-12-22 (Supabase, read-only):
--   * Capture records appearances only. The last removal ever written to
--     marketplace_listings (removed_at) is 2026-10-23T20:08:25Z, and the last
--     fb_listing_sightings row is 2026-10-23T20:12:44Z: the browser-capture
--     lane that landed revisits (scripts/fb-browser-capture) has been silent
--     since 2026-10-23, and nothing noticed for two months.
--   * listing_observations market.price_change (type defined 2026-12-09,
--     value_text in {cut,raise,none}, value_num = pct change from first ask)
--     has 0 rows ever; listing_outcomes price_cut has 0 rows (price_raise 1).
--     The Dec-9 trigger (listing_outcome_from_ml) already converts
--     marketplace_listings price/removed_at changes into outcomes and
--     snapshots -- it simply has no writer feeding it revisits.
--   * marketplace_listings.search_query (the proto lane's window stamp) was
--     last stamped 2026-12-05; 32,059 listings landed after that with NULL.
--
-- This migration adds the database contract for the revisit sweep, reusing
-- every existing shape (it invents no new tables of record):
--   1. marketplace_revisit_due(limit)      -- bounded batch selection:
--      P1 years 1960-1991 first, then most-recently-first-seen; a listing is
--      due 3 h after first sighting and then every 24 h, for 45 days, while
--      it is active and not removed. Same policy the laptop list-maker ran,
--      minus its browser_captures eligibility gate (that gate excludes every
--      proto-landed listing, i.e. the entire current intake).
--   2. marketplace_revisit_queue + marketplace_revisit_queue_refresh(limit)
--      -- an hourly-refreshed, bounded queue table. Runners read the queue;
--      max(queued_at) is the bay's heartbeat, so a dead runner goes flat in
--      the data instead of dying silently like the Oct-23 lane did.
--   3. marketplace_revisit_record(...)     -- the writer any revisit runner
--      (browser-capture packets already land removals through
--      extract-facebook-marketplace/direct.ts; this is the same write for
--      runners that call the database directly). It never overwrites
--      history: last_seen_at advances, current_price moves (the Dec-9
--      trigger turns that into price_cut/price_raise outcomes + snapshots),
--      removals fill removed_at/removal_reason fill-only exactly as
--      direct.ts does (delisted/sold outcomes fire from the same trigger),
--      a market.price_change observation is written for price moves, an
--      fb_listing_sightings row ledgers the visit, and the window that
--      observed the listing is appended to raw_scrape_data.revisits[]
--      in the browser_captures[] entry shape ({capture_id, observed_at}).
--
-- Fleet note (shop board, 2026-12-07 rules): this adds ONE pg_cron job,
-- marketplace-revisit-queue, hourly, governor-registered below with a
-- budget. It replaces the function of the laptop launchd list-maker's
-- inline SQL (ag.nuke.fb-revisit-list), whose bay has produced nothing
-- since 2026-10-23; the list-maker is updated in this same change to read
-- the queue function instead. The job is a single bounded SELECT over a
-- partial index plus a <=48-row queue rewrite -- the fleet carries it the
-- way it carries listing-obs-backfill. No Facebook access happens in the
-- database: quota-bearing page visits stay with the runners (browser
-- capture's STOP.json discipline / the proto agent), which already pace
-- themselves against the capture battery.

-- ---------------------------------------------------------------------------
-- 1. Selection support: partial index for the due scan.
-- ---------------------------------------------------------------------------
CREATE INDEX IF NOT EXISTS idx_ml_revisit_due
  ON public.marketplace_listings (last_seen_at)
  WHERE platform = 'facebook_marketplace' AND status = 'active' AND removed_at IS NULL;

-- ---------------------------------------------------------------------------
-- 2. Batch selection.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.marketplace_revisit_due(
  p_limit int DEFAULT 24,
  p_now timestamptz DEFAULT now()
)
RETURNS TABLE (
  listing_id uuid,
  facebook_id text,
  url text,
  parsed_year int,
  first_seen_at timestamptz,
  last_seen_at timestamptz,
  ask numeric,
  tier int
)
LANGUAGE sql STABLE SET search_path = public SET statement_timeout = '30s' AS $fn$
  SELECT m.id,
         m.facebook_id,
         m.url,
         m.parsed_year,
         m.first_seen_at,
         m.last_seen_at,
         coalesce(m.current_price, m.price),
         CASE WHEN m.parsed_year BETWEEN 1960 AND 1991 THEN 0 ELSE 1 END
  FROM public.marketplace_listings m
  WHERE m.platform = 'facebook_marketplace'
    AND m.status = 'active'
    AND m.removed_at IS NULL
    AND m.facebook_id IS NOT NULL
    AND m.first_seen_at <= p_now - interval '3 hours'
    AND m.first_seen_at >= p_now - interval '45 days'
    AND coalesce(m.last_seen_at, m.first_seen_at) <= p_now - interval '24 hours'
  ORDER BY CASE WHEN m.parsed_year BETWEEN 1960 AND 1991 THEN 0 ELSE 1 END,
           m.first_seen_at DESC
  LIMIT greatest(1, least(coalesce(p_limit, 24), 400));
$fn$;
COMMENT ON FUNCTION public.marketplace_revisit_due(int, timestamptz) IS
  'revisit-v1: bounded due batch for the marketplace revisit sweep. P1 (1960-1991) first, newest first-seen first; due 3 h after first sighting, then every 24 h, 45-day horizon, active + not removed only.';

REVOKE ALL ON FUNCTION public.marketplace_revisit_due(int, timestamptz) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.marketplace_revisit_due(int, timestamptz) TO service_role;

-- ---------------------------------------------------------------------------
-- 3. The queue the runners consume (and the heartbeat that watches them).
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.marketplace_revisit_queue (
  listing_id uuid PRIMARY KEY REFERENCES public.marketplace_listings(id) ON DELETE CASCADE,
  facebook_id text NOT NULL,
  url text,
  parsed_year int,
  tier int NOT NULL,
  ask numeric,
  first_seen_at timestamptz,
  last_seen_at timestamptz,
  queued_at timestamptz NOT NULL DEFAULT now(),
  batch_window text NOT NULL DEFAULT 'revisit-sweep'
);
COMMENT ON TABLE public.marketplace_revisit_queue IS
  'revisit-v1: the current due batch for the marketplace revisit sweep, refreshed hourly by pg_cron job marketplace-revisit-queue. max(queued_at) is the bay heartbeat. Rows are deleted by marketplace_revisit_record() as visits land.';

ALTER TABLE public.marketplace_revisit_queue ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.marketplace_revisit_queue FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.marketplace_revisit_queue TO service_role;

CREATE OR REPLACE FUNCTION public.marketplace_revisit_queue_refresh(
  p_limit int DEFAULT 48,
  p_window text DEFAULT 'revisit-sweep'
)
RETURNS int
LANGUAGE plpgsql SET search_path = public SET statement_timeout = '60s' AS $fn$
DECLARE v_n int;
BEGIN
  DELETE FROM public.marketplace_revisit_queue;
  INSERT INTO public.marketplace_revisit_queue
    (listing_id, facebook_id, url, parsed_year, tier, ask, first_seen_at, last_seen_at, queued_at, batch_window)
  SELECT d.listing_id, d.facebook_id, d.url, d.parsed_year, d.tier, d.ask, d.first_seen_at, d.last_seen_at, now(), p_window
  FROM public.marketplace_revisit_due(p_limit) d;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN v_n;
END $fn$;
COMMENT ON FUNCTION public.marketplace_revisit_queue_refresh(int, text) IS
  'revisit-v1: rebuilds marketplace_revisit_queue from marketplace_revisit_due(). Called hourly by pg_cron job marketplace-revisit-queue.';

REVOKE ALL ON FUNCTION public.marketplace_revisit_queue_refresh(int, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.marketplace_revisit_queue_refresh(int, text) TO service_role;

-- ---------------------------------------------------------------------------
-- 4. The writer. Mirrors extract-facebook-marketplace/direct.ts semantics:
--    isLatest guard, fill-only removed_at, removal vocabulary
--    ('revisit_unavailable' | 'displayed_sold'), sightings ledger.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.marketplace_revisit_record(
  p_facebook_id text,
  p_observed_at timestamptz,
  p_state text,
  p_price numeric DEFAULT NULL,
  p_window text DEFAULT 'revisit-sweep',
  p_basis text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql SET search_path = public SET statement_timeout = '30s' AS $fn$
DECLARE
  m public.marketplace_listings%ROWTYPE;
  v_first_ask numeric;
  v_prev_price numeric;
  v_price_changed boolean := false;
  v_reason text;
  v_status text;
  v_entry jsonb;
BEGIN
  IF p_state NOT IN ('alive', 'gone', 'sold') THEN
    RAISE EXCEPTION 'marketplace_revisit_record: p_state must be alive|gone|sold, got %', p_state USING ERRCODE = '22023';
  END IF;

  SELECT * INTO m FROM public.marketplace_listings
  WHERE facebook_id = p_facebook_id AND platform = 'facebook_marketplace'
  ORDER BY created_at DESC
  LIMIT 1
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('found', false, 'facebook_id', p_facebook_id);
  END IF;

  -- isLatest guard (direct.ts): an older observation never regresses the row.
  IF p_observed_at < coalesce(m.last_seen_at, m.first_seen_at, m.created_at) THEN
    RETURN jsonb_build_object('found', true, 'applied', false, 'reason', 'stale',
                              'listing_id', m.id, 'facebook_id', p_facebook_id);
  END IF;

  v_first_ask := m.price;
  v_prev_price := coalesce(m.current_price, m.price);
  v_entry := jsonb_strip_nulls(jsonb_build_object(
    'capture_id', coalesce(p_window, 'revisit-sweep'),
    'observed_at', p_observed_at,
    'state', p_state,
    'price', p_price,
    'basis', p_basis,
    'via', 'marketplace_revisit_record'
  ));

  IF p_state = 'alive' THEN
    v_price_changed := p_price IS NOT NULL AND v_prev_price IS NOT NULL AND p_price <> v_prev_price;
    UPDATE public.marketplace_listings SET
      last_seen_at = p_observed_at,
      current_price = CASE WHEN v_price_changed THEN p_price ELSE current_price END,
      -- a live page on a previously removed row is a relist: clear the
      -- removal (fill-only in reverse is the trigger's 'relisted' outcome).
      status = CASE WHEN removed_at IS NOT NULL THEN 'active' ELSE status END,
      removed_at = CASE WHEN removed_at IS NOT NULL THEN NULL ELSE removed_at END,
      removal_reason = CASE WHEN removed_at IS NOT NULL THEN NULL ELSE removal_reason END,
      raw_scrape_data = coalesce(raw_scrape_data, '{}'::jsonb) ||
        jsonb_build_object('revisits', coalesce(raw_scrape_data -> 'revisits', '[]'::jsonb) || v_entry)
    WHERE id = m.id;

    IF v_price_changed AND v_first_ask IS NOT NULL AND v_first_ask > 0 THEN
      -- market.price_change: value_text cut|raise vs the previous ask,
      -- value_num = pct change from first ask (type definition, 2026-12-09).
      -- uq_listing_obs_ml dedupes to the first cut / first raise per listing
      -- for this extractor; the full price history lives in
      -- listing_outcomes + fb_listing_sightings.
      INSERT INTO public.listing_observations
        (marketplace_listing_id, vehicle_id, type_key, value_text, value_num,
         evidence_kind, source_field, confidence, extractor)
      VALUES
        (m.id, m.vehicle_id, 'market.price_change',
         CASE WHEN p_price < v_prev_price THEN 'cut' ELSE 'raise' END,
         round(100.0 * (p_price - v_first_ask) / v_first_ask, 2),
         'field', 'marketplace_listings.current_price', 1.0, 'revisit-v1')
      ON CONFLICT DO NOTHING;
    END IF;

  ELSE  -- gone | sold: a removal, written the way direct.ts writes it.
    v_reason := CASE WHEN p_state = 'sold' THEN 'displayed_sold' ELSE 'revisit_unavailable' END;
    v_status := CASE WHEN p_state = 'sold' THEN 'sold' ELSE 'removed' END;
    UPDATE public.marketplace_listings SET
      last_seen_at = p_observed_at,
      status = v_status,
      removed_at = coalesce(removed_at, p_observed_at),  -- fill-only
      removal_reason = v_reason,
      raw_scrape_data = coalesce(raw_scrape_data, '{}'::jsonb) ||
        jsonb_build_object('revisits', coalesce(raw_scrape_data -> 'revisits', '[]'::jsonb) || v_entry)
    WHERE id = m.id;
  END IF;

  -- The visit ledger (same table the browser-capture lane wrote until it
  -- went silent on 2026-10-23).
  INSERT INTO public.fb_listing_sightings (id, listing_id, sweep_job_id, price_at_sighting, seen_at, source, submitted_by)
  VALUES (gen_random_uuid(), m.id, NULL,
          coalesce(p_price, v_prev_price),
          p_observed_at, 'revisit_sweep', 'marketplace_revisit_record');

  DELETE FROM public.marketplace_revisit_queue WHERE listing_id = m.id;

  RETURN jsonb_build_object(
    'found', true, 'applied', true, 'listing_id', m.id, 'facebook_id', p_facebook_id,
    'state', p_state, 'price_changed', v_price_changed,
    'prev_price', v_prev_price, 'new_price', CASE WHEN v_price_changed THEN p_price ELSE v_prev_price END);
END $fn$;
COMMENT ON FUNCTION public.marketplace_revisit_record(text, timestamptz, text, numeric, text, text) IS
  'revisit-v1: records one revisit of a held Facebook listing: alive (last_seen_at, price move -> market.price_change observation; Dec-9 trigger adds outcomes/snapshots), gone/sold (fill-only removed_at + removal_reason, direct.ts vocabulary), plus an fb_listing_sightings row and a raw_scrape_data.revisits[] window stamp.';

REVOKE ALL ON FUNCTION public.marketplace_revisit_record(text, timestamptz, text, numeric, text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.marketplace_revisit_record(text, timestamptz, text, numeric, text, text) TO service_role;

-- ---------------------------------------------------------------------------
-- 5. Cadence: hourly queue refresh, governor-registered (fleet rule).
-- ---------------------------------------------------------------------------
SELECT public.job_registry_register('marketplace-revisit-queue', 'skylar',
  'Refreshes the bounded Facebook Marketplace revisit queue (P1-first due batch) that revisit runners consume, and keeps the bay heartbeat (max queued_at) visible. Replaces the list-selection half of the laptop launchd job ag.nuke.fb-revisit-list, silent since 2026-10-23.',
  30000, 2, 0.34, interval '6 hours', 0.01,
  'gb32: hourly; one bounded due SELECT over a partial index plus a <=48-row queue rewrite; scratch-measured under 1 s against fixture data at production row shape; 30 s cap is 30x headroom.',
  'gb32 migration 20261223113700_marketplace_revisit_sweep', false, 3,
  'supabase/migrations/20261223113700_marketplace_revisit_sweep.sql')
WHERE to_regproc('public.job_registry_register') IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'marketplace-revisit-queue');

DO $cron$
BEGIN
  IF to_regnamespace('cron') IS NOT NULL THEN
    PERFORM cron.schedule('marketplace-revisit-queue', '23 * * * *',
      $cmd$SET client_min_messages = error; SET statement_timeout = '60s'; SET lock_timeout = '5s'; SELECT public.marketplace_revisit_queue_refresh(48) WHERE NOT public.auction_close_yield('marketplace-revisit-queue');$cmd$);
  END IF;
END
$cron$;

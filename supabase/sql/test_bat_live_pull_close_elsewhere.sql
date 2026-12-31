-- Contract for 20261225001500: bat_live_pull_run closes a monitor whose one final result is on another vehicle row.
-- Synthetic rows only. Loads the live body of 2026-12-24, then 20261224235700, then this migration, then the undo.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_class WHERE relnamespace = 'public'::regnamespace AND relkind IN ('r','p','v','m')) THEN
    RAISE EXCEPTION 'Refusing fixtures outside an empty database';
  END IF;
END $$;
SET statement_timeout = '30s';
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role; END IF;
END $$;
CREATE SCHEMA net;
CREATE TABLE public.live_auction_sources (id uuid PRIMARY KEY, slug text UNIQUE, scraping_config jsonb DEFAULT '{}',
  last_successful_sync timestamptz, consecutive_failures integer DEFAULT 0, health_status text, last_sync_error text);
-- guardrail-allow(center-key-fk): vehicles.merged_into_vehicle_id: disposable fixture, the function only reads it
CREATE TABLE public.vehicles (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), high_bid numeric, auction_end_date text,
  listing_url text, sale_status text, platform_source text, origin_metadata jsonb DEFAULT '{}', status text,
  deleted_at timestamptz, merged_into_vehicle_id uuid);
CREATE TABLE public.monitored_auctions (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), source_id uuid,
  external_auction_id text, external_auction_url text, vehicle_id uuid REFERENCES public.vehicles (id),
  auction_end_time timestamptz, is_live boolean, current_bid_cents bigint, priority integer, last_synced_at timestamptz,
  next_poll_at timestamptz, poll_interval_ms integer, last_comment_count integer, last_comment_synced_at timestamptz,
  sync_latency_ms integer, bid_count integer, stream_state jsonb DEFAULT '{}', UNIQUE (source_id, external_auction_id));
CREATE TABLE public.auction_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  vehicle_id uuid REFERENCES public.vehicles (id), source text, source_url text, source_listing_id text, outcome text,
  auction_end_date timestamptz, updated_at timestamptz, scraped_at timestamptz, high_bid numeric, total_bids integer,
  duplicate_of uuid, raw_data jsonb);
CREATE VIEW public.auction_events_canonical AS SELECT * FROM public.auction_events WHERE duplicate_of IS NULL;
CREATE TABLE public.external_auction_bids (id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  auction_event_id uuid REFERENCES public.auction_events (id), bidder_username text, bid_amount numeric, superseded_by uuid);
CREATE TABLE public.auction_comments (id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  vehicle_id uuid REFERENCES public.vehicles (id), source_url text);
-- guardrail-allow(center-key-fk): vehicle_events.merged_from_vehicle_id: disposable fixture, the function only reads it
CREATE TABLE public.vehicle_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  vehicle_id uuid REFERENCES public.vehicles (id), source_platform text, source_url text, event_type text,
  merged_from_vehicle_id uuid, duplicate_of_event_id uuid, event_status text, ended_at timestamptz, sold_at timestamptz, current_price numeric, updated_at timestamptz);
CREATE TABLE public.observation_sources (id uuid PRIMARY KEY, slug text);
-- guardrail-allow(center-key-fk): vehicle_observations.merged_from_vehicle_id: disposable fixture, the function only reads it
CREATE TABLE public.vehicle_observations (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id),
  source_id uuid, kind text, extraction_method text, is_superseded boolean, structured_data jsonb,
  vehicle_match_signals jsonb, source_url text, merged_from_vehicle_id uuid, raw_source_ref text, auction_event_id uuid);
CREATE TABLE public.listing_page_snapshots (id uuid PRIMARY KEY, platform text, success boolean, http_status integer,
  listing_url text, fetched_at timestamptz);
-- guardrail-allow(center-key-fk): auction_event_duplicate_mark.vehicle_id: disposable fixture, the function only reads it
CREATE TABLE public.auction_event_duplicate_mark (event_id uuid, duplicate_of uuid, vehicle_id uuid, source text,
  canonical_listing_url text, run_id text, retired_at timestamptz);
CREATE TABLE public.superseded_rows (source_table text, row_id uuid, row_data jsonb, source jsonb, restored_at timestamptz);
CREATE TABLE net.calls (id bigint GENERATED ALWAYS AS IDENTITY, body jsonb);
CREATE FUNCTION net.http_post(url text, headers jsonb, body jsonb, timeout_milliseconds integer) RETURNS bigint
  LANGUAGE sql AS $$ INSERT INTO net.calls (body) VALUES (body) RETURNING id $$;
CREATE FUNCTION public.get_service_role_key_for_cron() RETURNS text LANGUAGE sql AS $$ SELECT 'fixture-key' $$;
CREATE FUNCTION public.get_service_url() RETURNS text LANGUAGE sql AS $$ SELECT 'https://fixture.invalid' $$;
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF; RAISE NOTICE 'PASS %', label;
END $$;
INSERT INTO public.live_auction_sources (id, slug, scraping_config) VALUES ('00000000-0000-0000-0000-0000000000b1', 'bat',
  '{"live_pull":{"reader":"extract-bat-core","lots_per_run":6,"closing_slots":1,"reserve_first_read":1}}');

CREATE FUNCTION pg_temp.car(p_gone text DEFAULT NULL) RETURNS uuid LANGUAGE sql AS $$
  INSERT INTO public.vehicles (deleted_at, merged_into_vehicle_id)
  VALUES (CASE WHEN p_gone = 'deleted' THEN now() END, CASE WHEN p_gone = 'merged' THEN gen_random_uuid() END) RETURNING id $$;
CREATE FUNCTION pg_temp.url(p_slug text) RETURNS text LANGUAGE sql AS $$ SELECT 'https://bringatrailer.com/listing/' || p_slug $$;
-- A result row on a vehicle of its own, with p_held bids. p_total is the count the listing page showed.
CREATE FUNCTION pg_temp.result(p_slug text, p_end interval, p_held integer, p_total integer,
  p_outcome text DEFAULT 'sold', p_gone text DEFAULT NULL, p_slash text DEFAULT '') RETURNS void LANGUAGE sql AS $$
  WITH e AS (INSERT INTO public.auction_events (vehicle_id, source, source_url, outcome, auction_end_date, updated_at, total_bids)
    VALUES (pg_temp.car(p_gone), 'bat', pg_temp.url(p_slug) || p_slash, p_outcome, now() + p_end, now() - interval '1 day', p_total)
    RETURNING id)
  INSERT INTO public.external_auction_bids (auction_event_id, bidder_username, bid_amount)
  SELECT e.id, p_outcome || '-bidder-' || g, g * 100 FROM e, generate_series(1, p_held) g $$;
-- A live monitor on its own vehicle, not due, so this test is about closing only. p_count is the monitor's bid count.
CREATE FUNCTION pg_temp.monitor(p_slug text, p_end interval, p_count integer DEFAULT 0, p_gone text DEFAULT NULL) RETURNS void
LANGUAGE sql AS $$
  INSERT INTO public.monitored_auctions (source_id, external_auction_id, external_auction_url, vehicle_id, auction_end_time,
    is_live, last_synced_at, last_comment_synced_at, next_poll_at, bid_count)
  VALUES ('00000000-0000-0000-0000-0000000000b1', p_slug, pg_temp.url(p_slug), pg_temp.car(p_gone), now() + p_end,
    true, now() - interval '1 hour', now() - interval '1 hour', now() + interval '1 hour', p_count) $$;
CREATE FUNCTION pg_temp.closed() RETURNS text[] LANGUAGE sql AS $$
  SELECT coalesce(array_agg(external_auction_id ORDER BY external_auction_id), '{}') FROM public.monitored_auctions WHERE NOT is_live $$;
CREATE FUNCTION pg_temp.seed() RETURNS void LANGUAGE sql AS $$
  -- closed
  SELECT pg_temp.monitor('whole', '-40 days', 3), pg_temp.result('whole', '-40 days', 3, 3);
  SELECT pg_temp.monitor('whole-deleted-car', '-40 days', 0, 'deleted'), pg_temp.result('whole-deleted-car', '-40 days', 3, 3, 'reserve_not_met', NULL, '/');
  -- bids split over the stale live row and the result row still add up
  SELECT pg_temp.monitor('split-bids', '-40 days', 0), pg_temp.result('split-bids', '-40 days', 2, 3), pg_temp.result('split-bids', '-41 days', 1, 1, 'live');
  -- left open
  SELECT pg_temp.monitor('open-two-results', '-40 days', 3), pg_temp.result('open-two-results', '-40 days', 3, 3), pg_temp.result('open-two-results', '-40 days', 3, 3);
  SELECT pg_temp.monitor('open-other-end', '-40 days', 3), pg_temp.result('open-other-end', '-39 days', 3, 3);
  SELECT pg_temp.monitor('open-relisted-running', '3 days', 3), pg_temp.result('open-relisted-running', '-40 days', 3, 3);
  SELECT pg_temp.monitor('open-relisted-ended', '-3 days', 3), pg_temp.result('open-relisted-ended', '-40 days', 3, 3), pg_temp.result('open-relisted-ended', '-3 days', 3, 3);
  SELECT pg_temp.monitor('open-short-by-page', '-40 days', 0), pg_temp.result('open-short-by-page', '-40 days', 2, 3);
  SELECT pg_temp.monitor('open-short-by-monitor', '-40 days', 3), pg_temp.result('open-short-by-monitor', '-40 days', 2, 2);
  SELECT pg_temp.monitor('open-no-count', '-40 days', NULL), pg_temp.result('open-no-count', '-40 days', 2, NULL);
  SELECT pg_temp.monitor('open-zero-count', '-40 days', 0), pg_temp.result('open-zero-count', '-40 days', 2, NULL);
  SELECT pg_temp.monitor('open-running', '6 hours', 3), pg_temp.result('open-running', '6 hours', 3, 3);
  SELECT pg_temp.monitor('open-ended-today', '-2 hours', 3), pg_temp.result('open-ended-today', '-2 hours', 3, 3);
  SELECT pg_temp.monitor('open-result-deleted', '-40 days', 3), pg_temp.result('open-result-deleted', '-40 days', 3, 3, 'sold', 'deleted');
  SELECT pg_temp.monitor('open-result-merged', '-40 days', 3), pg_temp.result('open-result-merged', '-40 days', 3, 3, 'sold', 'merged');
  SELECT pg_temp.monitor('open-no-result', '-40 days', 0), pg_temp.result('open-no-result', '-40 days', 3, 3, 'live') $$;

\ir fixtures/bat_live_pull_run_live_20261224.sql
\ir ../migrations/20261224235700_bat_live_pull_skip_deleted.sql
SELECT pg_temp.ok('base is the body 20261224235700 leaves',
  (SELECT md5(prosrc) = '835a913d75d23e8aad5cac33dcf1df5e' FROM pg_proc WHERE proname = 'bat_live_pull_run'));
BEGIN;
SELECT pg_temp.seed();
SELECT public.bat_live_pull_run();
SELECT pg_temp.ok('before: none of them is closed', pg_temp.closed() = '{}');
ROLLBACK;

\ir ../migrations/20261225001500_bat_live_pull_close_elsewhere.sql
\ir ../migrations/20261225001500_bat_live_pull_close_elsewhere.sql

BEGIN;
SELECT pg_temp.seed();
CREATE TEMP TABLE before_run ON COMMIT DROP AS SELECT * FROM public.monitored_auctions;
CREATE TEMP TABLE result ON COMMIT DROP AS SELECT public.bat_live_pull_run() AS j;
SELECT pg_temp.ok('only the three whole lots are closed; every open-* case stays open',
  pg_temp.closed() = ARRAY['split-bids', 'whole', 'whole-deleted-car']);
SELECT pg_temp.ok('the number closed is in the result and in last_run',
  (SELECT j ->> 'closed_elsewhere' = '3' FROM result) AND (SELECT scraping_config #>> '{live_pull,last_run,closed_elsewhere}' = '3'
    FROM public.live_auction_sources WHERE slug = 'bat'));
SELECT pg_temp.ok('nothing but is_live changes on a closed monitor',
  NOT EXISTS (SELECT to_jsonb(b) - 'is_live' FROM before_run b WHERE b.external_auction_id = ANY (pg_temp.closed()) EXCEPT SELECT to_jsonb(m) - 'is_live' FROM public.monitored_auctions m));
SELECT pg_temp.ok('a forced second run closes nothing more and reopens nothing',
  public.bat_live_pull_run(NULL, true) ->> 'closed_elsewhere' = '0');
SELECT pg_temp.ok('still the same three', pg_temp.closed() = ARRAY['split-bids', 'whole', 'whole-deleted-car']);
ROLLBACK;

-- Superseded bids and a retired duplicate result do not count.
BEGIN;
SELECT pg_temp.monitor('superseded', '-40 days', 3), pg_temp.result('superseded', '-40 days', 3, 3);
UPDATE public.external_auction_bids SET superseded_by = gen_random_uuid() WHERE bid_amount = 100;
SELECT pg_temp.monitor('duplicate', '-40 days', 3), pg_temp.result('duplicate', '-40 days', 3, 3), pg_temp.result('duplicate', '-40 days', 0, 9, 'cancelled');
UPDATE public.auction_events SET duplicate_of = gen_random_uuid() WHERE outcome = 'cancelled';
SELECT public.bat_live_pull_run();
SELECT pg_temp.ok('a superseded bid leaves the lot short, a duplicate result is ignored', pg_temp.closed() = ARRAY['duplicate']);
ROLLBACK;

\ir ../rollbacks/20261225001500_bat_live_pull_close_elsewhere_down.sql
SELECT pg_temp.ok('the undo restores the base body exactly',
  (SELECT md5(prosrc) = '835a913d75d23e8aad5cac33dcf1df5e' FROM pg_proc WHERE proname = 'bat_live_pull_run'));

-- The live body without 20261224235700 is refused.
\ir ../rollbacks/20261224235700_bat_live_pull_skip_deleted_down.sql
\set ON_ERROR_STOP off
\ir ../migrations/20261225001500_bat_live_pull_close_elsewhere.sql
\set ON_ERROR_STOP on
SELECT pg_temp.ok('a body without the slot fix is refused and left alone',
  (SELECT md5(prosrc) = '6346be7e6371a3664ce0e4a552f8d83e' FROM pg_proc WHERE proname = 'bat_live_pull_run'));

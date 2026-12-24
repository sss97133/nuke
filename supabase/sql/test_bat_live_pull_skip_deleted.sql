-- Contract for 20261224235700: bat_live_pull_run leaves out lots that ended over 24 h ago on a deleted or merged vehicle,
-- and counts them as skipped_deleted.
-- Synthetic rows only. Loads the body read from production on 2026-12-24, then the migration, then the undo.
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
  sync_latency_ms integer, stream_state jsonb DEFAULT '{}', UNIQUE (source_id, external_auction_id));
CREATE TABLE public.auction_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  vehicle_id uuid REFERENCES public.vehicles (id), source text, source_url text, source_listing_id text, outcome text,
  auction_end_date timestamptz, updated_at timestamptz, scraped_at timestamptz, high_bid numeric, total_bids integer,
  duplicate_of uuid, raw_data jsonb);
CREATE VIEW public.auction_events_canonical AS SELECT * FROM public.auction_events WHERE duplicate_of IS NULL;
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

-- A monitor in the state production has after a read: last read p_read ago, due again.
CREATE FUNCTION pg_temp.lot(p_slug text, p_end interval, p_read interval, p_deleted boolean) RETURNS void
LANGUAGE sql AS $$
  WITH v AS (INSERT INTO public.vehicles (sale_status, platform_source, listing_url, deleted_at)
    VALUES ('ended', 'bringatrailer', 'https://bringatrailer.com/listing/' || p_slug,
            CASE WHEN p_deleted THEN now() - interval '1 day' END) RETURNING id)
  INSERT INTO public.monitored_auctions (source_id, external_auction_id, external_auction_url, vehicle_id,
    auction_end_time, is_live, last_synced_at, last_comment_synced_at, next_poll_at)
  SELECT '00000000-0000-0000-0000-0000000000b1', p_slug, 'https://bringatrailer.com/listing/' || p_slug, v.id,
    now() + p_end, true, now() - p_read, now() - p_read, now() - interval '1 minute' FROM v $$;
CREATE FUNCTION pg_temp.seed() RETURNS void LANGUAGE sql AS $$
  SELECT pg_temp.lot('stale-deleted-' || g, interval '-40 days', interval '40 minutes', true) FROM generate_series(1, 3) g;
  SELECT pg_temp.lot('just-ended', interval '-2 minutes', interval '30 minutes', false);
  SELECT pg_temp.lot('running', interval '6 hours', interval '2 hours', false) $$;
-- A merge that left deleted_at empty.
CREATE FUNCTION pg_temp.mark_merged(p_slug text) RETURNS void LANGUAGE sql AS $$
  UPDATE public.vehicles SET deleted_at = NULL, merged_into_vehicle_id = gen_random_uuid()
  WHERE listing_url LIKE '%/' || p_slug $$;
CREATE FUNCTION pg_temp.counted() RETURNS text LANGUAGE sql AS $$
  SELECT scraping_config #>> '{live_pull,last_run,skipped_deleted}' FROM public.live_auction_sources WHERE slug = 'bat' $$;
CREATE FUNCTION pg_temp.reads() RETURNS text[] LANGUAGE sql AS $$
  SELECT coalesce(array_agg(split_part(body ->> 'url', '/listing/', 2) ORDER BY body ->> 'url'), '{}')
  FROM net.calls WHERE body ? 'url' $$;

\ir fixtures/bat_live_pull_run_live_20261224.sql
SELECT pg_temp.ok('fixture is the body read from production',
  (SELECT md5(prosrc) = '6346be7e6371a3664ce0e4a552f8d83e' FROM pg_proc WHERE proname = 'bat_live_pull_run'));

-- Before: the longest-unread stale lot takes the one closing slot and the lot that just ended waits.
BEGIN;
SELECT pg_temp.seed();
SELECT public.bat_live_pull_run();
SELECT pg_temp.ok('before: a stale lot on a deleted vehicle takes the slot, the lot that just ended is not read',
  pg_temp.reads()::text LIKE '%stale-deleted-%' AND NOT 'just-ended' = ANY (pg_temp.reads()));
ROLLBACK;

\ir ../migrations/20261224235700_bat_live_pull_skip_deleted.sql
\ir ../migrations/20261224235700_bat_live_pull_skip_deleted.sql

BEGIN;
SELECT pg_temp.seed();
SELECT pg_temp.mark_merged('stale-deleted-1');
CREATE TEMP TABLE before_run ON COMMIT DROP AS SELECT * FROM public.monitored_auctions WHERE external_auction_id LIKE 'stale%';
CREATE TEMP TABLE result ON COMMIT DROP AS SELECT public.bat_live_pull_run() AS j;
SELECT pg_temp.ok('the lot that just ended is read in the same run, the running lot too, nothing else',
  pg_temp.reads() = ARRAY['just-ended', 'running']);
SELECT pg_temp.ok('the 3 skipped monitors (2 deleted, 1 merged only) are counted in the result and in last_run',
  (SELECT j ->> 'skipped_deleted' = '3' FROM result) AND pg_temp.counted() = '3');
SELECT pg_temp.ok('the skipped monitors are left exactly as they were, still is_live',
  NOT EXISTS (SELECT * FROM before_run EXCEPT SELECT * FROM public.monitored_auctions)
  AND (SELECT count(*) = 3 AND bool_and(is_live) FROM before_run));
ROLLBACK;

-- A deleted vehicle alone does not stop reads while they can still bring in bids.
BEGIN;
SELECT pg_temp.lot('running-deleted', interval '6 hours', interval '2 hours', true);
SELECT pg_temp.lot('just-ended-deleted', interval '-2 minutes', interval '30 minutes', true);
SELECT public.bat_live_pull_run();
SELECT pg_temp.ok('running and just-ended lots on a deleted vehicle are still read',
  pg_temp.reads() = ARRAY['just-ended-deleted', 'running-deleted'] AND pg_temp.counted() = '0');
ROLLBACK;

-- An old lot on a vehicle that is not deleted, and a lot with no vehicle or no end time, keep today's behaviour.
BEGIN;
SELECT pg_temp.lot('stale-kept', interval '-40 days', interval '40 minutes', false);
SELECT pg_temp.lot('no-end', NULL, interval '2 hours', true);
SELECT pg_temp.lot('no-vehicle', interval '6 hours', interval '2 hours', false);
UPDATE public.monitored_auctions SET vehicle_id = NULL WHERE external_auction_id = 'no-vehicle';
SELECT public.bat_live_pull_run();
SELECT pg_temp.ok('stale lot on a kept vehicle, no end time, no vehicle: all still read',
  pg_temp.reads() = ARRAY['no-end', 'no-vehicle', 'stale-kept'] AND pg_temp.counted() = '0');
ROLLBACK;

\ir ../rollbacks/20261224235700_bat_live_pull_skip_deleted_down.sql
SELECT pg_temp.ok('the undo restores the production body exactly',
  (SELECT md5(prosrc) = '6346be7e6371a3664ce0e4a552f8d83e' FROM pg_proc WHERE proname = 'bat_live_pull_run'));

-- Any other body is refused.
CREATE OR REPLACE FUNCTION public.bat_live_pull_run(p_lots integer DEFAULT NULL, p_force_sync boolean DEFAULT false)
  RETURNS jsonb LANGUAGE plpgsql AS $$ BEGIN RETURN '{}'::jsonb; END $$;
\set ON_ERROR_STOP off
\ir ../migrations/20261224235700_bat_live_pull_skip_deleted.sql
\set ON_ERROR_STOP on
SELECT pg_temp.ok('a different body is refused and left alone',
  (SELECT prosrc = ' BEGIN RETURN ''{}''::jsonb; END ' FROM pg_proc WHERE proname = 'bat_live_pull_run'));

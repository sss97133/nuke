\set ON_ERROR_STOP on
-- Contract for 20261224235500 on the exact bat_live_pull_check() production ran on 2026-12-24. Synthetic rows only.
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.monitored_auctions') IS NOT NULL
  THEN RAISE EXCEPTION 'Needs an empty contract database'; END IF;
END $$;
CREATE TABLE public.live_auction_sources (id uuid PRIMARY KEY, slug text UNIQUE, scraping_config jsonb, last_sync_error text);
-- guardrail-allow(center-key-fk): monitored_auctions: disposable fixture with the live columns the check reads
CREATE TABLE public.monitored_auctions (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), source_id uuid, vehicle_id uuid,
  external_auction_id text, external_auction_url text, auction_end_time timestamptz, is_live boolean DEFAULT false,
  bid_count integer, last_synced_at timestamptz, last_comment_synced_at timestamptz, sync_latency_ms integer,
  next_poll_at timestamptz, created_at timestamptz DEFAULT now(), stream_state jsonb DEFAULT '{}');
-- guardrail-allow(center-key-fk): vehicles.merged_into_vehicle_id: disposable fixture, the function only reads it
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, deleted_at timestamptz, merged_into_vehicle_id uuid);
CREATE TABLE public.auction_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), source_url text);
CREATE TABLE public.external_auction_bids (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), auction_event_id uuid,
  bidder_username text, bid_amount numeric, superseded_by uuid);
-- guardrail-allow(center-key-fk): auction_comments.vehicle_id: disposable fixture, the check only counts rows by created_at
CREATE TABLE public.auction_comments (vehicle_id uuid, created_at timestamptz);
CREATE TABLE public.job_assay_readings (jobname text PRIMARY KEY, reading jsonb, assayed_at timestamptz, elapsed_ms integer,
  attempted_at timestamptz, attempt_error text, refresh_every interval NOT NULL, fresh_for interval NOT NULL,
  run_started_at timestamptz, CHECK (refresh_every > interval '0' AND fresh_for > refresh_every),
  CHECK ((assayed_at IS NULL) = (elapsed_ms IS NULL) AND elapsed_ms >= 0));
CREATE TABLE public.job_health_alarm_rules (jobname text PRIMARY KEY, alarm_after interval NOT NULL,
  report_keys text[] NOT NULL DEFAULT '{}', basis text NOT NULL CHECK (length(basis) >= 20), created_at timestamptz DEFAULT now());
\ir fixtures/bat_live_pull_check_live_20261224.sql
REVOKE ALL ON FUNCTION public.bat_live_pull_check() FROM PUBLIC;
CREATE TEMP TABLE saved AS SELECT prosrc, proacl, proconfig, prosecdef FROM pg_proc WHERE oid = 'public.bat_live_pull_check()'::regprocedure;

INSERT INTO live_auction_sources VALUES ('00000000-0000-0000-0000-0000000000b1', 'bat',
  jsonb_build_object('live_pull', jsonb_build_object('last_run', jsonb_build_object('at', now()))), NULL);
-- lot, counted, held, hours since the end, last frame after the end
CREATE FUNCTION pg_temp.lot(p_lot text, p_count integer, p_held integer, p_hours numeric, p_seen boolean DEFAULT true, p_slash text DEFAULT '')
RETURNS void LANGUAGE plpgsql AS $$
DECLARE v_end timestamptz := now() - p_hours * interval '1 hour'; v_ev uuid; BEGIN
  INSERT INTO monitored_auctions (source_id, vehicle_id, external_auction_id, external_auction_url, auction_end_time, bid_count, stream_state)
  VALUES ('00000000-0000-0000-0000-0000000000b1', gen_random_uuid(), p_lot, 'https://bringatrailer.com/listing/' || p_lot || '/', v_end, p_count,
          jsonb_build_object('last_frame_received_at', v_end + CASE WHEN p_seen THEN 1 ELSE -1 END * interval '1 minute'));
  INSERT INTO auction_events (source_url) VALUES ('https://bringatrailer.com/listing/' || p_lot || p_slash) RETURNING id INTO v_ev;
  INSERT INTO external_auction_bids (auction_event_id, bidder_username, bid_amount) SELECT v_ev, 'b' || g, g FROM generate_series(1, p_held) g;
  -- a superseded bid is not a held bid
  INSERT INTO external_auction_bids (auction_event_id, bidder_username, bid_amount, superseded_by) VALUES (v_ev, 'old', 1, gen_random_uuid());
END $$;
CREATE FUNCTION pg_temp.reading() RETURNS jsonb LANGUAGE sql AS $$ SELECT reading FROM job_assay_readings WHERE jobname = 'bat-live-pull-check' $$;
CREATE FUNCTION pg_temp.ok(cond boolean, msg text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF cond IS NOT TRUE THEN RAISE EXCEPTION 'FAIL: % (reading %)', msg, pg_temp.reading(); END IF; END $$;

\i supabase/migrations/20261224235500_bat_ended_lots_short_of_bids.sql
\i supabase/migrations/20261224235500_bat_ended_lots_short_of_bids.sql
SELECT pg_temp.ok((SELECT p.proacl IS NOT DISTINCT FROM s.proacl AND p.proconfig = s.proconfig AND p.prosecdef = s.prosecdef
  FROM pg_proc p, saved s WHERE p.oid = 'public.bat_live_pull_check()'::regprocedure), 'permissions and settings unchanged');

SELECT public.bat_live_pull_check();
SELECT pg_temp.ok(pg_temp.reading() ->> 'status' = 'unknown' AND pg_temp.reading() ->> 'reason' = 'no_ended_lots', 'no lots is unknown, not passed');

SELECT pg_temp.lot('whole', 3, 3, 30), pg_temp.lot('slash', 2, 2, 30, true, '/'),
       pg_temp.lot('too-new', 9, 0, 23), pg_temp.lot('too-old', 9, 0, 49);
SELECT public.bat_live_pull_check();
SELECT pg_temp.ok(pg_temp.reading() ->> 'status' = 'passed' AND (pg_temp.reading() ->> 'ended_lots')::int = 2, 'whole lots pass; outside 24-48 h is not read');

SELECT pg_temp.lot('no-count', NULL, 4, 30), pg_temp.lot('seen-before-end', 5, 5, 30, false), pg_temp.lot('over', 0, 6, 30);
SELECT public.bat_live_pull_check();
SELECT pg_temp.ok(pg_temp.reading() ->> 'status' = 'unknown' AND (pg_temp.reading() ->> 'count_unknown_lots')::int = 3
  AND (pg_temp.reading() ->> 'short_lots')::int = 0, 'a missing, early or exceeded count is unknown, never whole or short');

SELECT pg_temp.lot('short-a', 47, 36, 30), pg_temp.lot('short-early', 5, 4, 30, false);
SELECT pg_temp.ok(public.bat_live_pull_check() LIKE 'ok: %ended 24-48 h ago: 2 of 7 lots short, 12 bids missing, 3 counts unknown (failed); 0 monitors on deleted or merged vehicles not read', 'the check still returns ok, with the note');
SELECT pg_temp.ok(pg_temp.reading() ->> 'status' = 'failed' AND (pg_temp.reading() ->> 'missing_bids')::int = 12
  AND pg_temp.reading() #>> '{short,0,lot}' = 'short-a', 'short lots fail the reading, worst first');

-- Monitors the pull skips are counted and do not change the status: live, ended over 24 h ago, vehicle deleted or merged.
WITH v AS (INSERT INTO vehicles SELECT gen_random_uuid(), CASE WHEN g < 6 THEN now() END FROM generate_series(1, 6) g RETURNING id, deleted_at),
     n AS (SELECT id, row_number() OVER (ORDER BY deleted_at NULLS LAST, id) AS k FROM v)
INSERT INTO monitored_auctions (source_id, vehicle_id, external_auction_id, external_auction_url, auction_end_time, is_live)
SELECT '00000000-0000-0000-0000-0000000000b1', id, 'monitor-' || k, 'https://bringatrailer.com/listing/monitor-' || k,
       -- 1, 2 skipped; 3 ended an hour ago; 4 still running; 5 closed; 6 vehicle kept
       now() + CASE k WHEN 3 THEN interval '-1 hour' WHEN 4 THEN interval '5 hours' ELSE interval '-40 days' END, k <> 5 FROM n;
-- 2 is merged and has no deleted_at.
UPDATE vehicles SET deleted_at = NULL, merged_into_vehicle_id = gen_random_uuid()
WHERE id = (SELECT vehicle_id FROM monitored_auctions WHERE external_auction_id = 'monitor-2');
SELECT public.bat_live_pull_check();
SELECT pg_temp.ok((pg_temp.reading() ->> 'skipped_deleted')::int = 2 AND (pg_temp.reading() ->> 'ended_lots')::int = 7
  AND pg_temp.reading() ->> 'status' = 'failed', 'only skipped monitors are counted, whatever their age');

-- An older finding still raises while a lot is short, and says so.
UPDATE live_auction_sources SET scraping_config = '{"live_pull":{"last_run":{"at":"2026-01-01T00:00:00Z"}}}';
DO $$ BEGIN
  PERFORM public.bat_live_pull_check();
  RAISE EXCEPTION 'FAIL: a stopped pull must still raise';
EXCEPTION WHEN raise_exception THEN
  IF SQLERRM NOT LIKE 'bat-live-pull: no run since %2 of 7 lots short%' THEN RAISE; END IF;
END $$;
UPDATE live_auction_sources SET scraping_config = jsonb_build_object('live_pull', jsonb_build_object('last_run', jsonb_build_object('at', now())));

-- A broken lookup is reported and does not stop the other checks.
ALTER TABLE external_auction_bids RENAME TO moved;
SELECT pg_temp.ok(public.bat_live_pull_check() LIKE 'ok: %', 'a broken lookup does not raise');
SELECT pg_temp.ok(pg_temp.reading() ->> 'status' = 'failed' AND pg_temp.reading() ->> 'reason' = 'check_error', 'a broken lookup is reported');
ALTER TABLE moved RENAME TO external_auction_bids;

\i supabase/rollbacks/20261224235500_bat_ended_lots_short_of_bids_down.sql
SELECT pg_temp.ok((SELECT p.prosrc = s.prosrc AND p.proacl IS NOT DISTINCT FROM s.proacl FROM pg_proc p, saved s
  WHERE p.oid = 'public.bat_live_pull_check()'::regprocedure) AND NOT EXISTS (SELECT FROM job_assay_readings)
  AND NOT EXISTS (SELECT FROM job_health_alarm_rules), 'undo restores the exact body and removes the rows');

-- Any other body is refused.
CREATE OR REPLACE FUNCTION public.bat_live_pull_check() RETURNS text LANGUAGE sql AS $$ SELECT 'other' $$;
\set ON_ERROR_STOP off
\i supabase/migrations/20261224235500_bat_ended_lots_short_of_bids.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT pg_temp.ok(public.bat_live_pull_check() = 'other', 'a changed body is left alone');

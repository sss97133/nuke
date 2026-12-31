-- Included by test_market_pulse_live_houses.sql, after 20261230233700. Contract for 20261231223000_purplewave_whole_board.sql: a read of
-- the house's whole list puts its lots on the board with the time of that read, which no lot write is needed for; one registered job;
-- only this house's feed changes; the daily count names a house whose list nobody has read whole; the undo takes the house off again.
CREATE TABLE public.listing_feeds (source_slug text, poll_interval_minutes integer, search_criteria jsonb, updated_at timestamptz);
INSERT INTO public.listing_feeds VALUES ('purplewave', 120, '{"fetch_strategy": "purplewave_public_json", "native_page": 1}'), ('purplewave', 60, '{"fetch_strategy": "other"}'), ('mecum', 60, '{}');
CREATE TABLE public.ops_cron_change_log (jobid bigint, jobname text, change text, reason text, revert_sql text);
CREATE TABLE public.done_checks (key text PRIMARY KEY, expectation text CHECK (length(expectation) BETWEEN 12 AND 200), count_sql text CHECK (count_sql !~ ';'),
  said_done_in text, stall_days integer, closed_at timestamptz, closed_reason text CHECK (length(closed_reason) >= 20));
CREATE TABLE public.job_registry (jobname text PRIMARY KEY, max_runs_per_hour integer, status text NOT NULL DEFAULT 'active');
CREATE FUNCTION public.job_registry_register(text, text, text, integer, integer, numeric, interval, numeric, text, text, boolean, integer, text)
  RETURNS public.job_registry LANGUAGE sql AS $$ INSERT INTO public.job_registry (jobname, max_runs_per_hour) VALUES ($1, $5) RETURNING * $$;
CREATE FUNCTION public.job_governor_pause(text, text, text) RETURNS void LANGUAGE sql AS $$ UPDATE public.job_registry SET status = 'paused_by_human' WHERE jobname = $1 $$;
CREATE FUNCTION cron.schedule(n text, s text, c text) RETURNS bigint LANGUAGE sql AS $$
  INSERT INTO cron.job (jobname, schedule, command) SELECT n, s, c WHERE NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = n);
  UPDATE cron.job SET schedule = s, command = c WHERE jobname = n RETURNING jobid $$;
CREATE FUNCTION pg_temp.house() RETURNS jsonb LANGUAGE sql AS $$
  SELECT h - 'last_write' FROM jsonb_array_elements(public.market_pulse_live_houses()->'houses') h WHERE h->>'house' = 'purplewave' $$;
CREATE FUNCTION pg_temp.lots() RETURNS bigint LANGUAGE sql AS $$
  SELECT count(*) FROM jsonb_array_elements(public.market_pulse_live_houses()->'auctions') a WHERE a->>12 = 'purplewave' AND (a->>16)::timestamptz > now() - interval '1 minute' $$;
CREATE FUNCTION pg_temp.unread() RETURNS text LANGUAGE plpgsql AS $$ DECLARE l int; o int; BEGIN
  EXECUTE (SELECT count_sql FROM public.done_checks WHERE key = 'live-boards-read-whole') INTO l, o; RETURN l || ' of ' || o; END $$;

UPDATE public.vehicles_at_close SET updated_at = now() - interval '27 hours' WHERE platform_source = 'purplewave';
\set whole '[{"url": "https://purplewave.com/auction/261230/item/0", "external_id": "261230:EM0000", "current_bid": 325, "bid_count": 2, "ends": "2027-01-12T16:00:00.000Z"}, {"url": "https://purplewave.com/auction/261230/item/1", "external_id": "261230:EM0001", "current_bid": 400, "bid_count": 3}, {"url": "https://purplewave.com/auction/261230/item/9", "external_id": "261230:EM0009", "current_bid": null, "bid_count": 0}]'
SELECT pg_temp.ok('before: its lots last written 27 hours ago, the house is off the board and named', pg_temp.lots() = 0 AND pg_temp.house()->>'on_board' = 'false');
DO $$ BEGIN PERFORM public.live_auction_board_sync('purplewave', '[]'); RAISE EXCEPTION 'read without a source row';
EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE '%no purplewave row%' THEN RAISE; END IF; END $$;
\ir ../../migrations/20261231223000_purplewave_whole_board.sql
\ir ../../migrations/20261231223000_purplewave_whole_board.sql
SELECT pg_temp.ok('one job, every 15 minutes, for this house alone, registered', (SELECT count(*) = 1 AND bool_and(schedule = '*/15 * * * *'
    AND (substring(command from $re$body := '(\{[^']*\})'::jsonb$re$)::jsonb) = '{"action": "sync", "platform": "purplewave", "platforms": ["purplewave"]}')
  FROM cron.job WHERE jobname = 'sync-live-purplewave') AND (SELECT max_runs_per_hour >= 4 FROM public.job_registry WHERE jobname = 'sync-live-purplewave'));
SELECT pg_temp.ok('only its own list feed polls every 15 minutes, its settings untouched', (SELECT array_agg(poll_interval_minutes ORDER BY poll_interval_minutes) = '{15,60,60}'
    AND bool_and(source_slug = 'purplewave' AND search_criteria ? 'native_page') FILTER (WHERE poll_interval_minutes = 15) FROM public.listing_feeds));
CREATE TEMP TABLE unread_before AS SELECT pg_temp.unread() AS u;
SELECT public.live_auction_board_sync('purplewave', :'whole');
SELECT pg_temp.ok('a read of the whole list puts the house and the two lots it confirmed on the board, with nothing written to a car',
  pg_temp.lots() = 2 AND pg_temp.house()->>'on_board' = 'true' AND (SELECT max(updated_at) < now() - interval '26 hours' FROM public.vehicles WHERE platform_source = 'purplewave'));
SELECT pg_temp.ok('all three lots are on the schedule, the one without a car too', (SELECT count(*) = 3 AND count(vehicle_id) = 2 FROM public.monitored_auctions m
  JOIN public.live_auction_sources s ON s.id = m.source_id WHERE s.slug = 'purplewave'));
SELECT pg_temp.ok('the daily count has one house fewer to name: ' || u || ' -> ' || pg_temp.unread(),
  split_part(u, ' ', 1)::int - 1 = split_part(pg_temp.unread(), ' ', 1)::int AND split_part(u, ' ', 3) = split_part(pg_temp.unread(), ' ', 3)) FROM unread_before;
UPDATE public.live_board_houses SET last_full_read_at = now() - interval '13 hours' WHERE house = 'purplewave';
SELECT pg_temp.ok('and names it again after 12 hours without one', pg_temp.unread() = u) FROM unread_before;
SELECT public.live_auction_board_sync('purplewave', :'whole');
\ir ../../rollbacks/20261231223000_purplewave_whole_board_down.sql
\ir ../../rollbacks/20261231223000_purplewave_whole_board_down.sql
SELECT pg_temp.ok('the undo pauses the job, clears the clock, restores the feed and closes the check', pg_temp.lots() = 0 AND pg_temp.house()->>'on_board' = 'false'
  AND (SELECT status <> 'active' FROM public.job_registry WHERE jobname = 'sync-live-purplewave') AND (SELECT max(poll_interval_minutes) = 120 FROM public.listing_feeds)
  AND (SELECT closed_at IS NOT NULL FROM public.done_checks));

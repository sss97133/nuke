-- Purple Wave's whole list of open vehicles on the live board, every 15 minutes.
--
-- Production, 2026-12-31 15:00 UTC. The house has 477 vehicles open for bids, and its public list answers with all of them in one
-- request (0.8 s). 198 had a live car here, 97 of those with an older bid, and the board showed none of them. The listing feed read
-- one page of 25 lots about twice a day, and from 2026-12-30 it read none: five lots of one sale, first on its first page, state
-- their close as text, and one such lot refused the page. A house whose lots nobody has read for six hours is off the board.
--
--   sync-live-purplewave   new job: sync-live-auctions (purplewaveBoard.ts) reads the list into vehicles, monitored_auctions and
--                          the house's read clock. live_auction_board_sync needs the house's row in live_auction_sources.
--   listing_feeds          poll-listing-feeds (purplewave.ts) now only adds the open lots without a record, eight a poll. Its
--                          15 minutes fall on every second poll run: up to 16 lots an hour.
--   done_checks            live-boards-read-whole: the houses whose list has not been read whole for 12 hours, counted daily.
--
-- Adds one row each to live_auction_sources, job_registry, ops_cron_change_log and done_checks; changes the house's note in
-- live_board_houses and its interval in listing_feeds. No table, column or function changes.
-- Undo: supabase/rollbacks/20261231223000_purplewave_whole_board_down.sql
SET lock_timeout = '5s';
SET statement_timeout = '30s';
BEGIN;

INSERT INTO public.live_auction_sources (slug, display_name, base_url, sync_method, auction_format, default_poll_interval_ms, notes)
VALUES ('purplewave', 'Purple Wave', 'https://www.purplewave.com', 'polling_api', 'timed_online', 900000,
        'Public list of open passenger vehicles, all in one answer. A sale opens for bids up to 41 days before it closes (2026-12-31).')
ON CONFLICT (slug) DO NOTHING;

UPDATE public.live_board_houses
   SET note = 'sync-live-purplewave, every 15 minutes: every open lot of its passenger-vehicle category, in one request to its public list; bids in USD per its payment terms. Its listing feed adds the cars'
 WHERE house = 'purplewave';

UPDATE public.listing_feeds SET poll_interval_minutes = 15, updated_at = now()
 WHERE source_slug = 'purplewave' AND search_criteria->>'fetch_strategy' = 'purplewave_public_json';

DO $$
DECLARE
  c_actor constant text := 'migration 20261231223000_purplewave_whole_board';
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.live_board_houses WHERE house = 'purplewave' AND enabled) THEN
    RAISE EXCEPTION 'live_board_houses has no enabled purplewave row: a read would show nowhere';
  END IF;
  PERFORM cron.schedule('sync-live-purplewave', '*/15 * * * *', $cmd$
  SELECT net.http_post(
    url := get_service_url() || '/functions/v1/sync-live-auctions',
    headers := jsonb_build_object('Content-Type','application/json','Authorization','Bearer ' || get_service_role_key_for_cron()),
    body := '{"action": "sync", "platform": "purplewave", "platforms": ["purplewave"]}'::jsonb,
    timeout_milliseconds := 60000
  );$cmd$);
  INSERT INTO public.ops_cron_change_log (jobid, jobname, change, reason, revert_sql)
  SELECT jobid, jobname, 'created: ' || schedule, 'Purple Wave''s open lots were read 25 at a time, about twice a day, and not at all since 2026-12-30',
         'SELECT cron.unschedule(''sync-live-purplewave'');'
    FROM cron.job WHERE jobname = 'sync-live-purplewave';
  IF NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'sync-live-purplewave') THEN
    PERFORM public.job_registry_register('sync-live-purplewave', 'skylar',
      'Reads every open vehicle lot of Purple Wave in one request, for the live board, its schedule and the lots'' own records.',
      5000, 6, 0.34, interval '6 hours', 0.01,
      'Queues the same call as sync-live-hagerty, -bonhams, -broad-arrow and -gooding: 45 runs from 2026-12-31 12:29 to 15:16 UTC, none failed, median 96-223 ms, slowest 495 ms. Four runs an hour.',
      c_actor, false, 3, 'supabase/migrations/20261231223000_purplewave_whole_board.sql');
  END IF;
END $$;

-- Cars & Bids is read lot by lot through its listing feed (20261231155200), which does not say when it has seen the whole list.
INSERT INTO public.done_checks (key, expectation, count_sql, said_done_in, stall_days)
VALUES ('live-boards-read-whole', 'Every auction house on the live board has had its whole list of open lots read in the last 12 hours.',
$q$SELECT count(*) FILTER (WHERE last_full_read_at IS NULL OR last_full_read_at < now() - interval '12 hours') AS left_n, count(*) AS of_n
  FROM public.live_board_houses WHERE enabled AND house <> 'cars-and-bids'$q$,
  '20261231223000_purplewave_whole_board', 1)
ON CONFLICT (key) DO UPDATE SET expectation = EXCLUDED.expectation, count_sql = EXCLUDED.count_sql, said_done_in = EXCLUDED.said_done_in,
  stall_days = EXCLUDED.stall_days, closed_at = NULL, closed_reason = NULL;
COMMIT;

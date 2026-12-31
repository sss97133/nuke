-- Hagerty Marketplace on the live board: its search page read every 15 minutes, and a check that fails when the read stops.
--
-- Production, 2026-12-31 00:43 UTC, the search page beside vehicles.high_bid: 33 open lots on page 1, 29 with a car here,
-- 17 of those behind the page (100 bids in all, 13 on one lot). Each lot page is read once, at discovery, and never again.
--
-- sync-live-auctions (hagertyBoard.ts) reads page 1, and page 2 while page 1 is all auctions; live_auction_board_sync
-- writes the schedule and the read clock, as for Collecting Cars and PCarMarket. After one refusal it asks for nothing for 24 hours.
-- sync-live-hagerty-check fails while that lasts, and when no read has succeeded for an hour, so v_job_health shows it.
-- No new table, column or function. Undo: supabase/rollbacks/20261231082000_hagerty_live_board_down.sql
SET lock_timeout = '5s';
SET statement_timeout = '30s';

INSERT INTO public.live_board_houses (house, label, host_pattern, enabled, note)
VALUES ('hagerty-marketplace', 'Hagerty', '^https?://([a-z0-9-]+\.)*hagerty\.com/marketplace/auction/', true,
        'sync-live-hagerty, every 15 minutes: open auctions on the search page, bids in USD; classifieds are not auctions')
ON CONFLICT (house) DO NOTHING;

DO $$
DECLARE r record;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.live_auction_sources WHERE slug = 'hagerty-marketplace') THEN
    RAISE EXCEPTION 'live_auction_sources has no hagerty-marketplace row: the board writer would refuse every read';
  END IF;
  FOR r IN SELECT * FROM (VALUES
      ('sync-live-hagerty', '5-59/15 * * * *', $cmd$
  SELECT net.http_post(
    url := get_service_url() || '/functions/v1/sync-live-auctions',
    headers := jsonb_build_object('Content-Type','application/json','Authorization','Bearer ' || get_service_role_key_for_cron()),
    body := '{"action": "sync", "platform": "hagerty-marketplace", "platforms": ["hagerty-marketplace"]}'::jsonb,
    timeout_milliseconds := 60000
  );$cmd$),
      ('sync-live-hagerty-check', '10-59/15 * * * *', $cmd$
  DO $check$
  DECLARE s record;
  BEGIN
    SELECT last_sync_error, last_successful_sync INTO s FROM public.live_auction_sources WHERE slug = 'hagerty-marketplace';
    IF s.last_sync_error LIKE 'Hagerty refused %' THEN RAISE EXCEPTION '%', s.last_sync_error; END IF;
    IF s.last_successful_sync IS NULL OR s.last_successful_sync < now() - interval '1 hour' THEN
      RAISE EXCEPTION 'Hagerty board last read %: %', s.last_successful_sync, coalesce(s.last_sync_error, 'no error recorded');
    END IF;
  END $check$;$cmd$)) v(name, sched, command)
  LOOP
    PERFORM cron.schedule(r.name, r.sched, r.command);
    INSERT INTO public.ops_cron_change_log (jobid, jobname, change, reason, revert_sql)
    SELECT jobid, jobname, 'created: ' || schedule, 'Hagerty bids were read once per lot, at discovery', format('SELECT cron.unschedule(%L);', r.name)
      FROM cron.job WHERE jobname = r.name;
  END LOOP;
END $$;

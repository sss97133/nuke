-- Undo of 20261231223000_purplewave_whole_board.sql: nobody reads the house's whole list any more, and its feed polls every two hours
-- again. What was read stays in vehicles, monitored_auctions and vehicle_events. The rows in live_auction_sources and job_registry
-- stay: lots point at the first, and register rows are never deleted.
SET lock_timeout = '5s';
SET statement_timeout = '30s';
BEGIN;
DO $$ BEGIN
  PERFORM public.job_governor_pause(g.jobname, 'rollback 20261231223000_purplewave_whole_board', 'the whole-list reader was rolled back')
     FROM public.job_registry g WHERE g.jobname = 'sync-live-purplewave' AND g.status = 'active';
END $$;
UPDATE public.live_board_houses SET last_full_read_at = NULL, last_full_read_lots = NULL,
  note = 'whole-list reader switched off by rollback 20261231223000; lots are added by the listing feed'
 WHERE house = 'purplewave';
UPDATE public.listing_feeds SET poll_interval_minutes = 120, updated_at = now()
 WHERE source_slug = 'purplewave' AND search_criteria->>'fetch_strategy' = 'purplewave_public_json';
UPDATE public.done_checks SET closed_at = now(), closed_reason = 'The migration that added it was rolled back.'
 WHERE key = 'live-boards-read-whole' AND closed_at IS NULL;
COMMIT;

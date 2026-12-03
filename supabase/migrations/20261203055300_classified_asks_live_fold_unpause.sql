-- 20261203055300_classified_asks_live_fold_unpause.sql
-- WHY: after 20261203051500 deployed (2026-12-03 05:27Z) the fold job skipped every run for 20 minutes
--   (state.runs = 0, paused_lots 1-2): monitored_auctions keeps a live lot ending inside the 5-minute pause window
--   almost every minute overnight (70 lots still is_live past their end, 4 ended in the last hour at 05:47Z).
--   The job is a bounded keyed read and upsert of its own table, not an index build or rewrite, so the pause only
--   starved it. The cursor still has 45 days of listing events to walk (8,341 listing events updated in the last
--   24 h, index-only scan with heap fetches, 4.6 s cold).
-- WHAT: platform_config classified_asks_live_fold: pause_minutes_before_close 5 -> 0, scan_events 8000 -> 20000,
--   fold_vehicles 1500 -> 2000. Tables touched: platform_config (1 row). Nothing else.
-- REVERT: UPDATE platform_config SET config_value = config_value || '{"pause_minutes_before_close":5,"scan_events":8000,
--   "fold_vehicles":1500}' WHERE config_key = 'classified_asks_live_fold';
BEGIN;
SET LOCAL statement_timeout = '15s';
SET LOCAL lock_timeout = '5s';

DO $guard$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.platform_config WHERE config_key = 'classified_asks_live_fold') THEN
    RAISE EXCEPTION '20261203051500 (classified_asks_live_fold config) is not live';
  END IF;
END $guard$;

UPDATE public.platform_config
   SET config_value = config_value || '{"pause_minutes_before_close": 0, "scan_events": 20000, "fold_vehicles": 2000}'::jsonb,
       updated_at = now()
 WHERE config_key = 'classified_asks_live_fold';

COMMIT;

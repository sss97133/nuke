-- Schedules the eBay relist fold and a watch on its reader.
--
-- WHY. fold_ebay_relists (20261222212000) merges an eBay relisting into the vehicle that holds its VIN, after a reader has
-- approved the pair. Both halves ran by hand only. The last reading was filed 2026-12-23 09:00Z; by 2026-12-24 16:51Z
-- 1,384 import_queue rows (duplicate_key / relink) were due and unread, each a second page for one car.
--
-- WHAT. No existing function changes: the verdict, the 0.90 gate and the approved-proposal rule are untouched.
--   1. cron fold-ebay-relists, every 5 minutes: fold_ebay_relists(true, 10). It merges only pairs with an approved
--      merge_proposals row, re-runs the verdict on each, and is undone with unmerge_vehicle. Its name joins the
--      auction_close_yield jobs, so it stands still while lots close.
--   2. ebay_relist_read_watch() and its cron, every 6 hours: fails when a relisting nobody has taken up is over a day old.
--      The reader runs on the owner's Mac (scripts/data/ag.nuke.ebay-relist-read.plist, Claude on his subscription), so a
--      sleeping Mac or a spent subscription shows in v_job_health instead of as duplicates.
--
-- COST. The pick is 31 ms with nothing due (EXPLAIN ANALYZE 2026-12-24); merges ran at up to 120 a minute, 30 calls of 4, on
-- 2026-12-23 09:36Z. Ten a call, 12 calls an hour = 120 an hour, against about 40 filed an hour over 2026-12-23..24.
--
-- STOP. SELECT cron.unschedule('fold-ebay-relists');
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

UPDATE public.platform_config
   SET config_value = jsonb_set(config_value, '{jobs}', (config_value -> 'jobs') || '["fold-ebay-relists"]'::jsonb)
 WHERE config_key = 'auction_close_yield' AND jsonb_typeof(config_value -> 'jobs') = 'array'
   AND NOT (config_value -> 'jobs') ? 'fold-ebay-relists';

CREATE OR REPLACE FUNCTION public.ebay_relist_read_watch()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $fn$
DECLARE v_waiting int; v_oldest timestamptz;
BEGIN
  -- next_attempt_at is null until ebay_relist_read_batch first takes the row
  SELECT count(*), min(i.created_at) INTO v_waiting, v_oldest FROM import_queue i
   WHERE i.status = 'revision' AND i.next_action = 'relink' AND i.outcome IS NULL
     AND i.revision_source = 'extract-ebay-motors' AND i.revision_reason = 'duplicate_key' AND i.next_attempt_at IS NULL;
  IF v_oldest < now() - interval '24 hours' THEN
    RAISE EXCEPTION 'ebay relist reader behind: % relistings unread, oldest filed % (is ag.nuke.ebay-relist-read loaded and the Mac awake? log: ~/nuke-logs/ebay-relist-read/launchd.log)',
      v_waiting, to_char(v_oldest AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI"Z"');
  END IF;
  RETURN jsonb_build_object('unread', v_waiting, 'oldest', v_oldest);
END $fn$;

COMMENT ON FUNCTION public.ebay_relist_read_watch() IS
  'Fails when an eBay relisting (import_queue duplicate_key / relink from extract-ebay-motors) has waited over 24 hours without being taken by ebay_relist_read_batch. Reads only. Run by cron ebay-relist-read-watch.';

REVOKE ALL ON FUNCTION public.ebay_relist_read_watch() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.ebay_relist_read_watch() TO service_role;

DO $cron$
BEGIN
  IF to_regnamespace('cron') IS NOT NULL THEN
    PERFORM cron.schedule('fold-ebay-relists', '4-59/5 * * * *',
      $cmd$SET client_min_messages = error; SET statement_timeout = '60s'; SET lock_timeout = '5s'; SELECT public.fold_ebay_relists(true, 10) WHERE NOT public.auction_close_yield('fold-ebay-relists');$cmd$);
    PERFORM cron.schedule('ebay-relist-read-watch', '26 */6 * * *',
      $cmd$SET client_min_messages = error; SET statement_timeout = '30s'; SET lock_timeout = '5s'; SELECT public.ebay_relist_read_watch();$cmd$);
  END IF;
END
$cron$;

SELECT public.job_registry_register('fold-ebay-relists', 'skylar',
  'Merges eBay relistings into the vehicle that holds their VIN, for pairs with an approved merge_proposals row only, so one car keeps one public page.',
  30000, 12, 0.10, interval '1 hour', 0.05,
  'fold-ebay-relists: pick 31 ms with nothing due (EXPLAIN ANALYZE 2026-12-24); 120 merges in 30 calls of 4 in the minute 2026-12-23 09:36Z, about 0.5 s a merge, so 10 a call is about 5 s; budget is six times that.',
  'migration 20261224160000_schedule_ebay_relist_fold', false, 3,
  'supabase/migrations/20261224160000_schedule_ebay_relist_fold.sql')
WHERE to_regproc('public.job_registry_register') IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'fold-ebay-relists');

SELECT public.job_registry_register('ebay-relist-read-watch', 'skylar',
  'Fails when an eBay relisting has waited over 24 hours for the reader on the owner''s Mac (ag.nuke.ebay-relist-read), so a stopped reader is seen.',
  15000, 1, 0.34, interval '1 day', 0.01,
  'ebay-relist-read-watch: the same count took 2.9 s with 4,605 blocks read from disk (EXPLAIN ANALYZE 2026-12-24); budget is five times that.',
  'migration 20261224160000_schedule_ebay_relist_fold', true, 3,
  'supabase/migrations/20261224160000_schedule_ebay_relist_fold.sql')
WHERE to_regproc('public.job_registry_register') IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'ebay-relist-read-watch');

COMMIT;

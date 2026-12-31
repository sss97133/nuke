-- Undo 20261231005849_ebay_revisit_watch. The last run's row in system_state stays; the function keeps writing it.
BEGIN;
SET LOCAL lock_timeout = '5s';
DO $$ BEGIN
  IF to_regnamespace('cron') IS NOT NULL AND EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'ebay-revisit-watch') THEN
    PERFORM cron.unschedule('ebay-revisit-watch');
  END IF;
END $$;
DROP FUNCTION IF EXISTS public.ebay_revisit_watch();
COMMIT;

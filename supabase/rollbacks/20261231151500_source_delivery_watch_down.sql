-- Undo of 20261231151500_source_delivery_watch. The counts can be made again from vehicles.
BEGIN;
DO $$ BEGIN
  IF to_regnamespace('cron') IS NOT NULL THEN
    PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname IN ('source-delivery-fold', 'source-delivery-watch');
  END IF;
  IF to_regclass('public.reference_table_registry') IS NOT NULL THEN
    DELETE FROM public.reference_table_registry WHERE table_name = 'source_delivery_rules';
  END IF;
END $$;
DROP FUNCTION IF EXISTS public.source_delivery_watch();
DROP FUNCTION IF EXISTS public.source_delivery_fold(interval);
DROP VIEW IF EXISTS public.v_source_delivery;
DROP TABLE IF EXISTS public.source_delivery_daily, public.source_delivery_rules, public.source_delivery_cursor;
COMMIT;

-- Revert 20261201200000_price_basis_stamp.
-- Call price_basis_stamp_revert_v1(run_id) for every applied run first (including 'price_basis_stamp_v1').
-- This file drops the trigger, cron job, functions and run/backup tables only.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'price-basis-stamp';
  END IF;
END $$;

DROP TRIGGER IF EXISTS trg_price_basis_stamp_v1 ON public.auction_events;
DROP FUNCTION IF EXISTS public.price_basis_stamp_auction_trigger_v1();
DROP FUNCTION IF EXISTS public.price_basis_stamp_v1(boolean, integer, text, text);
DROP FUNCTION IF EXISTS public.price_basis_stamp_revert_v1(text);
DROP FUNCTION IF EXISTS public.price_basis_stamp_row_v1(uuid, text);
DROP TABLE IF EXISTS public.price_basis_stamp_backup;
DROP TABLE IF EXISTS public.price_basis_stamp_runs;

COMMIT;

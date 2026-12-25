-- Undo 20261225020000_carry_latest_sale_to_vehicle.sql. Sale fields already corrected stay, each with its original kept
-- by correct_vehicle_sale_provenance_batch (asserted_by vehicle_sale_carry_tick).
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';
SELECT cron.unschedule('vehicle-sale-carry') WHERE EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'vehicle-sale-carry');
DROP TRIGGER IF EXISTS trg_queue_vehicle_sale_carry_insert ON public.auction_events;
DROP TRIGGER IF EXISTS trg_queue_vehicle_sale_carry_update ON public.auction_events;
DROP FUNCTION IF EXISTS public.vehicle_sale_carry_tick(integer, integer);
DROP FUNCTION IF EXISTS public.queue_vehicle_sale_carry();
DROP FUNCTION IF EXISTS public.vehicle_sale_carry_plan(uuid[]);
DROP TABLE IF EXISTS public.vehicle_sale_carry_queue, public.vehicle_sale_carry_held,
  public.vehicle_sale_carry_daily, public.vehicle_sale_carry_cursor;
COMMIT;

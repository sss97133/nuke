-- Batch sizes for the classiccars and dealer place writers (20261203033000), from their first live runs (2026-12-03
-- 02:59Z-03:05Z, service-role RPC):
--   land_classiccars_url_places(2000): over 57 s, cancelled (no rows); (200): 25.0 s for 186 rows.
--   land_dealer_page_places(300): 14.3 s for 236 rows.
--   land_marketplace_listing_places(2000): 10.8 s for 1,655 rows.
-- The cost is the existing first-write-wins fold (trg_fold_vehicle_location), which updates the vehicles row when its
-- city, state or ZIP is empty: classiccars and dealer vehicles had none, so nearly every place row updates vehicles
-- (about 60-130 ms each); the Facebook vehicles mostly had them. The jobs now take 100 classiccars events and 150
-- dealer events a run, under 20 s at the measured rate. The functions are unchanged.
-- Tables touched: cron.job (two rows rescheduled by name).
DO $cron$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_namespace WHERE nspname = 'cron') THEN
    PERFORM cron.schedule('listing-place-classiccars', '7-59/10 * * * *',
      $job$SET client_min_messages = error; SET statement_timeout = '55s'; SELECT public.land_classiccars_url_places(100);$job$);
    PERFORM cron.schedule('listing-place-dealers', '11-59/15 * * * *',
      $job$SET client_min_messages = error; SET statement_timeout = '55s'; SELECT public.land_dealer_page_places(150);$job$);
  END IF;
END $cron$;

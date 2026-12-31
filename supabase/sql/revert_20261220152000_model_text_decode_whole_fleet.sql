-- Revert of 20261220152000_model_text_decode_whole_fleet: stop the fleet sweep. Rows it wrote are folds
-- (re-derivable from vehicles.model with model_text_decode_v1); delete them only if the reader needs the old scope.
SELECT cron.unschedule('vehicle-model-text-decode-fleet');
DROP FUNCTION IF EXISTS public.vehicle_model_text_decode_fleet_tick_v1(integer);

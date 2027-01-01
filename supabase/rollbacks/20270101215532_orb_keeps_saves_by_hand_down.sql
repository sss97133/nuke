-- Saves by button are no longer kept as acts. The rows already kept stay.
BEGIN;
SET LOCAL lock_timeout = '5s';
DROP TRIGGER IF EXISTS orb_keep_saved_car ON public.user_vehicle_preferences;
DROP FUNCTION IF EXISTS public.orb_keep_saved_car();
COMMIT;

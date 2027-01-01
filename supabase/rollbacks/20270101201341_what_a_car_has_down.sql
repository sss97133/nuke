-- The page then asks every table again, as before: a failed read of vehicle_has changes nothing else.
SET lock_timeout = '5s';
DROP FUNCTION IF EXISTS public.vehicle_has(uuid);

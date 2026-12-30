-- Undo of 20261230231500_saved_cars_by_user.sql: the two tables and the view get back the grants and policies they had. No row changes.
SET statement_timeout = '30s';
SET lock_timeout = '5s';

BEGIN;
DELETE FROM public.private_row_probes WHERE relation IN ('user_vehicle_discoveries', 'discovered_vehicles') AND owner_lane = 'saved-cars';
ALTER VIEW public.user_discovery_stats RESET (security_invoker);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.user_vehicle_discoveries, public.discovered_vehicles, public.user_discovery_stats TO anon, authenticated;
DROP POLICY IF EXISTS "Discoveries are publicly readable" ON public.user_vehicle_discoveries;
CREATE POLICY "Discoveries are publicly readable" ON public.user_vehicle_discoveries FOR SELECT USING (true);
DROP POLICY IF EXISTS "Public read access to discovered vehicles" ON public.discovered_vehicles;
CREATE POLICY "Public read access to discovered vehicles" ON public.discovered_vehicles FOR SELECT USING (true);
COMMIT;

NOTIFY pgrst, 'reload schema';
RESET statement_timeout;
RESET lock_timeout;

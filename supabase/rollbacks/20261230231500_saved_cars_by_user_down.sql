-- Undo of 20261230231500_saved_cars_by_user.sql: the two tables, the view and the two functions get back the grants, policies, comments and bodies they had. No row changes.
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
COMMENT ON TABLE public.user_vehicle_discoveries IS
  'Vehicles a user found on a listing platform (price, location, seller and title as discovered, interest) (grain: user x listing). Named by edge function ingest; rows 2026-02-28 .. 2026-07-02.';
COMMENT ON TABLE public.discovered_vehicles IS 'Tracks vehicles that users have discovered and are interested in';

CREATE OR REPLACE FUNCTION public.get_user_vehicle_relationship(p_vehicle_id uuid, p_user_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    relationship_type TEXT;
BEGIN
    -- Check if user owns the vehicle
    IF EXISTS (
        SELECT 1 FROM public.vehicles
        WHERE id = p_vehicle_id AND user_id = p_user_id
    ) THEN
        -- Check if they have verified ownership
        IF EXISTS (
            SELECT 1 FROM public.ownership_verifications
            WHERE vehicle_id = p_vehicle_id
            AND user_id = p_user_id
            AND status = 'approved'
        ) THEN
            RETURN 'owned';
        ELSE
            RETURN 'contributing';
        END IF;
    END IF;

    -- Check if user has permissions (contributing relationship)
    IF EXISTS (
        SELECT 1 FROM public.vehicle_user_permissions
        WHERE vehicle_id = p_vehicle_id
        AND user_id = p_user_id
        AND is_active = true
    ) THEN
        RETURN 'contributing';
    END IF;

    -- Check if user has discovered/is interested in the vehicle
    IF EXISTS (
        SELECT 1 FROM public.discovered_vehicles
        WHERE vehicle_id = p_vehicle_id
        AND user_id = p_user_id
        AND is_active = true
    ) THEN
        RETURN 'interested';
    END IF;

    RETURN NULL;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_user_vehicle_role(p_vehicle_id uuid, p_user_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    user_role TEXT;
BEGIN
    -- Check ownership first
    IF EXISTS (
        SELECT 1 FROM public.vehicles
        WHERE id = p_vehicle_id AND user_id = p_user_id
    ) THEN
        IF EXISTS (
            SELECT 1 FROM public.ownership_verifications
            WHERE vehicle_id = p_vehicle_id
            AND user_id = p_user_id
            AND status = 'approved'
        ) THEN
            RETURN 'Owner';
        ELSE
            RETURN 'Contributor';
        END IF;
    END IF;

    -- Check permissions
    SELECT role INTO user_role
    FROM public.vehicle_user_permissions
    WHERE vehicle_id = p_vehicle_id
    AND user_id = p_user_id
    AND is_active = true
    ORDER BY granted_at DESC
    LIMIT 1;

    IF user_role IS NOT NULL THEN
        RETURN INITCAP(user_role);
    END IF;

    -- Check discovery
    IF EXISTS (
        SELECT 1 FROM public.discovered_vehicles
        WHERE vehicle_id = p_vehicle_id
        AND user_id = p_user_id
        AND is_active = true
    ) THEN
        RETURN 'Interested';
    END IF;

    RETURN NULL;
END;
$function$;
COMMIT;

NOTIFY pgrst, 'reload schema';
RESET statement_timeout;
RESET lock_timeout;

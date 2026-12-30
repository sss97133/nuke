-- What a person saves is theirs (Skylar, 2026-12-30: "the data coming from a user is user source data so it can be rls protected immediately
-- right there").
--
--   user_vehicle_discoveries, discovered_vehicles   each row names the account that saved or found the car. That account reads and changes its
--                                                   own rows, as before. No other account and no visitor reads one.
--   user_discovery_stats                            counts those rows, so it runs as whoever asks and counts only theirs.
--   get_user_vehicle_relationship, _role            say what an account has to do with a car, from those rows among others. Any signed-in
--                                                   account could name another in the call; now it gets an answer about itself only.
--   private_row_probes                              the watch opens ten rows of each every four hours, as a visitor and as another account.
--
-- No row changes, and no page: every page that reads these tables asks for the signed-in person's own rows.
-- Undo: supabase/rollbacks/20261230231500_saved_cars_by_user_down.sql. Contract: supabase/sql/test_saved_cars_by_user.sql.
SET statement_timeout = '30s';
SET lock_timeout = '5s';

BEGIN;
DROP POLICY IF EXISTS "Discoveries are publicly readable" ON public.user_vehicle_discoveries;
DROP POLICY IF EXISTS "Public read access to discovered vehicles" ON public.discovered_vehicles;
ALTER TABLE public.user_vehicle_discoveries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.discovered_vehicles ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.user_vehicle_discoveries, public.discovered_vehicles, public.user_discovery_stats FROM PUBLIC, anon;
REVOKE ALL ON public.user_discovery_stats FROM authenticated;
GRANT SELECT ON public.user_discovery_stats TO authenticated;
ALTER VIEW public.user_discovery_stats SET (security_invoker = true);
COMMENT ON TABLE public.user_vehicle_discoveries IS
  'A car a person saved or filed, with the page they found it on and their own note. user_id is that person, and row security shows the row to that account only.';
COMMENT ON TABLE public.discovered_vehicles IS
  'What a person has to do with a car they found: interested, previously owned and so on. user_id is that person, and row security shows the row to that account only.';

CREATE OR REPLACE FUNCTION public.get_user_vehicle_relationship(p_vehicle_id uuid, p_user_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    relationship_type TEXT;
BEGIN
    -- An account asks about itself only.
    IF auth.role() = 'authenticated' AND p_user_id IS DISTINCT FROM auth.uid() THEN
        RETURN NULL;
    END IF;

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
    -- An account asks about itself only.
    IF auth.role() = 'authenticated' AND p_user_id IS DISTINCT FROM auth.uid() THEN
        RETURN NULL;
    END IF;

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

INSERT INTO public.private_row_probes (rank, relation, row_key, subject_kind, subject_column, owner_lane, note, sample_size)
SELECT x.rank, x.relation, 'id', 'user', 'user_id', 'saved-cars', x.note, 10
  FROM (VALUES (59, 'user_vehicle_discoveries', 'the cars a person saved are read by that person'), (60, 'discovered_vehicles', 'what a person has to do with a car is read by that person')) x (rank, relation, note)
 WHERE NOT EXISTS (SELECT 1 FROM public.private_row_probes p WHERE p.relation = x.relation);

NOTIFY pgrst, 'reload schema';
RESET statement_timeout;
RESET lock_timeout;

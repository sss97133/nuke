-- Reverts 20261230141000_organization_vehicles_read_split.sql: the three live policies of 2026-11-25 come back verbatim
-- (policy set md5 15ba0e8233d520c38163ce4bd078555a) and vehicle_readable is nullable again. Every link is then readable -- gitleaks:allow (fingerprint, not a secret)
-- by anyone, as before. Run as one transaction.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '15s';
DROP POLICY IF EXISTS organization_vehicles_read_public ON public.organization_vehicles;
DROP POLICY IF EXISTS organization_vehicles_read_signed_in ON public.organization_vehicles;
DROP POLICY IF EXISTS "Users/owners insert links" ON public.organization_vehicles;
DROP POLICY IF EXISTS "Users/owners update links" ON public.organization_vehicles;
DROP POLICY IF EXISTS "Users/owners delete links" ON public.organization_vehicles;
DROP POLICY IF EXISTS "Anyone views org-vehicle links" ON public.organization_vehicles;
DROP POLICY IF EXISTS organization_vehicles_select ON public.organization_vehicles;
DROP POLICY IF EXISTS "Users/owners manage links" ON public.organization_vehicles;
CREATE POLICY "Anyone views org-vehicle links" ON public.organization_vehicles FOR SELECT USING (true);
CREATE POLICY organization_vehicles_select ON public.organization_vehicles FOR SELECT USING (true);
CREATE POLICY "Users/owners manage links" ON public.organization_vehicles
  USING (((linked_by_user_id = ( SELECT auth.uid() AS uid)) OR (EXISTS ( SELECT 1
   FROM vehicles v
  WHERE ((v.id = organization_vehicles.vehicle_id) AND (v.user_id = ( SELECT auth.uid() AS uid))))) OR (EXISTS ( SELECT 1
   FROM organization_contributors oc
  WHERE ((oc.organization_id = organization_vehicles.organization_id) AND (oc.user_id = ( SELECT auth.uid() AS uid)) AND (oc.role = ANY (ARRAY['owner'::text, 'manager'::text, 'board_member'::text])) AND (oc.status = 'active'::text))))));
ALTER TABLE public.organization_vehicles ALTER COLUMN vehicle_readable DROP NOT NULL;
ALTER TABLE public.organization_vehicles DROP CONSTRAINT IF EXISTS organization_vehicles_vehicle_readable_not_null;
DO $check$
BEGIN
  IF (SELECT h.policy_hash FROM public.private_row_policy_hash('organization_vehicles', 'true') h)
     IS DISTINCT FROM '15ba0e8233d520c38163ce4bd078555a' THEN -- gitleaks:allow (policy-set fingerprint, not a secret)
    RAISE EXCEPTION 'organization_vehicles policies not restored';
  END IF;
END
$check$;
COMMIT;

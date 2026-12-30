-- organization_vehicles_read_split_v1: step 3 of 3 for the organization-vehicle link read gate. A link row is read by
-- anon only when its car is publicly readable, and by a signed-in caller only when its car is publicly readable or the
-- caller is tied to the link (its linker, a viewer vehicle_user_has_access() accepts, or an active contributor of its
-- organization through a link organization_vehicle_link_grants() accepts). vehicle_readable becomes NOT NULL.
--
-- WHY. vehicle_readable (20261126071500, filled by 20261126073000) says for every link whether its car is public. The read
-- policies are from before that column and look at no column of the row. The FOR ALL policy "Users/owners manage links"
-- also feeds reads today, but OR-ed with those it decides nothing for SELECT; it is the only write rule.
-- RE-READ 2026-12-30, before this was merged: the policy set is still the one of 2026-11-25 (same md5), the backfill
-- recorded done_at on 2026-12-03, no link of 1,127,483 has a NULL, no reader is on record as restating these policies.
--
-- WHAT (organization_vehicles; live policy set md5 15ba0e8233d520c38163ce4bd078555a, 3 policies, read 2026-11-25). -- gitleaks:allow (fingerprint, not a secret)
--   Dropped: "Anyone views org-vehicle links", organization_vehicles_select, "Users/owners manage links".
--   organization_vehicles_read_public   FOR SELECT TO anon          USING (vehicle_readable)
--   organization_vehicles_read_signed_in FOR SELECT TO authenticated USING (
--       vehicle_readable
--       OR linked_by_user_id = (SELECT auth.uid())
--       OR EXISTS (organization_contributors oc: this organization, the caller, status 'active',
--                  CASE WHEN status 'active' THEN organization_vehicle_link_grants(vehicle_id, linked_by_user_id) END)
--       OR vehicle_user_has_access(vehicle_id, (SELECT auth.uid())))
--   "Users/owners insert links" FOR INSERT WITH CHECK (live FOR ALL expression, byte for byte)
--   "Users/owners update links" FOR UPDATE USING (the same; no WITH CHECK, so it also judges the new row, as live)
--   "Users/owners delete links" FOR DELETE USING (the same)
--   The write policies keep the live role set {public} and the live roles owner/manager/board_member. The member read
--   arm accepts any active contributor role, the set the six other-table policies that read organization_vehicles as
--   the caller accept (vehicle_images, image_work_extractions, work_organization_matches, pending_vehicle_assignments
--   view, vehicle_relationship_verifications view and create); pending update (owner, manager) and verifications
--   manage (owner, co_founder, manager, board_member) are narrower and stay inside it. Live 2026-11-25: 10 active
--   contributors, 8 of them outside owner/manager/board_member.
-- ONE SIGNED-IN POLICY, NOT THREE. PG17 ORs separate permissive policies in an order their names decide. On a scale
--   model (895,839 links; biggest organization 179,180 active, 9,703 on an unreadable car), separate policies named
--   public < tied < member called vehicle_user_has_access 179,180 times for a stranger's count of that organization and
--   organization_vehicle_link_grants 179,180 times for a member's; renamed so the public one sorts last, 9,703 each. One
--   policy with vehicle_readable first calls them only on unreadable rows: stranger 9,703 has_access and 0 link_grants
--   (count), member 9,703 link_grants and 0 has_access, anon 0 of either. That is for direct reads of this table. The
--   policies on other tables that read it as the caller run this policy inside their subqueries: vehicle_images'
--   organization-member EXISTS runs as one semi-join per query, so a member reading a private car's photos pays about
--   one call per link on that car (5 photos and 20 photos: the same counts), and a caller in no organization pays none. Live per-call cost (read-only, 2,000 calls):
--   has_access 135 us; link_grants 330-380 us warm, 2.2 ms cold. So a signed-in count of the biggest organization is
--   about 1.3 s for a stranger and about 3.2 s warm for a member. PostgREST reads since 2026-11-11 (pg_stat_statements):
--   anon 20,867, authenticated 179. anon keeps its own policy so its count stays an index-only scan of
--   idx_org_vehicles_org_status_readable (20261202121500).
-- WRITES. PostgREST writes since 2026-11-11: 17,553 inserts, all service_role (BYPASSRLS), shape ON CONFLICT
--   (organization_id, vehicle_id, relationship_type) DO NOTHING RETURNING 1; 0 updates, 0 deletes. Every write shape
--   that reads a column (WHERE, RETURNING *, ON CONFLICT DO UPDATE) now also needs the row to pass the SELECT policy
--   above, which USING (true) used to pass. So a manager of an organization can no longer update, delete or upsert
--   over its link to a car the public cannot read when the link's linker is not tied to the car: the link a signed-in
--   user makes for a stranger's private car in an organization of their own. Its linker still can. The contract runs
--   the whole matrix before and after and lists every changed cell.
-- NOT NULL. The backfill (20261126073000) records done_at once no row is NULL; the triggers of 20261126071500 compute
--   the value on every insert and on every update of vehicle_id or vehicle_readable (false when there is no car).
--   CHECK NOT VALID (catalog only), VALIDATE (one scan of the 165 MB heap under SHARE UPDATE EXCLUSIVE: reads and
--   writes go on), then SET NOT NULL, which uses the validated check and does not scan, then the check is dropped.
-- GUARDS. Refuses before done_at; refuses when the live policy set is neither the 2026-11-25 one nor this migration's
--   own (a re-run only re-checks); refuses when private_row_policy_copies holds an organization_vehicles row (0 on
--   2026-11-25: no reader restates these policies). Autocommit on purpose (as 20261202121500): the VALIDATE runs
--   outside the transaction that takes ACCESS EXCLUSIVE.
-- Locks: ADD CONSTRAINT NOT VALID and the final transaction take ACCESS EXCLUSIVE briefly (lock_timeout 3s); VALIDATE
--   takes SHARE UPDATE EXCLUSIVE. Deploy in a quiet window (no lots near close).
-- CONTRACT: supabase/sql/test_organization_vehicles_read_split.sql (PG17).
-- REVERSAL: supabase/sql/revert_20261230141000_organization_vehicles_read_split.sql.
SET lock_timeout = '3s';
SET statement_timeout = '15s';

SELECT EXISTS (SELECT 1 FROM public.platform_config WHERE config_key = 'org_vehicles_readable_backfill_state'
               AND config_value ? 'done_at') AS backfill_done,
       coalesce((SELECT x.policy_hash FROM public.private_row_policy_hash('organization_vehicles', 'true') x)
                IN ('15ba0e8233d520c38163ce4bd078555a', -- gitleaks:allow (live policy-set fingerprint read 2026-11-25, not a secret)
                    'e25ca965d3ea9bbfe5dc3152c70d14fe'), false) AS policies_known, -- gitleaks:allow (this migration's policy-set fingerprint, not a secret)
       NOT EXISTS (SELECT 1 FROM public.private_row_policy_copies WHERE relation = 'organization_vehicles' AND active) AS no_copies,
       to_regprocedure('public.organization_vehicle_link_grants(uuid,uuid)') IS NOT NULL
         AND to_regprocedure('public.vehicle_user_has_access(uuid,uuid)') IS NOT NULL AS readers_present \gset
SELECT :'backfill_done'::boolean AND :'policies_known'::boolean AND :'no_copies'::boolean AND :'readers_present'::boolean AS go \gset
\if :go

SELECT NOT EXISTS (SELECT 1 FROM pg_attribute WHERE attrelid = 'public.organization_vehicles'::regclass
                     AND attname = 'vehicle_readable' AND NOT attisdropped AND attnotnull) AS need_not_null \gset
\if :need_not_null
SELECT NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public.organization_vehicles'::regclass
                     AND conname = 'organization_vehicles_vehicle_readable_not_null') AS need_check \gset
\if :need_check
ALTER TABLE public.organization_vehicles
  ADD CONSTRAINT organization_vehicles_vehicle_readable_not_null CHECK (vehicle_readable IS NOT NULL) NOT VALID;
\endif
ALTER TABLE public.organization_vehicles VALIDATE CONSTRAINT organization_vehicles_vehicle_readable_not_null;
\endif

BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '15s';
ALTER TABLE public.organization_vehicles ALTER COLUMN vehicle_readable SET NOT NULL;
ALTER TABLE public.organization_vehicles DROP CONSTRAINT IF EXISTS organization_vehicles_vehicle_readable_not_null;

DROP POLICY IF EXISTS "Anyone views org-vehicle links" ON public.organization_vehicles;
DROP POLICY IF EXISTS organization_vehicles_select ON public.organization_vehicles;
DROP POLICY IF EXISTS "Users/owners manage links" ON public.organization_vehicles;
DROP POLICY IF EXISTS organization_vehicles_read_public ON public.organization_vehicles;
DROP POLICY IF EXISTS organization_vehicles_read_signed_in ON public.organization_vehicles;
DROP POLICY IF EXISTS "Users/owners insert links" ON public.organization_vehicles;
DROP POLICY IF EXISTS "Users/owners update links" ON public.organization_vehicles;
DROP POLICY IF EXISTS "Users/owners delete links" ON public.organization_vehicles;

CREATE POLICY organization_vehicles_read_public ON public.organization_vehicles FOR SELECT TO anon
  USING (vehicle_readable);
CREATE POLICY organization_vehicles_read_signed_in ON public.organization_vehicles FOR SELECT TO authenticated
  USING (vehicle_readable
         OR linked_by_user_id = ( SELECT auth.uid() AS uid)
         OR EXISTS ( SELECT 1 FROM public.organization_contributors oc
                      WHERE oc.organization_id = organization_vehicles.organization_id
                        AND oc.user_id = ( SELECT auth.uid() AS uid)
                        AND oc.status = 'active'::text
                        AND CASE WHEN oc.status = 'active'::text
                                 THEN public.organization_vehicle_link_grants(organization_vehicles.vehicle_id,
                                                                              organization_vehicles.linked_by_user_id)
                                 ELSE false END)
         OR public.vehicle_user_has_access(vehicle_id, ( SELECT auth.uid() AS uid)));

-- The live FOR ALL expression, byte for byte as pg_get_expr printed it on 2026-11-25 (md5 215d0ea54f0dfa68505f24bc8ee92798). -- gitleaks:allow (fingerprint, not a secret)
CREATE POLICY "Users/owners insert links" ON public.organization_vehicles FOR INSERT
  WITH CHECK (((linked_by_user_id = ( SELECT auth.uid() AS uid)) OR (EXISTS ( SELECT 1
   FROM vehicles v
  WHERE ((v.id = organization_vehicles.vehicle_id) AND (v.user_id = ( SELECT auth.uid() AS uid))))) OR (EXISTS ( SELECT 1
   FROM organization_contributors oc
  WHERE ((oc.organization_id = organization_vehicles.organization_id) AND (oc.user_id = ( SELECT auth.uid() AS uid)) AND (oc.role = ANY (ARRAY['owner'::text, 'manager'::text, 'board_member'::text])) AND (oc.status = 'active'::text))))));
CREATE POLICY "Users/owners update links" ON public.organization_vehicles FOR UPDATE
  USING (((linked_by_user_id = ( SELECT auth.uid() AS uid)) OR (EXISTS ( SELECT 1
   FROM vehicles v
  WHERE ((v.id = organization_vehicles.vehicle_id) AND (v.user_id = ( SELECT auth.uid() AS uid))))) OR (EXISTS ( SELECT 1
   FROM organization_contributors oc
  WHERE ((oc.organization_id = organization_vehicles.organization_id) AND (oc.user_id = ( SELECT auth.uid() AS uid)) AND (oc.role = ANY (ARRAY['owner'::text, 'manager'::text, 'board_member'::text])) AND (oc.status = 'active'::text))))));
CREATE POLICY "Users/owners delete links" ON public.organization_vehicles FOR DELETE
  USING (((linked_by_user_id = ( SELECT auth.uid() AS uid)) OR (EXISTS ( SELECT 1
   FROM vehicles v
  WHERE ((v.id = organization_vehicles.vehicle_id) AND (v.user_id = ( SELECT auth.uid() AS uid))))) OR (EXISTS ( SELECT 1
   FROM organization_contributors oc
  WHERE ((oc.organization_id = organization_vehicles.organization_id) AND (oc.user_id = ( SELECT auth.uid() AS uid)) AND (oc.role = ANY (ARRAY['owner'::text, 'manager'::text, 'board_member'::text])) AND (oc.status = 'active'::text))))));

DO $check$
DECLARE live text := '((linked_by_user_id = ( SELECT auth.uid() AS uid)) OR (EXISTS ( SELECT 1
   FROM vehicles v
  WHERE ((v.id = organization_vehicles.vehicle_id) AND (v.user_id = ( SELECT auth.uid() AS uid))))) OR (EXISTS ( SELECT 1
   FROM organization_contributors oc
  WHERE ((oc.organization_id = organization_vehicles.organization_id) AND (oc.user_id = ( SELECT auth.uid() AS uid)) AND (oc.role = ANY (ARRAY[''owner''::text, ''manager''::text, ''board_member''::text])) AND (oc.status = ''active''::text)))))';
BEGIN
  IF md5(live) <> '215d0ea54f0dfa68505f24bc8ee92798' -- gitleaks:allow (live FOR ALL expression fingerprint, not a secret)
     OR (SELECT count(*) FROM pg_policies WHERE schemaname = 'public' AND tablename = 'organization_vehicles') <> 5
     OR (SELECT count(*) FROM pg_policies WHERE schemaname = 'public' AND tablename = 'organization_vehicles'
           AND cmd IN ('INSERT', 'UPDATE', 'DELETE') AND roles = '{public}'
           AND coalesce(qual, with_check) = live
           AND (cmd <> 'INSERT' OR qual IS NULL) AND (cmd = 'INSERT' OR with_check IS NULL)) <> 3
     OR (SELECT qual FROM pg_policies WHERE schemaname = 'public' AND tablename = 'organization_vehicles'
           AND policyname = 'organization_vehicles_read_public' AND cmd = 'SELECT' AND roles = '{anon}') IS DISTINCT FROM 'vehicle_readable'
     OR NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'organization_vehicles'
           AND policyname = 'organization_vehicles_read_signed_in' AND cmd = 'SELECT' AND roles = '{authenticated}'
           AND qual LIKE '(vehicle_readable OR %' AND qual LIKE '%organization_vehicle_link_grants(%'
           AND qual LIKE '% OR vehicle_user_has_access(vehicle_id, ( SELECT auth.uid() AS uid)))')
     OR EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'organization_vehicles'
           AND cmd IN ('SELECT', 'ALL') AND qual = 'true')
     OR NOT (SELECT attnotnull FROM pg_attribute WHERE attrelid = 'public.organization_vehicles'::regclass
               AND attname = 'vehicle_readable')
     OR NOT (SELECT relrowsecurity FROM pg_class WHERE oid = 'public.organization_vehicles'::regclass) THEN
    RAISE EXCEPTION 'organization_vehicles policies not as intended';
  END IF;
END
$check$;
COMMIT;
\else
SELECT set_config('organization_vehicles_read_split.refusal',
  format('backfill done %s, policy set known %s, no policy copies %s, readers present %s',
         :'backfill_done', :'policies_known', :'no_copies', :'readers_present'), false);
DO $guard$ BEGIN
  RAISE EXCEPTION 'organization_vehicles_read_split_v1 refused, nothing changed: %',
    current_setting('organization_vehicles_read_split.refusal');
END $guard$;
\endif

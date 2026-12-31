-- profile_vehicle_relationships_read_v1 builds the role list once instead of once per car.
-- `roles` is read by one subquery, so Postgres folds it into that subquery and scans every evidence row again for each car:
-- 15,674 rows x 151 cars on the largest account. Same answer, one word: MATERIALIZED. The rest is the live definition.
SET lock_timeout = '3s';
SET statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.profile_vehicle_relationships_read_v1(p_user_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE _res jsonb;
BEGIN
  SELECT _sub._val INTO _res FROM (
WITH viewer AS (
    SELECT coalesce((SELECT auth.uid()) = p_user_id, false) OR coalesce((SELECT auth.role()) = 'service_role', false) AS own),
  -- Read once: roles and ownership class both come from these rows.
  ev AS MATERIALIZED (SELECT * FROM public._profile_vehicle_evidence_v1(p_user_id, NULL)),
  -- A deal jacket is shown only when the account itself may read it (its creator, a public jacket, or an active
  -- member of the jacket's organization for a non-privileged one), mirroring the deal_jackets policies.
  e AS (SELECT ev.* FROM ev
        WHERE ev.evidence_table <> 'deal_jackets'
           OR EXISTS (SELECT 1 FROM public.deal_jackets dj WHERE dj.id = ev.evidence_id
                        AND (dj.created_by = p_user_id OR dj.visibility::text = 'public'
                             OR (dj.visibility::text IN ('org', 'principals')
                                 AND dj.organization_id IN (SELECT oc.organization_id FROM public.organization_contributors oc
                                   WHERE oc.user_id = p_user_id AND oc.status = 'active'
                                     AND oc.role IN ('owner', 'admin', 'co_founder', 'board_member', 'manager', 'employee', 'technician')))))),
  c AS (SELECT * FROM public._profile_ownership_class_of_v1(ARRAY(
          SELECT ROW(ev.vehicle_id, ev.signal, ev.kind, ev.evidence_table, ev.evidence_id, ev.confidence)::public.profile_evidence_key FROM ev))),
  -- Built once for all cars. Folded into per_vehicle it is built again for each car, over every evidence row.
  roles AS MATERIALIZED (
    SELECT e.vehicle_id,
           CASE WHEN e.signal LIKE 'owner\_%' THEN 'owner'
                WHEN e.signal LIKE 'contribution\_%' THEN 'contributor'
                WHEN e.signal = 'consigned' THEN 'consignment_agent'
                WHEN e.signal = 'org_inventory' THEN 'organization_inventory'
                WHEN e.signal = 'org_past_inventory' THEN 'organization_past_inventory'
                WHEN e.signal = 'org_custody' THEN 'custody' END AS role,
           e.organization_id,
           max(e.confidence) AS confidence,
           count(*) AS evidence_count,
           jsonb_agg(DISTINCT e.kind ORDER BY e.kind) AS kinds,
           jsonb_agg(e.evidence_table || ':' || e.evidence_id ORDER BY e.evidence_table, e.evidence_id) AS ids,
           bool_and(e.evidence_table = 'organization_vehicles') AS public_ids,
           min(e.observed_at) AS first_at, max(e.observed_at) AS last_at
    FROM e WHERE e.signal NOT IN ('conflict', 'denial', 'assertion')
    GROUP BY 1, 2, 3),
  veh AS (
    SELECT v.id, v.year, v.make, v.model, v.is_public, v.owner_id = p_user_id AS owner_id_is_user, v.entry_type
    FROM public.vehicles v WHERE v.id IN (SELECT DISTINCT e.vehicle_id FROM e)),
  per_vehicle AS (
    SELECT veh.id, veh.year,
           jsonb_build_object(
             'vehicle_id', veh.id, 'year', veh.year, 'make', veh.make, 'model', veh.model,
             -- A visitor sees owner only when a title backs it; a private purchase, payment or jacket stays unresolved.
             'ownership_class', CASE WHEN (SELECT own FROM viewer) THEN c.ownership_class
                                     WHEN c.ownership_class = 'contributor' THEN c.ownership_class
                                     WHEN c.ownership_class = 'owner' AND c.owner_ids::text LIKE '%ownership_verifications:%' THEN 'owner'
                                     ELSE 'unresolved' END,
             'ownership_confidence', CASE WHEN (SELECT own FROM viewer) OR c.ownership_class = 'contributor'
                                            OR (c.ownership_class = 'owner' AND c.owner_ids::text LIKE '%ownership_verifications:%')
                                          THEN c.confidence END,
             'roles', (SELECT jsonb_agg(jsonb_build_object(
                         'role', r.role, 'organization_id', r.organization_id, 'confidence', r.confidence,
                         'evidence_count', r.evidence_count, 'evidence_kinds', r.kinds,
                         'evidence_ids', CASE WHEN (SELECT own FROM viewer) OR r.public_ids THEN
                                           CASE WHEN r.role = 'contributor' AND r.evidence_count > 50
                                                THEN NULL ELSE r.ids END END,
                         'evidence_ids_via', CASE WHEN r.role = 'contributor' AND r.evidence_count > 50 AND (SELECT own FROM viewer)
                                                  THEN '_profile_vehicle_evidence_v1(user, vehicle)' END,
                         'first_at', r.first_at, 'last_at', r.last_at)
                       ORDER BY r.role, r.organization_id NULLS FIRST)
                       FROM roles r WHERE r.vehicle_id = veh.id
                         AND ((SELECT own FROM viewer)
                              OR r.role = 'contributor'
                              -- visitors see an organization role only from a public organization link, never from a jacket
                              OR (r.role IN ('organization_inventory', 'custody') AND r.kinds ? 'org_link')
                              OR (r.role = 'owner' AND r.kinds ? 'title_verification'))),
             'conflicts', CASE WHEN (SELECT own FROM viewer) THEN c.conflict_ids END,
             'denials', CASE WHEN (SELECT own FROM viewer) THEN c.denial_ids END,
             'asserted', CASE WHEN (SELECT own FROM viewer) THEN
                           jsonb_build_object('owner_id_is_user', coalesce(veh.owner_id_is_user, false), 'entry_type', veh.entry_type) END
           ) AS j
    FROM veh LEFT JOIN c ON c.vehicle_id = veh.id
    WHERE (SELECT own FROM viewer) OR veh.is_public IS TRUE)
  SELECT jsonb_build_object(
    'function', 'profile_vehicle_relationships_read', 'version', 1, 'user_id', p_user_id,
    'evidence_visible', (SELECT own FROM viewer),
    -- Photos are kept as they are filed; this is when the list was last compared with the photos themselves. NULL: no list yet, read from the photos.
    'photos_checked_at', (SELECT b.checked_at FROM public.person_filed_photos_builds b WHERE b.user_id = p_user_id),
    'class_counts', (SELECT jsonb_object_agg(k, n ORDER BY k) FROM (
                       SELECT (p.j ->> 'ownership_class') AS k, count(*) AS n FROM per_vehicle p GROUP BY 1) s),
    'vehicles', (SELECT jsonb_agg(p.j ORDER BY p.year NULLS LAST, p.id) FROM per_vehicle p),
    'rule', 'Roles come from evidence rows only (see _profile_vehicle_evidence_v1). vehicles.owner_id and entry_type are shown under asserted and never count as evidence. Owner needs a title, purchase record or own deal jacket; photos or creating the record make a contributor; anything pointing at ownership without proof is a conflict and leaves the vehicle ambiguous.')
  ) AS _sub(_val);
  RETURN _res;
END;
$function$;

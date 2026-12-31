-- A copy of the live function body, read 2026-12-30 (AST). Not a migration: read the live function before changing it.
CREATE OR REPLACE FUNCTION public.vehicle_card_images(p_vehicle_ids uuid[])
 RETURNS TABLE(vehicle_id uuid, thumbnail_url text, medium_url text, image_url text, variants jsonb, is_primary boolean, created_at timestamp with time zone)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  WITH me AS (SELECT (SELECT auth.uid()) AS uid),
  ids AS (
    SELECT DISTINCT u.id
    FROM unnest(p_vehicle_ids) AS u(id)
    WHERE u.id IS NOT NULL
    LIMIT 1000
  ),
  veh AS (
    SELECT v.id, public.vehicle_publicly_readable(v.is_public,v.deleted_at,v.merged_into_vehicle_id) AS is_public,
           me.uid,
           (me.uid IS NOT NULL AND (
              v.user_id = me.uid OR v.uploaded_by = me.uid OR v.owner_id = me.uid
           )) AS mine,
           (me.uid IS NOT NULL AND EXISTS (SELECT 1
                         FROM organization_vehicles ov
                         JOIN organization_contributors oc ON oc.organization_id = ov.organization_id
                         WHERE ov.vehicle_id = v.id AND oc.user_id = me.uid AND oc.status = 'active'
                           AND public.organization_vehicle_link_grants(ov.vehicle_id, ov.linked_by_user_id) /* org_link_reads_tied_linker_v1 */)
           ) AS org_member
    FROM ids
    JOIN vehicles v ON v.id = ids.id
    CROSS JOIN me
  )
  SELECT best.vehicle_id, best.thumbnail_url, best.medium_url, best.image_url, best.variants, best.is_primary, best.created_at
  FROM veh
  CROSS JOIN LATERAL (
    -- the primary image if the caller can see one, else the earliest the caller can see
    (SELECT i.vehicle_id, i.thumbnail_url, i.medium_url, i.image_url, i.variants, i.is_primary, i.created_at
       FROM vehicle_images i
      WHERE i.vehicle_id = veh.id
        AND i.is_primary
        AND i.is_superseded IS NOT TRUE
        AND (i.vision_gate_status IS NULL
             OR i.vision_gate_status NOT IN ('rejected_personal', 'rejected_misattributed', 'review_needed'))
        AND (veh.mine OR i.user_id = veh.uid
             OR (veh.org_member AND i.is_sensitive IS NOT TRUE AND public.vehicle_image_gallery_eligible(i)
                 AND private.org_image_custody_allowed(i.id))
             OR (veh.is_public AND NOT i.is_sensitive))
      ORDER BY i.created_at ASC
      LIMIT 1)
    UNION ALL
    (SELECT i.vehicle_id, i.thumbnail_url, i.medium_url, i.image_url, i.variants, i.is_primary, i.created_at
       FROM vehicle_images i
      WHERE i.vehicle_id = veh.id
        AND i.is_superseded IS NOT TRUE
        AND (i.vision_gate_status IS NULL
             OR i.vision_gate_status NOT IN ('rejected_personal', 'rejected_misattributed', 'review_needed'))
        AND (veh.mine OR i.user_id = veh.uid
             OR (veh.org_member AND i.is_sensitive IS NOT TRUE AND public.vehicle_image_gallery_eligible(i)
                 AND private.org_image_custody_allowed(i.id))
             OR (veh.is_public AND NOT i.is_sensitive))
      ORDER BY i.created_at ASC
      LIMIT 1)
    LIMIT 1
  ) best
$function$

-- One snapshot for the existing iPhone Library strip. Use the same caller and
-- table policies as the client's separate requests. No stored copy of a link.
BEGIN;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '2s';

CREATE FUNCTION public.library_photo_context(p_account uuid, p_asset text)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER
SET search_path = pg_catalog, public, pg_temp
SET plan_cache_mode = force_custom_plan
AS $context$
WITH matches AS MATERIALIZED (
  -- Exact endpoint key. The thirteenth result signals overflow. No filing
  -- decision depends on which rows an unordered scan happened to return.
  SELECT i AS frame
  FROM public.vehicle_images i
  WHERE p_account = (SELECT auth.uid()) AND i.user_id = p_account
    AND length(btrim(p_asset)) > 0 AND octet_length(p_asset) <= 1024
    AND i.exif_data->>'uuid' = p_asset
  LIMIT 13
), current_frames AS MATERIALIZED (
  SELECT frame FROM matches
  WHERE (frame).superseded_by IS NULL AND (frame).is_superseded IS NOT TRUE
), originals AS MATERIALIZED (
  SELECT frame FROM current_frames
  WHERE (frame).is_duplicate IS NOT TRUE AND (frame).duplicate_of IS NULL
    AND nullif(btrim((frame).image_url),'') IS NOT NULL
), decision AS MATERIALIZED (
  SELECT CASE
    WHEN NOT EXISTS (SELECT FROM matches) THEN 'absent'
    WHEN (SELECT count(*) FROM matches) > 12 THEN 'ambiguous'
    WHEN NOT EXISTS (SELECT FROM current_frames) THEN 'retired'
    WHEN EXISTS (SELECT FROM current_frames WHERE (frame).is_sensitive IS DISTINCT FROM false
         OR (frame).is_document OR (frame).doc_flag
         OR (frame).vision_gate_status::text IN ('rejected_personal','rejected_misattributed')
         OR (frame).image_vehicle_match_status IN ('mismatch','unrelated')
         OR public.vehicle_image_holds_wrong_bytes((frame).id) IS DISTINCT FROM false) THEN 'withheld'
    WHEN NOT EXISTS (SELECT FROM current_frames WHERE nullif(btrim((frame).image_url),'') IS NOT NULL)
      THEN 'metadata'
    WHEN (SELECT count(*) FROM originals) <> 1
      OR (SELECT count(DISTINCT (frame).vehicle_id) FROM current_frames) > 1
      OR (SELECT count(DISTINCT (frame).file_hash) FROM current_frames) > 1 THEN 'ambiguous'
    WHEN NOT (SELECT public.vehicle_image_gallery_eligible(frame) IS TRUE FROM originals) THEN 'unverified'
    WHEN (SELECT (frame).vehicle_id IS NULL FROM originals) THEN 'unfiled'
    WHEN (SELECT (frame).vision_gate_status::text FROM originals) IS DISTINCT FROM 'approved'
      OR EXISTS (
        SELECT FROM originals f JOIN public.capture_upload_status u ON u.image_id=(f.frame).id
        WHERE u.user_id=p_account AND (u.attached IS NOT TRUE OR u.vehicle_id IS DISTINCT FROM (f.frame).vehicle_id)
      ) THEN 'unverified'
    ELSE 'filed'
  END AS state
), chosen AS MATERIALIZED (
  SELECT (frame).id, (frame).vehicle_id, (frame).timeline_event_id, (frame).work_session_id,
         (frame).latitude, (frame).longitude
  FROM originals CROSS JOIN decision WHERE state IN ('filed','unfiled')
), subject AS MATERIALIZED (
  SELECT v.id, v.year, v.make, v.model
  FROM chosen f JOIN public.vehicles v ON v.id=f.vehicle_id
  WHERE v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
), context AS MATERIALIZED (
  -- A timeline pointer alone is insufficient. The linked event must name
  -- this car. A session must additionally belong to this account.
  SELECT e.organization_id, w.id AS session_id
  FROM chosen f JOIN subject v ON v.id=f.vehicle_id
  LEFT JOIN public.timeline_events e ON e.id=f.timeline_event_id AND e.vehicle_id=v.id
    AND e.event_type::text IS DISTINCT FROM 'pending_analysis'
  LEFT JOIN public.work_sessions w ON w.id=f.work_session_id AND w.vehicle_id=v.id AND w.user_id=p_account
), links AS MATERIALIZED (
  SELECT l.organization_id, array_agg(DISTINCT l.relationship_type::text ORDER BY l.relationship_type::text) roles,
         coalesce(bool_or(l.organization_id=c.organization_id),false) on_event
  FROM subject v JOIN public.organization_vehicles l ON l.vehicle_id=v.id CROSS JOIN context c
  WHERE l.user_rejected IS NOT TRUE AND l.hidden_from_public IS NOT TRUE AND l.quality_flag IS NULL
    AND l.status::text IN ('active','past','sold','archived')
  GROUP BY l.organization_id ORDER BY on_event DESC, l.organization_id LIMIT 26
), companies AS MATERIALIZED (
  SELECT l.organization_id AS id, nullif(btrim(o.business_name),'') AS name, l.roles, l.on_event
  FROM (SELECT * FROM links ORDER BY on_event DESC, organization_id LIMIT 25) l
  LEFT JOIN public.organizations o ON o.id=l.organization_id
), memberships AS MATERIALIZED (
  SELECT s.id,s.name,s.session_type_key AS kind
  FROM chosen f JOIN public.image_set_members m ON m.image_id=f.id
  JOIN public.image_sets s ON s.id=m.image_set_id
  WHERE (s.vehicle_id IS NULL OR s.vehicle_id=(SELECT id FROM subject))
    AND (s.is_personal IS NOT TRUE OR s.user_id=p_account)
  ORDER BY s.id LIMIT 11
)
SELECT CASE WHEN p_account=(SELECT auth.uid()) AND length(btrim(p_asset)) > 0 AND octet_length(p_asset)<=1024
THEN jsonb_strip_nulls(jsonb_build_object(
  'account',p_account,
  'state',CASE WHEN d.state='filed' AND v.id IS NULL THEN 'unavailable' ELSE d.state END,
  'imageId',f.id, 'latitude',f.latitude,'longitude',f.longitude,
  'vehicle',CASE WHEN v.id IS NOT NULL THEN to_jsonb(v) END,
  'workSessionId',(SELECT session_id FROM context),
  'orgs',coalesce((SELECT jsonb_agg(to_jsonb(o) ORDER BY o.on_event DESC,o.name,o.id)
                   FROM companies o WHERE o.name IS NOT NULL),'[]'::jsonb),
  'unavailableOrgs',(SELECT count(*) FROM companies WHERE name IS NULL),
  'moreOrgs',(SELECT count(*) > 25 FROM links),
  'sets',coalesce((SELECT jsonb_agg(to_jsonb(s) ORDER BY s.id)
                   FROM (SELECT * FROM memberships ORDER BY id LIMIT 10) s),'[]'::jsonb),
  'moreSets',(SELECT count(*) > 10 FROM memberships)
)) END
FROM decision d LEFT JOIN chosen f ON true LEFT JOIN subject v ON true;
$context$;
REVOKE ALL ON FUNCTION public.library_photo_context(uuid,text) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.library_photo_context(uuid,text) TO authenticated;
COMMENT ON FUNCTION public.library_photo_context(uuid,text) IS
  'An authenticated Library lookup by own Photos asset. Current links only. Organization roles describe vehicle relationships. No ownership, employment or photographer inference.';
COMMIT;

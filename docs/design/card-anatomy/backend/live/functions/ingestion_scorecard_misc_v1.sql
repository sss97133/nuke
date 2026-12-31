-- A copy of the live function body, read 2026-12-30 (AST). Not a migration: read the live function before changing it.
CREATE OR REPLACE FUNCTION public.ingestion_scorecard_misc_v1(p_uid uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET statement_timeout TO '8s'
AS $function$
  SELECT jsonb_build_object(
    'new_7d', (SELECT count(*) FROM public.vehicle_images vi
               WHERE vi.user_id = p_uid AND vi.created_at > now() - interval '7 days'
                 AND coalesce(vi.is_sensitive, false) = false
                 AND coalesce(vi.vision_gate_status::text, '') NOT IN ('rejected_personal', 'rejected_misattributed')),
    'new_7d_on_vehicle', (SELECT count(*) FROM public.vehicle_images vi
               WHERE vi.user_id = p_uid AND vi.created_at > now() - interval '7 days' AND vi.vehicle_id IS NOT NULL
                 AND coalesce(vi.is_sensitive, false) = false
                 AND coalesce(vi.vision_gate_status::text, '') NOT IN ('rejected_personal', 'rejected_misattributed')),
    'last_auto_filing_at', (SELECT max(s.applied_at) FROM public.capture_landing_sets s WHERE s.applied_at IS NOT NULL),
    'last_audit_queue_at', (SELECT max(q.queued_at) FROM public.auto_filing_audit_queue q),
    'library_rows', (SELECT count(*) FROM public.library_inventory li WHERE li.user_id = p_uid AND li.media_type = 'image'),
    'library_by_drain_state', (SELECT coalesce(jsonb_object_agg(d.drain_state, d.n), '{}'::jsonb)
                               FROM (SELECT li.drain_state, count(*) n FROM public.library_inventory li
                                     WHERE li.user_id = p_uid AND li.media_type = 'image' GROUP BY 1) d)
  );
$function$

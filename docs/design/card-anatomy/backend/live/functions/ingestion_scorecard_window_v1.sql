-- A copy of the live function body, read 2026-12-30 (AST). Not a migration: read the live function before changing it.
CREATE OR REPLACE FUNCTION public.ingestion_scorecard_window_v1(p_uid uuid, p_from timestamp with time zone, p_to timestamp with time zone)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET statement_timeout TO '8s'
AS $function$
  WITH r AS (
    SELECT vi.source, vi.vehicle_id, vi.exif_data, vi.documented_by_device, vi.device_fingerprint, vi.ingest_kind,
           (NOT coalesce(vi.is_duplicate, false) AND NOT coalesce(vi.is_superseded, false)) AS uniq
    FROM public.vehicle_images vi
    WHERE vi.user_id = p_uid AND vi.created_at >= p_from AND vi.created_at < p_to
      AND coalesce(vi.is_sensitive, false) = false
      AND coalesce(vi.vision_gate_status::text, '') NOT IN ('rejected_personal', 'rejected_misattributed')
  )
  SELECT jsonb_build_object(
    'rows', count(*),
    'unique', count(*) FILTER (WHERE uniq),
    'unique_original', count(*) FILTER (WHERE uniq AND coalesce(source, '') NOT IN ('ssd_blast', 'ssd_export', 'hd_archive', 'hd_archive_unsorted', 'library_recovery')),
    'unique_camera_exif', count(*) FILTER (WHERE uniq AND (nullif(btrim(exif_data->>'camera_make'), '') IS NOT NULL OR nullif(btrim(exif_data->>'camera_model'), '') IS NOT NULL OR nullif(btrim(exif_data->>'Make'), '') IS NOT NULL OR nullif(btrim(exif_data->>'Model'), '') IS NOT NULL)),
    'unique_device', count(*) FILTER (WHERE uniq AND (documented_by_device IS NOT NULL OR device_fingerprint IS NOT NULL)),
    'unique_origin_scored', count(*) FILTER (WHERE uniq AND ingest_kind IS NOT NULL),
    'unique_on_vehicle', count(*) FILTER (WHERE uniq AND vehicle_id IS NOT NULL)
  ) FROM r;
$function$

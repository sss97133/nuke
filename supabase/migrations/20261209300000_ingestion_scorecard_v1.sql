-- Ingestion scorecard v1: read-only photo-ingestion measures plus an off-box history.
--
-- The scorecard routine ran /workspace/sortrun/loop/scorecard.py with history.csv and LOOP.md beside it; that directory was lost
-- with a box replacement (2026-12-09). The measures now live here (the DB) and in scripts/ingestion-scorecard/scorecard.py (the
-- repo); history is a table, not a file on the box.
--
-- vehicle_images has 68.5M rows, so nothing here counts the owner's rows in one statement (a plain count timed out at the 10 s
-- limit on 2026-12-09). ingestion_scorecard_window_v1 reads one created_at window through idx_vehicle_images_user_created
-- (user_id, created_at DESC); the caller sums windows and splits one that times out. ingestion_scorecard_misc_v1 reads small tables.
-- Excluded from every count: is_sensitive rows, vision_gate_status 'rejected_personal' and 'rejected_misattributed'. No GPS and no
-- file names are read or returned: the functions return counts only.
--
-- Revert: DROP FUNCTION public.ingestion_scorecard_window_v1(uuid, timestamptz, timestamptz); DROP FUNCTION public.ingestion_scorecard_misc_v1(uuid);
--         DROP TABLE public.ingestion_scorecard_history;  (the table holds only measurements, no user data)
SET statement_timeout = '30s';
SET lock_timeout = '5s';

CREATE TABLE IF NOT EXISTS public.ingestion_scorecard_history (
  id          bigserial PRIMARY KEY,
  measured_at timestamptz NOT NULL DEFAULT now(),
  user_id     uuid NOT NULL,
  version     text NOT NULL,
  status      text NOT NULL CHECK (status IN ('ok', 'partial', 'failed')),
  measures    jsonb NOT NULL DEFAULT '{}'::jsonb,
  windows     integer,
  timeouts    integer,
  error       text,          -- stderr tail and exit code when status <> 'ok'
  git_ref     text
);
CREATE INDEX IF NOT EXISTS ingestion_scorecard_history_user_time ON public.ingestion_scorecard_history (user_id, measured_at DESC);
ALTER TABLE public.ingestion_scorecard_history ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.ingestion_scorecard_history FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT ON public.ingestion_scorecard_history TO service_role;
GRANT USAGE ON SEQUENCE public.ingestion_scorecard_history_id_seq TO service_role;
COMMENT ON TABLE public.ingestion_scorecard_history IS
'One row per ingestion scorecard run (scripts/ingestion-scorecard/scorecard.py): the measures as computed, or the error and exit code of a failed run. Counts only, no GPS, no file names. Grain: one run.';

CREATE OR REPLACE FUNCTION public.ingestion_scorecard_window_v1(p_uid uuid, p_from timestamptz, p_to timestamptz)
RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
SET statement_timeout TO '8s'
AS $$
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
$$;

CREATE OR REPLACE FUNCTION public.ingestion_scorecard_misc_v1(p_uid uuid)
RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
SET statement_timeout TO '8s'
AS $$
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
$$;

REVOKE ALL ON FUNCTION public.ingestion_scorecard_window_v1(uuid, timestamptz, timestamptz) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.ingestion_scorecard_misc_v1(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.ingestion_scorecard_window_v1(uuid, timestamptz, timestamptz) TO service_role;
GRANT EXECUTE ON FUNCTION public.ingestion_scorecard_misc_v1(uuid) TO service_role;
COMMENT ON FUNCTION public.ingestion_scorecard_window_v1(uuid, timestamptz, timestamptz) IS
'Ingestion scorecard: counts of one owner''s vehicle_images created in [p_from, p_to): rows and unique rows (not duplicate, not superseded) with an original-source file, camera EXIF Make/Model, device evidence, origin scored (ingest_kind) and a vehicle. Excludes sensitive and rejected_personal/rejected_misattributed rows. Counts only.';
COMMENT ON FUNCTION public.ingestion_scorecard_misc_v1(uuid) IS
'Ingestion scorecard: uploads landed in the last 7 days, last auto-filing (capture_landing_sets.applied_at), and the phone library inventory by drain state. Counts and timestamps only.';

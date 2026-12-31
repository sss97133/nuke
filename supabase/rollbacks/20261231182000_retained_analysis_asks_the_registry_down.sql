-- Undo of 20261231182000_retained_analysis_asks_the_registry.sql: the two widgets are computed again, and the triggers hand out their work without asking the registry.
-- The job stays paused; start it with job_governor_resume('analysis-retained-drain', <who>, <why>).
SET lock_timeout = '5s';
SET statement_timeout = '30s';
BEGIN;

CREATE OR REPLACE FUNCTION public.invalidate_retained_analysis_sources()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE ids uuid[]; v uuid;
BEGIN
 IF TG_TABLE_NAME='vehicle_observations' THEN ids:=ARRAY[NEW.vehicle_id];
 ELSE ids:=CASE WHEN TG_OP='INSERT' THEN ARRAY[NEW.vehicle_id]
  WHEN TG_OP='DELETE' THEN ARRAY[OLD.vehicle_id] ELSE ARRAY[OLD.vehicle_id,NEW.vehicle_id] END; END IF;
 FOR v IN SELECT DISTINCT x FROM unnest(ids)x WHERE x IS NOT NULL LOOP
  UPDATE public.analysis_signals SET stale_at=clock_timestamp() WHERE vehicle_id=v AND widget_slug IN ('data-quality','photo-coverage');
  PERFORM public.enqueue_analysis_work(v,'retained_source_change',ARRAY[TG_TABLE_NAME||':'||TG_OP],ARRAY['data-quality','photo-coverage'],60,false);
 END LOOP;
 RETURN NULL;
END $function$;

CREATE OR REPLACE FUNCTION public.invalidate_retained_analysis_sources_images_stmt()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE
  v_ids uuid[];
  v uuid;
BEGIN
  IF TG_OP = 'INSERT' THEN
    SELECT array_agg(DISTINCT vehicle_id) INTO v_ids FROM new_rows WHERE vehicle_id IS NOT NULL;
  ELSIF TG_OP = 'DELETE' THEN
    SELECT array_agg(DISTINCT vehicle_id) INTO v_ids FROM old_rows WHERE vehicle_id IS NOT NULL;
  ELSE
    WITH changed AS (
      SELECT o.vehicle_id AS old_vid, n.vehicle_id AS new_vid
        FROM old_rows o
        JOIN new_rows n ON n.id = o.id
       WHERE o.vehicle_id IS DISTINCT FROM n.vehicle_id
          OR o.is_sensitive IS DISTINCT FROM n.is_sensitive
          OR o.is_document IS DISTINCT FROM n.is_document
          OR o.doc_flag IS DISTINCT FROM n.doc_flag
          OR o.is_duplicate IS DISTINCT FROM n.is_duplicate
          OR o.is_superseded IS DISTINCT FROM n.is_superseded
          OR o.image_vehicle_match_status IS DISTINCT FROM n.image_vehicle_match_status
          OR o.vision_gate_status IS DISTINCT FROM n.vision_gate_status
          OR o.image_url IS DISTINCT FROM n.image_url
          OR o.source IS DISTINCT FROM n.source
          OR o.is_external IS DISTINCT FROM n.is_external
          OR o.is_approved IS DISTINCT FROM n.is_approved
          OR o.approval_status IS DISTINCT FROM n.approval_status
          OR o.verification_status IS DISTINCT FROM n.verification_status
          OR o.redaction_level IS DISTINCT FROM n.redaction_level
          OR o.user_id IS DISTINCT FROM n.user_id
          OR o.exif_data IS DISTINCT FROM n.exif_data
    )
    SELECT array_agg(DISTINCT vid) INTO v_ids
      FROM (
        SELECT old_vid AS vid FROM changed WHERE old_vid IS NOT NULL
        UNION
        SELECT new_vid AS vid FROM changed WHERE new_vid IS NOT NULL
      ) s;
  END IF;

  IF v_ids IS NOT NULL AND cardinality(v_ids) > 0 THEN
    UPDATE public.analysis_signals
       SET stale_at = clock_timestamp()
     WHERE vehicle_id = ANY(v_ids)
       AND widget_slug IN ('data-quality', 'photo-coverage');
    FOREACH v IN ARRAY v_ids LOOP
      PERFORM public.enqueue_analysis_work(
        v,
        'retained_source_change',
        ARRAY[TG_TABLE_NAME || ':' || TG_OP],
        ARRAY['data-quality', 'photo-coverage'],
        60,
        false
      );
    END LOOP;
  END IF;
  RETURN NULL;
END
$function$;

COMMENT ON COLUMN public.analysis_widgets.retained_dispatch_method IS
  'Reviewed zero-cost retained-state method for automatic analysis; NULL leaves work pending for its existing compute authority.';
UPDATE public.analysis_widgets SET retained_dispatch_method = CASE slug WHEN 'data-quality' THEN 'registered_source_state_v1' ELSE 'filed_photo_state_v1' END
 WHERE slug IN ('data-quality', 'photo-coverage') AND compute_mode = 'inline_sql';

DO $register$
BEGIN
  IF to_regclass('public.job_registry') IS NOT NULL THEN
    UPDATE public.job_registry SET purpose = 'Calls the analysis-engine-coordinator edge function over net.http_post on schedule * * * * *.', purpose_source = 'derived_from_command'
     WHERE jobname = 'analysis-retained-drain';
  END IF;
END $register$;
COMMIT;

RESET statement_timeout;
RESET lock_timeout;

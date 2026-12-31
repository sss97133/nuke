-- Which widgets are computed without being asked is one column of the registry (analysis_widgets.retained_dispatch_method), and the two
-- triggers that hand out that work now read it. Today no widget asks for it.
--
-- What it was, measured on production 2026-12-31: two widgets, data-quality and photo-coverage, wrote a row each for every car whose
-- photos or records changed. The rows say assessment_status not_assessed and have no label and no score. The car's page leaves out a
-- signal without a label, so no page showed one; about 577,000 were written in December (1% sample of analysis_signals by computed_at).
--   the job (analysis-retained-drain, every minute): 2,033 s of database time in 13.6 h, about an hour a day (pg_stat_statements since
--   2026-12-30 20:33Z: claim 981 s, compute 689 s, record 337 s, finish 25 s), and 1,440 edge function calls a day. Paused 10:10Z through
--   job_governor_pause().
--   the triggers: 2.4 ms for each photo batch or withdrawal of a car (update 1.95 ms, enqueue 0.43 ms, warm), and 99,128 cars waiting.
--
-- After this file a changed photo or record leaves no mark and no work, claim_analysis_queue_batch(.., true) answers at once, and nothing is
-- deleted: rows, queue, functions and the job stay. The rows expire by their own clock (stale_at, 48 h after they were computed).
-- To compute them again: set retained_dispatch_method for the widget in a migration, then job_governor_resume('analysis-retained-drain', ..).
--
-- invalidate_retained_analysis_sources_images_stmt() ran on production without a file here (scripts/ci/function-drift-accepted.tsv). This
-- is its first one. Its three triggers on vehicle_images (image_retained_analysis_change_ins, _upd, _del, one per statement) stay as they are.
SET lock_timeout = '5s';
SET statement_timeout = '30s';
BEGIN;

DO $before$
DECLARE r record;
BEGIN
  FOR r IN SELECT p.proname, md5(p.prosrc) AS body FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace
            AND p.proname IN ('invalidate_retained_analysis_sources', 'invalidate_retained_analysis_sources_images_stmt') LOOP
    IF r.body NOT IN ('3da171db841383bbe832a95672f2ebc4', '3c312046a20757d0382112bd57694ca5', 'a71c3fe0f9368de9a2f0c69744f2019d', 'b74dfe06b03676b3ae3e890ce8a1bc9a') THEN
      RAISE EXCEPTION '% changed since this file was written (%): build on the current body', r.proname, r.body;
    END IF;
  END LOOP;
END $before$;

CREATE OR REPLACE FUNCTION public.invalidate_retained_analysis_sources()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE ids uuid[]; v uuid; v_slugs text[];
BEGIN
 -- Which of its two widgets the registry wants computed. None: the change leaves no mark and no work (20261231182000).
 SELECT array_agg(w.slug ORDER BY w.slug) INTO v_slugs FROM public.analysis_widgets w
  WHERE w.slug IN ('data-quality','photo-coverage') AND w.is_enabled AND w.retained_dispatch_method IS NOT NULL;
 IF v_slugs IS NULL THEN RETURN NULL; END IF;
 IF TG_TABLE_NAME='vehicle_observations' THEN ids:=ARRAY[NEW.vehicle_id];
 ELSE ids:=CASE WHEN TG_OP='INSERT' THEN ARRAY[NEW.vehicle_id]
  WHEN TG_OP='DELETE' THEN ARRAY[OLD.vehicle_id] ELSE ARRAY[OLD.vehicle_id,NEW.vehicle_id] END; END IF;
 FOR v IN SELECT DISTINCT x FROM unnest(ids)x WHERE x IS NOT NULL LOOP
  UPDATE public.analysis_signals SET stale_at=clock_timestamp() WHERE vehicle_id=v AND widget_slug = ANY(v_slugs);
  PERFORM public.enqueue_analysis_work(v,'retained_source_change',ARRAY[TG_TABLE_NAME||':'||TG_OP],v_slugs,60,false);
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
  v_slugs text[];
BEGIN
  -- Which of its two widgets the registry wants computed. None: the change leaves no mark and no work (20261231182000).
  SELECT array_agg(w.slug ORDER BY w.slug) INTO v_slugs FROM public.analysis_widgets w
   WHERE w.slug IN ('data-quality','photo-coverage') AND w.is_enabled AND w.retained_dispatch_method IS NOT NULL;
  IF v_slugs IS NULL THEN RETURN NULL; END IF;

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
       AND widget_slug = ANY(v_slugs);
    FOREACH v IN ARRAY v_ids LOOP
      PERFORM public.enqueue_analysis_work(
        v,
        'retained_source_change',
        ARRAY[TG_TABLE_NAME || ':' || TG_OP],
        v_slugs,
        60,
        false
      );
    END LOOP;
  END IF;
  RETURN NULL;
END
$function$;

REVOKE ALL ON FUNCTION public.invalidate_retained_analysis_sources(), public.invalidate_retained_analysis_sources_images_stmt() FROM PUBLIC, anon, authenticated;

COMMENT ON COLUMN public.analysis_widgets.retained_dispatch_method IS
  'Reviewed zero-cost retained-state method for automatic analysis. NULL: nothing is computed for this widget, and a change of the photos or records of a car leaves no mark and no work for it.';
UPDATE public.analysis_widgets SET retained_dispatch_method = NULL
 WHERE slug IN ('data-quality', 'photo-coverage') AND retained_dispatch_method IS NOT NULL;

DO $register$
BEGIN
  IF to_regclass('public.job_registry') IS NOT NULL THEN
    UPDATE public.job_registry SET purpose = 'Off since 2026-12-31. Had analysis-engine-coordinator write, for every car whose photos or records changed, two rows that say not_assessed (analysis_signals, data-quality and photo-coverage). No page showed them. To compute them again: set analysis_widgets.retained_dispatch_method in a migration, then job_governor_resume.', purpose_source = 'migration 20261231182000'
     WHERE jobname = 'analysis-retained-drain';
  END IF;
END $register$;

DO $after$
BEGIN
  IF (SELECT count(*) FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND md5(p.prosrc) IN ('3c312046a20757d0382112bd57694ca5', 'b74dfe06b03676b3ae3e890ce8a1bc9a')
       AND p.proname IN ('invalidate_retained_analysis_sources', 'invalidate_retained_analysis_sources_images_stmt')) <> 2
     OR EXISTS (SELECT 1 FROM public.analysis_widgets w WHERE w.retained_dispatch_method IS NOT NULL) THEN
    RAISE EXCEPTION 'the retained widgets are not off, or a feeder does not read the registry';
  END IF;
END $after$;
COMMIT;

RESET statement_timeout;
RESET lock_timeout;

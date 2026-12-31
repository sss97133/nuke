-- The watch line on the photo pipeline's newest readings opens the pipeline's own rows alone.
--
-- Line 79 (20261231104500) asked every row of vehicle_observations of the last five hours whether it carries route_handler. That key stands in a column kept outside the row, so 12,900 rows
-- were opened to look at the 820 the pipeline had filed: over 10 s when they are not in memory, on 2026-12-31, half of what a whole run of the watch may take. Only the pipeline writes that
-- key (source photo_pipeline here, part_number_ocr in line 80). Asked for its rows first it takes 25 ms. The time window stays behind OFFSET 0, or the planner walks every reading ever filed.
-- Undo: supabase/rollbacks/20261231112000_photo_reading_line_reads_less_down.sql. Contract: supabase/sql/test_photo_reading_line_reads_less.sql.
SET lock_timeout = '5s';
DO $line$
BEGIN
  UPDATE public.private_row_probes
     SET sample_filter = $q$x.id IN (SELECT r.id FROM (SELECT o.id, o.structured_data FROM public.vehicle_observations o WHERE o.ingested_at > now() - interval '5 hours' AND o.source_id = (SELECT s.id FROM public.observation_sources s WHERE s.slug = 'photo_pipeline') OFFSET 0) r WHERE r.structured_data ? 'route_handler')$q$
   WHERE relation = 'vehicle_observations' AND subject_kind = 'user' AND subject_column = 'source_url' AND reader = '' AND owner_lane = 'photo-readings';
  IF NOT FOUND THEN RAISE EXCEPTION 'photo_reading_line_reads_less: the line of 20261231104500 is not there'; END IF;
END $line$;

-- A photo's reading is as readable as its photo: the rule rows for the photo pipeline's readings, and what notices when one is missing.
--
-- The rows. photo-pipeline-orchestrator (createObservation) files one row of vehicle_observations for a photo it has read: what the photo shows, the words in it and the file's address,
-- under source photo_pipeline or part_number_ocr, with structured_data.route_handler naming how it was read and structured_data.image_id naming the photo. Whether a visitor may open
-- the photo is decided on vehicle_images. The copy in vehicle_observations did not follow that. A visitor gets a photo's reading from vehicle_image_scan_metadata(uuid), which asks the
-- photo's own rule. Receipts (route receipt-photo-ocr) are filed as kind work_record and were closed already.
--
-- One rule row for each route in vehicle_observation_private_shapes (20261126105000; policy vo_private_shape_read): rows of that shape are read by the people of the car, by an admin and
-- by the service role. The six rows went live through the table's service-role writer on 2026-12-31 01:58 UTC; this file records them, so a rebuilt database has them too. Where they
-- exist nothing changes.
-- What notices, every four hours: a line of the exposure watch looks at the newest readings of any route, so a route the pipeline learns later rings until it has its row, and one looks at
-- the part numbers on file, so it rings when the rule itself stops holding. A daily count says when one of the six is switched off.
-- Undo: supabase/rollbacks/20261231104500_photo_readings_rule_rows_down.sql. Contract: supabase/sql/test_photo_readings_rule_rows.sql.

SET statement_timeout = '30s';
SET lock_timeout = '5s';

DO $guard$
BEGIN
  IF to_regclass('public.vehicle_observation_private_shapes') IS NULL OR to_regprocedure('public.vehicle_image_scan_metadata(uuid)') IS NULL
     OR to_regclass('public.private_row_probes') IS NULL OR to_regclass('public.done_checks') IS NULL
     OR NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'vehicle_observations' AND policyname = 'vo_private_shape_read' AND permissive = 'RESTRICTIVE') THEN
    RAISE EXCEPTION 'photo_readings_rule_rows: vehicle_observation_private_shapes with its policy, vehicle_image_scan_metadata(uuid), private_row_probes and done_checks must be live first';
  END IF;
END $guard$;

INSERT INTO public.vehicle_observation_private_shapes (shape_key, structured_match, reader, reason)
SELECT x.shape_key, jsonb_build_object('route_handler', x.route), 'public.vehicle_image_scan_metadata(uuid)',
       'the photo pipeline''s reading of one photo: what it shows, the words in it and the file''s address. A stranger reads a photo''s analysis through the reader, under the photo''s own read rule'
  FROM (VALUES ('photo_reading_analyze_image', 'analyze-image'),
               ('photo_reading_analyze_image_and_engine_bay', 'analyze-image + analyze-engine-bay'),
               ('photo_reading_analyze_engine_bay', 'analyze-engine-bay'),
               ('photo_reading_gemini_flash', 'gemini-flash'),
               ('photo_reading_byok_deep_enqueue', 'byok-deep-enqueue'),
               ('photo_reading_part_number_ocr', 'part-number-ocr')) x (shape_key, route)
ON CONFLICT (shape_key) DO NOTHING;

-- The first line walks the last five hours alone, behind OFFSET 0: asked together with the source, the planner walks every reading ever filed.
INSERT INTO public.private_row_probes (rank, relation, row_key, subject_kind, subject_column, owner_lane, note, sample_filter, sample_size, reader, reader_ids, audiences)
VALUES (79, 'vehicle_observations', 'id', 'user', 'source_url', 'photo-readings', 'the photo pipeline''s reading of a photo, by any route, is read through the photo''s own rule and not from this table',
  $q$x.id IN (SELECT r.id FROM (SELECT o.id, o.structured_data FROM public.vehicle_observations o WHERE o.ingested_at > now() - interval '5 hours' OFFSET 0) r WHERE r.structured_data ? 'route_handler')$q$,
  10, '', NULL, '{anon,authenticated}'),
(80, 'vehicle_observations', 'id', 'user', 'source_identifier', 'photo-readings', 'a part number the photo pipeline read is read through the photo''s own rule and not from this table',
  $q$x.source_id = (SELECT s.id FROM public.observation_sources s WHERE s.slug = 'part_number_ocr') AND x.structured_data ? 'route_handler'$q$,
  10, '', NULL, '{anon,authenticated}')
ON CONFLICT (relation, subject_kind, subject_column, reader) DO NOTHING;

INSERT INTO public.done_checks (key, expectation, count_sql, said_done_in, stall_days) VALUES
  ('photo-readings-follow-photo', 'Each of the six routes of the photo pipeline has its rule row switched on.',
   $q$SELECT 6 - count(*) FILTER (WHERE s.active) AS left_n, 6 AS of_n FROM public.vehicle_observation_private_shapes s
       WHERE s.shape_key IN ('photo_reading_analyze_image', 'photo_reading_analyze_image_and_engine_bay', 'photo_reading_analyze_engine_bay', 'photo_reading_gemini_flash', 'photo_reading_byok_deep_enqueue',
                             'photo_reading_part_number_ocr')$q$, 'supabase/migrations/20261231104500_photo_readings_rule_rows.sql', 0)
ON CONFLICT (key) DO NOTHING;

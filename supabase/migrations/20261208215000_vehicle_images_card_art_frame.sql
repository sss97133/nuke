-- Card art frame geometry on vehicle_images (2026-12-08). Additive: eight nullable columns, no default, no rewrite;
-- the reserved bbox column gets its shape. The trading card's art gate (CardArtGate, iOS) needs, per photo: where the
-- vehicle sits in the frame, whether people are in it, what kind of shot it is, its pixel size, and who measured that
-- and when. Requested by the owner 2026-12-08 ("the images being used have to pass a certain amount of analysis so we
-- aren't cropping badly"), heads-up given in chat. Before this, the 898 photos of three live lots carried none of it
-- (bbox NULL on every row of the table, ANALYZE statistics 2026-12-08).
-- Writer: scripts/card-art/detect-vehicle-frame.py (open YOLOv8n ONNX on the box, batched; never the BYOK loop).
-- Privacy: people_present true means the photo is never card art (CardArtGate rejects it).
-- Rollback: supabase/rollbacks/20261208215000_vehicle_images_card_art_frame_down.sql
SET lock_timeout = '8s';
SET statement_timeout = '50s';

ALTER TABLE public.vehicle_images
  ADD COLUMN IF NOT EXISTS pixel_width integer,
  ADD COLUMN IF NOT EXISTS pixel_height integer,
  ADD COLUMN IF NOT EXISTS people_present boolean,
  ADD COLUMN IF NOT EXISTS view_class text,
  ADD COLUMN IF NOT EXISTS shot_type text,
  ADD COLUMN IF NOT EXISTS frame_read_by text,
  ADD COLUMN IF NOT EXISTS frame_read_run text,
  ADD COLUMN IF NOT EXISTS frame_read_at timestamptz;

-- NOT VALID: checked on every new write, no scan of existing rows (all NULL).
ALTER TABLE public.vehicle_images
  ADD CONSTRAINT vehicle_images_pixel_size_positive
    CHECK ((pixel_width IS NULL OR pixel_width > 0) AND (pixel_height IS NULL OR pixel_height > 0)) NOT VALID,
  ADD CONSTRAINT vehicle_images_view_class_known
    CHECK (view_class IS NULL OR view_class IN ('front', 'front_three_quarter', 'side', 'rear_three_quarter', 'rear', 'unknown')) NOT VALID,
  ADD CONSTRAINT vehicle_images_shot_type_known
    CHECK (shot_type IS NULL OR shot_type IN ('whole_vehicle', 'partial_vehicle', 'detail', 'no_vehicle')) NOT VALID,
  ADD CONSTRAINT vehicle_images_bbox_normalised
    CHECK (bbox IS NULL OR (
      jsonb_typeof(bbox) = 'object' AND bbox ?& ARRAY['x1', 'y1', 'x2', 'y2']
      AND (bbox->>'x1')::numeric >= 0 AND (bbox->>'y1')::numeric >= 0
      AND (bbox->>'x2')::numeric <= 1 AND (bbox->>'y2')::numeric <= 1
      AND (bbox->>'x1')::numeric < (bbox->>'x2')::numeric
      AND (bbox->>'y1')::numeric < (bbox->>'y2')::numeric)) NOT VALID,
  ADD CONSTRAINT vehicle_images_frame_read_provenance
    CHECK ((bbox IS NULL AND people_present IS NULL AND shot_type IS NULL AND view_class IS NULL AND pixel_width IS NULL AND pixel_height IS NULL)
           OR (frame_read_by IS NOT NULL AND frame_read_at IS NOT NULL)) NOT VALID;

COMMENT ON COLUMN public.vehicle_images.bbox IS
'Box of the vehicle in the frame, normalised to the image (0..1, origin top left): {"x1","y1","x2","y2","conf","class"}; class is the detector''s class (car, truck, bus, motorcycle) and conf its score 0-1. NULL means not measured; a measured photo with no vehicle has shot_type no_vehicle and bbox NULL. Writer: scripts/card-art/detect-vehicle-frame.py (frame_read_by names the model). Reader: the iOS card art gate (CardArtGate) crops the card art from it. Unit: fraction of the frame. Grain: one image. Clock: as of frame_read_at.';
COMMENT ON COLUMN public.vehicle_images.pixel_width IS
'Width of the image file in pixels as decoded by the frame reader (after EXIF rotation). Writer: scripts/card-art/detect-vehicle-frame.py. Unit: pixels. Grain: one image file. Clock: as of frame_read_at.';
COMMENT ON COLUMN public.vehicle_images.pixel_height IS
'Height of the image file in pixels as decoded by the frame reader (after EXIF rotation). Writer: scripts/card-art/detect-vehicle-frame.py. Unit: pixels. Grain: one image file. Clock: as of frame_read_at.';
COMMENT ON COLUMN public.vehicle_images.people_present IS
'Whether the frame reader found a person in the photo (detector class person at its threshold; the reader errs toward true). True means the photo is never card art. NULL means not measured. Writer: scripts/card-art/detect-vehicle-frame.py. Unit: boolean. Grain: one image. Clock: as of frame_read_at.';
COMMENT ON COLUMN public.vehicle_images.view_class IS
'Which side of the vehicle the photo shows: front, front_three_quarter, side, rear_three_quarter, rear or unknown. The geometry reader cannot tell front from rear, so it writes unknown unless the existing angle column (angle, ai_detected_angle) names the view, which it maps; NULL means not measured. Writer: scripts/card-art/detect-vehicle-frame.py. Unit: none. Grain: one image. Clock: as of frame_read_at.';
COMMENT ON COLUMN public.vehicle_images.shot_type IS
'What the photo is of, from the vehicle box: whole_vehicle (the box clears the frame edges), partial_vehicle (the vehicle is cut by an edge), detail (the box fills the frame: a close-up of part of the vehicle) or no_vehicle (interior, document, engine or scenery: no vehicle box). Writer: scripts/card-art/detect-vehicle-frame.py. Unit: none. Grain: one image. Clock: as of frame_read_at.';
COMMENT ON COLUMN public.vehicle_images.frame_read_by IS
'Provenance of bbox, pixel size, people_present, view_class and shot_type: the model and reader version that produced them, for example yolov8n-onnx@detect-vehicle-frame/1. Unit: none. Grain: one image. Clock: n/a.';
COMMENT ON COLUMN public.vehicle_images.frame_read_run IS
'Provenance: the run of the frame reader that wrote the row (a run id the script prints and logs), so one run can be found and undone. Unit: none. Grain: one image. Clock: n/a.';
COMMENT ON COLUMN public.vehicle_images.frame_read_at IS
'Provenance: when the frame reader measured the photo. Unit: timestamptz (UTC). Grain: one image. Clock: derived (read time).';

-- The public view gains the same columns, appended (CREATE OR REPLACE keeps grants; no dependent views).
CREATE OR REPLACE VIEW public.vehicle_images_public WITH (security_invoker = true) AS
 SELECT vi.id,
    vi.vehicle_id,
    vi.user_id,
    vi.image_url,
    vi.image_type,
    vi.category,
    vi."position",
    vi.caption,
    vi.is_primary,
    vi.created_at,
    vi.updated_at,
    vi.timeline_event_id,
    vi.image_context,
    vi.file_hash,
    vi.file_name,
    vi.file_size,
    vi.taken_at,
    vi.source,
    vi.source_url,
    vi.is_external,
    vi.mime_type,
    vi.is_sensitive,
    vi.sensitive_type,
    vi.storage_path,
    vi.safe_preview_url,
    vi.process_stage,
    vi.workflow_role,
    vi.area,
    vi.part,
    vi.damage_type,
    vi.operation,
    vi.materials,
    vi.labels,
    vi.task_id,
    vi.event_id,
    vi.angle,
    vi.perspective,
    vi.thumbnail_url,
    vi.medium_url,
    vi.large_url,
    vi.optimization_status,
    vi.optimized_at,
    vi.variants,
    vi.spatial_tags,
    s.ai_scan_metadata,
    vi.ai_last_scanned,
    vi.ai_component_count,
    vi.ai_avg_confidence,
    vi.filename,
    vi.temp_session_id,
    vi.is_approved,
    vi.approved_by,
    vi.approved_at,
    vi.imported_by,
    vi.ghost_user_id,
    vi.verification_status,
    vi.pending_submission_id,
    vi.image_category,
    vi.approval_status,
    vi.submitted_by,
    vi.redaction_level,
    vi.redacted_by,
    vi.redacted_at,
    vi.redaction_reason,
    vi.uploaded_at,
    vi.analysis_history,
    vi.context_score,
    vi.processing_models_used,
    vi.total_processing_cost,
    vi.rotation,
    vi.document_classification,
    vi.is_document,
    vi.document_category,
    vi.manual_priority,
    vi.display_order,
    vi.user_tags,
    vi.user_notes,
    vi.ai_processing_status,
    vi.ai_processing_started_at,
    vi.ai_processing_completed_at,
    vi.ai_suggestions,
    vi.organization_status,
    vi.organized_at,
    vi.ai_detected_vehicle,
    vi.ai_detected_angle,
    vi.ai_detected_angle_confidence,
    vi.suggested_vehicle_id,
    vi.perceptual_hash,
    vi.dhash,
    vi.duplicate_of,
    vi.is_duplicate,
    vi.documented_by_user_id,
    vi.photographer_attribution,
    vi.user_confirmed_vehicle,
    vi.user_confirmed_vehicle_by,
    vi.user_confirmed_vehicle_at,
    vi.auto_suggested_vehicle_id,
    vi.auto_suggestion_confidence,
    vi.auto_suggestion_reasons,
    vi.angle_confidence,
    vi.yaw_deg,
    vi.yaw_confidence,
    vi.angle_source,
    vi.bbox,
    vi.doc_flag,
    vi.doc_confidence,
    vi.components,
    vi.vehicle_vin,
    vi.vehicle_vin_confidence,
    vi.vehicle_make,
    vi.vehicle_model,
    vi.vehicle_year,
    vi.vehicle_confidence,
    vi.vehicle_source,
    vi.stale,
    vi.last_rerun_at,
    vi.tags,
    vi.ai_extractions,
    vi.ai_extraction_consensus,
    vi.phash,
    vi.condition_score,
    vi.damage_flags,
    vi.modification_flags,
    vi.photo_quality_score,
    vi.vision_analyzed_at,
    vi.vision_model_version,
    vi.surface_coord_v,
    vi.surface_coord_u,
    vi.camera_pose,
    vi.vehicle_zone,
    vi.zone_confidence,
    vi.yono_queued_at,
    vi.interior_quality,
    vi.zone_source,
    vi.fabrication_stage,
    vi.stage_confidence,
    vi.duration_seconds,
    vi.video_codec,
    vi.video_resolution,
    vi.is_video,
    vi.image_vehicle_match_status,
    vi.image_medium,
    vi.apple_ml_labels,
    vi.vehicle_score,
    vi.upload_batch_id,
    vi.work_session_id,
    vi.merged_from_vehicle_id,
    vi.vision_gate_status,
    vi.vision_gate_processed_at,
    vi.vision_gate_agent_reasoning,
    vi.vision_gate_attribution_confidence,
    vi.is_superseded,
    vi.superseded_by,
    vi.superseded_at,
    vi.ai_retry_count,
    vi.image_identity_id,
    vi.pixel_width,
    vi.pixel_height,
    vi.people_present,
    vi.view_class,
    vi.shot_type,
    vi.frame_read_by,
    vi.frame_read_run,
    vi.frame_read_at
   FROM (vehicle_images vi
     CROSS JOIN LATERAL ( SELECT vehicle_image_scan_metadata(vi.id) AS ai_scan_metadata
         OFFSET 0) s);

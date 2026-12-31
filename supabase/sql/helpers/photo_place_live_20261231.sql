-- Live texts of 2026-12-31 (pg_get_functiondef, pg_policies, pg_get_viewdef) for test_photo_place_follows_the_sender.sql: the photo table with its 173 columns, its read rules and the grants
-- visitors and signed-in readers hold on it; the public photo list over it; the gallery test of both; the search by point; who belongs to a car; the rules of cars and of a shop's cars;
-- the watch's tables with the reader of rules; and the two event triggers that look at a view or a rule as it is written. Schema only; no production row is copied.
-- Stubs, not under test: vehicle_user_has_access (the car's own people and one administrator), vehicle_image_scan_metadata (the document as it is), vehicle_image_privacy_withheld,
-- bat_pending_image_has_listing, bat_pending_image_listing_by_id, stored_photo_on_vehicle_listing (nothing), organization_vehicle_link_grants and private.org_image_custody_allowed (everything), and
-- vehicle_timeline_events (a table where a view stands). Load into an empty disposable PG17 database. The contract makes the two event triggers: they need a superuser.
CREATE SCHEMA auth;
CREATE SCHEMA private;
CREATE SCHEMA viewer_text;
GRANT USAGE ON SCHEMA auth, viewer_text TO anon, authenticated, service_role;
GRANT USAGE ON SCHEMA private TO service_role;
CREATE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('request.jwt.claims', true), '')::jsonb $$;
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS $$ SELECT auth.jwt() ->> 'role' $$;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT (auth.jwt() ->> 'sub')::uuid $$;

CREATE TYPE public.content_redaction_level AS ENUM ('none', 'details_hidden', 'full_blur');
CREATE TYPE public.content_approval_status AS ENUM ('pending', 'auto_approved', 'approved', 'rejected');
CREATE TYPE public.vision_gate_status AS ENUM ('pending', 'approved', 'rejected_personal', 'rejected_misattributed', 'review_needed');

CREATE TABLE public.vehicles (id uuid PRIMARY KEY, year integer, make text, model text, is_public boolean DEFAULT true, deleted_at timestamptz,
  merged_into_vehicle_id uuid REFERENCES public.vehicles (id), user_id uuid, owner_id uuid, uploaded_by uuid, created_by_user_id uuid);
CREATE TABLE public.admin_users (user_id uuid PRIMARY KEY, is_active boolean);
CREATE TABLE public.organizations (id uuid PRIMARY KEY);
CREATE TABLE public.organization_vehicles (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), organization_id uuid REFERENCES public.organizations (id), vehicle_id uuid REFERENCES public.vehicles (id),
  relationship_type text, status text, linked_by_user_id uuid, vehicle_readable boolean);
CREATE TABLE public.organization_contributors (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), organization_id uuid REFERENCES public.organizations (id), user_id uuid, status text, role text);

-- guardrail-allow(center-key-fk): vehicle_images.suggested_vehicle_id: the live column as it is, in a throwaway copy of the table; this file adds no key.
-- guardrail-allow(center-key-fk): vehicle_images.auto_suggested_vehicle_id: the live column as it is, in a throwaway copy of the table; this file adds no key.
-- guardrail-allow(center-key-fk): vehicle_images.merged_from_vehicle_id: the live column as it is, in a throwaway copy of the table; this file adds no key.
CREATE TABLE public.vehicle_images (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id), user_id uuid, image_url text NOT NULL, image_type text,
  category text, "position" integer, caption text, is_primary boolean, created_at timestamp with time zone,
  updated_at timestamp with time zone, exif_data jsonb, timeline_event_id uuid, image_context text, file_hash text,
  file_name text, file_size bigint, taken_at timestamp with time zone, source text, source_url text,
  is_external boolean, mime_type text, is_sensitive boolean NOT NULL DEFAULT false, sensitive_type text, storage_path text,
  safe_preview_url text, process_stage text, workflow_role text, area text, part text,
  damage_type text, operation text, materials text[], labels text[], task_id uuid,
  event_id uuid, angle text, perspective text, latitude numeric(10,8), longitude numeric(11,8),
  location_name text, thumbnail_url text, medium_url text, large_url text, optimization_status text,
  optimized_at timestamp with time zone, variants jsonb, spatial_tags jsonb[], ai_scan_metadata jsonb, ai_last_scanned timestamp with time zone,
  ai_component_count integer, ai_avg_confidence numeric(3,2), filename text, temp_session_id text, is_approved boolean,
  approved_by uuid, approved_at timestamp with time zone, imported_by uuid, ghost_user_id uuid, verification_status text,
  pending_submission_id uuid, image_category text, approval_status content_approval_status NOT NULL DEFAULT 'pending'::content_approval_status, submitted_by uuid, redaction_level content_redaction_level NOT NULL DEFAULT 'none'::content_redaction_level,
  redacted_by uuid, redacted_at timestamp with time zone, redaction_reason text, uploaded_at timestamp with time zone, analysis_history jsonb,
  context_score integer, processing_models_used text[], total_processing_cost numeric(10,6), rotation integer, document_classification text,
  is_document boolean, document_category text, manual_priority integer, display_order integer, user_tags text[],
  user_notes text, ai_processing_status text, ai_processing_started_at timestamp with time zone, ai_processing_completed_at timestamp with time zone, ai_suggestions jsonb,
  organization_status text, organized_at timestamp with time zone, ai_detected_vehicle jsonb, ai_detected_angle text, ai_detected_angle_confidence real,
  suggested_vehicle_id uuid, perceptual_hash text, dhash text, duplicate_of uuid, is_duplicate boolean,
  documented_by_device text, documented_by_user_id uuid, photographer_attribution text, user_confirmed_vehicle boolean, user_confirmed_vehicle_by uuid,
  user_confirmed_vehicle_at timestamp with time zone, auto_suggested_vehicle_id uuid, auto_suggestion_confidence real, auto_suggestion_reasons text[], angle_confidence numeric,
  yaw_deg numeric, yaw_confidence numeric, angle_source text, bbox jsonb, doc_flag boolean,
  doc_confidence numeric, components jsonb, vehicle_vin text, vehicle_vin_confidence numeric, vehicle_make text,
  vehicle_model text, vehicle_year integer, vehicle_confidence numeric, vehicle_source text, stale boolean,
  last_rerun_at timestamp with time zone, tags jsonb, ai_extractions jsonb, ai_extraction_consensus jsonb, device_fingerprint text,
  location_confidence numeric(3,2), phash text, condition_score smallint, damage_flags text[], modification_flags text[],
  photo_quality_score smallint, vision_analyzed_at timestamp with time zone, vision_model_version text, surface_coord_v numeric(8,2), surface_coord_u numeric(8,2),
  camera_pose jsonb, vehicle_zone text, zone_confidence numeric(4,3), yono_queued_at timestamp with time zone, interior_quality smallint,
  zone_source text, fabrication_stage text, stage_confidence real, duration_seconds numeric, video_codec text,
  video_resolution text, is_video boolean, image_vehicle_match_status text, image_medium text NOT NULL DEFAULT 'photograph'::text, apple_ml_labels text[],
  vehicle_score real, upload_batch_id uuid, work_session_id uuid, merged_from_vehicle_id uuid, vision_gate_status vision_gate_status,
  vision_gate_processed_at timestamp with time zone, vision_gate_agent_reasoning text, vision_gate_attribution_confidence numeric, is_superseded boolean, superseded_by uuid,
  superseded_at timestamp with time zone, ai_retry_count integer NOT NULL DEFAULT 0, image_identity_id uuid, occurred_at timestamp with time zone, ingest_kind text,
  pixel_width integer, pixel_height integer, people_present boolean, view_class text, shot_type text,
  frame_read_by text, frame_read_run text, frame_read_at timestamp with time zone);
CREATE INDEX idx_vehicle_images_created_at ON public.vehicle_images (vehicle_id, created_at DESC);
CREATE INDEX idx_vehicle_images_gps_cover ON public.vehicle_images (vehicle_id, id) INCLUDE (taken_at, latitude, longitude, is_sensitive, is_superseded, is_duplicate, vision_gate_status, image_vehicle_match_status)
  WHERE latitude IS NOT NULL AND longitude IS NOT NULL AND nullif(btrim(image_url), '') IS NOT NULL;
CREATE TABLE public.vehicle_timeline_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id), metadata jsonb);

CREATE TABLE public.private_row_probes (
  rank integer NOT NULL, relation text NOT NULL, row_key text NOT NULL DEFAULT 'id', subject_kind text NOT NULL CHECK (subject_kind IN ('image', 'vehicle', 'user', 'flag', 'visibility', 'withheld_column', 'private_column')),
  subject_column text NOT NULL, owner_lane text NOT NULL, note text NOT NULL CHECK (length(btrim(note)) >= 12),
  audiences text[] NOT NULL DEFAULT '{anon,authenticated}' CHECK (audiences <@ '{anon,authenticated}'::text[] AND cardinality(audiences) > 0),
  sample_size integer NOT NULL DEFAULT 50 CHECK (sample_size BETWEEN 1 AND 500), active boolean NOT NULL DEFAULT true, added_at timestamptz NOT NULL DEFAULT now(),
  reader text NOT NULL DEFAULT '', reader_args text, reader_ids text, sample_filter text CHECK (position(';' IN sample_filter) = 0), reader_tail text,
  CHECK (reader ~ '^([a-z_][a-z0-9_]*)?$' AND (reader_ids IS NULL OR (reader <> '' AND reader_ids::jsonpath IS NOT NULL))), PRIMARY KEY (relation, subject_kind, subject_column, reader));
CREATE TABLE public.private_row_policy_copies (reader text NOT NULL, relation text NOT NULL, policy_filter text NOT NULL, recorded_hash text NOT NULL CHECK (recorded_hash ~ '^[0-9a-f]{32}$'),
  note text NOT NULL CHECK (note <> ''), owner_lane text, first_recorded_at timestamptz NOT NULL DEFAULT now(), recorded_at timestamptz NOT NULL DEFAULT now(), active boolean NOT NULL DEFAULT true,
  PRIMARY KEY (reader, relation, policy_filter));
CREATE TABLE public.done_checks (key text PRIMARY KEY CHECK (key ~ '^[a-z0-9]+(-[a-z0-9]+){1,8}$'), expectation text NOT NULL CHECK (length(btrim(expectation)) BETWEEN 12 AND 200),
  count_sql text NOT NULL CHECK (count_sql ~* '^\s*(select|with)\s' AND position(';' IN count_sql) = 0), said_done_in text NOT NULL, stall_days integer NOT NULL DEFAULT 3 CHECK (stall_days BETWEEN 0 AND 30));
CREATE TABLE public.done_check_runs (key text NOT NULL REFERENCES public.done_checks (key), run_day date NOT NULL, left_n bigint, of_n bigint);
CREATE TABLE public.car_rows_open_on_purpose (table_name text NOT NULL, policy_name text NOT NULL, reason text NOT NULL, PRIMARY KEY (table_name, policy_name));
CREATE TABLE public.car_rows_narrowed (id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, table_name text, policy_name text, was text, became text, at timestamptz DEFAULT now());

CREATE FUNCTION public.vehicle_user_has_access(p_vehicle_id uuid, p_user_id uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public' AS $$
  SELECT p_user_id IS NOT NULL AND (EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = p_vehicle_id AND p_user_id IN (v.user_id, v.owner_id, v.uploaded_by))
    OR EXISTS (SELECT 1 FROM public.admin_users a WHERE a.user_id = p_user_id AND a.is_active)) $$;
CREATE FUNCTION public.vehicle_image_scan_metadata(p_image_id uuid) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public' AS $$ SELECT ai_scan_metadata FROM public.vehicle_images WHERE id = p_image_id $$;
CREATE FUNCTION public.bat_pending_image_has_listing(uuid, jsonb) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT false $$;
CREATE FUNCTION public.bat_pending_image_listing_by_id(uuid) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT false $$;
CREATE FUNCTION public.stored_photo_on_vehicle_listing(uuid) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT false $$;
CREATE FUNCTION public.vehicle_image_privacy_withheld(p_image_id uuid) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT false $$;
CREATE FUNCTION public.organization_vehicle_link_grants(uuid, uuid) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT true $$;
CREATE FUNCTION private.org_image_custody_allowed(p_image_id uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER AS $$ SELECT true $$;
REVOKE ALL ON FUNCTION public.organization_vehicle_link_grants(uuid, uuid), private.org_image_custody_allowed(uuid) FROM PUBLIC;  -- live, a visitor may call neither
GRANT EXECUTE ON FUNCTION public.organization_vehicle_link_grants(uuid, uuid), private.org_image_custody_allowed(uuid) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.vehicle_publicly_readable(p_is_public boolean, p_deleted_at timestamp with time zone, p_merged_into_vehicle_id uuid)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
AS $function$
  SELECT coalesce(p_is_public, false) AND (p_deleted_at IS NULL OR p_merged_into_vehicle_id IS NOT NULL)
$function$;
CREATE OR REPLACE FUNCTION public.vehicle_viewer_tied(p_vehicle_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
BEGIN
  -- vehicle_viewer_tie_plpgsql_v1: the reviewed SQL body, unchanged.
  RETURN (
  SELECT CASE
           WHEN (SELECT auth.role()) = 'service_role' THEN true
           WHEN (SELECT auth.uid()) IS NULL THEN false
           ELSE coalesce((SELECT (SELECT auth.uid()) IN (v.owner_id, v.user_id, v.created_by_user_id, v.uploaded_by)
                            FROM public.vehicles v WHERE v.id = p_vehicle_id), false)
                OR coalesce(public.vehicle_user_has_access(p_vehicle_id, (SELECT auth.uid())), false)
         END
);
END
$function$;
CREATE VIEW public.vehicle_images_public WITH (security_invoker = true) AS
SELECT vi.id, vi.vehicle_id, vi.user_id, vi.image_url, vi.image_type, vi.category, vi."position", vi.caption, vi.is_primary, vi.created_at, vi.updated_at, vi.timeline_event_id, vi.image_context, vi.file_hash, vi.file_name, vi.file_size, vi.taken_at, vi.source, vi.source_url, vi.is_external, vi.mime_type, vi.is_sensitive, vi.sensitive_type, vi.storage_path, vi.safe_preview_url, vi.process_stage, vi.workflow_role, vi.area, vi.part, vi.damage_type, vi.operation, vi.materials, vi.labels, vi.task_id, vi.event_id, vi.angle, vi.perspective, vi.thumbnail_url, vi.medium_url, vi.large_url, vi.optimization_status, vi.optimized_at, vi.variants, vi.spatial_tags, s.ai_scan_metadata, vi.ai_last_scanned, vi.ai_component_count, vi.ai_avg_confidence, vi.filename, NULL::text AS temp_session_id, vi.is_approved, vi.approved_by, vi.approved_at, vi.imported_by, NULL::uuid AS ghost_user_id, vi.verification_status, vi.pending_submission_id, vi.image_category, vi.approval_status, vi.submitted_by, vi.redaction_level, vi.redacted_by, vi.redacted_at, vi.redaction_reason, vi.uploaded_at, vi.analysis_history, vi.context_score, vi.processing_models_used, vi.total_processing_cost, vi.rotation, vi.document_classification, vi.is_document, vi.document_category, vi.manual_priority, vi.display_order, vi.user_tags, NULL::text AS user_notes, vi.ai_processing_status, vi.ai_processing_started_at, vi.ai_processing_completed_at, vi.ai_suggestions, vi.organization_status, vi.organized_at, vi.ai_detected_vehicle, vi.ai_detected_angle, vi.ai_detected_angle_confidence, vi.suggested_vehicle_id, vi.perceptual_hash, vi.dhash, vi.duplicate_of, vi.is_duplicate, vi.documented_by_user_id, vi.photographer_attribution, vi.user_confirmed_vehicle, vi.user_confirmed_vehicle_by, vi.user_confirmed_vehicle_at, vi.auto_suggested_vehicle_id, vi.auto_suggestion_confidence, vi.auto_suggestion_reasons, vi.angle_confidence, vi.yaw_deg, vi.yaw_confidence, vi.angle_source, vi.bbox, vi.doc_flag, vi.doc_confidence, vi.components, vi.vehicle_vin, vi.vehicle_vin_confidence, vi.vehicle_make, vi.vehicle_model, vi.vehicle_year, vi.vehicle_confidence, vi.vehicle_source, vi.stale, vi.last_rerun_at, vi.tags, vi.ai_extractions, vi.ai_extraction_consensus, vi.phash, vi.condition_score, vi.damage_flags, vi.modification_flags, vi.photo_quality_score, vi.vision_analyzed_at, vi.vision_model_version, vi.surface_coord_v, vi.surface_coord_u, vi.camera_pose, vi.vehicle_zone, vi.zone_confidence, vi.yono_queued_at, vi.interior_quality, vi.zone_source, vi.fabrication_stage, vi.stage_confidence, vi.duration_seconds, vi.video_codec, vi.video_resolution, vi.is_video, vi.image_vehicle_match_status, vi.image_medium, vi.apple_ml_labels, vi.vehicle_score, vi.upload_batch_id, vi.work_session_id, vi.merged_from_vehicle_id, vi.vision_gate_status, vi.vision_gate_processed_at, vi.vision_gate_agent_reasoning, vi.vision_gate_attribution_confidence, vi.is_superseded, vi.superseded_by, vi.superseded_at, vi.ai_retry_count, vi.image_identity_id, vi.pixel_width, vi.pixel_height, vi.people_present, vi.view_class, vi.shot_type, vi.frame_read_by, vi.frame_read_run, vi.frame_read_at
   FROM public.vehicle_images vi
     CROSS JOIN LATERAL ( SELECT public.vehicle_image_scan_metadata(vi.id) AS ai_scan_metadata
         OFFSET 0) s;
CREATE OR REPLACE FUNCTION public.vehicle_image_gallery_eligible(vehicle_images)
 RETURNS boolean
 LANGUAGE sql
 STABLE
AS $function$
  SELECT
    coalesce(($1).is_document,false)=false
    AND coalesce(($1).is_duplicate,false)=false
    AND coalesce(($1).is_superseded,false)=false
    AND nullif(btrim(($1).image_url),'') IS NOT NULL
    AND ($1).image_url NOT LIKE 'file://%'
    AND lower(btrim(($1).image_url)) NOT IN ('jpg','jpeg','png')
    AND (($1).source IS NULL OR ($1).source <> 'e2e_test')
    AND coalesce(($1).image_vehicle_match_status,'') NOT IN ('mismatch','unrelated')
    AND CASE
      WHEN ($1).vision_gate_status IS NULL OR ($1).vision_gate_status::text='approved' THEN true
      WHEN ($1).vision_gate_status::text='pending' THEN
        coalesce(($1).is_sensitive,false)=false
        AND (
          (
            coalesce(($1).source='bat_import',false)
            AND ($1).is_external IS TRUE
            AND ($1).is_approved IS TRUE
            AND coalesce(($1).approval_status::text IN ('approved','auto_approved'),false)
            AND coalesce(($1).verification_status='approved',false)
            AND coalesce(($1).redaction_level::text='none',false)
            AND ($1).image_url ~* '^https://(www\.)?bringatrailer\.com/wp-content/uploads/'
            AND public.bat_pending_image_has_listing(($1).vehicle_id, ($1).exif_data)
          )
          OR (
            -- listing capture: a photo taken from a public web listing by an extractor, never an upload
            coalesce(($1).source='bat_import',false)=false
            AND ($1).is_external IS TRUE
            AND ($1).user_id IS NULL
            AND ($1).is_approved IS TRUE
            AND coalesce(($1).approval_status::text,'') <> 'rejected'
            AND coalesce(($1).verification_status='approved',false)
            AND coalesce(($1).redaction_level::text='none',false)
            AND ($1).image_url ~* '^https://'
          )
          OR (
            -- our stored copy of a listing photo (is_external false: we hold the file), proven by its own address
            coalesce(($1).source='external_import',false)
            AND ($1).is_external IS FALSE
            AND ($1).user_id IS NULL
            AND ($1).is_approved IS TRUE
            AND coalesce(($1).approval_status::text,'') <> 'rejected'
            AND coalesce(($1).verification_status='approved',false)
            AND coalesce(($1).redaction_level::text='none',false)
            AND ($1).image_url ~* '^https://'
            AND public.stored_photo_on_vehicle_listing(($1).id)
          )
        )
      ELSE false
    END
    -- privacy rule rows (image_privacy_rules): a custody photo with a keyed private reading, for a viewer who is
    -- neither its uploader nor tied to its vehicle
    AND NOT public.vehicle_image_privacy_withheld(($1).id);
$function$;
CREATE OR REPLACE FUNCTION public.vehicle_image_gallery_eligible(vehicle_images_public)
 RETURNS boolean
 LANGUAGE sql
 STABLE
AS $function$
  SELECT
    coalesce(($1).is_document,false)=false
    AND coalesce(($1).is_duplicate,false)=false
    AND coalesce(($1).is_superseded,false)=false
    AND nullif(btrim(($1).image_url),'') IS NOT NULL
    AND ($1).image_url NOT LIKE 'file://%'
    AND lower(btrim(($1).image_url)) NOT IN ('jpg','jpeg','png')
    AND (($1).source IS NULL OR ($1).source <> 'e2e_test')
    AND coalesce(($1).image_vehicle_match_status,'') NOT IN ('mismatch','unrelated')
    AND CASE
      WHEN ($1).vision_gate_status IS NULL OR ($1).vision_gate_status::text='approved' THEN true
      WHEN ($1).vision_gate_status::text='pending' THEN
        coalesce(($1).is_sensitive,false)=false
        AND (
          (
            coalesce(($1).source='bat_import',false)
            AND ($1).is_external IS TRUE
            AND ($1).is_approved IS TRUE
            AND coalesce(($1).approval_status::text IN ('approved','auto_approved'),false)
            AND coalesce(($1).verification_status='approved',false)
            AND coalesce(($1).redaction_level::text='none',false)
            AND ($1).image_url ~* '^https://(www\.)?bringatrailer\.com/wp-content/uploads/'
            AND public.bat_pending_image_listing_by_id(($1).id)
          )
          OR (
            -- listing capture: a photo taken from a public web listing by an extractor, never an upload
            coalesce(($1).source='bat_import',false)=false
            AND ($1).is_external IS TRUE
            AND ($1).user_id IS NULL
            AND ($1).is_approved IS TRUE
            AND coalesce(($1).approval_status::text,'') <> 'rejected'
            AND coalesce(($1).verification_status='approved',false)
            AND coalesce(($1).redaction_level::text='none',false)
            AND ($1).image_url ~* '^https://'
          )
          OR (
            -- our stored copy of a listing photo (is_external false: we hold the file), proven by its own address
            coalesce(($1).source='external_import',false)
            AND ($1).is_external IS FALSE
            AND ($1).user_id IS NULL
            AND ($1).is_approved IS TRUE
            AND coalesce(($1).approval_status::text,'') <> 'rejected'
            AND coalesce(($1).verification_status='approved',false)
            AND coalesce(($1).redaction_level::text='none',false)
            AND ($1).image_url ~* '^https://'
            AND public.stored_photo_on_vehicle_listing(($1).id)
          )
        )
      ELSE false
    END
    -- privacy rule rows (image_privacy_rules): a custody photo with a keyed private reading, for a viewer who is
    -- neither its uploader nor tied to its vehicle
    AND NOT public.vehicle_image_privacy_withheld(($1).id);
$function$;
CREATE OR REPLACE FUNCTION public.find_vehicles_near_gps(p_lat double precision, p_lng double precision, p_radius_meters integer DEFAULT 100, p_user_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(id uuid, year integer, make text, model text, distance_meters double precision)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
  RETURN QUERY
  SELECT 
    v.id,
    v.year,
    v.make,
    v.model,
    -- Calculate distance using Haversine formula
    (
      6371000 * acos(
        cos(radians(p_lat)) * 
        cos(radians(CAST(vte.metadata->>'gps_lat' AS DOUBLE PRECISION))) * 
        cos(radians(CAST(vte.metadata->>'gps_lng' AS DOUBLE PRECISION)) - radians(p_lng)) + 
        sin(radians(p_lat)) * 
        sin(radians(CAST(vte.metadata->>'gps_lat' AS DOUBLE PRECISION)))
      )
    ) as distance_meters
  FROM vehicles v
  INNER JOIN vehicle_timeline_events vte ON vte.vehicle_id = v.id
  WHERE 
    vte.metadata->>'gps_lat' IS NOT NULL
    AND vte.metadata->>'gps_lng' IS NOT NULL
    AND (p_user_id IS NULL OR v.owner_id = p_user_id)
    -- Pre-filter using bounding box for performance
    AND CAST(vte.metadata->>'gps_lat' AS DOUBLE PRECISION) BETWEEN p_lat - 0.001 AND p_lat + 0.001
    AND CAST(vte.metadata->>'gps_lng' AS DOUBLE PRECISION) BETWEEN p_lng - 0.001 AND p_lng + 0.001
  GROUP BY v.id, v.year, v.make, v.model, vte.metadata
  HAVING (
    6371000 * acos(
      cos(radians(p_lat)) * 
      cos(radians(CAST(vte.metadata->>'gps_lat' AS DOUBLE PRECISION))) * 
      cos(radians(CAST(vte.metadata->>'gps_lng' AS DOUBLE PRECISION)) - radians(p_lng)) + 
      sin(radians(p_lat)) * 
      sin(radians(CAST(vte.metadata->>'gps_lat' AS DOUBLE PRECISION)))
    )
  ) <= p_radius_meters
  ORDER BY distance_meters
  LIMIT 10;
END;
$function$;
CREATE OR REPLACE FUNCTION public.private_row_policy_hash(p_relation text, p_policy_filter text)
 RETURNS TABLE(policy_hash text, policies integer)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
BEGIN
  IF p_relation !~ '^[a-z_][a-z0-9_]*$' OR position(';' IN p_policy_filter) > 0 THEN
    RAISE EXCEPTION 'private_row_policy_hash: bad relation or filter';
  END IF;
  RETURN QUERY EXECUTE format(
    'SELECT md5(string_agg(p.policyname || '':'' || p.permissive || '':'' || p.cmd || '':'' || p.roles::text || '':'' || coalesce(p.qual, ''''),
                           ''|'' ORDER BY p.policyname)), count(*)::int
       FROM pg_catalog.pg_policies p WHERE p.schemaname = ''public'' AND p.tablename = %L AND (%s)', p_relation, p_policy_filter);
END $function$;
ALTER TABLE public.vehicle_images ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vehicles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.organization_vehicles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.organization_contributors ENABLE ROW LEVEL SECURITY;
CREATE POLICY "Organization members can view org vehicle images" ON public.vehicle_images AS PERMISSIVE FOR SELECT TO authenticated USING (CASE
    WHEN (EXISTS ( SELECT 1
       FROM (organization_vehicles ov
         JOIN organization_contributors oc ON ((oc.organization_id = ov.organization_id)))
      WHERE ((ov.vehicle_id = vehicle_images.vehicle_id) AND (oc.user_id = ( SELECT auth.uid() AS uid)) AND (oc.status = 'active'::text) AND
            CASE
                WHEN (oc.status = 'active'::text) THEN organization_vehicle_link_grants(ov.vehicle_id, ov.linked_by_user_id)
                ELSE false
            END))) THEN ((is_sensitive IS NOT TRUE) AND vehicle_image_gallery_eligible(vehicle_images.*) AND private.org_image_custody_allowed(id))
    ELSE false
END);
CREATE POLICY "Users can view images for public vehicles" ON public.vehicle_images AS PERMISSIVE FOR SELECT TO public USING (((COALESCE(is_sensitive, false) = false) AND (COALESCE(is_superseded, false) = false) AND ((vision_gate_status IS NULL) OR (vision_gate_status <> ALL (ARRAY['rejected_personal'::vision_gate_status, 'rejected_misattributed'::vision_gate_status, 'review_needed'::vision_gate_status]))) AND (EXISTS ( SELECT
   FROM vehicles v
  WHERE ((v.id = vehicle_images.vehicle_id) AND vehicle_publicly_readable(v.is_public, v.deleted_at, v.merged_into_vehicle_id))))));
CREATE POLICY "Users can view images for vehicles they own" ON public.vehicle_images AS PERMISSIVE FOR SELECT TO public USING ((EXISTS ( SELECT 1
   FROM vehicles
  WHERE ((vehicles.id = vehicle_images.vehicle_id) AND ((vehicles.user_id = ( SELECT auth.uid() AS uid)) OR (vehicles.uploaded_by = ( SELECT auth.uid() AS uid)) OR (vehicles.owner_id = ( SELECT auth.uid() AS uid)))))));
CREATE POLICY "Users can view their own images" ON public.vehicle_images AS PERMISSIVE FOR SELECT TO public USING ((( SELECT auth.uid() AS uid) = user_id));
CREATE POLICY "users_can_view_own_unorganized_images" ON public.vehicle_images AS PERMISSIVE FOR SELECT TO public USING (((vehicle_id IS NULL) AND ((user_id = ( SELECT auth.uid() AS uid)) OR (documented_by_user_id = ( SELECT auth.uid() AS uid)))));
CREATE POLICY "organization_contributors_select" ON public.organization_contributors AS PERMISSIVE FOR SELECT TO public USING (true);
CREATE POLICY "organization_vehicles_read_public" ON public.organization_vehicles AS PERMISSIVE FOR SELECT TO anon USING (vehicle_readable);
CREATE POLICY "organization_vehicles_read_signed_in" ON public.organization_vehicles AS PERMISSIVE FOR SELECT TO authenticated USING ((vehicle_readable OR (linked_by_user_id = ( SELECT auth.uid() AS uid)) OR (EXISTS ( SELECT 1
   FROM organization_contributors oc
  WHERE ((oc.organization_id = organization_vehicles.organization_id) AND (oc.user_id = ( SELECT auth.uid() AS uid)) AND (oc.status = 'active'::text) AND
        CASE
            WHEN (oc.status = 'active'::text) THEN organization_vehicle_link_grants(organization_vehicles.vehicle_id, organization_vehicles.linked_by_user_id)
            ELSE false
        END))) OR vehicle_user_has_access(vehicle_id, ( SELECT auth.uid() AS uid))));
CREATE POLICY "vehicles_anon_public_only" ON public.vehicles AS RESTRICTIVE FOR SELECT TO anon USING ((is_public = true));
CREATE POLICY "vehicles_private_select" ON public.vehicles AS PERMISSIVE FOR SELECT TO public USING (((NOT vehicle_publicly_readable(is_public, deleted_at, merged_into_vehicle_id)) AND (( SELECT auth.uid() AS uid) IS NOT NULL) AND ((( SELECT auth.uid() AS uid) = user_id) OR (( SELECT auth.uid() AS uid) = owner_id) OR (( SELECT auth.uid() AS uid) = uploaded_by) OR vehicle_user_has_access(id, ( SELECT auth.uid() AS uid)))));
CREATE POLICY "vehicles_public_select" ON public.vehicles AS PERMISSIVE FOR SELECT TO public USING ((vehicle_publicly_readable(is_public, deleted_at, merged_into_vehicle_id) OR (auth.role() = 'service_role'::text)));
GRANT INSERT, UPDATE ON public.vehicle_images TO anon;
GRANT SELECT, INSERT, UPDATE ON public.vehicle_images TO authenticated;
GRANT SELECT, INSERT, UPDATE ON public.vehicle_images TO service_role;
GRANT SELECT (id, vehicle_id, user_id, image_url, image_type, category, "position", caption, is_primary, created_at, updated_at, timeline_event_id, image_context, file_hash, file_name, file_size, taken_at, source, source_url, is_external, mime_type, is_sensitive, sensitive_type, storage_path, safe_preview_url, process_stage, workflow_role, area, part, damage_type, operation, materials, labels, task_id, event_id, angle, perspective, thumbnail_url, medium_url, large_url, optimization_status, optimized_at, variants, spatial_tags, ai_scan_metadata, ai_last_scanned, ai_component_count, ai_avg_confidence, filename, is_approved, approved_by, approved_at, imported_by, verification_status, pending_submission_id, image_category, approval_status, submitted_by, redaction_level, redacted_by, redacted_at, redaction_reason, uploaded_at, analysis_history, context_score, processing_models_used, total_processing_cost, rotation, document_classification, is_document, document_category, manual_priority, display_order, user_tags, ai_processing_status, ai_processing_started_at, ai_processing_completed_at, ai_suggestions, organization_status, organized_at, ai_detected_vehicle, ai_detected_angle, ai_detected_angle_confidence, suggested_vehicle_id, perceptual_hash, dhash, duplicate_of, is_duplicate, documented_by_user_id, photographer_attribution, user_confirmed_vehicle, user_confirmed_vehicle_by, user_confirmed_vehicle_at, auto_suggested_vehicle_id, auto_suggestion_confidence, auto_suggestion_reasons, angle_confidence, yaw_deg, yaw_confidence, angle_source, bbox, doc_flag, doc_confidence, components, vehicle_vin, vehicle_vin_confidence, vehicle_make, vehicle_model, vehicle_year, vehicle_confidence, vehicle_source, stale, last_rerun_at, tags, ai_extractions, ai_extraction_consensus, phash, condition_score, damage_flags, modification_flags, photo_quality_score, vision_analyzed_at, vision_model_version, surface_coord_v, surface_coord_u, camera_pose, vehicle_zone, zone_confidence, yono_queued_at, interior_quality, zone_source, fabrication_stage, stage_confidence, duration_seconds, video_codec, video_resolution, is_video, image_vehicle_match_status, image_medium, apple_ml_labels, vehicle_score, upload_batch_id, work_session_id, merged_from_vehicle_id, vision_gate_status, vision_gate_processed_at, vision_gate_agent_reasoning, vision_gate_attribution_confidence, is_superseded, superseded_by, superseded_at, ai_retry_count, image_identity_id, pixel_width, pixel_height, people_present, view_class, shot_type, frame_read_by, frame_read_run, frame_read_at) ON public.vehicle_images TO anon;
GRANT SELECT ON public.vehicle_images_public TO anon, authenticated;
GRANT ALL ON public.vehicle_images_public TO service_role;
GRANT SELECT ON public.vehicles, public.organization_vehicles, public.organization_contributors TO anon, authenticated;
GRANT ALL ON ALL TABLES IN SCHEMA public TO service_role;
REVOKE ALL ON public.private_row_probes, public.private_row_policy_copies, public.done_checks, public.done_check_runs, public.car_rows_open_on_purpose, public.car_rows_narrowed FROM anon, authenticated;
CREATE OR REPLACE FUNCTION public.car_rows_open(p_tables oid[] DEFAULT NULL::oid[])
 RETURNS TABLE(table_name text, policy_name text, rule text, car_columns text[])
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  WITH car_tables AS MATERIALIZED (
    -- A row names its car in vehicle_id; in a table without one, in the columns that point at vehicles or, where nothing says what they point at, are called
    -- something_vehicle_id. A column that points at another table is about that, whatever it is called.
    SELECT c.oid, c.relname::text AS name, c.relrowsecurity, k.names
      FROM pg_class c
     CROSS JOIN LATERAL (
       SELECT array_agg(x.name ORDER BY x.attnum) FILTER (WHERE x.name = 'vehicle_id' OR NOT x.has_one) AS names
         FROM (SELECT a.attname::text AS name, a.attnum, bool_or(a.attname = 'vehicle_id') OVER () AS has_one
                 FROM pg_attribute a
                 LEFT JOIN LATERAL (SELECT bool_or(f.confrelid = 'public.vehicles'::regclass) AS car FROM pg_constraint f
                                     WHERE f.conrelid = a.attrelid AND f.contype = 'f' AND f.conkey = ARRAY[a.attnum]) f ON true
                WHERE a.attrelid = c.oid AND a.attnum > 0 AND NOT a.attisdropped AND a.atttypid = 'uuid'::regtype
                  AND coalesce(f.car, a.attname ~ '(^|_)vehicle_id$')) x) k
     WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p') AND c.oid <> 'public.vehicles'::regclass
       AND (p_tables IS NULL OR c.oid = ANY (p_tables)) AND k.names IS NOT NULL
  )
  SELECT t.name, p.polname::text, r.rule, t.names
    FROM car_tables t
    JOIN pg_policy p ON p.polrelid = t.oid
   CROSS JOIN LATERAL (SELECT pg_get_expr(p.polqual, p.polrelid) AS rule) r
   WHERE p.polpermissive AND p.polcmd IN ('r', '*')
     AND (p.polroles = '{0}' OR p.polroles && ARRAY(SELECT o.oid FROM pg_roles o WHERE o.rolname IN ('anon', 'authenticated')))
     AND r.rule <> 'false'
     AND NOT EXISTS (SELECT 1 FROM public.car_rows_open_on_purpose x WHERE x.table_name = t.name AND x.policy_name = p.polname)
     -- It reads no other table, does not ask who the reader is (auth.uid()) and calls nothing that could do either. That somebody is signed in does not count: anybody
     -- can sign up. Nor does a look at the row's own car column: without another table or a function that cannot tell one car from another.
     AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.classid = 'pg_policy'::regclass AND d.objid = p.oid
                        AND (d.refclassid = 'pg_class'::regclass AND d.refobjid <> t.oid
                             OR d.refclassid = 'pg_proc'::regclass AND d.refobjid NOT IN (SELECT f FROM unnest(ARRAY[to_regprocedure('auth.role()'), to_regprocedure('auth.jwt()'),
                                  CASE WHEN regexp_replace(r.rule, '(\( ?SELECT auth\.uid\(\) AS uid\)|auth\.uid\(\)) IS NOT NULL', '', 'g') !~ 'auth\.uid\(' THEN to_regprocedure('auth.uid()') END]) f
                                  WHERE f IS NOT NULL)))
     -- a rule on the role alone is the server's own or an administrator's, unless it lets in everybody who is signed in, or everybody
     AND NOT (r.rule ~ 'auth\.(role|jwt)\(' AND r.rule !~ '''(anon|authenticated)''')
  UNION ALL
  SELECT t.name, NULL, 'row security is off', t.names
    FROM car_tables t
   WHERE NOT t.relrowsecurity AND (has_any_column_privilege('anon', t.oid, 'SELECT') OR has_any_column_privilege('authenticated', t.oid, 'SELECT'))
   ORDER BY 1, 2
$function$;
CREATE OR REPLACE FUNCTION public.car_rows_read_by_vehicles(p_commands text)
 RETURNS SETOF oid
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  WITH RECURSIVE reached(oid) AS (
    SELECT d.refobjid FROM pg_policy p
      JOIN pg_depend d ON d.classid = 'pg_policy'::regclass AND d.objid = p.oid AND d.refclassid = 'pg_class'::regclass AND d.refobjid <> p.polrelid
     WHERE p.polrelid = to_regclass('public.vehicles') AND strpos(p_commands, p.polcmd::text) > 0
    UNION
    SELECT d.refobjid FROM reached t
      JOIN pg_class c ON c.oid = t.oid AND c.oid <> to_regclass('public.vehicles')
      JOIN pg_roles o ON o.oid = c.relowner
      JOIN LATERAL (SELECT 'pg_policy'::regclass::oid AS class, p.oid FROM pg_policy p WHERE p.polrelid = c.oid AND p.polcmd IN ('r', '*')
                    UNION ALL
                    -- behind a view the policies go on for its reader, or for an owner who is bound by them; a stored view has read its tables already
                    SELECT 'pg_rewrite'::regclass::oid, w.oid FROM pg_rewrite w
                     WHERE w.ev_class = c.oid AND c.relkind = 'v' AND (c.reloptions::text ~* 'security_invoker=(true|on|yes|1)' OR NOT (o.rolsuper OR o.rolbypassrls))) q ON true
      JOIN pg_depend d ON d.classid = q.class AND d.objid = q.oid AND d.refclassid = 'pg_class'::regclass AND d.refobjid <> c.oid)
  SELECT oid FROM reached
$function$;
CREATE OR REPLACE FUNCTION public.car_rows_follow_the_car(p_tables oid[] DEFAULT NULL::oid[])
 RETURNS integer
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE r record; v_car text; v_reader text; n integer := 0;
BEGIN
  FOR r IN SELECT o.* FROM public.car_rows_open(p_tables) o WHERE o.policy_name IS NOT NULL LOOP
    -- done since: of two open rules on one table, the first one's ALTER POLICY sets off the event trigger, which does the second
    CONTINUE WHEN (SELECT pg_get_expr(p.polqual, p.polrelid) FROM pg_policy p WHERE p.polrelid = format('public.%I', r.table_name)::regclass AND p.polname = r.policy_name) IS DISTINCT FROM r.rule;
    -- a rule that reads vehicles, on a table that the policies of vehicles read, would close a loop and stop every read of vehicles
    IF format('public.%I', r.table_name)::regclass::oid IN (SELECT public.car_rows_read_by_vehicles('rawd*')) THEN
      RAISE EXCEPTION 'car_rows_follow_the_car: the policies of vehicles read public.% themselves, so its rule cannot read vehicles', r.table_name;
    END IF;
    SELECT string_agg(format('(%1$I IS NULL OR EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = %2$I.%1$I))', c, r.table_name), ' AND ')
      INTO v_car FROM unnest(r.car_columns) c;
    -- whose row it is comes first: it is known without a lookup
    SELECT string_agg(format('%I = (SELECT auth.uid()) OR ', a.attname), '' ORDER BY a.attnum) INTO v_reader
      FROM pg_constraint f JOIN pg_attribute a ON a.attrelid = f.conrelid AND a.attnum = f.conkey[1]
     WHERE f.conrelid = format('public.%I', r.table_name)::regclass AND f.contype = 'f' AND cardinality(f.conkey) = 1
       AND f.confrelid IN (to_regclass('auth.users'), to_regclass('public.profiles'));
    IF v_reader IS NOT NULL THEN v_car := '(' || v_reader || '(' || v_car || '))'; END IF;
    EXECUTE format('ALTER POLICY %I ON public.%I USING (%s)', r.policy_name, r.table_name, CASE r.rule WHEN 'true' THEN '' ELSE '(' || r.rule || ') AND ' END || v_car);
    INSERT INTO public.car_rows_narrowed (table_name, policy_name, was, became)
    SELECT r.table_name, r.policy_name, r.rule, pg_get_expr(p.polqual, p.polrelid) FROM pg_policy p
     WHERE p.polrelid = format('public.%I', r.table_name)::regclass AND p.polname = r.policy_name;
    n := n + 1;
  END LOOP;
  RETURN n;
END $function$;
CREATE OR REPLACE FUNCTION public.car_rows_follow_the_car_on_ddl()
 RETURNS event_trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE v_vehicles oid := to_regclass('public.vehicles'); v_tables oid[]; v_reached oid[]; n integer;
BEGIN
  IF v_vehicles IS NULL THEN RETURN; END IF;  -- being renamed or replaced
  SELECT array_agg(DISTINCT CASE WHEN d.classid = 'pg_policy'::regclass THEN (SELECT p.polrelid FROM pg_policy p WHERE p.oid = d.objid) ELSE d.objid END)
    INTO v_tables FROM pg_event_trigger_ddl_commands() d WHERE d.classid IN ('pg_policy'::regclass, 'pg_class'::regclass);
  IF v_tables IS NULL THEN RETURN; END IF;
  BEGIN
    n := public.car_rows_follow_the_car(v_tables);
    IF n > 0 THEN
      RAISE NOTICE 'car_rows_follow_the_car: % read rule(s) on % now give the rows of cars the reader may open (car_rows_narrowed has the rule before). One that has to stay open takes its row in car_rows_open_on_purpose first.',
        n, (SELECT string_agg(t::regclass::text, ', ') FROM unnest(v_tables) t);
    END IF;
  EXCEPTION WHEN OTHERS THEN
    -- never in the way of somebody else's change: private_row_exposure_watch() fails on what is left
    RAISE WARNING 'car_rows_follow_the_car: % left as it is (%)', (SELECT string_agg(t::regclass::text, ', ') FROM unnest(v_tables) t), SQLERRM;
  END;
  -- One thing it does refuse. The rules of so many tables read vehicles that a read rule of vehicles which reads one of them closes a loop, and Postgres then refuses
  -- every read of vehicles, at the first visitor and not when the rule is written. Only the command that has a hand in it: work on other tables goes on.
  v_reached := ARRAY(SELECT public.car_rows_read_by_vehicles('r*'));
  IF v_vehicles = ANY (v_reached) AND v_tables && v_reached THEN
    RAISE EXCEPTION 'this rule would stop every read of vehicles: a read rule of vehicles reads a table whose own read rule reads vehicles'
      USING ERRCODE = 'invalid_object_definition', HINT = 'Ask through a SECURITY DEFINER function instead, as vehicles_private_select does with vehicle_user_has_access().';
  END IF;
END $function$;
CREATE OR REPLACE FUNCTION public.view_write_guard()
 RETURNS event_trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_views oid[];
  v_holes text;
BEGIN
  IF tg_tag = 'GRANT' THEN
    -- A GRANT names no object here. One on tables or views reads every view in public; others read none.
    IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_event_trigger_ddl_commands() d WHERE d.object_type = 'TABLE') THEN
      RETURN;
    END IF;
    SELECT pg_catalog.array_agg(c.oid) INTO v_views
      FROM pg_catalog.pg_class c
     WHERE c.relnamespace = 'public'::pg_catalog.regnamespace AND c.relkind = 'v';
  ELSE
    -- A rule is reported as itself; the view it belongs to is what changed. CREATE OR REPLACE reports a view twice.
    SELECT pg_catalog.array_agg(DISTINCT CASE WHEN d.classid = 'pg_catalog.pg_rewrite'::pg_catalog.regclass
                                              THEN (SELECT r.ev_class FROM pg_catalog.pg_rewrite r WHERE r.oid = d.objid)
                                              ELSE d.objid END)
      INTO v_views
      FROM pg_catalog.pg_event_trigger_ddl_commands() d
     WHERE d.classid IN ('pg_catalog.pg_class'::pg_catalog.regclass, 'pg_catalog.pg_rewrite'::pg_catalog.regclass);
  END IF;
  IF v_views IS NULL THEN
    RETURN;
  END IF;

  SELECT pg_catalog.string_agg(pg_catalog.format('public.%I', c.relname), ', ' ORDER BY c.relname)
    INTO v_holes
    FROM pg_catalog.unnest(v_views) t(oid)
    JOIN pg_catalog.pg_class c ON c.oid = t.oid
    JOIN pg_catalog.pg_roles o ON o.oid = c.relowner
   WHERE c.relnamespace = 'public'::pg_catalog.regnamespace
     AND c.relkind = 'v'
     AND c.relname <> 'geometry_columns'
     AND o.rolbypassrls
     AND NOT COALESCE((SELECT x.option_value::boolean FROM pg_catalog.pg_options_to_table(c.reloptions) x
                        WHERE x.option_name = 'security_invoker'), false)
     AND (pg_catalog.pg_relation_is_updatable(c.oid, false) & 28) > 0
     AND EXISTS (SELECT 1 FROM pg_catalog.unnest(ARRAY['anon', 'authenticated']) r(role)
                  WHERE pg_catalog.has_any_column_privilege(r.role, c.oid, 'INSERT')
                     OR pg_catalog.has_any_column_privilege(r.role, c.oid, 'UPDATE')
                     OR pg_catalog.has_table_privilege(r.role, c.oid, 'DELETE')
                     OR pg_catalog.has_table_privilege(r.role, c.oid, 'TRUNCATE'));

  IF v_holes IS NOT NULL THEN
    RAISE EXCEPTION 'view_write_guard: % leaves % writable by anon or authenticated while it runs as its owner, so a write through it skips row-level security', tg_tag, v_holes
      USING HINT = 'Create or replace the view WITH (security_invoker = true), or revoke INSERT, UPDATE, DELETE, TRUNCATE on it from anon and authenticated. supabase/migrations/20261014214500_view_write_guard.sql has the cases.';
  END IF;
END
$function$;
INSERT INTO public.car_rows_open_on_purpose VALUES ('organization_vehicles', 'organization_vehicles_read_public', 'its column says whether the car is public');
COMMENT ON VIEW public.vehicle_images_public IS 'vehicle_images without precise location, EXIF and device columns, read under the caller''s row policies and column grants. What signed-out visitors read; carries vehicle_image_gallery_eligible.';
INSERT INTO public.private_row_policy_copies (reader, relation, policy_filter, recorded_hash, note, owner_lane)
SELECT x.reader, 'vehicle_images', x.filter, h.policy_hash, 'restates the read rules of the photo table', 'fixture'
  FROM (VALUES ('vehicle_image_scan_metadata(uuid)', $$p.cmd IN ('SELECT', 'ALL')$$), ('vehicle_card_images(uuid[])', $$p.policyname = 'Organization members can view org vehicle images'$$)) x (reader, filter),
       LATERAL public.private_row_policy_hash('vehicle_images', x.filter) h;

-- The harness of a car as production holds it, read on 2026-12-31: tables with their keys, checks and indexes, the folds, the triggers and the check views.
-- No rows. Used by test_harness_boxes_by_unit.sql and test_agent_chat_changes.sql, which need the exact bodies and constraints a change meets there.
-- The tables around it (people, cars, papers, photos) are cut down to the columns the harness and its readers name.
SET client_min_messages = warning;
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
CREATE SCHEMA auth; CREATE SCHEMA extensions;
CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA extensions; CREATE EXTENSION IF NOT EXISTS "uuid-ossp" WITH SCHEMA extensions;
CREATE TABLE auth.users (id uuid PRIMARY KEY, email text);
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('test.auth_uid', true), '')::uuid $$;
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS $$ SELECT coalesce(nullif(current_setting('test.auth_role', true), ''), current_user::text) $$;
GRANT USAGE ON SCHEMA public, auth TO anon, authenticated, service_role;
-- New functions and tables in public are open to everyone by default here, as they are live.
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated, service_role;
-- A test must not promise more than production does:
--   guardrail-allow(center-key-fk): vehicles.merged_into_vehicle_id: production has no key here either
--   guardrail-allow(center-key-fk): vehicle_observations.merged_from_vehicle_id: production has no key here either
--   guardrail-allow(center-key-fk): receipts.vehicle_id: production has no key here either
--   guardrail-allow(center-key-fk): model_fold_signal.vehicle_id: production has no key here either
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, is_public boolean, user_id uuid, owner_id uuid, deleted_at timestamptz, merged_into_vehicle_id uuid, status text, year int, make text, model text, trim text, vin text);
CREATE TABLE public.vehicle_images (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id) ON DELETE RESTRICT, user_id uuid);
CREATE TABLE public.vehicle_documents (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id) ON DELETE CASCADE);
CREATE TABLE public.receipts (id uuid PRIMARY KEY, vehicle_id uuid);
CREATE TABLE public.done_checks (key text PRIMARY KEY, expectation text, count_sql text, stall_days int, said_done_in text, added_at timestamptz DEFAULT now());
CREATE TABLE public.assistant_platforms (key text PRIMARY KEY, name text NOT NULL);
INSERT INTO public.assistant_platforms VALUES ('claude', 'Claude'), ('chatgpt', 'ChatGPT');
CREATE TABLE public.session_topic (id uuid PRIMARY KEY);
CREATE FUNCTION public.vehicle_user_has_access(p_vehicle_id uuid, p_user_id uuid) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = p_vehicle_id AND v.user_id = p_user_id) $$;
CREATE FUNCTION public.vehicle_merge_terminal(p_vehicle_id uuid) RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT p_vehicle_id $$;
SET search_path = public, extensions;


CREATE TABLE public.vehicle_custom_circuits (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "overlay_id" uuid NOT NULL,
  "circuit_code" text NOT NULL,
  "circuit_name" text NOT NULL,
  "system_category" text NOT NULL,
  "wire_color" text,
  "wire_gauge_awg" integer,
  "wire_type" text,
  "is_shielded" boolean DEFAULT false,
  "from_component" text NOT NULL,
  "from_connector" text,
  "from_pin" text,
  "from_location_zone" text,
  "to_component" text NOT NULL,
  "to_connector" text,
  "to_pin" text,
  "to_location_zone" text,
  "fuse_type" text,
  "fuse_rating_amps" numeric,
  "measured_length_ft" numeric,
  "routing_description" text,
  "notes" text,
  "created_at" timestamp with time zone DEFAULT now(),
  "build_state" text DEFAULT 'uncut'::text NOT NULL,
  "derivation_version" text,
  "planned_length_ft" numeric,
  "from_endpoint_id" uuid,
  "to_endpoint_id" uuid,
  "from_cavity" text,
  "to_cavity" text,
  "design_status" text DEFAULT 'concept'::text NOT NULL,
  "harness_section" text,
  "source" text,
  "method" text,
  "observed_at" timestamp with time zone,
  "trust" text,
  "confidence_score" numeric,
  "is_superseded" boolean DEFAULT false NOT NULL,
  "superseded_by" uuid,
  "checks" jsonb,
  "checks_version" text,
  "checked_at" timestamp with time zone,
  "planned_length_kind" text,
  "planned_length_basis" text
);
CREATE TABLE public.wire_termination_specs (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "vehicle_id" uuid NOT NULL,
  "wire_number" integer,
  "endpoint_side" text NOT NULL,
  "connector_housing_pn" text,
  "connector_housing_catalog_id" uuid,
  "connector_family" text,
  "connector_pin_count" integer,
  "terminal_contact_pn" text,
  "terminal_contact_catalog_id" uuid,
  "contact_gender" text,
  "pin_seal_pn" text,
  "pin_seal_catalog_id" uuid,
  "wedge_lock_pn" text,
  "wedge_lock_catalog_id" uuid,
  "crimp_tool_pn" text,
  "crimp_tool_catalog_id" uuid,
  "heat_shrink_pn" text,
  "heat_shrink_size" text,
  "heat_shrink_catalog_id" uuid,
  "label_text" text,
  "label_pn" text,
  "label_catalog_id" uuid,
  "boot_pn" text,
  "boot_catalog_id" uuid,
  "loom_type" text,
  "ready_to_terminate" boolean GENERATED ALWAYS AS (((connector_housing_pn IS NOT NULL) AND (terminal_contact_pn IS NOT NULL))) STORED,
  "in_stock" boolean DEFAULT false,
  "qty_on_hand" integer DEFAULT 0,
  "qty_needed" integer DEFAULT 1,
  "notes" text,
  "created_at" timestamp with time zone DEFAULT now(),
  "updated_at" timestamp with time zone DEFAULT now(),
  "circuit_id" uuid,
  "endpoint_id" uuid,
  "wire_code" text,
  "cavity" text,
  "source" text,
  "method" text,
  "observed_at" timestamp with time zone,
  "trust" text,
  "confidence_score" numeric,
  "is_superseded" boolean DEFAULT false NOT NULL,
  "superseded_by" uuid,
  "cavity_layout_id" uuid
);
CREATE TABLE public.harness_endpoints (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "design_id" uuid NOT NULL,
  "section_id" uuid,
  "name" text NOT NULL,
  "endpoint_type" text NOT NULL,
  "system_category" text,
  "amperage_draw" numeric,
  "peak_amperage" numeric,
  "voltage" numeric DEFAULT 12,
  "wattage" numeric,
  "is_switched" boolean DEFAULT true,
  "duty_cycle" numeric,
  "connector_type" text,
  "pin_count" integer,
  "estimated_length_ft" numeric,
  "location_zone" text,
  "canvas_x" numeric DEFAULT 0 NOT NULL,
  "canvas_y" numeric DEFAULT 0 NOT NULL,
  "catalog_part_id" uuid,
  "part_number" text,
  "is_required" boolean DEFAULT true,
  "is_ai_suggested" boolean DEFAULT false,
  "notes" text,
  "created_at" timestamp with time zone DEFAULT now(),
  "updated_at" timestamp with time zone DEFAULT now(),
  "code" text,
  "manifest_device_id" uuid,
  "family" text,
  "harness_section" text,
  "design_status" text DEFAULT 'concept'::text NOT NULL,
  "work_status" text DEFAULT 'open'::text NOT NULL,
  "assignee" text,
  "pos_x_m" numeric,
  "pos_y_m" numeric,
  "pos_z_m" numeric,
  "pos_source" text,
  "source" text,
  "method" text,
  "observed_at" timestamp with time zone,
  "trust" text,
  "confidence_score" numeric,
  "is_superseded" boolean DEFAULT false NOT NULL,
  "superseded_by" uuid,
  "checks" jsonb,
  "checks_version" text,
  "checked_at" timestamp with time zone,
  "mates_with_endpoint_id" uuid,
  "node_kind" text,
  "node_kind_basis" text,
  "topology_node_id" uuid,
  "device_vehicle_id" uuid
);
CREATE TABLE public.wiring_decisions (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "vehicle_id" uuid NOT NULL,
  "slug" text NOT NULL,
  "decided_on" date,
  "subject" text,
  "chosen" text,
  "change_type" text,
  "scope" text,
  "status" text,
  "source" text DEFAULT 'v1_file_substrate'::text NOT NULL,
  "supersedes" text[] DEFAULT '{}'::text[],
  "receipt_path" text NOT NULL,
  "created_at" timestamp with time zone DEFAULT now(),
  "decision_kind" text,
  "work_status" text DEFAULT 'open'::text NOT NULL,
  "assignee" text,
  "method" text,
  "observed_at" timestamp with time zone,
  "trust" text,
  "confidence_score" numeric,
  "is_superseded" boolean DEFAULT false NOT NULL,
  "superseded_by" uuid,
  "recommended_alternative_id" uuid,
  "chosen_alternative_id" uuid
);
CREATE TABLE public.wiring_decision_alternatives (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "decision_id" uuid NOT NULL,
  "key" text NOT NULL,
  "label" text NOT NULL,
  "zone" text,
  "pos_x_m" numeric,
  "pos_y_m" numeric,
  "pos_z_m" numeric,
  "total_length_ft" numeric,
  "wires_through_61pin" integer,
  "cavities_61pin" integer,
  "crossings" integer,
  "heat_ok" boolean,
  "splash_ok" boolean,
  "score" numeric,
  "rank" integer,
  "computed_by" text,
  "computed_at" timestamp with time zone,
  "derivation_version" text,
  "notes" text,
  "source" text,
  "method" text,
  "observed_at" timestamp with time zone,
  "trust" text,
  "confidence_score" numeric,
  "is_superseded" boolean DEFAULT false NOT NULL,
  "superseded_by" uuid,
  "created_at" timestamp with time zone DEFAULT now() NOT NULL
);
CREATE TABLE public.wiring_decision_links (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "decision_id" uuid NOT NULL,
  "relation" text NOT NULL,
  "other_decision_id" uuid,
  "endpoint_id" uuid,
  "note" text,
  "source" text,
  "trust" text,
  "created_at" timestamp with time zone DEFAULT now() NOT NULL,
  "segment_id" uuid,
  "termination_id" uuid
);
CREATE TABLE public.harness_topology_nodes (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "vehicle_id" uuid NOT NULL,
  "node_code" text NOT NULL,
  "kind" text NOT NULL,
  "pos_x_m" numeric,
  "pos_y_m" numeric,
  "pos_z_m" numeric,
  "pos_source" text,
  "source" text NOT NULL,
  "method" text NOT NULL,
  "observed_at" timestamp with time zone NOT NULL,
  "trust" text NOT NULL,
  "is_superseded" boolean DEFAULT false NOT NULL,
  "superseded_by" uuid,
  "created_at" timestamp with time zone DEFAULT now() NOT NULL
);
CREATE TABLE public.vehicle_harness_landmarks (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "vehicle_id" uuid NOT NULL,
  "landmark_code" text NOT NULL,
  "description" text,
  "distance_in" numeric NOT NULL,
  "method" text NOT NULL,
  "derived_on" date,
  "derived_by" text,
  "source_file" text,
  "assumptions" text,
  "superseded_by" uuid,
  "notes" text,
  "created_at" timestamp with time zone DEFAULT now(),
  "from_node_id" uuid,
  "to_node_id" uuid,
  "is_superseded" boolean DEFAULT false NOT NULL,
  "polyline_m" jsonb
);
CREATE TABLE public.pdm_units (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "vehicle_id" uuid NOT NULL,
  "unit_name" text NOT NULL,
  "model" text NOT NULL,
  "channel_count" integer NOT NULL,
  "rated_amps" numeric,
  "cost_usd" numeric,
  "pos_x_m" numeric,
  "pos_y_m" numeric,
  "pos_z_m" numeric,
  "notes" text,
  "created_at" timestamp with time zone DEFAULT now(),
  "updated_at" timestamp with time zone DEFAULT now()
);
CREATE TABLE public.pdm_channels (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "pdm_unit_id" uuid NOT NULL,
  "channel_number" integer NOT NULL,
  "channel_group_name" text,
  "fuse_rating_amps" numeric,
  "trigger_logic" text,
  "notes" text,
  "created_at" timestamp with time zone DEFAULT now(),
  "updated_at" timestamp with time zone DEFAULT now(),
  "max_current_setting_a" numeric,
  "load_a" numeric,
  "setting_status" text,
  "setting_basis" text,
  "setting_loads" text[],
  "setting_source" text,
  "setting_observed_at" timestamp with time zone
);
CREATE TABLE public.vehicle_build_manifest (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "vehicle_id" uuid NOT NULL,
  "device_name" text NOT NULL,
  "device_category" text NOT NULL,
  "manufacturer" text,
  "model_number" text,
  "part_number" text,
  "catalog_part_id" uuid,
  "supplier" text,
  "price" numeric,
  "price_source" text,
  "purchased" boolean,
  "invoice_ref" text,
  "pin_count" integer,
  "endpoint_description" text,
  "power_draw_amps" numeric,
  "signal_type" text,
  "requires_shielding" boolean DEFAULT false,
  "connector_type" text,
  "wire_gauge_recommended" integer,
  "location_zone" text,
  "install_guide_url" text,
  "wiring_diagram_url" text,
  "datasheet_url" text,
  "device_pin_map_id" uuid,
  "pct_complete" integer DEFAULT 0,
  "missing_fields" text[],
  "status" text DEFAULT 'identified'::text,
  "notes" text,
  "created_at" timestamp with time zone DEFAULT now(),
  "updated_at" timestamp with time zone DEFAULT now(),
  "sourcing_difficulty" text,
  "lead_time_days" integer,
  "supplier_contact" text,
  "supplier_type" text,
  "layer" text,
  "pos_x_pct" numeric,
  "pos_y_pct" numeric,
  "pdm_controlled" boolean DEFAULT true,
  "pdm_channel_group" text,
  "product_image_url" text,
  "wire_status" text DEFAULT 'not_started'::text,
  "integration_decision" text,
  "open_questions" text,
  "evidence_level" text DEFAULT 'assumed'::text,
  "evidence_sources" jsonb DEFAULT '[]'::jsonb,
  "harness_relevant" boolean,
  "quoted_cost" numeric,
  "actual_cost" numeric,
  "cost_source" text,
  "device_category_v2" text,
  "device_family_v2" text,
  "location_zone_v2" text,
  "taxonomy_v2_notes" text,
  "tier" text DEFAULT 'undecided'::text,
  "pos_x_m" numeric,
  "pos_y_m" numeric,
  "pos_z_m" numeric,
  "pos_source" text,
  "weight_lbs" numeric,
  "length_in" numeric,
  "width_in" numeric,
  "height_in" numeric,
  "truck_runs_without_this" boolean,
  "pdm_channel_id" uuid,
  "interface_id" uuid,
  "lifecycle_state" text,
  "subsystem" text,
  "purchase_review_observation_id" uuid
);
CREATE TABLE public.wiring_design_issues (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "vehicle_id" uuid NOT NULL,
  "severity" text NOT NULL,
  "category" text NOT NULL,
  "device_name" text,
  "description" text NOT NULL,
  "source_document" text,
  "resolution" text,
  "resolved" boolean DEFAULT false,
  "created_at" timestamp with time zone DEFAULT now()
);
CREATE TABLE public.catalog_parts (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "catalog_id" uuid,
  "page_id" uuid,
  "diagram_id" uuid,
  "part_number" text NOT NULL,
  "name" text NOT NULL,
  "description" text,
  "price_current" numeric,
  "currency" text DEFAULT 'USD'::text,
  "application_data" jsonb,
  "name_embedding" text,
  "created_at" timestamp with time zone DEFAULT now(),
  "updated_at" timestamp with time zone DEFAULT now(),
  "product_image_url" text,
  "category" text,
  "subcategory" text,
  "manufacturer" text DEFAULT 'LMC'::text,
  "condition" text,
  "fits_models" text[],
  "year_start" integer,
  "year_end" integer,
  "in_stock" boolean DEFAULT true,
  "supplier_url" text,
  "weight_lbs" numeric,
  "dimensions" jsonb,
  "installation_difficulty" text,
  "related_parts" text[]
);
CREATE TABLE public.device_pin_maps (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "device_family" text NOT NULL,
  "device_model" text NOT NULL,
  "firmware_version" text,
  "connector_name" text NOT NULL,
  "connector_type" text NOT NULL,
  "pin_count" integer NOT NULL,
  "pin_number" text NOT NULL,
  "pin_function" text NOT NULL,
  "signal_type" text,
  "max_current_amps" numeric,
  "default_wire_color" text,
  "default_wire_gauge_awg" integer,
  "requires_shielding" boolean DEFAULT false,
  "requires_twisted_pair" boolean DEFAULT false,
  "typical_connection" text,
  "notes" text,
  "source_document" text,
  "created_at" timestamp with time zone DEFAULT now(),
  "connected_to_device" text,
  "connected_to_pin" text,
  "wire_color" text,
  "wire_gauge_awg" integer,
  "wire_length_ft" numeric,
  "circuit_code" text,
  "connection_status" text DEFAULT 'unmapped'::text,
  "signal_type_v2" text,
  "taxonomy_v2_notes" text
);
CREATE TABLE public.harness_splices (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "vehicle_id" uuid NOT NULL,
  "splice_code" text NOT NULL,
  "placement" text NOT NULL,
  "at_label" text NOT NULL,
  "endpoint_id" uuid,
  "cavity" text,
  "part_number" text,
  "part_id" uuid,
  "design_equiv_awg" numeric[],
  "fingerprint" text NOT NULL,
  "source" text NOT NULL,
  "observed_at" timestamp with time zone DEFAULT now() NOT NULL,
  "is_superseded" boolean DEFAULT false NOT NULL,
  "superseded_by" uuid,
  "created_at" timestamp with time zone DEFAULT now() NOT NULL
);
CREATE TABLE public.harness_splice_members (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "splice_id" uuid NOT NULL,
  "ordinal" integer NOT NULL,
  "member_label" text NOT NULL,
  "circuit_id" uuid,
  "side" smallint,
  "created_at" timestamp with time zone DEFAULT now() NOT NULL
);
CREATE TABLE public.harness_segments (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "vehicle_id" uuid NOT NULL,
  "net_id" uuid NOT NULL,
  "from_termination_id" uuid,
  "to_termination_id" uuid,
  "wire_part_id" uuid,
  "gauge_awg" integer,
  "colour" text,
  "planned_length_ft" numeric,
  "planned_length_method" text,
  "measured_length_ft" numeric,
  "measured_at" timestamp with time zone,
  "build_state" text DEFAULT 'uncut'::text NOT NULL,
  "source" text NOT NULL,
  "method" text NOT NULL,
  "observed_at" timestamp with time zone NOT NULL,
  "trust" text NOT NULL,
  "is_superseded" boolean DEFAULT false NOT NULL,
  "superseded_by" uuid,
  "created_at" timestamp with time zone DEFAULT now() NOT NULL,
  "vehicle_custom_circuit_id" uuid,
  "design_status" text DEFAULT 'decided'::text NOT NULL,
  "design_note" text
);
CREATE TABLE public.harness_nets (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "vehicle_id" uuid NOT NULL,
  "net_code" text NOT NULL,
  "signal_id" uuid,
  "function" text,
  "nominal_current_a" numeric,
  "peak_current_a" numeric,
  "duty" text,
  "protection_pdm_channel_id" uuid,
  "protection_fuse_part_id" uuid,
  "protection_setting_a" numeric,
  "source" text NOT NULL,
  "method" text NOT NULL,
  "observed_at" timestamp with time zone NOT NULL,
  "trust" text NOT NULL,
  "is_superseded" boolean DEFAULT false NOT NULL,
  "superseded_by" uuid,
  "created_at" timestamp with time zone DEFAULT now() NOT NULL,
  "protection_pdm_channel_ids" uuid[]
);
CREATE TABLE public.harness_signals (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "vehicle_id" uuid NOT NULL,
  "signal_key" text NOT NULL,
  "name" text NOT NULL,
  "signal_type" text,
  "source" text NOT NULL,
  "method" text NOT NULL,
  "observed_at" timestamp with time zone NOT NULL,
  "trust" text NOT NULL,
  "is_superseded" boolean DEFAULT false NOT NULL,
  "superseded_by" uuid,
  "created_at" timestamp with time zone DEFAULT now() NOT NULL
);
CREATE TABLE public.harness_evidence (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "vehicle_id" uuid NOT NULL,
  "observation_id" uuid NOT NULL,
  "row_kind" text NOT NULL,
  "row_id" uuid NOT NULL,
  "field" text,
  "relation" text NOT NULL,
  "created_at" timestamp with time zone DEFAULT now() NOT NULL
);
CREATE TABLE public.harness_routings (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "segment_id" uuid NOT NULL,
  "landmark_id" uuid NOT NULL,
  "seq" integer NOT NULL,
  "source" text NOT NULL,
  "observed_at" timestamp with time zone NOT NULL,
  "trust" text NOT NULL,
  "is_superseded" boolean DEFAULT false NOT NULL,
  "superseded_by" uuid,
  "created_at" timestamp with time zone DEFAULT now() NOT NULL
);
CREATE TABLE public.harness_designs (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "vehicle_id" uuid,
  "build_id" uuid,
  "user_id" uuid NOT NULL,
  "name" text DEFAULT 'Untitled Harness'::text NOT NULL,
  "description" text,
  "vehicle_type" text,
  "engine_type" text,
  "ecu_platform" text,
  "pdm_platform" text,
  "template_id" uuid,
  "canvas_state" jsonb DEFAULT '{"nodes": [], "viewport": {"x": 0, "y": 0, "zoom": 1}}'::jsonb,
  "total_endpoints" integer DEFAULT 0,
  "total_connections" integer DEFAULT 0,
  "total_amperage" numeric DEFAULT 0,
  "recommended_alternator_amps" integer,
  "recommended_battery_ah" integer,
  "completeness_score" numeric DEFAULT 0,
  "missing_systems" text[] DEFAULT '{}'::text[],
  "status" text DEFAULT 'draft'::text,
  "created_at" timestamp with time zone DEFAULT now(),
  "updated_at" timestamp with time zone DEFAULT now()
);
CREATE TABLE public.vehicle_wiring_overlays (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "vehicle_id" uuid NOT NULL,
  "factory_generation" text NOT NULL,
  "wiring_tier" text,
  "status" text DEFAULT 'planning'::text NOT NULL,
  "applied_upgrade_ids" uuid[] DEFAULT '{}'::uuid[],
  "total_circuits" integer,
  "total_wire_length_ft" numeric,
  "estimated_cost_min" numeric,
  "estimated_cost_max" numeric,
  "estimated_hours" numeric,
  "notes" text,
  "created_at" timestamp with time zone DEFAULT now(),
  "updated_at" timestamp with time zone DEFAULT now(),
  "compute_stale_at" timestamp with time zone,
  "last_compute_at" timestamp with time zone
);
CREATE TABLE public.connector_cavity_layouts (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "connector_model" text NOT NULL,
  "cavity_id" text NOT NULL,
  "row_index" integer,
  "col_index" integer,
  "ring_index" integer,
  "position_index" integer,
  "x_offset_mm" numeric,
  "y_offset_mm" numeric,
  "contact_size" text,
  "max_current_amps" numeric,
  "wire_gauge_range" text,
  "housing_part_id" uuid,
  "source" text,
  "method" text
);
CREATE TABLE public.harness_build_events (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "vehicle_id" uuid NOT NULL,
  "circuit_id" uuid NOT NULL,
  "from_state" text NOT NULL,
  "to_state" text NOT NULL,
  "actor_user_id" uuid,
  "actor_role" text NOT NULL,
  "observed_at" timestamp with time zone DEFAULT now() NOT NULL
);
ALTER TABLE public.catalog_parts ADD CONSTRAINT "catalog_parts_pkey" PRIMARY KEY (id);
ALTER TABLE public.connector_cavity_layouts ADD CONSTRAINT "connector_cavity_layouts_pkey" PRIMARY KEY (id);
ALTER TABLE public.device_pin_maps ADD CONSTRAINT "device_pin_maps_pkey" PRIMARY KEY (id);
ALTER TABLE public.harness_build_events ADD CONSTRAINT "harness_build_events_pkey" PRIMARY KEY (id);
ALTER TABLE public.harness_designs ADD CONSTRAINT "harness_designs_pkey" PRIMARY KEY (id);
ALTER TABLE public.harness_endpoints ADD CONSTRAINT "harness_endpoints_pkey" PRIMARY KEY (id);
ALTER TABLE public.harness_evidence ADD CONSTRAINT "harness_evidence_pkey" PRIMARY KEY (id);
ALTER TABLE public.harness_nets ADD CONSTRAINT "harness_nets_pkey" PRIMARY KEY (id);
ALTER TABLE public.harness_routings ADD CONSTRAINT "harness_routings_pkey" PRIMARY KEY (id);
ALTER TABLE public.harness_segments ADD CONSTRAINT "harness_segments_pkey" PRIMARY KEY (id);
ALTER TABLE public.harness_signals ADD CONSTRAINT "harness_signals_pkey" PRIMARY KEY (id);
ALTER TABLE public.harness_splice_members ADD CONSTRAINT "harness_splice_members_pkey" PRIMARY KEY (id);
ALTER TABLE public.harness_splices ADD CONSTRAINT "harness_splices_pkey" PRIMARY KEY (id);
ALTER TABLE public.harness_topology_nodes ADD CONSTRAINT "harness_topology_nodes_pkey" PRIMARY KEY (id);
ALTER TABLE public.pdm_channels ADD CONSTRAINT "pdm_channels_pkey" PRIMARY KEY (id);
ALTER TABLE public.pdm_units ADD CONSTRAINT "pdm_units_pkey" PRIMARY KEY (id);
ALTER TABLE public.vehicle_build_manifest ADD CONSTRAINT "vehicle_build_manifest_pkey" PRIMARY KEY (id);
ALTER TABLE public.vehicle_custom_circuits ADD CONSTRAINT "vehicle_custom_circuits_pkey" PRIMARY KEY (id);
ALTER TABLE public.vehicle_harness_landmarks ADD CONSTRAINT "vehicle_harness_landmarks_pkey" PRIMARY KEY (id);
ALTER TABLE public.vehicle_wiring_overlays ADD CONSTRAINT "vehicle_wiring_overlays_pkey" PRIMARY KEY (id);
ALTER TABLE public.wire_termination_specs ADD CONSTRAINT "wire_termination_specs_pkey" PRIMARY KEY (id);
ALTER TABLE public.wiring_decision_alternatives ADD CONSTRAINT "wiring_decision_alternatives_pkey" PRIMARY KEY (id);
ALTER TABLE public.wiring_decision_links ADD CONSTRAINT "wiring_decision_links_pkey" PRIMARY KEY (id);
ALTER TABLE public.wiring_decisions ADD CONSTRAINT "wiring_decisions_pkey" PRIMARY KEY (id);
ALTER TABLE public.wiring_design_issues ADD CONSTRAINT "wiring_design_issues_pkey" PRIMARY KEY (id);
ALTER TABLE public.connector_cavity_layouts ADD CONSTRAINT "connector_cavity_layouts_connector_model_cavity_id_key" UNIQUE (connector_model, cavity_id);
ALTER TABLE public.harness_designs ADD CONSTRAINT "harness_designs_id_vehicle_key" UNIQUE (id, vehicle_id);
ALTER TABLE public.harness_splice_members ADD CONSTRAINT "harness_splice_members_splice_id_ordinal_key" UNIQUE (splice_id, ordinal);
ALTER TABLE public.pdm_channels ADD CONSTRAINT "pdm_channels_pdm_unit_id_channel_number_key" UNIQUE (pdm_unit_id, channel_number);
ALTER TABLE public.pdm_units ADD CONSTRAINT "pdm_units_vehicle_id_unit_name_key" UNIQUE (vehicle_id, unit_name);
ALTER TABLE public.vehicle_build_manifest ADD CONSTRAINT "vehicle_build_manifest_id_vehicle_key" UNIQUE (id, vehicle_id);
ALTER TABLE public.vehicle_harness_landmarks ADD CONSTRAINT "vehicle_harness_landmarks_vehicle_id_landmark_code_method_key" UNIQUE (vehicle_id, landmark_code, method);
ALTER TABLE public.vehicle_wiring_overlays ADD CONSTRAINT "vehicle_wiring_overlays_vehicle_id_key" UNIQUE (vehicle_id);
ALTER TABLE public.wire_termination_specs ADD CONSTRAINT "wire_termination_specs_vehicle_id_wire_number_endpoint_side_key" UNIQUE (vehicle_id, wire_number, endpoint_side);
ALTER TABLE public.wiring_decisions ADD CONSTRAINT "wiring_decisions_slug_key" UNIQUE (slug);
ALTER TABLE public.harness_build_events ADD CONSTRAINT "harness_build_events_check" CHECK ((from_state <> to_state));
ALTER TABLE public.harness_build_events ADD CONSTRAINT "harness_build_events_to_state_check" CHECK ((to_state = ANY (ARRAY['uncut'::text, 'cut'::text, 'terminated_a'::text, 'terminated_b'::text, 'routed'::text, 'verified'::text])));
ALTER TABLE public.harness_designs ADD CONSTRAINT "harness_designs_status_check" CHECK ((status = ANY (ARRAY['draft'::text, 'in_progress'::text, 'review'::text, 'finalized'::text, 'ordered'::text])));
ALTER TABLE public.harness_endpoints ADD CONSTRAINT "harness_endpoints_assignee_check" CHECK ((assignee ~ '^(owner|dave|agent:[a-z0-9_.-]+)$'::text));
ALTER TABLE public.harness_endpoints ADD CONSTRAINT "harness_endpoints_confidence_score_check" CHECK (((confidence_score >= (0)::numeric) AND (confidence_score <= (1)::numeric)));
ALTER TABLE public.harness_endpoints ADD CONSTRAINT "harness_endpoints_design_status_check" CHECK ((design_status = ANY (ARRAY['concept'::text, 'decided'::text])));
ALTER TABLE public.harness_endpoints ADD CONSTRAINT "harness_endpoints_device_scope_complete" CHECK ((((manifest_device_id IS NULL) AND (device_vehicle_id IS NULL)) OR ((manifest_device_id IS NOT NULL) AND (device_vehicle_id IS NOT NULL))));
ALTER TABLE public.harness_endpoints ADD CONSTRAINT "harness_endpoints_endpoint_type_check" CHECK ((endpoint_type = ANY (ARRAY['power_source'::text, 'power_distribution'::text, 'ecu'::text, 'sensor'::text, 'actuator'::text, 'switch'::text, 'ground'::text, 'connector'::text, 'splice'::text, 'relay'::text, 'fuse'::text, 'display'::text, 'custom'::text])));
ALTER TABLE public.harness_endpoints ADD CONSTRAINT "harness_endpoints_family_check" CHECK ((family = ANY (ARRAY['ssc'::text, 'd38999_20'::text, 'gt150'::text, 'mp150'::text, 'ev1'::text, 'kit_terminal'::text, 'te_amp_plug'::text, 'ring_small'::text, 'lug'::text, 'miniseal'::text, 'solder_sleeve'::text, 'xlr_solder'::text, 'dt'::text, 'dtp'::text, 'dtm'::text, 'gm_blade'::text, 'screw_terminal'::text, 'contura'::text, 'unknown'::text])));
ALTER TABLE public.harness_endpoints ADD CONSTRAINT "harness_endpoints_harness_section_check" CHECK ((harness_section = ANY (ARRAY['engine'::text, 'power_spine'::text, 'comms'::text, 'dash_cabin'::text, 'body_convenience'::text, 'lighting_front'::text, 'lighting_rear'::text, 'powertrain_chassis'::text])));
ALTER TABLE public.harness_endpoints ADD CONSTRAINT "harness_endpoints_node_kind_check" CHECK ((node_kind = ANY (ARRAY['bus'::text, 'terminals'::text])));
ALTER TABLE public.harness_endpoints ADD CONSTRAINT "harness_endpoints_trust_check" CHECK ((trust = ANY (ARRAY['T1'::text, 'T2'::text, 'T3'::text])));
ALTER TABLE public.harness_endpoints ADD CONSTRAINT "harness_endpoints_work_status_check" CHECK ((work_status = ANY (ARRAY['open'::text, 'in_progress'::text, 'needs_owner'::text, 'done'::text, 'blocked'::text])));
ALTER TABLE public.harness_evidence ADD CONSTRAINT "harness_evidence_relation_check" CHECK ((relation = ANY (ARRAY['supports'::text, 'needs_bench'::text, 'open'::text, 'contradicts'::text])));
ALTER TABLE public.harness_evidence ADD CONSTRAINT "harness_evidence_row_kind_check" CHECK ((row_kind = ANY (ARRAY['signal'::text, 'net'::text, 'segment'::text, 'termination'::text, 'endpoint'::text])));
ALTER TABLE public.harness_nets ADD CONSTRAINT "harness_nets_nominal_current_a_check" CHECK (((nominal_current_a IS NULL) OR (nominal_current_a >= (0)::numeric)));
ALTER TABLE public.harness_nets ADD CONSTRAINT "harness_nets_peak_current_a_check" CHECK (((peak_current_a IS NULL) OR (peak_current_a >= (0)::numeric)));
ALTER TABLE public.harness_nets ADD CONSTRAINT "harness_nets_protection_setting_a_check" CHECK (((protection_setting_a IS NULL) OR (protection_setting_a > (0)::numeric)));
ALTER TABLE public.harness_routings ADD CONSTRAINT "harness_routings_seq_check" CHECK ((seq >= 1));
ALTER TABLE public.harness_segments ADD CONSTRAINT "harness_segments_build_state_check" CHECK ((build_state = ANY (ARRAY['uncut'::text, 'cut'::text, 'terminated'::text, 'installed'::text, 'tested'::text])));
ALTER TABLE public.harness_segments ADD CONSTRAINT "harness_segments_check1" CHECK (((measured_length_ft IS NULL) = (measured_at IS NULL)));
ALTER TABLE public.harness_segments ADD CONSTRAINT "harness_segments_design_status_check" CHECK ((design_status = ANY (ARRAY['decided'::text, 'candidate'::text, 'contradicted'::text])));
ALTER TABLE public.harness_segments ADD CONSTRAINT "harness_segments_distinct_ends" CHECK (((from_termination_id IS NULL) OR (to_termination_id IS NULL) OR (from_termination_id <> to_termination_id)));
ALTER TABLE public.harness_segments ADD CONSTRAINT "harness_segments_measured_length_ft_check" CHECK (((measured_length_ft IS NULL) OR (measured_length_ft > (0)::numeric)));
ALTER TABLE public.harness_segments ADD CONSTRAINT "harness_segments_planned_length_ft_check" CHECK (((planned_length_ft IS NULL) OR (planned_length_ft > (0)::numeric)));
ALTER TABLE public.harness_splice_members ADD CONSTRAINT "harness_splice_members_ordinal_check" CHECK ((ordinal > 0));
ALTER TABLE public.harness_splice_members ADD CONSTRAINT "harness_splice_members_side_check" CHECK ((side = ANY (ARRAY[1, 2])));
ALTER TABLE public.harness_splices ADD CONSTRAINT "harness_splices_check" CHECK (((placement <> 'at_pin'::text) OR (cavity IS NOT NULL)));
ALTER TABLE public.harness_splices ADD CONSTRAINT "harness_splices_placement_check" CHECK ((placement = ANY (ARRAY['at_pin'::text, 'in_line'::text, 'stub'::text])));
ALTER TABLE public.harness_topology_nodes ADD CONSTRAINT "harness_topology_nodes_kind_check" CHECK ((kind = ANY (ARRAY['breakout'::text, 'clip'::text, 'grommet'::text, 'bulkhead'::text, 'device'::text, 'splice'::text, 'ground'::text, 'landmark'::text])));
ALTER TABLE public.pdm_channels ADD CONSTRAINT "pdm_channels_load_a_check" CHECK (((load_a IS NULL) OR (load_a >= (0)::numeric)));
ALTER TABLE public.pdm_channels ADD CONSTRAINT "pdm_channels_max_current_setting_a_check" CHECK (((max_current_setting_a IS NULL) OR (max_current_setting_a > (0)::numeric)));
ALTER TABLE public.pdm_channels ADD CONSTRAINT "pdm_channels_setting_status_check" CHECK ((setting_status = ANY (ARRAY['set'::text, 'open'::text, 'conflict'::text])));
ALTER TABLE public.pdm_units ADD CONSTRAINT "pdm_units_channel_count_check" CHECK ((channel_count > 0));
ALTER TABLE public.vehicle_build_manifest ADD CONSTRAINT "build_manifest_withdrawn_purchase_unknown" CHECK (((purchase_review_observation_id IS NULL) OR ((purchased IS NULL) AND (NOT (status IS DISTINCT FROM 'identified'::text)) AND (NOT (evidence_level IS DISTINCT FROM 'assumed'::text)))));
ALTER TABLE public.vehicle_build_manifest ADD CONSTRAINT "chk_evidence_level" CHECK ((evidence_level = ANY (ARRAY['invoice_proven'::text, 'qb_matched'::text, 'photo_confirmed'::text, 'assumed'::text])));
ALTER TABLE public.vehicle_build_manifest ADD CONSTRAINT "vehicle_build_manifest_lifecycle_state_check" CHECK (((lifecycle_state IS NULL) OR (lifecycle_state = ANY (ARRAY['concept'::text, 'decided'::text, 'ordered'::text, 'in_hand'::text, 'installed'::text, 'wired'::text, 'verified'::text]))));
ALTER TABLE public.vehicle_build_manifest ADD CONSTRAINT "vehicle_build_manifest_status_check" CHECK ((status = ANY (ARRAY['identified'::text, 'sourced'::text, 'purchased'::text, 'installed'::text, 'wired'::text, 'verified'::text])));
ALTER TABLE public.vehicle_build_manifest ADD CONSTRAINT "vehicle_build_manifest_tier_check" CHECK ((tier = ANY (ARRAY['essential'::text, 'wanted'::text, 'opulent'::text, 'undecided'::text])));
ALTER TABLE public.vehicle_custom_circuits ADD CONSTRAINT "vehicle_custom_circuits_build_state_check" CHECK ((build_state = ANY (ARRAY['uncut'::text, 'cut'::text, 'terminated_a'::text, 'terminated_b'::text, 'routed'::text, 'verified'::text])));
ALTER TABLE public.vehicle_custom_circuits ADD CONSTRAINT "vehicle_custom_circuits_confidence_score_check" CHECK (((confidence_score >= (0)::numeric) AND (confidence_score <= (1)::numeric)));
ALTER TABLE public.vehicle_custom_circuits ADD CONSTRAINT "vehicle_custom_circuits_design_status_check" CHECK ((design_status = ANY (ARRAY['concept'::text, 'decided'::text])));
ALTER TABLE public.vehicle_custom_circuits ADD CONSTRAINT "vehicle_custom_circuits_harness_section_check" CHECK ((harness_section = ANY (ARRAY['engine'::text, 'power_spine'::text, 'comms'::text, 'dash_cabin'::text, 'body_convenience'::text, 'lighting_front'::text, 'lighting_rear'::text, 'powertrain_chassis'::text])));
ALTER TABLE public.vehicle_custom_circuits ADD CONSTRAINT "vehicle_custom_circuits_planned_length_kind_check" CHECK ((planned_length_kind = ANY (ARRAY['tape'::text, 'twin'::text, 'route'::text, 'design'::text, 'estimate'::text])));
ALTER TABLE public.vehicle_custom_circuits ADD CONSTRAINT "vehicle_custom_circuits_trust_check" CHECK ((trust = ANY (ARRAY['T1'::text, 'T2'::text, 'T3'::text])));
ALTER TABLE public.vehicle_harness_landmarks ADD CONSTRAINT "vehicle_harness_landmarks_polyline_m_check" CHECK (((polyline_m IS NULL) OR (jsonb_typeof(polyline_m) = 'array'::text)));
ALTER TABLE public.vehicle_wiring_overlays ADD CONSTRAINT "vehicle_wiring_overlays_status_check" CHECK ((status = ANY (ARRAY['planning'::text, 'measuring'::text, 'ordering'::text, 'building'::text, 'installed'::text, 'verified'::text, 'archived'::text])));
ALTER TABLE public.wire_termination_specs ADD CONSTRAINT "wire_termination_specs_confidence_score_check" CHECK (((confidence_score >= (0)::numeric) AND (confidence_score <= (1)::numeric)));
ALTER TABLE public.wire_termination_specs ADD CONSTRAINT "wire_termination_specs_contact_gender_check" CHECK ((contact_gender = ANY (ARRAY['male'::text, 'female'::text])));
ALTER TABLE public.wire_termination_specs ADD CONSTRAINT "wire_termination_specs_endpoint_side_check" CHECK ((endpoint_side = ANY (ARRAY['source'::text, 'device'::text])));
ALTER TABLE public.wire_termination_specs ADD CONSTRAINT "wire_termination_specs_trust_check" CHECK ((trust = ANY (ARRAY['T1'::text, 'T2'::text, 'T3'::text])));
ALTER TABLE public.wiring_decision_alternatives ADD CONSTRAINT "wiring_decision_alternatives_cavities_61pin_check" CHECK (((cavities_61pin >= 0) AND (cavities_61pin <= 61)));
ALTER TABLE public.wiring_decision_alternatives ADD CONSTRAINT "wiring_decision_alternatives_confidence_score_check" CHECK (((confidence_score >= (0)::numeric) AND (confidence_score <= (1)::numeric)));
ALTER TABLE public.wiring_decision_alternatives ADD CONSTRAINT "wiring_decision_alternatives_crossings_check" CHECK ((crossings >= 0));
ALTER TABLE public.wiring_decision_alternatives ADD CONSTRAINT "wiring_decision_alternatives_key_check" CHECK ((key ~ '^[a-z0-9_]+$'::text));
ALTER TABLE public.wiring_decision_alternatives ADD CONSTRAINT "wiring_decision_alternatives_rank_check" CHECK ((rank >= 1));
ALTER TABLE public.wiring_decision_alternatives ADD CONSTRAINT "wiring_decision_alternatives_total_length_ft_check" CHECK ((total_length_ft >= (0)::numeric));
ALTER TABLE public.wiring_decision_alternatives ADD CONSTRAINT "wiring_decision_alternatives_trust_check" CHECK ((trust = ANY (ARRAY['T1'::text, 'T2'::text, 'T3'::text])));
ALTER TABLE public.wiring_decision_alternatives ADD CONSTRAINT "wiring_decision_alternatives_wires_through_61pin_check" CHECK ((wires_through_61pin >= 0));
ALTER TABLE public.wiring_decision_links ADD CONSTRAINT "wiring_decision_links_check1" CHECK ((other_decision_id IS DISTINCT FROM decision_id));
ALTER TABLE public.wiring_decision_links ADD CONSTRAINT "wiring_decision_links_one_target" CHECK ((num_nonnulls(other_decision_id, endpoint_id, segment_id, termination_id) = 1));
ALTER TABLE public.wiring_decision_links ADD CONSTRAINT "wiring_decision_links_relation_check" CHECK ((relation = ANY (ARRAY['depends_on'::text, 'blocks'::text, 'coupled_with'::text])));
ALTER TABLE public.wiring_decision_links ADD CONSTRAINT "wiring_decision_links_trust_check" CHECK ((trust = ANY (ARRAY['T1'::text, 'T2'::text, 'T3'::text])));
ALTER TABLE public.wiring_decisions ADD CONSTRAINT "wiring_decisions_assignee_check" CHECK ((assignee ~ '^(owner|dave|agent:[a-z0-9_.-]+)$'::text));
ALTER TABLE public.wiring_decisions ADD CONSTRAINT "wiring_decisions_confidence_score_check" CHECK (((confidence_score >= (0)::numeric) AND (confidence_score <= (1)::numeric)));
ALTER TABLE public.wiring_decisions ADD CONSTRAINT "wiring_decisions_decision_kind_check" CHECK ((decision_kind = ANY (ARRAY['placement'::text, 'part_choice'::text, 'architecture'::text, 'routing'::text, 'policy'::text])));
ALTER TABLE public.wiring_decisions ADD CONSTRAINT "wiring_decisions_trust_check" CHECK ((trust = ANY (ARRAY['T1'::text, 'T2'::text, 'T3'::text])));
ALTER TABLE public.wiring_decisions ADD CONSTRAINT "wiring_decisions_work_status_check" CHECK ((work_status = ANY (ARRAY['open'::text, 'in_progress'::text, 'needs_owner'::text, 'decided'::text])));
ALTER TABLE public.wiring_design_issues ADD CONSTRAINT "wiring_design_issues_category_check" CHECK ((category = ANY (ARRAY['current_rating'::text, 'connector'::text, 'routing'::text, 'shielding'::text, 'gauge'::text, 'grounding'::text, 'compatibility'::text])));
ALTER TABLE public.wiring_design_issues ADD CONSTRAINT "wiring_design_issues_severity_check" CHECK ((severity = ANY (ARRAY['critical'::text, 'warning'::text, 'info'::text])));
CREATE INDEX catalog_parts_receipt_product_current ON public.catalog_parts USING btree (((application_data #>> '{receipt_product_v1,supplier_key}'::text[])), part_number, created_at DESC, id) WHERE (application_data ? 'receipt_product_v1'::text);
CREATE INDEX idx_catalog_parts_category ON public.catalog_parts USING btree (category);
CREATE INDEX idx_catalog_parts_fitment_years ON public.catalog_parts USING btree (year_start, year_end) WHERE ((price_current > (0)::numeric) AND (fits_models IS NOT NULL) AND (year_start IS NOT NULL) AND (year_end IS NOT NULL));
CREATE INDEX idx_catalog_parts_in_stock ON public.catalog_parts USING btree (in_stock);
CREATE INDEX idx_catalog_parts_part_number ON public.catalog_parts USING btree (part_number);
CREATE INDEX idx_catalog_parts_pn_norm_any ON public.catalog_parts USING btree (upper(regexp_replace(part_number, '[^A-Za-z0-9]'::text, ''::text, 'g'::text)));
CREATE INDEX idx_catalog_parts_pn_norm ON public.catalog_parts USING btree (upper(regexp_replace(part_number, '[^A-Za-z0-9]'::text, ''::text, 'g'::text))) WHERE (price_current IS NOT NULL);
CREATE INDEX idx_cavity_layouts_model ON public.connector_cavity_layouts USING btree (connector_model);
CREATE INDEX idx_device_pin_maps_family ON public.device_pin_maps USING btree (device_family);
CREATE INDEX idx_device_pin_maps_model ON public.device_pin_maps USING btree (device_model);
CREATE UNIQUE INDEX idx_device_pin_maps_unique ON public.device_pin_maps USING btree (device_model, connector_name, pin_number, COALESCE(firmware_version, '__default__'::text));
CREATE INDEX harness_build_events_circuit ON public.harness_build_events USING btree (circuit_id, observed_at);
CREATE INDEX harness_build_events_vehicle ON public.harness_build_events USING btree (vehicle_id, observed_at);
CREATE INDEX idx_harness_designs_user ON public.harness_designs USING btree (user_id);
CREATE INDEX idx_harness_designs_vehicle ON public.harness_designs USING btree (vehicle_id);
CREATE INDEX harness_endpoints_topology_node ON public.harness_endpoints USING btree (topology_node_id) WHERE (topology_node_id IS NOT NULL);
CREATE INDEX idx_harness_endpoints_design ON public.harness_endpoints USING btree (design_id);
CREATE INDEX idx_harness_endpoints_section ON public.harness_endpoints USING btree (section_id);
CREATE UNIQUE INDEX harness_endpoints_design_code_live ON public.harness_endpoints USING btree (design_id, code) WHERE ((code IS NOT NULL) AND (is_superseded = false));
CREATE INDEX harness_evidence_row ON public.harness_evidence USING btree (row_kind, row_id);
CREATE UNIQUE INDEX harness_evidence_once ON public.harness_evidence USING btree (observation_id, row_kind, row_id, COALESCE(field, ''::text));
CREATE INDEX harness_nets_signal ON public.harness_nets USING btree (signal_id);
CREATE UNIQUE INDEX harness_nets_live_key ON public.harness_nets USING btree (vehicle_id, net_code) WHERE (NOT is_superseded);
CREATE UNIQUE INDEX harness_routings_live_seq ON public.harness_routings USING btree (segment_id, seq) WHERE (NOT is_superseded);
CREATE INDEX harness_segments_from ON public.harness_segments USING btree (from_termination_id);
CREATE INDEX harness_segments_legacy_wire ON public.harness_segments USING btree (vehicle_custom_circuit_id);
CREATE INDEX harness_segments_to ON public.harness_segments USING btree (to_termination_id);
CREATE INDEX harness_segments_vehicle ON public.harness_segments USING btree (vehicle_id);
CREATE UNIQUE INDEX harness_segments_live_ends ON public.harness_segments USING btree (net_id, from_termination_id, to_termination_id) WHERE (NOT is_superseded);
CREATE UNIQUE INDEX harness_signals_live_key ON public.harness_signals USING btree (vehicle_id, signal_key) WHERE (NOT is_superseded);
CREATE INDEX harness_splice_members_circuit ON public.harness_splice_members USING btree (circuit_id);
CREATE INDEX harness_splices_pin ON public.harness_splices USING btree (endpoint_id, cavity) WHERE (NOT is_superseded);
CREATE UNIQUE INDEX harness_splices_live_code ON public.harness_splices USING btree (vehicle_id, splice_code) WHERE (NOT is_superseded);
CREATE UNIQUE INDEX harness_topology_nodes_live_key ON public.harness_topology_nodes USING btree (vehicle_id, node_code) WHERE (NOT is_superseded);
CREATE INDEX pdm_channels_group_idx ON public.pdm_channels USING btree (channel_group_name);
CREATE INDEX pdm_channels_unit_idx ON public.pdm_channels USING btree (pdm_unit_id);
CREATE INDEX build_manifest_purchase_review_observation_idx ON public.vehicle_build_manifest USING btree (purchase_review_observation_id) WHERE (purchase_review_observation_id IS NOT NULL);
CREATE INDEX idx_build_manifest_category ON public.vehicle_build_manifest USING btree (device_category);
CREATE INDEX idx_build_manifest_vehicle ON public.vehicle_build_manifest USING btree (vehicle_id);
CREATE INDEX idx_vbm_interface ON public.vehicle_build_manifest USING btree (interface_id) WHERE (interface_id IS NOT NULL);
CREATE INDEX vbm_pdm_channel_idx ON public.vehicle_build_manifest USING btree (pdm_channel_id);
CREATE INDEX vbm_tier_idx ON public.vehicle_build_manifest USING btree (tier);
CREATE INDEX vbm_truck_runs_idx ON public.vehicle_build_manifest USING btree (truck_runs_without_this);
CREATE INDEX idx_custom_circuits_overlay ON public.vehicle_custom_circuits USING btree (overlay_id);
CREATE UNIQUE INDEX vehicle_custom_circuits_overlay_code_live ON public.vehicle_custom_circuits USING btree (overlay_id, circuit_code) WHERE (is_superseded = false);
CREATE UNIQUE INDEX vehicle_harness_landmarks_live_key ON public.vehicle_harness_landmarks USING btree (vehicle_id, landmark_code) WHERE (NOT is_superseded);
CREATE INDEX idx_wire_termination_specs_ready ON public.wire_termination_specs USING btree (vehicle_id, ready_to_terminate);
CREATE INDEX idx_wire_termination_specs_vehicle ON public.wire_termination_specs USING btree (vehicle_id);
CREATE UNIQUE INDEX wire_termination_specs_end_live ON public.wire_termination_specs USING btree (circuit_id, endpoint_id) WHERE ((circuit_id IS NOT NULL) AND (is_superseded = false));
CREATE UNIQUE INDEX wiring_decision_alternatives_key_live ON public.wiring_decision_alternatives USING btree (decision_id, key) WHERE (is_superseded = false);
CREATE UNIQUE INDEX wiring_decision_links_uniq ON public.wiring_decision_links USING btree (decision_id, relation, COALESCE(other_decision_id, endpoint_id));
CREATE INDEX idx_wiring_design_issues_severity ON public.wiring_design_issues USING btree (severity) WHERE (NOT resolved);
CREATE INDEX idx_wiring_design_issues_vehicle ON public.wiring_design_issues USING btree (vehicle_id);

-- Tables the check views name.
CREATE TABLE public.factory_harness_circuits ("id" uuid, "generation" text, "year_range" int4range, "model_applicability" text[], "option_dependency" text, "circuit_code" text, "circuit_name" text, "system_category" text, "wire_color_gm" text, "wire_color_stripe" text, "wire_color_description" text, "wire_gauge_awg" integer, "wire_type" text, "from_component" text, "from_connector" text, "from_pin" text, "from_location_zone" text, "to_component" text, "to_connector" text, "to_pin" text, "to_location_zone" text, "fuse_position" text, "fuse_rating_amps" numeric, "fuse_type" text, "routing_description" text, "passes_through_bulkhead" boolean, "bulkhead_pin" text, "length_typical_ft" numeric, "known_failure_modes" text[], "failure_severity" text, "failure_notes" text, "source_document" text, "source_page" text, "notes" text, "created_at" timestamp with time zone, "updated_at" timestamp with time zone, "gm_circuit_number" integer);
CREATE TABLE public.gm_circuit_identification ("id" uuid, "circuit_number" integer, "wire_color" text, "wire_color_stripe" text, "circuit_name" text, "source_document" text, "notes" text, "created_at" timestamp with time zone);
CREATE TABLE public.vehicle_observations ("id" uuid, "vehicle_id" uuid, "vehicle_match_confidence" numeric(3,2), "vehicle_match_signals" jsonb, "observed_at" timestamp with time zone, "ingested_at" timestamp with time zone, "source_id" uuid, "source_url" text, "source_identifier" text, "observer_id" uuid, "observer_raw" jsonb, "kind" text, "content_text" text, "content_hash" text, "structured_data" jsonb, "confidence" text, "confidence_score" numeric(3,2), "confidence_factors" jsonb, "is_processed" boolean, "processing_metadata" jsonb, "extractor_id" uuid, "extraction_metadata" jsonb, "is_superseded" boolean, "superseded_by" uuid, "superseded_at" timestamp with time zone, "lineage_chain" uuid[], "original_source_id" uuid, "original_source_url" text, "discovered_via_id" uuid, "data_freshness_at_discovery" text, "submitted_by_user_id" uuid, "agent_tier" text, "extraction_method" text, "raw_source_ref" text, "agent_model" text, "agent_cost_cents" numeric(10,4), "agent_duration_ms" integer, "extracted_by" text, "merged_from_vehicle_id" uuid, "cluster_id" uuid, "observed_at_confidence" numeric(3,2), "rank" text, "changeset_id" uuid, "applies_to_build_id" uuid, "property_id" uuid, "citation_document_id" uuid, "citation_page_number" integer, "citation_excerpt" text, "subject_type" text, "subject_id" uuid, "anchor_frame_id" uuid, "anchor_x_mm" real, "anchor_y_mm" real, "anchor_z_mm" real, "anchor_extent_mm" real, "condition_rating_0_100" smallint, "citation_secure_document_id" uuid, "descriptor_id" uuid, "source_comment_id" uuid, "source_snapshot_id" uuid, "source_vehicle_event_id" uuid, "source_observation_id" uuid, "source_vin" text, "source_vin_taxonomy_revision_id" bigint, "citation_publication_id" uuid, "auction_event_id" uuid, "media_start_ms" bigint, "media_end_ms" bigint, "media_relation" text, "media_span_semantics" text, "observed_at_basis" text, "source_event_at" timestamp with time zone, "source_event_date" date, "source_event_time_precision" text, "source_available_at" timestamp with time zone, "subject_organization_id" uuid, "context_bound_at" timestamp with time zone, "analysis_deferred" boolean, "component_subject_id" uuid);

ALTER TABLE public.connector_cavity_layouts ADD CONSTRAINT "connector_cavity_layouts_housing_part_id_fkey" FOREIGN KEY (housing_part_id) REFERENCES catalog_parts(id);
ALTER TABLE public.harness_build_events ADD CONSTRAINT "harness_build_events_circuit_id_fkey" FOREIGN KEY (circuit_id) REFERENCES vehicle_custom_circuits(id);
ALTER TABLE public.harness_build_events ADD CONSTRAINT "harness_build_events_vehicle_id_fkey" FOREIGN KEY (vehicle_id) REFERENCES vehicles(id);
ALTER TABLE public.harness_designs ADD CONSTRAINT "harness_designs_vehicle_id_fkey" FOREIGN KEY (vehicle_id) REFERENCES vehicles(id) NOT VALID;
ALTER TABLE public.harness_endpoints ADD CONSTRAINT "harness_endpoints_design_id_fkey" FOREIGN KEY (design_id) REFERENCES harness_designs(id) ON DELETE CASCADE;
ALTER TABLE public.harness_endpoints ADD CONSTRAINT "harness_endpoints_device_design_scope_fkey" FOREIGN KEY (design_id, device_vehicle_id) REFERENCES harness_designs(id, vehicle_id) ON DELETE CASCADE;
ALTER TABLE public.harness_endpoints ADD CONSTRAINT "harness_endpoints_device_manifest_scope_fkey" FOREIGN KEY (manifest_device_id, device_vehicle_id) REFERENCES vehicle_build_manifest(id, vehicle_id) ON DELETE SET NULL (manifest_device_id, device_vehicle_id);
ALTER TABLE public.harness_endpoints ADD CONSTRAINT "harness_endpoints_manifest_device_id_fkey" FOREIGN KEY (manifest_device_id) REFERENCES vehicle_build_manifest(id) ON DELETE SET NULL;
ALTER TABLE public.harness_endpoints ADD CONSTRAINT "harness_endpoints_mates_with_endpoint_id_fkey" FOREIGN KEY (mates_with_endpoint_id) REFERENCES harness_endpoints(id);
ALTER TABLE public.harness_endpoints ADD CONSTRAINT "harness_endpoints_superseded_by_fkey" FOREIGN KEY (superseded_by) REFERENCES harness_endpoints(id);
ALTER TABLE public.harness_endpoints ADD CONSTRAINT "harness_endpoints_topology_node_id_fkey" FOREIGN KEY (topology_node_id) REFERENCES harness_topology_nodes(id);
ALTER TABLE public.harness_evidence ADD CONSTRAINT "harness_evidence_vehicle_id_fkey" FOREIGN KEY (vehicle_id) REFERENCES vehicles(id);
ALTER TABLE public.harness_nets ADD CONSTRAINT "harness_nets_protection_fuse_part_id_fkey" FOREIGN KEY (protection_fuse_part_id) REFERENCES catalog_parts(id);
ALTER TABLE public.harness_nets ADD CONSTRAINT "harness_nets_protection_pdm_channel_id_fkey" FOREIGN KEY (protection_pdm_channel_id) REFERENCES pdm_channels(id);
ALTER TABLE public.harness_nets ADD CONSTRAINT "harness_nets_signal_id_fkey" FOREIGN KEY (signal_id) REFERENCES harness_signals(id);
ALTER TABLE public.harness_nets ADD CONSTRAINT "harness_nets_superseded_by_fkey" FOREIGN KEY (superseded_by) REFERENCES harness_nets(id);
ALTER TABLE public.harness_nets ADD CONSTRAINT "harness_nets_vehicle_id_fkey" FOREIGN KEY (vehicle_id) REFERENCES vehicles(id);
ALTER TABLE public.harness_routings ADD CONSTRAINT "harness_routings_landmark_id_fkey" FOREIGN KEY (landmark_id) REFERENCES vehicle_harness_landmarks(id);
ALTER TABLE public.harness_routings ADD CONSTRAINT "harness_routings_segment_id_fkey" FOREIGN KEY (segment_id) REFERENCES harness_segments(id);
ALTER TABLE public.harness_routings ADD CONSTRAINT "harness_routings_superseded_by_fkey" FOREIGN KEY (superseded_by) REFERENCES harness_routings(id);
ALTER TABLE public.harness_segments ADD CONSTRAINT "harness_segments_from_termination_id_fkey" FOREIGN KEY (from_termination_id) REFERENCES wire_termination_specs(id);
ALTER TABLE public.harness_segments ADD CONSTRAINT "harness_segments_net_id_fkey" FOREIGN KEY (net_id) REFERENCES harness_nets(id);
ALTER TABLE public.harness_segments ADD CONSTRAINT "harness_segments_superseded_by_fkey" FOREIGN KEY (superseded_by) REFERENCES harness_segments(id);
ALTER TABLE public.harness_segments ADD CONSTRAINT "harness_segments_to_termination_id_fkey" FOREIGN KEY (to_termination_id) REFERENCES wire_termination_specs(id);
ALTER TABLE public.harness_segments ADD CONSTRAINT "harness_segments_vehicle_custom_circuit_id_fkey" FOREIGN KEY (vehicle_custom_circuit_id) REFERENCES vehicle_custom_circuits(id);
ALTER TABLE public.harness_segments ADD CONSTRAINT "harness_segments_vehicle_id_fkey" FOREIGN KEY (vehicle_id) REFERENCES vehicles(id);
ALTER TABLE public.harness_segments ADD CONSTRAINT "harness_segments_wire_part_id_fkey" FOREIGN KEY (wire_part_id) REFERENCES catalog_parts(id);
ALTER TABLE public.harness_signals ADD CONSTRAINT "harness_signals_superseded_by_fkey" FOREIGN KEY (superseded_by) REFERENCES harness_signals(id);
ALTER TABLE public.harness_signals ADD CONSTRAINT "harness_signals_vehicle_id_fkey" FOREIGN KEY (vehicle_id) REFERENCES vehicles(id);
ALTER TABLE public.harness_splice_members ADD CONSTRAINT "harness_splice_members_circuit_id_fkey" FOREIGN KEY (circuit_id) REFERENCES vehicle_custom_circuits(id);
ALTER TABLE public.harness_splice_members ADD CONSTRAINT "harness_splice_members_splice_id_fkey" FOREIGN KEY (splice_id) REFERENCES harness_splices(id);
ALTER TABLE public.harness_splices ADD CONSTRAINT "harness_splices_endpoint_id_fkey" FOREIGN KEY (endpoint_id) REFERENCES harness_endpoints(id);
ALTER TABLE public.harness_splices ADD CONSTRAINT "harness_splices_part_id_fkey" FOREIGN KEY (part_id) REFERENCES catalog_parts(id);
ALTER TABLE public.harness_splices ADD CONSTRAINT "harness_splices_superseded_by_fkey" FOREIGN KEY (superseded_by) REFERENCES harness_splices(id);
ALTER TABLE public.harness_splices ADD CONSTRAINT "harness_splices_vehicle_id_fkey" FOREIGN KEY (vehicle_id) REFERENCES vehicles(id);
ALTER TABLE public.harness_topology_nodes ADD CONSTRAINT "harness_topology_nodes_superseded_by_fkey" FOREIGN KEY (superseded_by) REFERENCES harness_topology_nodes(id);
ALTER TABLE public.harness_topology_nodes ADD CONSTRAINT "harness_topology_nodes_vehicle_id_fkey" FOREIGN KEY (vehicle_id) REFERENCES vehicles(id);
ALTER TABLE public.pdm_channels ADD CONSTRAINT "pdm_channels_pdm_unit_id_fkey" FOREIGN KEY (pdm_unit_id) REFERENCES pdm_units(id) ON DELETE CASCADE;
ALTER TABLE public.pdm_units ADD CONSTRAINT "pdm_units_vehicle_id_fkey" FOREIGN KEY (vehicle_id) REFERENCES vehicles(id) ON DELETE CASCADE;
ALTER TABLE public.vehicle_build_manifest ADD CONSTRAINT "vehicle_build_manifest_catalog_part_id_fkey" FOREIGN KEY (catalog_part_id) REFERENCES catalog_parts(id);
ALTER TABLE public.vehicle_build_manifest ADD CONSTRAINT "vehicle_build_manifest_pdm_channel_id_fkey" FOREIGN KEY (pdm_channel_id) REFERENCES pdm_channels(id) ON DELETE SET NULL;
ALTER TABLE public.vehicle_build_manifest ADD CONSTRAINT "vehicle_build_manifest_vehicle_id_fkey" FOREIGN KEY (vehicle_id) REFERENCES vehicles(id);
ALTER TABLE public.vehicle_custom_circuits ADD CONSTRAINT "fk_custom_circuits_overlay" FOREIGN KEY (overlay_id) REFERENCES vehicle_wiring_overlays(id) ON DELETE CASCADE;
ALTER TABLE public.vehicle_custom_circuits ADD CONSTRAINT "vehicle_custom_circuits_from_endpoint_id_fkey" FOREIGN KEY (from_endpoint_id) REFERENCES harness_endpoints(id) ON DELETE SET NULL;
ALTER TABLE public.vehicle_custom_circuits ADD CONSTRAINT "vehicle_custom_circuits_superseded_by_fkey" FOREIGN KEY (superseded_by) REFERENCES vehicle_custom_circuits(id);
ALTER TABLE public.vehicle_custom_circuits ADD CONSTRAINT "vehicle_custom_circuits_to_endpoint_id_fkey" FOREIGN KEY (to_endpoint_id) REFERENCES harness_endpoints(id) ON DELETE SET NULL;
ALTER TABLE public.vehicle_harness_landmarks ADD CONSTRAINT "vehicle_harness_landmarks_from_node_id_fkey" FOREIGN KEY (from_node_id) REFERENCES harness_topology_nodes(id);
ALTER TABLE public.vehicle_harness_landmarks ADD CONSTRAINT "vehicle_harness_landmarks_superseded_by_fkey" FOREIGN KEY (superseded_by) REFERENCES vehicle_harness_landmarks(id);
ALTER TABLE public.vehicle_harness_landmarks ADD CONSTRAINT "vehicle_harness_landmarks_to_node_id_fkey" FOREIGN KEY (to_node_id) REFERENCES harness_topology_nodes(id);
ALTER TABLE public.vehicle_harness_landmarks ADD CONSTRAINT "vehicle_harness_landmarks_vehicle_id_fkey" FOREIGN KEY (vehicle_id) REFERENCES vehicles(id);
ALTER TABLE public.vehicle_wiring_overlays ADD CONSTRAINT "vehicle_wiring_overlays_vehicle_id_fkey" FOREIGN KEY (vehicle_id) REFERENCES vehicles(id);
ALTER TABLE public.wire_termination_specs ADD CONSTRAINT "wire_termination_specs_boot_catalog_id_fkey" FOREIGN KEY (boot_catalog_id) REFERENCES catalog_parts(id);
ALTER TABLE public.wire_termination_specs ADD CONSTRAINT "wire_termination_specs_cavity_layout_id_fkey" FOREIGN KEY (cavity_layout_id) REFERENCES connector_cavity_layouts(id);
ALTER TABLE public.wire_termination_specs ADD CONSTRAINT "wire_termination_specs_circuit_id_fkey" FOREIGN KEY (circuit_id) REFERENCES vehicle_custom_circuits(id) ON DELETE SET NULL;
ALTER TABLE public.wire_termination_specs ADD CONSTRAINT "wire_termination_specs_connector_housing_catalog_id_fkey" FOREIGN KEY (connector_housing_catalog_id) REFERENCES catalog_parts(id);
ALTER TABLE public.wire_termination_specs ADD CONSTRAINT "wire_termination_specs_crimp_tool_catalog_id_fkey" FOREIGN KEY (crimp_tool_catalog_id) REFERENCES catalog_parts(id);
ALTER TABLE public.wire_termination_specs ADD CONSTRAINT "wire_termination_specs_endpoint_id_fkey" FOREIGN KEY (endpoint_id) REFERENCES harness_endpoints(id) ON DELETE SET NULL;
ALTER TABLE public.wire_termination_specs ADD CONSTRAINT "wire_termination_specs_heat_shrink_catalog_id_fkey" FOREIGN KEY (heat_shrink_catalog_id) REFERENCES catalog_parts(id);
ALTER TABLE public.wire_termination_specs ADD CONSTRAINT "wire_termination_specs_label_catalog_id_fkey" FOREIGN KEY (label_catalog_id) REFERENCES catalog_parts(id);
ALTER TABLE public.wire_termination_specs ADD CONSTRAINT "wire_termination_specs_pin_seal_catalog_id_fkey" FOREIGN KEY (pin_seal_catalog_id) REFERENCES catalog_parts(id);
ALTER TABLE public.wire_termination_specs ADD CONSTRAINT "wire_termination_specs_superseded_by_fkey" FOREIGN KEY (superseded_by) REFERENCES wire_termination_specs(id);
ALTER TABLE public.wire_termination_specs ADD CONSTRAINT "wire_termination_specs_terminal_contact_catalog_id_fkey" FOREIGN KEY (terminal_contact_catalog_id) REFERENCES catalog_parts(id);
ALTER TABLE public.wire_termination_specs ADD CONSTRAINT "wire_termination_specs_vehicle_id_fkey" FOREIGN KEY (vehicle_id) REFERENCES vehicles(id) ON DELETE CASCADE;
ALTER TABLE public.wire_termination_specs ADD CONSTRAINT "wire_termination_specs_wedge_lock_catalog_id_fkey" FOREIGN KEY (wedge_lock_catalog_id) REFERENCES catalog_parts(id);
ALTER TABLE public.wiring_decision_alternatives ADD CONSTRAINT "wiring_decision_alternatives_decision_id_fkey" FOREIGN KEY (decision_id) REFERENCES wiring_decisions(id) ON DELETE CASCADE;
ALTER TABLE public.wiring_decision_alternatives ADD CONSTRAINT "wiring_decision_alternatives_superseded_by_fkey" FOREIGN KEY (superseded_by) REFERENCES wiring_decision_alternatives(id);
ALTER TABLE public.wiring_decision_links ADD CONSTRAINT "wiring_decision_links_decision_id_fkey" FOREIGN KEY (decision_id) REFERENCES wiring_decisions(id) ON DELETE CASCADE;
ALTER TABLE public.wiring_decision_links ADD CONSTRAINT "wiring_decision_links_endpoint_id_fkey" FOREIGN KEY (endpoint_id) REFERENCES harness_endpoints(id) ON DELETE CASCADE;
ALTER TABLE public.wiring_decision_links ADD CONSTRAINT "wiring_decision_links_other_decision_id_fkey" FOREIGN KEY (other_decision_id) REFERENCES wiring_decisions(id) ON DELETE CASCADE;
ALTER TABLE public.wiring_decision_links ADD CONSTRAINT "wiring_decision_links_segment_id_fkey" FOREIGN KEY (segment_id) REFERENCES harness_segments(id);
ALTER TABLE public.wiring_decision_links ADD CONSTRAINT "wiring_decision_links_termination_id_fkey" FOREIGN KEY (termination_id) REFERENCES wire_termination_specs(id);
ALTER TABLE public.wiring_decisions ADD CONSTRAINT "wiring_decisions_chosen_alternative_id_fkey" FOREIGN KEY (chosen_alternative_id) REFERENCES wiring_decision_alternatives(id);
ALTER TABLE public.wiring_decisions ADD CONSTRAINT "wiring_decisions_recommended_alternative_id_fkey" FOREIGN KEY (recommended_alternative_id) REFERENCES wiring_decision_alternatives(id);
ALTER TABLE public.wiring_decisions ADD CONSTRAINT "wiring_decisions_superseded_by_fkey" FOREIGN KEY (superseded_by) REFERENCES wiring_decisions(id);
ALTER TABLE public.wiring_decisions ADD CONSTRAINT "wiring_decisions_vehicle_id_fkey" FOREIGN KEY (vehicle_id) REFERENCES vehicles(id);
ALTER TABLE public.wiring_design_issues ADD CONSTRAINT "wiring_design_issues_vehicle_id_fkey" FOREIGN KEY (vehicle_id) REFERENCES vehicles(id);

ALTER TABLE public.vehicle_observations ADD PRIMARY KEY (id);
ALTER TABLE public.vehicle_observations ADD CONSTRAINT vehicle_observations_vehicle_id_fkey FOREIGN KEY (vehicle_id) REFERENCES public.vehicles (id);
ALTER TABLE public.vehicle_observations ADD CONSTRAINT vehicle_observations_source_observation_id_fkey FOREIGN KEY (source_observation_id) REFERENCES public.vehicle_observations (id);
ALTER TABLE public.harness_evidence ADD CONSTRAINT harness_evidence_observation_id_fkey FOREIGN KEY (observation_id) REFERENCES public.vehicle_observations (id);
ALTER TABLE public.vehicle_build_manifest ADD CONSTRAINT vehicle_build_manifest_purchase_review_observation_id_fkey FOREIGN KEY (purchase_review_observation_id) REFERENCES public.vehicle_observations (id);

-- The signal every changed row sends.
CREATE TABLE public.platform_config (config_key text PRIMARY KEY, config_value jsonb);
INSERT INTO public.platform_config VALUES ('model_fold', '{"enabled": true, "signals_enabled": true, "settle_seconds": 60}');
CREATE TABLE public.harness_model_state (vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles (id), latest_evaluation_id uuid, source_epoch bigint NOT NULL DEFAULT 0, folded_epoch bigint,
  source_changed_at timestamptz NOT NULL DEFAULT clock_timestamp(), checked_at timestamptz, last_error_code text, failure_count integer NOT NULL DEFAULT 0, retry_after timestamptz,
  last_attempt_input_hash text, last_attempt_logic_key text);
CREATE TABLE public.model_fold_signal (id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, vehicle_id uuid NOT NULL, reason text NOT NULL, origin_id uuid,
  at timestamptz NOT NULL DEFAULT now(), priority smallint NOT NULL DEFAULT 9);
CREATE INDEX model_fold_signal_vehicle_idx ON public.model_fold_signal (vehicle_id);
SET check_function_bodies = off;

CREATE OR REPLACE FUNCTION public.carry_harness_termination_evidence(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE n_links int; n_ends int;
BEGIN
  WITH src AS (
    SELECT DISTINCT h.vehicle_id, h.observation_id, h.field, h.relation, s.id AS live_end
    FROM public.harness_evidence h
    JOIN public.wire_termination_specs p ON p.id = h.row_id AND p.is_superseded IS TRUE AND p.vehicle_id = p_vehicle_id
    JOIN public.harness_endpoints pe ON pe.id = p.endpoint_id
    JOIN public.vehicle_custom_circuits pc ON pc.id = p.circuit_id
    JOIN public.wire_termination_specs s ON s.vehicle_id = p.vehicle_id AND NOT coalesce(s.is_superseded, false)
         AND coalesce(btrim(s.cavity), '') = coalesce(btrim(p.cavity), '')
    JOIN public.harness_endpoints se ON se.id = s.endpoint_id AND se.code = pe.code AND se.design_id = pe.design_id
    JOIN public.vehicle_custom_circuits sc ON sc.id = s.circuit_id AND sc.overlay_id = pc.overlay_id
         AND sc.circuit_code = pc.circuit_code AND NOT coalesce(sc.is_superseded, false)
    WHERE h.row_kind = 'termination' AND h.vehicle_id = p_vehicle_id),
  ins AS (
    INSERT INTO public.harness_evidence (vehicle_id, observation_id, row_kind, row_id, field, relation)
    SELECT x.vehicle_id, x.observation_id, 'termination', x.live_end, x.field, x.relation
    FROM src x
    WHERE NOT EXISTS (SELECT 1 FROM public.harness_evidence e2
                      WHERE e2.row_kind = 'termination' AND e2.row_id = x.live_end AND e2.observation_id = x.observation_id
                        AND e2.relation = x.relation AND e2.field IS NOT DISTINCT FROM x.field)
    RETURNING row_id)
  SELECT count(*), count(DISTINCT row_id) INTO n_links, n_ends FROM ins;
  RETURN jsonb_build_object('links_carried', n_links, 'ends_given_links', n_ends);
END $function$;

CREATE OR REPLACE FUNCTION public.classify_harness_endpoint_nodes(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE n_bus int; n_terminals int; n_kept int;
BEGIN
  WITH t AS (
    SELECT e.id,
           prev.node_kind AS prev_kind, prev.node_kind_basis AS prev_basis,
           CASE WHEN e.code LIKE 'SPL-%' OR e.endpoint_type IN ('splice', 'ground') OR e.code LIKE '%-STUD' THEN 'bus' ELSE 'terminals' END AS rule_kind
    FROM public.harness_endpoints e
    JOIN public.harness_designs d ON d.id = e.design_id AND d.vehicle_id = p_vehicle_id
    LEFT JOIN LATERAL (
      SELECT p.node_kind, p.node_kind_basis FROM public.harness_endpoints p
      WHERE p.design_id = e.design_id AND p.code = e.code AND p.id <> e.id AND p.node_kind IS NOT NULL
      -- a kind set by evidence (or kept from it) before one the generic rule set
      ORDER BY (coalesce(p.node_kind_basis, '') LIKE 'reshape v1 rule%'), p.id LIMIT 1) prev ON true
    WHERE NOT coalesce(e.is_superseded, false) AND e.node_kind IS NULL),
  upd AS (
    UPDATE public.harness_endpoints e
    SET node_kind = coalesce(t.prev_kind, t.rule_kind),
        node_kind_basis = CASE WHEN t.prev_kind IS NOT NULL
                               THEN left('kept from this plug''s previous row (RSI pass 32): ' || coalesce(t.prev_basis, 'no basis recorded'), 2000)
                               WHEN t.rule_kind = 'bus'
                               THEN 'reshape v1 rule, applied to a plug the loader added (RSI pass 28): a splice, ground bus or stud is one electrical node'
                               ELSE 'reshape v1 rule, applied to a plug the loader added (RSI pass 28): a device or connector; each wire end is its own node' END
    FROM t
    WHERE e.id = t.id
    RETURNING e.node_kind, t.prev_kind IS NOT NULL AS kept)
  SELECT count(*) FILTER (WHERE node_kind = 'bus'), count(*) FILTER (WHERE node_kind = 'terminals'), count(*) FILTER (WHERE kept)
    INTO n_bus, n_terminals, n_kept FROM upd;
  RETURN jsonb_build_object('plugs_given_bus', n_bus, 'plugs_given_terminals', n_terminals, 'kinds_kept_from_previous_row', n_kept);
END $function$;

CREATE OR REPLACE FUNCTION public.conform_harness_segments(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE n_todo int; n_nets int; n_updated int; n_inserted int; n_retired int; n_skipped int;
BEGIN
  CREATE TEMP TABLE IF NOT EXISTS conf_w (wire_id uuid PRIMARY KEY, code text, from_endpoint_id uuid, to_endpoint_id uuid, gauge int,
    colour text, wire_type text, planned numeric, source text, observed_at timestamptz, trust text) ON COMMIT DROP;
  CREATE TEMP TABLE IF NOT EXISTS conf_hop (wire_id uuid, n int, hops int, from_term uuid, to_term uuid) ON COMMIT DROP;
  CREATE TEMP TABLE IF NOT EXISTS conf_seg (seg_id uuid PRIMARY KEY, wire_id uuid, from_term uuid, to_term uuid, created_at timestamptz) ON COMMIT DROP;
  CREATE TEMP TABLE IF NOT EXISTS conf_match (seg_id uuid PRIMARY KEY, wire_id uuid, hop_n int) ON COMMIT DROP;
  CREATE TEMP TABLE IF NOT EXISTS conf_pair (seg_id uuid, wire_id uuid, hop_n int) ON COMMIT DROP;
  CREATE TEMP TABLE IF NOT EXISTS conf_net (wire_id uuid PRIMARY KEY, net_id uuid, signal_id uuid, net_code text) ON COMMIT DROP;
  TRUNCATE conf_w, conf_hop, conf_seg, conf_match, conf_pair, conf_net;

  INSERT INTO conf_w
  SELECT c.id, c.circuit_code, c.from_endpoint_id, c.to_endpoint_id, c.wire_gauge_awg, c.wire_color, c.wire_type, c.planned_length_ft,
         coalesce(c.source, 'vehicle_custom_circuits ' || c.circuit_code), coalesce(c.observed_at, c.created_at), coalesce(c.trust, 'T3')
  FROM public.vehicle_custom_circuits c JOIN public.vehicle_wiring_overlays o ON o.id = c.overlay_id
  WHERE o.vehicle_id = p_vehicle_id AND NOT coalesce(c.is_superseded, false) AND c.design_status = 'decided';

  -- The reshape's segmentation of each wire's live ends (20261014101500; the rule pass 19 applies).
  INSERT INTO conf_hop
  WITH e AS (
    SELECT w.wire_id, t.id AS term_id, h.code,
           (h.code ILIKE '%GROMMET%' OR h.code IN ('AMP-PASS', 'Firewall')) AS is_grommet,
           CASE WHEN t.endpoint_id = w.from_endpoint_id THEN 'F' WHEN t.endpoint_id = w.to_endpoint_id THEN 'T' ELSE 'M' END AS role,
           coalesce((SELECT fe.location_zone IN ('engine', 'chassis') FROM public.harness_endpoints fe WHERE fe.id = w.from_endpoint_id), false) AS from_engine
    FROM conf_w w
    JOIN public.wire_termination_specs t ON t.circuit_id = w.wire_id AND NOT coalesce(t.is_superseded, false)
    LEFT JOIN public.harness_endpoints h ON h.id = t.endpoint_id),
  ends AS (
    SELECT wire_id, term_id, code, role,
           CASE WHEN role = 'F' THEN 0 WHEN role = 'T' THEN 100
                WHEN code = 'FIREWALL-CABIN' THEN CASE WHEN from_engine THEN 60 ELSE 40 END
                WHEN code = 'FIREWALL-ENGINE' THEN CASE WHEN from_engine THEN 40 ELSE 60 END
                ELSE 50 END AS ord
    FROM e WHERE NOT coalesce(is_grommet, false)),
  wired AS (SELECT DISTINCT wire_id FROM ends),
  bounds AS (
    SELECT w.wire_id, NULL::uuid AS term_id, NULL::text AS code, 'F'::text AS role, -1 AS ord
    FROM wired w WHERE NOT EXISTS (SELECT 1 FROM ends x WHERE x.wire_id = w.wire_id AND x.role = 'F')
    UNION ALL
    SELECT w.wire_id, NULL::uuid, NULL::text, 'T', 101
    FROM wired w WHERE NOT EXISTS (SELECT 1 FROM ends x WHERE x.wire_id = w.wire_id AND x.role = 'T')),
  all_ends AS (SELECT wire_id, term_id, code, role, ord FROM ends UNION ALL SELECT wire_id, term_id, code, role, ord FROM bounds),
  seq AS (
    SELECT wire_id, term_id, code, ord,
           lead(term_id) OVER w AS next_term, lead(code) OVER w AS next_code, lead(ord) OVER w AS next_ord,
           row_number() OVER w AS pos
    FROM all_ends WINDOW w AS (PARTITION BY wire_id ORDER BY ord, code NULLS FIRST, term_id)),
  hops AS (
    SELECT wire_id, pos, term_id AS from_term, next_term AS to_term
    FROM seq
    WHERE next_ord IS NOT NULL AND (term_id IS NOT NULL OR next_term IS NOT NULL)
      AND NOT (coalesce(code, '') IN ('FIREWALL-CABIN', 'FIREWALL-ENGINE')
               AND coalesce(next_code, '') IN ('FIREWALL-CABIN', 'FIREWALL-ENGINE') AND code <> next_code))
  SELECT wire_id, row_number() OVER (PARTITION BY wire_id ORDER BY pos)::int, count(*) OVER (PARTITION BY wire_id)::int, from_term, to_term
  FROM hops;

  -- Two live ends of one wire on one plug is an ambiguity the rule cannot order (pass 11 leaves it in place): skip the wire.
  DELETE FROM conf_hop h
  WHERE h.wire_id IN (SELECT t.circuit_id FROM public.wire_termination_specs t
                      JOIN conf_w w ON w.wire_id = t.circuit_id
                      JOIN public.harness_endpoints e ON e.id = t.endpoint_id
                      WHERE NOT coalesce(t.is_superseded, false) AND NOT (e.code ILIKE '%GROMMET%' OR e.code IN ('AMP-PASS', 'Firewall'))
                      GROUP BY t.circuit_id, t.endpoint_id HAVING count(*) > 1);
  GET DIAGNOSTICS n_skipped = ROW_COUNT;

  INSERT INTO conf_seg
  SELECT s.id, s.vehicle_custom_circuit_id, s.from_termination_id, s.to_termination_id, s.created_at
  FROM public.harness_segments s JOIN conf_w w ON w.wire_id = s.vehicle_custom_circuit_id
  WHERE s.vehicle_id = p_vehicle_id AND NOT s.is_superseded;   -- every live segment, whatever its design status

  -- Segments that already are a desired hop stay as they are.
  INSERT INTO conf_match
  SELECT DISTINCT ON (s.seg_id) s.seg_id, s.wire_id, h.n
  FROM conf_seg s JOIN conf_hop h ON h.wire_id = s.wire_id
       AND h.from_term IS NOT DISTINCT FROM s.from_term AND h.to_term IS NOT DISTINCT FROM s.to_term
  ORDER BY s.seg_id, h.n;
  DELETE FROM conf_match m USING conf_match m2
  WHERE m.wire_id = m2.wire_id AND m.hop_n = m2.hop_n AND m.seg_id > m2.seg_id;   -- one segment per hop

  -- Unmatched segments take unmatched hops in order; what is left over is inserted or superseded.
  INSERT INTO conf_pair
  WITH us AS (
    SELECT s.seg_id, s.wire_id, row_number() OVER (PARTITION BY s.wire_id ORDER BY s.created_at, s.seg_id) AS k
    FROM conf_seg s WHERE s.seg_id NOT IN (SELECT seg_id FROM conf_match)
      AND s.wire_id IN (SELECT wire_id FROM conf_hop)),
  uh AS (
    SELECT h.wire_id, h.n, row_number() OVER (PARTITION BY h.wire_id ORDER BY h.n) AS k
    FROM conf_hop h WHERE NOT EXISTS (SELECT 1 FROM conf_match m WHERE m.wire_id = h.wire_id AND m.hop_n = h.n))
  SELECT us.seg_id, coalesce(us.wire_id, uh.wire_id), uh.n
  FROM us FULL JOIN uh ON uh.wire_id = us.wire_id AND uh.k = us.k;
  SELECT count(DISTINCT wire_id) INTO n_todo FROM conf_pair;

  -- A wire with no segment at all gets a net of its own; the net refold joins it to its node.
  INSERT INTO conf_net
  SELECT w.wire_id, gen_random_uuid(), gen_random_uuid(), 'wire ' || w.code
  FROM conf_w w
  WHERE w.wire_id IN (SELECT wire_id FROM conf_hop)
    AND NOT EXISTS (SELECT 1 FROM conf_seg s WHERE s.wire_id = w.wire_id)
    AND NOT EXISTS (SELECT 1 FROM public.harness_nets n WHERE n.vehicle_id = p_vehicle_id AND NOT n.is_superseded AND n.net_code = 'wire ' || w.code);
  INSERT INTO public.harness_signals (id, vehicle_id, signal_key, name, signal_type, source, method, observed_at, trust)
  SELECT c.signal_id, p_vehicle_id, c.net_code, w.code, NULL, w.source,
         'segment fold (RSI pass 25): a net for a wire with no segment, until the net refold joins it', w.observed_at, w.trust
  FROM conf_net c JOIN conf_w w ON w.wire_id = c.wire_id;
  INSERT INTO public.harness_nets (id, vehicle_id, net_code, signal_id, function, source, method, observed_at, trust)
  SELECT c.net_id, p_vehicle_id, c.net_code, c.signal_id, w.code, w.source,
         'segment fold (RSI pass 25): a net for a wire with no segment, until the net refold joins it', w.observed_at, w.trust
  FROM conf_net c JOIN conf_w w ON w.wire_id = c.wire_id;
  GET DIAGNOSTICS n_nets = ROW_COUNT;

  -- Segments left over are superseded, pointing at a segment the wire keeps.
  UPDATE public.harness_segments s
  SET is_superseded = true,
      superseded_by = (SELECT min(x.seg_id::text)::uuid
                       FROM (SELECT m.seg_id FROM conf_match m WHERE m.wire_id = p.wire_id
                             UNION ALL
                             SELECT p2.seg_id FROM conf_pair p2 WHERE p2.wire_id = p.wire_id AND p2.hop_n IS NOT NULL AND p2.seg_id IS NOT NULL) x),
      method = s.method || '; superseded by the segment fold (RSI pass 25): the wire''s live ends make fewer hops'
  FROM conf_pair p
  WHERE s.id = p.seg_id AND p.hop_n IS NULL;
  GET DIAGNOSTICS n_retired = ROW_COUNT;

  -- Unmatched segments take their hop in place.
  UPDATE public.harness_segments s
  SET from_termination_id = h.from_term, to_termination_id = h.to_term,
      planned_length_ft = CASE WHEN h.hops = 1 THEN coalesce(s.planned_length_ft, CASE WHEN w.planned > 0 THEN w.planned END) END,
      planned_length_method = CASE WHEN h.hops = 1 THEN coalesce(s.planned_length_method, 'whole-wire estimate from the wire row')
                                   ELSE 'unknown: the whole-wire estimate (' || coalesce(w.planned::text, 'none') || ' ft) was never split at its junctions' END,
      method = s.method || '; ends conformed to the wire''s live ends, hop ' || h.n || ' of ' || h.hops || ' (RSI pass 25)'
  FROM conf_pair p JOIN conf_hop h ON h.wire_id = p.wire_id AND h.n = p.hop_n JOIN conf_w w ON w.wire_id = p.wire_id
  WHERE s.id = p.seg_id AND p.seg_id IS NOT NULL;
  GET DIAGNOSTICS n_updated = ROW_COUNT;

  -- Hops left over become segments: copied from a segment the wire keeps, or new on the wire's own net.
  INSERT INTO public.harness_segments (vehicle_id, net_id, from_termination_id, to_termination_id, wire_part_id, gauge_awg, colour,
    planned_length_ft, planned_length_method, build_state, source, method, observed_at, trust, vehicle_custom_circuit_id, design_status)
  SELECT p_vehicle_id, coalesce(k.net_id, cn.net_id), h.from_term, h.to_term, k.wire_part_id, coalesce(k.gauge_awg, w.gauge),
         coalesce(k.colour, w.colour),
         CASE WHEN h.hops = 1 AND w.planned > 0 THEN w.planned END,
         CASE WHEN h.hops = 1 THEN 'whole-wire estimate from the wire row'
              ELSE 'unknown: the whole-wire estimate (' || coalesce(w.planned::text, 'none') || ' ft) was never split at its junctions' END,
         coalesce(k.build_state, 'uncut'), w.source,
         'hop ' || h.n || ' of ' || h.hops || ' of the wire, from its live ends (RSI pass 25, the reshape v1 rule)', w.observed_at, w.trust,
         w.wire_id, coalesce(k.design_status, 'decided')
  FROM conf_pair p
  JOIN conf_hop h ON h.wire_id = p.wire_id AND h.n = p.hop_n
  JOIN conf_w w ON w.wire_id = p.wire_id
  LEFT JOIN LATERAL (SELECT s.* FROM public.harness_segments s
                     WHERE s.vehicle_custom_circuit_id = p.wire_id AND NOT s.is_superseded ORDER BY s.created_at, s.id LIMIT 1) k ON true
  LEFT JOIN conf_net cn ON cn.wire_id = p.wire_id
  WHERE p.seg_id IS NULL AND coalesce(k.net_id, cn.net_id) IS NOT NULL;
  GET DIAGNOSTICS n_inserted = ROW_COUNT;

  RETURN jsonb_build_object('wires_conformed', n_todo, 'segments_updated', n_updated, 'segments_added', n_inserted,
                            'segments_superseded', n_retired, 'nets_for_new_wires', n_nets, 'hops_skipped_two_ends_on_one_plug', n_skipped);
END $function$;

CREATE OR REPLACE FUNCTION public.digital_twin_set_updated_at()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
  NEW.updated_at = NOW();
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fold_harness_net_protection(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE added int; repointed int; cleared int; from_pin int; from_design int; conflicts int; limited int; sets int; paralleled int;
BEGIN
  CREATE TEMP TABLE IF NOT EXISTS fold_protection_pins (net_id uuid, channel_id uuid, fuse numeric, channel_number int, basis text) ON COMMIT DROP;
  CREATE TEMP TABLE IF NOT EXISTS fold_protection_target (net_id uuid PRIMARY KEY, channel_id uuid, channel_ids uuid[], basis text, by_pin boolean) ON COMMIT DROP;
  TRUNCATE fold_protection_pins, fold_protection_target;

  -- Every PDM output pin a live segment of the net lands on.
  INSERT INTO fold_protection_pins
  SELECT DISTINCT s.net_id, ch.id, ch.fuse_rating_amps, ch.channel_number, e.code || ' ' || t.cavity || ' = ' || p.pin_function
  FROM public.harness_segments s
  JOIN public.harness_nets n ON n.id = s.net_id AND NOT n.is_superseded
  JOIN public.wire_termination_specs t ON t.id IN (s.from_termination_id, s.to_termination_id) AND NOT coalesce(t.is_superseded, false)
  JOIN public.harness_endpoints e ON e.id = t.endpoint_id AND e.code ~ '^PDM(15|30)-[AB]$'
  JOIN public.device_pin_maps p ON p.device_model = split_part(e.code, '-', 1) AND p.firmware_version IS NULL
       AND regexp_replace(upper(p.pin_number), '^([A-Z]+)0*([0-9]+)$', '\1\2') = regexp_replace(upper(t.cavity), '^([A-Z]+)0*([0-9]+)$', '\1\2')
       AND coalesce(substring(p.pin_function FROM '^OUT([0-9]+)'), substring(p.pin_function FROM '^Output ([0-9]+)')) IS NOT NULL
  JOIN public.pdm_units u ON u.vehicle_id = s.vehicle_id AND u.model = 'MoTeC ' || p.device_model
  JOIN public.pdm_channels ch ON ch.pdm_unit_id = u.id
       AND ch.channel_number = coalesce(substring(p.pin_function FROM '^OUT([0-9]+)'), substring(p.pin_function FROM '^Output ([0-9]+)'))::int
  WHERE s.vehicle_id = p_vehicle_id AND n.vehicle_id = p_vehicle_id AND NOT s.is_superseded;

  WITH nets AS (SELECT id FROM public.harness_nets WHERE vehicle_id = p_vehicle_id AND NOT is_superseded),
  pin AS (
    SELECT q.net_id,
           (array_agg(q.channel_id ORDER BY q.fuse DESC NULLS LAST, q.channel_number))[1] AS channel_id,
           array_agg(q.channel_id ORDER BY q.fuse DESC NULLS LAST, q.channel_number) AS channel_ids,
           string_agg(q.basis, '; ' ORDER BY q.fuse DESC NULLS LAST, q.channel_number) AS basis
    FROM (SELECT DISTINCT ON (net_id, channel_id) * FROM fold_protection_pins ORDER BY net_id, channel_id, basis) q
    GROUP BY q.net_id),
  design AS (
    SELECT s.net_id, min(ch.id::text)::uuid AS channel_id, count(DISTINCT ch.id) AS n_outputs,
           string_agg(DISTINCT c.circuit_code || ' from ' || d.box || ':OUT' || d.n, ', ') AS basis
    FROM public.harness_segments s
    JOIN public.vehicle_custom_circuits c ON c.id = s.vehicle_custom_circuit_id
    CROSS JOIN LATERAL (SELECT coalesce(substring(c.from_component FROM '(PDM15|PDM30):OUT[0-9]+'), substring(c.from_component FROM 'SPL-(PDM15|PDM30)-OUT[0-9]+')) AS box,
                               coalesce(substring(c.from_component FROM '(?:PDM15|PDM30):OUT([0-9]+)'), substring(c.from_component FROM 'SPL-(?:PDM15|PDM30)-OUT([0-9]+)'))::int AS n) d
    JOIN public.pdm_units u ON u.vehicle_id = s.vehicle_id AND u.model = 'MoTeC ' || d.box
    JOIN public.pdm_channels ch ON ch.pdm_unit_id = u.id AND ch.channel_number = d.n
    WHERE s.vehicle_id = p_vehicle_id AND NOT s.is_superseded AND s.net_id IN (SELECT id FROM nets) AND d.box IS NOT NULL
    GROUP BY s.net_id)
  INSERT INTO fold_protection_target (net_id, channel_id, channel_ids, basis, by_pin)
  SELECT n.id,
         coalesce(pin.channel_id, CASE WHEN design.n_outputs = 1 THEN design.channel_id END),
         coalesce(pin.channel_ids, CASE WHEN design.n_outputs = 1 THEN ARRAY[design.channel_id] END),
         CASE WHEN pin.channel_id IS NOT NULL AND cardinality(pin.channel_ids) > 1
                THEN 'paralleled PDM output pins (' || pin.basis || ')'
              WHEN pin.channel_id IS NOT NULL THEN 'the PDM output pin (' || pin.basis || ')'
              WHEN design.n_outputs = 1 THEN 'the output the design names (' || design.basis || '); no wire end lands on a PDM pin' END,
         pin.channel_id IS NOT NULL
  FROM nets n LEFT JOIN pin ON pin.net_id = n.id LEFT JOIN design ON design.net_id = n.id;

  SELECT count(*) FILTER (WHERE by_pin), count(*) FILTER (WHERE channel_id IS NOT NULL AND NOT by_pin),
         count(*) FILTER (WHERE cardinality(channel_ids) > 1)
    INTO from_pin, from_design, paralleled
  FROM fold_protection_target;

  UPDATE public.harness_nets n SET protection_pdm_channel_id = f.channel_id,
         method = n.method || '; protection (RSI pass 13 fold): ' || f.basis
  FROM fold_protection_target f
  WHERE n.id = f.net_id AND f.channel_id IS NOT NULL AND n.protection_pdm_channel_id IS NULL;
  GET DIAGNOSTICS added = ROW_COUNT;
  UPDATE public.harness_nets n SET protection_pdm_channel_id = f.channel_id,
         method = n.method || '; protection re-pointed (RSI pass 13 fold): ' || f.basis
  FROM fold_protection_target f
  WHERE n.id = f.net_id AND f.channel_id IS NOT NULL AND n.protection_pdm_channel_id IS DISTINCT FROM f.channel_id;
  GET DIAGNOSTICS repointed = ROW_COUNT;
  UPDATE public.harness_nets n SET protection_pdm_channel_id = NULL,
         method = n.method || '; protection cleared (RSI pass 13 fold): no wire end on a PDM output pin and no output named by its wires'
  FROM fold_protection_target f
  WHERE n.id = f.net_id AND f.channel_id IS NULL AND n.protection_pdm_channel_id IS NOT NULL;
  GET DIAGNOSTICS cleared = ROW_COUNT;
  -- RSI pass 27: the whole set of outputs on the net.
  UPDATE public.harness_nets n SET protection_pdm_channel_ids = f.channel_ids,
         method = n.method || CASE WHEN cardinality(f.channel_ids) > 1 THEN '; paralleled outputs (RSI pass 27): ' || f.basis ELSE '' END
  FROM fold_protection_target f
  WHERE n.id = f.net_id AND n.protection_pdm_channel_ids IS DISTINCT FROM f.channel_ids;
  GET DIAGNOSTICS sets = ROW_COUNT;

  -- Limit and load from the protecting outputs (RSI pass 15, summed over paralleled outputs since pass 27): the sum of
  -- the programmed limits when every output in the set is set; the sum of the outputs' distinct cited loads when each
  -- output's every load sits in this net (a load split over several nets is not divided).
  UPDATE public.harness_nets n
  SET protection_setting_a = x.setting,
      nominal_current_a = coalesce(x.load, CASE WHEN n.method LIKE '%limit and load (RSI pass 15)%' THEN NULL ELSE n.nominal_current_a END),
      method = n.method || '; limit and load (RSI pass 15): ' || x.basis
  FROM (
    SELECT n2.id,
           CASE WHEN bool_and(ch.setting_status = 'set') THEN sum(ch.max_current_setting_a) END AS setting,
           CASE WHEN bool_and(ch.load_a IS NOT NULL AND cardinality(ch.setting_loads) > 0
                              AND NOT EXISTS (SELECT 1 FROM unnest(ch.setting_loads) lw(code)
                                              WHERE NOT EXISTS (SELECT 1 FROM public.harness_segments s
                                                                JOIN public.vehicle_custom_circuits c ON c.id = s.vehicle_custom_circuit_id
                                                                WHERE s.net_id = n2.id AND NOT s.is_superseded AND c.circuit_code = lw.code)))
                THEN (SELECT sum(dl.load_a) FROM (SELECT DISTINCT ch2.load_a, ch2.setting_loads FROM public.pdm_channels ch2
                                                   WHERE ch2.id = ANY (n2.protection_pdm_channel_ids)) dl) END AS load,
           string_agg(replace(u.model, 'MoTeC ', '') || ' OUT' || ch.channel_number || ' ' || coalesce(ch.setting_status, 'not in the design''s settings')
                        || coalesce(', limit ' || ch.max_current_setting_a || ' A', '') || coalesce(', load ' || ch.load_a || ' A', ''),
                      ' + ' ORDER BY array_position(n2.protection_pdm_channel_ids, ch.id))
             || CASE WHEN count(*) > 1 THEN ' (paralleled: the limits add)' ELSE '' END AS basis
    FROM public.harness_nets n2
    JOIN public.pdm_channels ch ON ch.id = ANY (coalesce(n2.protection_pdm_channel_ids, ARRAY[n2.protection_pdm_channel_id]))
    JOIN public.pdm_units u ON u.id = ch.pdm_unit_id
    WHERE n2.vehicle_id = p_vehicle_id AND NOT n2.is_superseded AND n2.protection_pdm_channel_id IS NOT NULL
    GROUP BY n2.id) x
  WHERE n.id = x.id
    AND (n.protection_setting_a IS DISTINCT FROM x.setting
         OR (x.load IS NOT NULL AND n.nominal_current_a IS DISTINCT FROM x.load)
         OR (x.load IS NULL AND n.method LIKE '%limit and load (RSI pass 15)%' AND n.nominal_current_a IS NOT NULL));
  GET DIAGNOSTICS limited = ROW_COUNT;

  SELECT count(*) INTO conflicts FROM public.v_harness_pdm_protection_check
  WHERE vehicle_id = p_vehicle_id AND NOT agrees;
  RETURN jsonb_build_object('nets_protected_from_a_pin', from_pin, 'nets_protected_from_the_design', from_design,
                            'nets_with_paralleled_outputs', paralleled, 'protection_added', added,
                            'protection_repointed', repointed, 'protection_cleared', cleared, 'output_sets_written', sets,
                            'nets_given_limit_or_load', limited, 'wires_disagreeing_with_the_design', conflicts);
END $function$;

CREATE OR REPLACE FUNCTION public.guard_build_manifest_purchase_review()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE context_ text; lines_ text[]; frame_ text; protected_ text[]:=ARRAY[
  'id','vehicle_id','purchased','status','evidence_level','lifecycle_state',
  'actual_cost','evidence_sources','purchase_review_observation_id']; changed_ boolean;
BEGIN
  IF TG_OP='DELETE' THEN
    IF OLD.purchase_review_observation_id IS NOT NULL THEN
      RAISE EXCEPTION 'reviewed manifest testimony must be retained' USING ERRCODE='23514';
    END IF;
    RETURN OLD;
  END IF;
  IF TG_OP='INSERT' THEN
    changed_:=NEW.purchase_review_observation_id IS NOT NULL;
  ELSE
    changed_:=(OLD.purchase_review_observation_id IS NOT NULL OR NEW.purchase_review_observation_id IS NOT NULL)
      AND EXISTS(SELECT 1 FROM unnest(protected_) k WHERE to_jsonb(NEW)->k IS DISTINCT FROM to_jsonb(OLD)->k);
  END IF;
  IF changed_ THEN
    GET DIAGNOSTICS context_=PG_CONTEXT;
    lines_:=string_to_array(rtrim(context_,chr(10)||chr(13)),chr(10));
    frame_:=lines_[cardinality(lines_)];
    -- Quoted SQL/comments can contain a forged frame; the final genuine frame
    -- must still be this registered postgres-owned top-level private writer.
    IF current_user<>'postgres' OR frame_ !~
      '^PL/pgSQL function (public\.)?correct_build_manifest_purchase_evidence\(uuid,text,uuid\) line [0-9]+ at SQL statement$'
      OR NOT EXISTS(SELECT 1 FROM pg_proc p WHERE p.oid=to_regprocedure('public.correct_build_manifest_purchase_evidence(uuid,text,uuid)')
        AND p.proowner=(SELECT oid FROM pg_roles WHERE rolname='postgres') AND p.prosecdef
        AND p.prokind='f' AND p.prolang=(SELECT oid FROM pg_language WHERE lanname='plpgsql')) THEN
      RAISE EXCEPTION 'purchase review and its retained proof require the sanctioned writer' USING ERRCODE='42501';
    END IF;
  END IF;
  RETURN NEW;
END $function$;

CREATE OR REPLACE FUNCTION public.harness_endpoint_device_scope()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
BEGIN
 IF NEW.manifest_device_id IS NULL THEN NEW.device_vehicle_id:=NULL;RETURN NEW;END IF;
 SELECT d.vehicle_id INTO NEW.device_vehicle_id FROM public.harness_designs d WHERE d.id=NEW.design_id;
 IF NEW.device_vehicle_id IS NULL THEN
  RAISE EXCEPTION 'Linked device requires a vehicle-owned harness design' USING ERRCODE='23514';
 END IF;
 RETURN NEW;
END $function$;

CREATE OR REPLACE FUNCTION public.harness_model_signal(p_vehicle_ids uuid[], p_reason text, p_immediate boolean DEFAULT false)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE cfg jsonb:=public.model_fold_config(); ids uuid[]; at_ timestamptz;
BEGIN
 SELECT array_agg(x ORDER BY x) INTO ids FROM (SELECT DISTINCT unnest(p_vehicle_ids) AS x) u
  WHERE x::text NOT LIKE '9cf5b7a4%' AND (public.harness_model_in_scope(x)
    OR EXISTS (SELECT FROM public.harness_model_state st WHERE st.vehicle_id=x));
 IF ids IS NULL THEN RETURN; END IF;
 INSERT INTO public.harness_model_state AS s(vehicle_id,source_epoch,source_changed_at)
  SELECT x,1,clock_timestamp() FROM unnest(ids) x
 ON CONFLICT(vehicle_id) DO UPDATE SET source_epoch=s.source_epoch+1,source_changed_at=clock_timestamp(),
  last_error_code=NULL,failure_count=0,retry_after=NULL;
 IF NOT coalesce((cfg->>'enabled')::boolean,false) OR NOT coalesce((cfg->>'signals_enabled')::boolean,false) THEN RETURN; END IF;
 at_:=clock_timestamp()-CASE WHEN p_immediate THEN make_interval(secs=>greatest(0,coalesce((cfg->>'settle_seconds')::int,0))) ELSE interval '0' END;
 -- Use the existing signal/work/tick machinery. No facet rows are locked by a harness source write.
 INSERT INTO public.model_fold_signal(vehicle_id,reason,priority,at)
 SELECT x,'harness:'||p_reason,2,at_ FROM unnest(ids) x
 WHERE public.harness_model_in_scope(x)
  AND NOT EXISTS (SELECT FROM public.model_fold_signal s WHERE s.vehicle_id=x);
END $function$;

CREATE OR REPLACE FUNCTION public.harness_model_source_changed()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE a jsonb; b jsonb; ids uuid[];
BEGIN
 IF TG_OP='UPDATE' AND to_jsonb(NEW) IS NOT DISTINCT FROM to_jsonb(OLD) THEN RETURN NULL; END IF;
 IF TG_OP<>'DELETE' THEN a:=to_jsonb(NEW); END IF;
 IF TG_OP<>'INSERT' THEN b:=to_jsonb(OLD); END IF;
 IF TG_TABLE_NAME='vehicles' THEN
  -- Visibility changes only concern already enrolled harnesses; do not enroll the vehicle population.
  IF NOT EXISTS (SELECT FROM public.harness_model_state st WHERE st.vehicle_id=NEW.id) THEN RETURN NULL; END IF;
  ids:=ARRAY[NEW.id];
 ELSIF TG_TABLE_NAME='vehicle_custom_circuits' THEN
  SELECT array_agg(DISTINCT o.vehicle_id) INTO ids FROM public.vehicle_wiring_overlays o
   WHERE o.id IN ((a->>'overlay_id')::uuid,(b->>'overlay_id')::uuid);
 ELSIF TG_TABLE_NAME='vehicle_wiring_overlays' THEN
  ids:=ARRAY[(a->>'vehicle_id')::uuid,(b->>'vehicle_id')::uuid];
 ELSIF TG_TABLE_NAME='harness_endpoints' THEN
  SELECT array_agg(DISTINCT d.vehicle_id) INTO ids FROM public.harness_designs d
   WHERE d.id IN ((a->>'design_id')::uuid,(b->>'design_id')::uuid);
 ELSIF TG_TABLE_NAME='harness_splice_members' THEN
  SELECT array_agg(DISTINCT sp.vehicle_id) INTO ids FROM public.harness_splices sp
   WHERE sp.id IN((a->>'splice_id')::uuid,(b->>'splice_id')::uuid);
 ELSIF TG_TABLE_NAME='catalog_parts' THEN
  SELECT array_agg(DISTINCT v) INTO ids FROM (
   -- Canonical material status may resolve a missing or ambiguous MIL stock key after this insert/update.
   SELECT st.vehicle_id AS v FROM public.harness_model_state st
    WHERE coalesce(a->>'part_number','') ~ '^M22759/(16|32)-' OR coalesce(b->>'part_number','') ~ '^M22759/(16|32)-'
   UNION
   SELECT s.vehicle_id AS v FROM public.harness_segments s WHERE NOT s.is_superseded
    AND s.wire_part_id IN ((a->>'id')::uuid,(b->>'id')::uuid)
   UNION SELECT t.vehicle_id FROM public.wire_termination_specs t WHERE NOT coalesce(t.is_superseded,false)
    AND ((a->>'id')::uuid IN (t.terminal_contact_catalog_id,t.pin_seal_catalog_id,t.crimp_tool_catalog_id,t.connector_housing_catalog_id,t.wedge_lock_catalog_id,t.boot_catalog_id)
      OR (b->>'id')::uuid IN (t.terminal_contact_catalog_id,t.pin_seal_catalog_id,t.crimp_tool_catalog_id,t.connector_housing_catalog_id,t.wedge_lock_catalog_id,t.boot_catalog_id))
   UNION SELECT sp.vehicle_id FROM public.harness_splices sp WHERE NOT sp.is_superseded
    AND sp.part_id IN((a->>'id')::uuid,(b->>'id')::uuid)) q;
 ELSIF TG_TABLE_NAME='harness_build_events' THEN
  ids:=ARRAY[(a->>'vehicle_id')::uuid,(b->>'vehicle_id')::uuid];
 ELSIF TG_TABLE_NAME='harness_model_rules' THEN
  SELECT array_agg(s.vehicle_id) INTO ids FROM public.harness_model_state s;
 ELSE
  ids:=ARRAY[(a->>'vehicle_id')::uuid,(b->>'vehicle_id')::uuid];
 END IF;
 PERFORM public.harness_model_signal(ids,TG_TABLE_NAME||':'||lower(TG_OP));
 RETURN NULL;
END $function$;

CREATE OR REPLACE FUNCTION public.key_harness_endpoints_to_topology(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE changed int; keyed int; unkeyed int;
BEGIN
  WITH RECURSIVE eps AS (
    SELECT e.id, coalesce(substring(e.pos_source FROM '^digital-twin (?:anchor|object) ([A-Za-z0-9_]+)'), cur.node_code) AS code
    FROM public.harness_endpoints e
    LEFT JOIN public.harness_topology_nodes cur ON cur.id = e.topology_node_id
    WHERE NOT coalesce(e.is_superseded, false)
      AND EXISTS (SELECT 1 FROM public.wire_termination_specs t
                  WHERE t.endpoint_id = e.id AND t.vehicle_id = p_vehicle_id AND NOT coalesce(t.is_superseded, false))),
  chain(code, node_id, is_sup, next_id, depth) AS (
    SELECT n.node_code, n.id, n.is_superseded, n.superseded_by, 0
    FROM public.harness_topology_nodes n
    WHERE n.vehicle_id = p_vehicle_id AND n.node_code IN (SELECT code FROM eps)
    UNION ALL
    SELECT ch.code, n.id, n.is_superseded, n.superseded_by, ch.depth + 1
    FROM chain ch JOIN public.harness_topology_nodes n ON n.id = ch.next_id
    WHERE ch.is_sup AND ch.depth < 20),
  target AS (SELECT DISTINCT ON (code) code, node_id FROM chain WHERE NOT is_sup ORDER BY code, depth, node_id)
  UPDATE public.harness_endpoints e SET topology_node_id = t.node_id
  FROM eps JOIN target t ON t.code = eps.code
  WHERE e.id = eps.id AND e.topology_node_id IS DISTINCT FROM t.node_id;
  GET DIAGNOSTICS changed = ROW_COUNT;

  SELECT count(*) FILTER (WHERE n.id IS NOT NULL), count(*) FILTER (WHERE n.id IS NULL AND e.pos_x_m IS NOT NULL)
    INTO keyed, unkeyed
  FROM public.harness_endpoints e
  LEFT JOIN public.harness_topology_nodes n ON n.id = e.topology_node_id AND NOT n.is_superseded
  WHERE NOT coalesce(e.is_superseded, false)
    AND EXISTS (SELECT 1 FROM public.wire_termination_specs t
                WHERE t.endpoint_id = e.id AND t.vehicle_id = p_vehicle_id AND NOT coalesce(t.is_superseded, false));
  RETURN jsonb_build_object('plugs_rekeyed', changed, 'plugs_at_a_live_point', keyed, 'positioned_plugs_with_no_point', unkeyed);
END $function$;

CREATE OR REPLACE FUNCTION public.key_harness_segments(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE n_keyed int; n_rekeyed int; n_links int; n_linked_segments int;
BEGIN
  CREATE TEMP TABLE IF NOT EXISTS segkey_part (seg_id uuid PRIMARY KEY, old_part uuid, part_id uuid) ON COMMIT DROP;
  TRUNCATE segkey_part;

  -- The reshape's rule: the catalog's exact M22759/16 or /32 part for the wire's spec, gauge and colour digits.
  INSERT INTO segkey_part
  SELECT s.id, s.wire_part_id, p.id
  FROM public.harness_segments s
  JOIN public.vehicle_custom_circuits c ON c.id = s.vehicle_custom_circuit_id
  JOIN public.vehicle_wiring_overlays o ON o.id=c.overlay_id AND o.vehicle_id=s.vehicle_id
  CROSS JOIN LATERAL (
    SELECT cp.id FROM public.catalog_parts cp
    WHERE c.wire_type ~ '^M22759/(16|32)$'
      AND cp.part_number = c.wire_type || '-' || (CASE WHEN c.wire_gauge_awg>0 THEN c.wire_gauge_awg::text
        WHEN c.wire_type='M22759/16' AND c.wire_gauge_awg=0 THEN '01'
        WHEN c.wire_type='M22759/16' AND c.wire_gauge_awg=-1 THEN '02' END) || '-' || (
        SELECT CASE WHEN count(*)=count(digit) THEN string_agg(digit, '' ORDER BY ord) END
        FROM unnest(string_to_array(lower(c.wire_color), '/')) WITH ORDINALITY AS u(x, ord)
        CROSS JOIN LATERAL(SELECT CASE btrim(x) WHEN 'black' THEN '0' WHEN 'brown' THEN '1' WHEN 'red' THEN '2' WHEN 'orange' THEN '3'
                                   WHEN 'yellow' THEN '4' WHEN 'green' THEN '5' WHEN 'blue' THEN '6' WHEN 'violet' THEN '7'
                                   WHEN 'gray' THEN '8' WHEN 'white' THEN '9' END AS digit) colours)
    ORDER BY cp.id LIMIT 1) p
  WHERE s.vehicle_id = p_vehicle_id AND NOT s.is_superseded AND s.wire_part_id IS DISTINCT FROM p.id
    -- Key a design plan, never reinterpret material already cut, measured or
    -- progressed on its circuit, including newly recognized colours/sizes.
    AND NOT coalesce(c.is_superseded,false)
    AND s.build_state='uncut' AND s.measured_length_ft IS NULL AND s.measured_at IS NULL
      AND c.build_state='uncut' AND to_jsonb(c)->>'measured_length_ft' IS NULL
      AND NOT EXISTS(SELECT FROM public.harness_build_events b
       WHERE b.vehicle_id=p_vehicle_id AND b.circuit_id=c.id AND b.to_state<>'uncut');

  SELECT count(*) FILTER (WHERE old_part IS NULL), count(*) FILTER (WHERE old_part IS NOT NULL) INTO n_keyed, n_rekeyed FROM segkey_part;
  UPDATE public.harness_segments s SET wire_part_id = k.part_id
  FROM segkey_part k
  WHERE s.id = k.seg_id;

  -- Pass 1's rule: a segment carries the option couplings of its wire-end plugs.
  WITH ins AS (
    INSERT INTO public.wiring_decision_links (decision_id, relation, segment_id, note, source, trust)
    SELECT DISTINCT l.decision_id, 'coupled_with', s.id,
           'derived from the coupling of the segment''s wire-end plugs (RSI pass 1 rule, re-run by key_harness_segments, pass 30)',
           'wiring_decision_links (endpoint couplings)', 'T3'
    FROM public.harness_segments s
    JOIN public.wire_termination_specs t ON t.id IN (s.from_termination_id, s.to_termination_id)
    JOIN public.wiring_decision_links l ON l.endpoint_id = t.endpoint_id AND l.relation = 'coupled_with'
    WHERE s.vehicle_id = p_vehicle_id AND NOT s.is_superseded
      AND NOT EXISTS (SELECT 1 FROM public.wiring_decision_links x
                      WHERE x.segment_id = s.id AND x.decision_id = l.decision_id AND x.relation = 'coupled_with')
    RETURNING segment_id)
  SELECT count(*), count(DISTINCT segment_id) INTO n_links, n_linked_segments FROM ins;

  RETURN jsonb_build_object('segments_keyed_to_a_part', n_keyed, 'segments_rekeyed', n_rekeyed,
                            'option_links_added', n_links, 'segments_given_links', n_linked_segments);
END $function$;

CREATE OR REPLACE FUNCTION public.key_harness_wire_end_cavities(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE keyed int; housed int; candidates int; unkeyed int;
BEGIN
  CREATE TEMP TABLE IF NOT EXISTS cav_key (termination_id uuid PRIMARY KEY, model text, cavity_id text) ON COMMIT DROP;
  TRUNCATE cav_key;

  INSERT INTO cav_key
  SELECT t.id,
         CASE WHEN e.code IN ('FIREWALL-CABIN', 'FIREWALL-ENGINE') AND t.connector_family = 'd38999_20' THEN 'MIL-DTL-38999 III 25-61'
              WHEN e.code ~ '^(M130|PDM30|PDM15)-A$' AND t.connector_family = 'ssc' THEN 'TE Superseal 1.0 34-way key 1'
              WHEN e.code ~ '^(M130|PDM30|PDM15)-B$' AND t.connector_family = 'ssc' THEN 'TE Superseal 1.0 26-way key 1'
              WHEN t.connector_family IN ('dt', 'dtp') AND x.series IS NOT NULL THEN 'Deutsch ' || x.series || ' ' || x.ways || '-way' END,
         CASE WHEN t.connector_family = 'd38999_20' THEN t.cavity
              WHEN t.connector_family = 'ssc' AND substring(t.cavity FROM '^([AB])0*[1-9][0-9]?$') = right(e.code, 1)
                THEN substring(t.cavity FROM '^[AB]0*([1-9][0-9]?)$')
              WHEN t.connector_family IN ('dt', 'dtp') AND substring(t.cavity FROM '^\s*([0-9]+)')::int BETWEEN 1 AND x.ways
                THEN substring(t.cavity FROM '^\s*([0-9]+)')::int::text END
  FROM public.wire_termination_specs t
  JOIN public.harness_endpoints e ON e.id = t.endpoint_id
  LEFT JOIN LATERAL (
    SELECT m[1] AS series, m[2]::int AS ways
    FROM regexp_matches(upper(coalesce(e.part_number, '')), '\m(DTP|DT)0[46]-0?([0-9]+)', 'g') AS m
    LIMIT 1) x ON true
  WHERE t.vehicle_id = p_vehicle_id AND NOT coalesce(t.is_superseded, false) AND t.cavity_layout_id IS NULL;
  DELETE FROM cav_key WHERE model IS NULL OR cavity_id IS NULL;
  SELECT count(*) INTO candidates FROM cav_key;

  UPDATE public.wire_termination_specs t SET cavity_layout_id = l.id
  FROM cav_key k JOIN public.connector_cavity_layouts l ON l.connector_model = k.model AND l.cavity_id = k.cavity_id
  WHERE t.id = k.termination_id AND t.cavity_layout_id IS NULL;
  GET DIAGNOSTICS keyed = ROW_COUNT;

  UPDATE public.wire_termination_specs t SET connector_housing_catalog_id = l.housing_part_id
  FROM (SELECT DISTINCT termination_id, model FROM cav_key) k
  JOIN (SELECT DISTINCT connector_model, housing_part_id FROM public.connector_cavity_layouts WHERE housing_part_id IS NOT NULL) l
    ON l.connector_model = k.model
  WHERE t.id = k.termination_id AND t.connector_housing_catalog_id IS NULL;
  GET DIAGNOSTICS housed = ROW_COUNT;

  SELECT count(*) INTO unkeyed FROM public.wire_termination_specs t
  WHERE t.vehicle_id = p_vehicle_id AND NOT coalesce(t.is_superseded, false) AND t.cavity_layout_id IS NULL;
  RETURN jsonb_build_object('ends_keyed', keyed, 'housings_keyed', housed, 'ends_with_a_keyable_cavity', candidates,
                            'live_ends_without_a_cavity_key', unkeyed);
END $function$;

CREATE OR REPLACE FUNCTION public.key_harness_wire_ends(p_vehicle_id uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE total int := 0; n int; pair text[];
BEGIN
  FOREACH pair SLICE 1 IN ARRAY ARRAY[
    ['terminal_contact_pn', 'terminal_contact_catalog_id'], ['crimp_tool_pn', 'crimp_tool_catalog_id'],
    ['pin_seal_pn', 'pin_seal_catalog_id'], ['wedge_lock_pn', 'wedge_lock_catalog_id'],
    ['connector_housing_pn', 'connector_housing_catalog_id'], ['heat_shrink_pn', 'heat_shrink_catalog_id'],
    ['label_pn', 'label_catalog_id'], ['boot_pn', 'boot_catalog_id']]
  LOOP
    EXECUTE format(
      'UPDATE public.wire_termination_specs t SET %2$I = c.id
         FROM (SELECT part_number, min(id::text)::uuid AS id FROM public.catalog_parts GROUP BY part_number HAVING count(*) = 1) c
        WHERE t.vehicle_id = $1 AND NOT coalesce(t.is_superseded, false) AND t.%2$I IS NULL AND c.part_number = t.%1$I',
      pair[1], pair[2]) USING p_vehicle_id;
    GET DIAGNOSTICS n = ROW_COUNT;
    total := total + n;
  END LOOP;
  RETURN total;
END
$function$;

CREATE OR REPLACE FUNCTION public.load_harness_splices(p_vehicle_id uuid, p_rows jsonb, p_source text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE n_rows int; n_written int; n_changed int; n_kept int; n_retired int; n_members int; n_keyed int;
        unkeyed text[]; unplaced text[]; nets jsonb; shorted_before int; shorted_after int;
BEGIN
  IF jsonb_typeof(p_rows) IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'p_rows must be a JSON array of registry splices rows'; END IF;
  CREATE TEMP TABLE IF NOT EXISTS load_splice_row (ord int PRIMARY KEY, v jsonb, plug text, cavity text, splice_code text) ON COMMIT DROP;
  CREATE TEMP TABLE IF NOT EXISTS load_splice (splice_code text PRIMARY KEY, placement text, at_label text, endpoint_id uuid, cavity text,
    part_number text, part_id uuid, design_equiv_awg numeric[], fingerprint text, live_id uuid, new_id uuid) ON COMMIT DROP;
  CREATE TEMP TABLE IF NOT EXISTS load_splice_member (splice_code text, ordinal int, member_label text, circuit_id uuid, side smallint) ON COMMIT DROP;
  TRUNCATE load_splice_row, load_splice, load_splice_member;

  SELECT numerator INTO shorted_before FROM public.v_harness_coverage
  WHERE vehicle_id = p_vehicle_id AND measure = 'nets that join a supply to ground (must be 0)';

  -- One row per registry splice; a splice at a pin is numbered among the splices at that pin.
  INSERT INTO load_splice_row
  SELECT r.ord, r.v, r.plug, r.cavity,
         CASE WHEN r.cavity IS NOT NULL THEN r.plug || ' ' || r.cavity || ' #' || r.n
              WHEN r.k > 1 THEN r.plug || ' #' || r.n ELSE r.plug END
  FROM (SELECT p.*, row_number() OVER (PARTITION BY p.plug, p.cavity ORDER BY p.ord) AS n, count(*) OVER (PARTITION BY p.plug, p.cavity) AS k
        FROM (SELECT x.ord::int AS ord, x.value AS v, split_part(btrim(x.value->>'at'), ' ', 1) AS plug,
                     CASE WHEN btrim(x.value->>'at') ~ '^\S+\s+\S'
                          THEN regexp_replace(regexp_replace(btrim(x.value->>'at'), '^\S+\s+', ''), '^([A-Za-z]+)_?0*([0-9]+)$', '\1\2') END AS cavity
              FROM jsonb_array_elements(p_rows) WITH ORDINALITY x(value, ord)
              WHERE btrim(coalesce(x.value->>'at', '')) <> '') p) r;

  INSERT INTO load_splice (splice_code, placement, at_label, endpoint_id, cavity, part_number, part_id, design_equiv_awg)
  SELECT r.splice_code,
         CASE WHEN r.cavity IS NOT NULL THEN 'at_pin' WHEN r.v->>'type' = 'in-line' THEN 'in_line' ELSE 'stub' END,
         btrim(r.v->>'at'),
         (SELECT e.id FROM public.harness_endpoints e JOIN public.harness_designs d ON d.id = e.design_id
          WHERE d.vehicle_id = p_vehicle_id AND e.code = r.plug AND NOT coalesce(e.is_superseded, false) ORDER BY e.id LIMIT 1),
         r.cavity, nullif(btrim(r.v->>'splice'), ''),
         (SELECT min(p.id::text)::uuid FROM public.catalog_parts p WHERE p.part_number = btrim(r.v->>'splice') HAVING count(*) = 1),
         CASE jsonb_typeof(r.v->'equiv_awg')
              WHEN 'array' THEN ARRAY(SELECT x::numeric FROM jsonb_array_elements_text(r.v->'equiv_awg') x)
              WHEN 'number' THEN ARRAY[(r.v->>'equiv_awg')::numeric] END
  FROM load_splice_row r;

  -- Its conductors: a live wire of the vehicle with that code (decided first), else a lead named in words.
  INSERT INTO load_splice_member
  SELECT r.splice_code, m.ord::int, btrim(m.label),
         (SELECT c.id FROM public.vehicle_custom_circuits c JOIN public.vehicle_wiring_overlays o ON o.id = c.overlay_id
          WHERE o.vehicle_id = p_vehicle_id AND c.circuit_code = btrim(m.label) AND NOT coalesce(c.is_superseded, false)
          ORDER BY coalesce(c.design_status = 'decided', false) DESC, c.created_at DESC, c.id LIMIT 1),
         (SELECT s.ord FROM jsonb_array_elements(CASE WHEN jsonb_typeof(r.v->'sides') = 'array' THEN r.v->'sides' ELSE '[]'::jsonb END)
                 WITH ORDINALITY s(side, ord)
          WHERE s.side ? btrim(m.label) ORDER BY s.ord LIMIT 1)::smallint
  FROM load_splice_row r
  CROSS JOIN LATERAL jsonb_array_elements_text(CASE WHEN jsonb_typeof(r.v->'wires') = 'array' THEN r.v->'wires' ELSE '[]'::jsonb END)
       WITH ORDINALITY m(label, ord);

  UPDATE load_splice l SET fingerprint = md5(concat_ws('|', l.placement, l.at_label, coalesce(l.endpoint_id::text, '-'), coalesce(l.cavity, '-'),
           coalesce(l.part_number, '-'), coalesce(l.part_id::text, '-'), coalesce(l.design_equiv_awg::text, '-'),
           coalesce((SELECT string_agg(m.ordinal || ':' || m.member_label || ':' || coalesce(m.circuit_id::text, '-') || ':' || coalesce(m.side::text, '-'), ','
                                       ORDER BY m.ordinal)
                     FROM load_splice_member m WHERE m.splice_code = l.splice_code), '-')))
  WHERE true;  -- every row: the production API refuses an UPDATE with no WHERE (pg-safeupdate)
  UPDATE load_splice l SET live_id = h.id FROM public.harness_splices h
  WHERE h.vehicle_id = p_vehicle_id AND NOT h.is_superseded AND h.splice_code = l.splice_code;

  SELECT count(*) FILTER (WHERE h.fingerprint = l.fingerprint), count(*) FILTER (WHERE h.fingerprint <> l.fingerprint) INTO n_kept, n_changed
  FROM load_splice l JOIN public.harness_splices h ON h.id = l.live_id;
  UPDATE load_splice l SET new_id = gen_random_uuid()
  WHERE l.live_id IS NULL OR EXISTS (SELECT 1 FROM public.harness_splices h WHERE h.id = l.live_id AND h.fingerprint <> l.fingerprint);

  -- Supersede the changed and the retired first (live codes are unique), insert, then point each changed row at its successor.
  UPDATE public.harness_splices h SET is_superseded = true
  WHERE h.vehicle_id = p_vehicle_id AND NOT h.is_superseded
    AND (h.id IN (SELECT live_id FROM load_splice WHERE new_id IS NOT NULL AND live_id IS NOT NULL)
         OR h.id NOT IN (SELECT live_id FROM load_splice WHERE live_id IS NOT NULL));
  GET DIAGNOSTICS n_retired = ROW_COUNT;
  n_retired := n_retired - n_changed;
  INSERT INTO public.harness_splices (id, vehicle_id, splice_code, placement, at_label, endpoint_id, cavity, part_number, part_id,
                                      design_equiv_awg, fingerprint, source, observed_at)
  SELECT l.new_id, p_vehicle_id, l.splice_code, l.placement, l.at_label, l.endpoint_id, l.cavity, l.part_number, l.part_id,
         l.design_equiv_awg, l.fingerprint, p_source, now()
  FROM load_splice l WHERE l.new_id IS NOT NULL;
  GET DIAGNOSTICS n_written = ROW_COUNT;
  INSERT INTO public.harness_splice_members (splice_id, ordinal, member_label, circuit_id, side)
  SELECT l.new_id, m.ordinal, m.member_label, m.circuit_id, m.side
  FROM load_splice_member m JOIN load_splice l ON l.splice_code = m.splice_code WHERE l.new_id IS NOT NULL;
  UPDATE public.harness_splices h SET superseded_by = l.new_id FROM load_splice l WHERE h.id = l.live_id AND l.new_id IS NOT NULL;

  SELECT count(*), count(circuit_id), coalesce(array_agg(DISTINCT member_label ORDER BY member_label) FILTER (WHERE circuit_id IS NULL), '{}')
  INTO n_members, n_keyed, unkeyed FROM load_splice_member;
  SELECT coalesce(array_agg(at_label ORDER BY at_label), '{}') INTO unplaced FROM load_splice WHERE endpoint_id IS NULL;
  SELECT count(*) INTO n_rows FROM load_splice_row;

  -- The net fold joins through the splices; a splice that joins a supply to ground is a design error, and nothing lands.
  nets := public.refold_harness_nets(p_vehicle_id);
  SELECT numerator INTO shorted_after FROM public.v_harness_coverage
  WHERE vehicle_id = p_vehicle_id AND measure = 'nets that join a supply to ground (must be 0)';
  IF coalesce(shorted_after, 0) > coalesce(shorted_before, 0) THEN
    RAISE EXCEPTION 'the splices would join a supply to ground (% net(s), was %); nothing was written', shorted_after, coalesce(shorted_before, 0);
  END IF;
  RETURN jsonb_build_object('rows', jsonb_array_length(p_rows), 'rows_read', n_rows, 'splices_written', n_written,
                            'splices_changed', n_changed, 'splices_kept', n_kept, 'splices_retired', n_retired,
                            'members', n_members, 'members_keyed', n_keyed, 'members_not_a_wire', to_jsonb(unkeyed),
                            'places_not_in_the_model', to_jsonb(unplaced), 'nets', nets);
END $function$;

CREATE OR REPLACE FUNCTION public.log_harness_build_event()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF NEW.build_state IS DISTINCT FROM OLD.build_state THEN
    INSERT INTO public.harness_build_events (vehicle_id, circuit_id, from_state, to_state, actor_user_id, actor_role)
    SELECT o.vehicle_id, NEW.id, OLD.build_state, NEW.build_state, auth.uid(), coalesce(nullif(auth.role(), ''), session_user::text)
    FROM public.vehicle_wiring_overlays o WHERE o.id = NEW.overlay_id;
  END IF;
  RETURN NEW;
END
$function$;

CREATE OR REPLACE FUNCTION public.mark_wiring_overlay_stale()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
  v_id uuid;
BEGIN
  v_id := COALESCE(NEW.vehicle_id, OLD.vehicle_id);
  IF v_id IS NULL THEN RETURN COALESCE(NEW, OLD); END IF;

  INSERT INTO vehicle_wiring_overlays (vehicle_id, factory_generation, compute_stale_at, status)
  VALUES (v_id, 'squarebody_73_87', now(), 'planning')
  ON CONFLICT (vehicle_id) DO UPDATE
  SET compute_stale_at = now();

  PERFORM pg_notify('wiring_overlay_stale', json_build_object('vehicle_id', v_id)::text);

  RETURN COALESCE(NEW, OLD);
END;
$function$;

CREATE OR REPLACE FUNCTION public.plan_harness_segment_lengths(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE n_planned int; n_replanned int; n_cleared int; n_from_est int; n_est_short int;
BEGIN
  CREATE TEMP TABLE IF NOT EXISTS plan_seg (id uuid PRIMARY KEY, old_ft numeric, old_method text, new_ft numeric, method text,
    est_short boolean) ON COMMIT DROP;
  TRUNCATE plan_seg;

  INSERT INTO plan_seg (id, old_ft, old_method, new_ft, method, est_short)
  WITH s0 AS (
    SELECT s.id, s.planned_length_ft AS old_ft, s.planned_length_method AS old_method,
           CASE WHEN c.harness_section = 'engine' THEN 1.20 ELSE 1.15 END AS pad,
           CASE WHEN c.harness_section = 'engine' THEN '1.20 (engine bay' ELSE '1.15 (body' END AS pad_words,
           r.route_in, r.branches,
           -- what the wire's length is (RSI pass 42); no kind reads as a zone estimate
           CASE c.planned_length_kind WHEN 'design' THEN 'design length' WHEN 'twin' THEN 'twin path'
                WHEN 'route' THEN 'route over the twin graph' ELSE 'estimate' END AS est_words,
           CASE c.planned_length_kind WHEN 'design' THEN 'design length x pad (RSI pass 42)' WHEN 'twin' THEN 'twin path x pad (RSI pass 42)'
                WHEN 'route' THEN 'registry route x pad (RSI pass 42)' ELSE 'zone estimate x pad (RSI pass 39)' END AS est_rule,
           -- the wire's whole length belongs to its only live segment
           CASE WHEN c.planned_length_ft > 0 AND NOT EXISTS (
                  SELECT 1 FROM public.harness_segments o
                  WHERE o.vehicle_custom_circuit_id = s.vehicle_custom_circuit_id AND o.id <> s.id AND NOT o.is_superseded)
                THEN c.planned_length_ft END AS est_ft
    FROM public.harness_segments s
    JOIN public.vehicle_custom_circuits c ON c.id = s.vehicle_custom_circuit_id
    LEFT JOIN LATERAL (SELECT sum(l.distance_in) AS route_in, count(*) AS branches
                       FROM public.harness_routings h JOIN public.vehicle_harness_landmarks l ON l.id = h.landmark_id
                       WHERE h.segment_id = s.id AND NOT h.is_superseded) r ON true
    WHERE s.vehicle_id = p_vehicle_id AND NOT s.is_superseded
      AND coalesce(c.planned_length_kind, '') <> 'tape'          -- a length taped on the truck is never re-planned
      AND (s.planned_length_ft IS NULL
        OR coalesce(s.planned_length_method, '') ~ '^(route length|zone estimate|design length|twin path|registry route) x pad'
        OR coalesce(s.planned_length_method, '') LIKE 'whole-wire zone estimate from the legacy row%'
        OR coalesce(s.planned_length_method, '') LIKE 'whole-wire estimate from the wire row%')),
  s1 AS (
    SELECT s0.*, branches || ' branch' || CASE WHEN branches = 1 THEN '' ELSE 'es' END AS branch_words,
           -- the registry rounds a route up to the tenth of a foot, so a length within 1.2 in of its route is that route
           route_in > 0 AND (est_ft IS NULL OR est_ft * 12 <= route_in + 1.2) AS by_route
    FROM s0)
  SELECT id, old_ft, old_method,
         CASE WHEN by_route THEN round(route_in / 12.0 * pad, 2)
              WHEN est_ft IS NOT NULL THEN round(est_ft * pad, 2) END,
         CASE WHEN by_route THEN
                'route length x pad (RSI pass 34): ' || route_in || ' in over ' || branch_words || ' x ' || pad_words
                || ', K5_WIRING_STATE.md row 33)'
                || CASE WHEN est_ft * 12 < route_in THEN '; the wire''s ' || est_ft || ' ft ' || est_words || ' is shorter than its route (RSI pass 39)' ELSE '' END
              WHEN est_ft IS NOT NULL THEN
                est_rule || ': the wire''s ' || est_ft || ' ft ' || est_words || ' x ' || pad_words || ', K5_WIRING_STATE.md row 33)'
                || CASE WHEN route_in > 0 THEN '; longer than its route, ' || route_in || ' in over ' || branch_words ELSE '; not routed' END
              WHEN coalesce(old_method, '') ~ '^(route length|zone estimate|design length|twin path|registry route) x pad' THEN
                'unknown: no live route and no whole-wire length for this segment (RSI pass 39); it was ' || coalesce(old_ft::text, 'unplanned')
         END,
         route_in > 0 AND est_ft * 12 < route_in
  FROM s1;

  SELECT count(*) FILTER (WHERE est_short), count(*) FILTER (WHERE method ~ '^(zone estimate|design length|twin path|registry route) x pad')
  INTO n_est_short, n_from_est FROM plan_seg;

  WITH upd AS (
    UPDATE public.harness_segments s SET planned_length_ft = p.new_ft, planned_length_method = p.method
    FROM plan_seg p
    WHERE s.id = p.id AND p.method IS NOT NULL
      AND (s.planned_length_ft IS DISTINCT FROM p.new_ft OR s.planned_length_method IS DISTINCT FROM p.method)
    RETURNING p.old_ft IS NULL AS was_empty, p.new_ft IS NULL AS cleared)
  SELECT count(*) FILTER (WHERE was_empty AND NOT cleared), count(*) FILTER (WHERE NOT was_empty AND NOT cleared),
         count(*) FILTER (WHERE cleared AND NOT was_empty)
  INTO n_planned, n_replanned, n_cleared FROM upd;

  RETURN jsonb_build_object('segments_planned_from_route', n_planned, 'segments_replanned', n_replanned, 'plans_cleared', n_cleared,
                            'segments_on_a_padded_estimate', n_from_est, 'estimates_shorter_than_their_route', n_est_short);
END $function$;

CREATE OR REPLACE FUNCTION public.refold_harness_nets(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE n_comp int; n_changed int; n_old int; n_new int; n_seg int; prot jsonb;
BEGIN
  CREATE TEMP TABLE IF NOT EXISTS refold_w (id uuid PRIMARY KEY, circuit_code text, circuit_name text, fuse_rating_amps numeric,
    source text, observed_at timestamptz, from_endpoint_id uuid, to_endpoint_id uuid, design_status text, created_at timestamptz) ON COMMIT DROP;
  CREATE TEMP TABLE IF NOT EXISTS refold_link (wire_id uuid, node text, label text, is_bus boolean, is_ground boolean, is_stud boolean) ON COMMIT DROP;
  CREATE TEMP TABLE IF NOT EXISTS refold_comp (wire_id uuid PRIMARY KEY, comp uuid) ON COMMIT DROP;
  CREATE TEMP TABLE IF NOT EXISTS refold_now (wire_id uuid, net_id uuid) ON COMMIT DROP;
  CREATE TEMP TABLE IF NOT EXISTS refold_changed (comp uuid PRIMARY KEY) ON COMMIT DROP;
  CREATE TEMP TABLE IF NOT EXISTS refold_net (comp uuid PRIMARY KEY, net_code text, name text, fuse_a numeric, source text,
    observed_at timestamptz, is_ground boolean, is_stud boolean, net_id uuid, signal_id uuid) ON COMMIT DROP;
  TRUNCATE refold_w, refold_link, refold_comp, refold_now, refold_changed, refold_net;

  INSERT INTO refold_w
  SELECT DISTINCT ON (c.id) c.id, c.circuit_code, c.circuit_name, c.fuse_rating_amps, c.source, c.observed_at,
         c.from_endpoint_id, c.to_endpoint_id, c.design_status, c.created_at
  FROM public.vehicle_custom_circuits c
  JOIN public.harness_segments s ON s.vehicle_custom_circuit_id = c.id AND NOT s.is_superseded AND s.design_status <> 'candidate'
  WHERE s.vehicle_id = p_vehicle_id;

  -- Bus plugs: every end on one is one node (net fold v2's rule).
  INSERT INTO refold_link
  SELECT DISTINCT w.id, 'bus:' || e.id, e.code, true, e.endpoint_type = 'ground', e.code LIKE '%-STUD'
  FROM refold_w w JOIN public.harness_endpoints e ON e.id IN (w.from_endpoint_id, w.to_endpoint_id)
  WHERE NOT coalesce(e.is_superseded, false) AND e.node_kind = 'bus'
  UNION
  SELECT DISTINCT w.id, 'bus:' || e.id, e.code, true, e.endpoint_type = 'ground', e.code LIKE '%-STUD'
  FROM refold_w w JOIN public.wire_termination_specs t ON t.circuit_id = w.id AND NOT coalesce(t.is_superseded, false)
  JOIN public.harness_endpoints e ON e.id = t.endpoint_id AND NOT coalesce(e.is_superseded, false) AND e.node_kind = 'bus';
  -- Shared pins: decided wires whose live ends land in the same cavity of a terminals plug.
  INSERT INTO refold_link
  SELECT x.wire_id, x.node, x.label, false, false, false
  FROM (SELECT DISTINCT w.id AS wire_id,
               'pin:' || e.id || ':' || regexp_replace(btrim(t.cavity), '^([A-Za-z]+)_?0*([0-9]+)$', '\1\2') AS node,
               e.code || ' ' || regexp_replace(btrim(t.cavity), '^([A-Za-z]+)_?0*([0-9]+)$', '\1\2') AS label
        FROM refold_w w
        JOIN public.wire_termination_specs t ON t.circuit_id = w.id AND NOT coalesce(t.is_superseded, false)
        JOIN public.harness_endpoints e ON e.id = t.endpoint_id AND NOT coalesce(e.is_superseded, false) AND e.node_kind = 'terminals'
        WHERE w.design_status = 'decided' AND btrim(coalesce(t.cavity, '')) <> '' AND t.cavity !~* '(stud|lug|post|ring|eyelet)'
          AND EXISTS (SELECT 1 FROM public.harness_segments s WHERE s.vehicle_custom_circuit_id = w.id AND NOT s.is_superseded
                        AND t.id IN (s.from_termination_id, s.to_termination_id))) x
  WHERE x.node IN (SELECT node FROM (SELECT DISTINCT w.id, 'pin:' || e.id || ':' || regexp_replace(btrim(t.cavity), '^([A-Za-z]+)_?0*([0-9]+)$', '\1\2') AS node
                                    FROM refold_w w
                                    JOIN public.wire_termination_specs t ON t.circuit_id = w.id AND NOT coalesce(t.is_superseded, false)
                                    JOIN public.harness_endpoints e ON e.id = t.endpoint_id AND NOT coalesce(e.is_superseded, false) AND e.node_kind = 'terminals'
                                    WHERE w.design_status = 'decided' AND btrim(coalesce(t.cavity, '')) <> '' AND t.cavity !~* '(stud|lug|post|ring|eyelet)'
                                      AND EXISTS (SELECT 1 FROM public.harness_segments s WHERE s.vehicle_custom_circuit_id = w.id AND NOT s.is_superseded
                                                    AND t.id IN (s.from_termination_id, s.to_termination_id))) y
                   GROUP BY node HAVING count(*) > 1);

  -- The design's splices (RSI pass 16): decided wires that share a live splice are one node.
  INSERT INTO refold_link
  SELECT DISTINCT w.id, 'splice:' || h.id, h.splice_code, false, false, false
  FROM public.harness_splices h
  JOIN public.harness_splice_members m ON m.splice_id = h.id
  JOIN refold_w w ON w.id = m.circuit_id AND w.design_status = 'decided'
  WHERE h.vehicle_id = p_vehicle_id AND NOT h.is_superseded
    AND (SELECT count(DISTINCT m2.circuit_id) FROM public.harness_splice_members m2
         JOIN refold_w w2 ON w2.id = m2.circuit_id AND w2.design_status = 'decided' WHERE m2.splice_id = h.id) > 1;

  INSERT INTO refold_comp
  WITH RECURSIVE pairs AS (SELECT DISTINCT a.wire_id AS x, b.wire_id AS y FROM refold_link a JOIN refold_link b ON a.node = b.node),
  reach(root, wire) AS (SELECT id, id FROM refold_w UNION SELECT r.root, p.y FROM reach r JOIN pairs p ON p.x = r.wire)
  SELECT wire, min(root::text)::uuid FROM reach GROUP BY wire;
  SELECT count(DISTINCT comp) INTO n_comp FROM refold_comp;

  INSERT INTO refold_now
  SELECT DISTINCT s.vehicle_custom_circuit_id, s.net_id FROM public.harness_segments s JOIN refold_w w ON w.id = s.vehicle_custom_circuit_id
  WHERE NOT s.is_superseded AND s.design_status <> 'candidate';

  -- A component changes when its wires sit on more than one net, or its net also holds wires outside it.
  INSERT INTO refold_changed
  SELECT k.comp FROM refold_comp k JOIN refold_now n ON n.wire_id = k.wire_id
  GROUP BY k.comp
  HAVING count(DISTINCT n.net_id) <> 1
      OR count(DISTINCT k.wire_id) <> (SELECT count(DISTINCT n2.wire_id) FROM refold_now n2 WHERE n2.net_id = min(n.net_id::text)::uuid);
  SELECT count(*) INTO n_changed FROM refold_changed;
  IF n_changed = 0 THEN
    prot := public.fold_harness_net_protection(p_vehicle_id);
    RETURN jsonb_build_object('nodes', n_comp, 'nets_superseded', 0, 'nets_created', 0, 'segments_repointed', 0, 'protection', prot);
  END IF;

  INSERT INTO refold_net
  SELECT k.comp,
         coalesce(min(l.label) FILTER (WHERE l.is_bus), min(l.label) FILTER (WHERE NOT l.is_bus), min(w.circuit_code)),
         CASE WHEN count(DISTINCT k.wire_id) = 1 THEN min(w.circuit_name)
              ELSE coalesce(min(l.label) FILTER (WHERE l.is_bus), min(l.label) FILTER (WHERE NOT l.is_bus), min(w.circuit_name)) END,
         CASE WHEN count(DISTINCT k.wire_id) = 1 THEN min(w.fuse_rating_amps) END,
         CASE WHEN count(DISTINCT k.wire_id) = 1 THEN coalesce(min(w.source), 'vehicle_custom_circuits ' || min(w.circuit_code))
              ELSE 'vehicle_custom_circuits (' || count(DISTINCT k.wire_id) || ' wires)' END,
         coalesce(min(w.observed_at), min(w.created_at)), coalesce(bool_or(l.is_ground), false), coalesce(bool_or(l.is_stud), false),
         gen_random_uuid(), gen_random_uuid()
  FROM refold_comp k JOIN refold_changed c ON c.comp = k.comp JOIN refold_w w ON w.id = k.wire_id
  LEFT JOIN refold_link l ON l.wire_id = k.wire_id
  GROUP BY k.comp;

  -- Supersede first (live codes are unique), then insert, then link each old net to the net its wires moved to.
  UPDATE public.harness_signals g SET is_superseded = true
  FROM public.harness_nets n
  WHERE n.id IN (SELECT DISTINCT x.net_id FROM refold_now x JOIN refold_comp k ON k.wire_id = x.wire_id JOIN refold_changed c ON c.comp = k.comp)
    AND g.id = n.signal_id AND NOT g.is_superseded;
  UPDATE public.harness_nets n SET is_superseded = true,
         method = n.method || '; superseded by the net refold (RSI pass 14): its wires now fold into '
                  || (SELECT count(DISTINCT k.comp) FROM refold_now x JOIN refold_comp k ON k.wire_id = x.wire_id WHERE x.net_id = n.id) || ' net(s)'
  WHERE n.id IN (SELECT DISTINCT x.net_id FROM refold_now x JOIN refold_comp k ON k.wire_id = x.wire_id JOIN refold_changed c ON c.comp = k.comp)
    AND NOT n.is_superseded;
  GET DIAGNOSTICS n_old = ROW_COUNT;

  INSERT INTO public.harness_signals (id, vehicle_id, signal_key, name, signal_type, source, method, observed_at, trust)
  SELECT r.signal_id, p_vehicle_id, r.net_code, r.name, CASE WHEN r.is_ground THEN 'ground' WHEN r.is_stud THEN 'power' END,
         r.source, 'net refold (RSI pass 14) from vehicle_custom_circuits; one signal per net', r.observed_at, 'T3'
  FROM refold_net r;
  INSERT INTO public.harness_nets (id, vehicle_id, net_code, signal_id, function, protection_setting_a, source, method, observed_at, trust)
  SELECT r.net_id, p_vehicle_id, r.net_code, r.signal_id, r.name, r.fuse_a, r.source,
         'net refold (RSI pass 16): wires joined through bus plugs, shared pin cavities and the design''s splices', r.observed_at, 'T3'
  FROM refold_net r;
  GET DIAGNOSTICS n_new = ROW_COUNT;

  UPDATE public.harness_nets o SET superseded_by = m.net_id
  FROM (SELECT x.net_id AS old_id, min(r.net_id::text)::uuid AS net_id, count(DISTINCT r.net_id) AS k
        FROM refold_now x JOIN refold_comp c ON c.wire_id = x.wire_id JOIN refold_net r ON r.comp = c.comp GROUP BY x.net_id) m
  WHERE o.id = m.old_id AND m.k = 1 AND o.superseded_by IS NULL AND o.is_superseded;
  UPDATE public.harness_signals g SET superseded_by = nn.signal_id
  FROM public.harness_nets o JOIN public.harness_nets nn ON nn.id = o.superseded_by
  WHERE g.id = o.signal_id AND g.superseded_by IS NULL AND g.is_superseded AND nn.id IN (SELECT net_id FROM refold_net);

  UPDATE public.harness_segments s SET net_id = r.net_id
  FROM refold_comp k JOIN refold_net r ON r.comp = k.comp
  WHERE s.vehicle_custom_circuit_id = k.wire_id AND NOT s.is_superseded AND s.design_status <> 'candidate' AND s.net_id IS DISTINCT FROM r.net_id;
  GET DIAGNOSTICS n_seg = ROW_COUNT;

  -- Loads from the physics sizing on the wires (net fold v2's rule), on the new nets.
  UPDATE public.harness_nets n
  SET nominal_current_a = x.load_a, peak_current_a = x.peak_a,
      method = n.method || '; load: the largest physics-sized design load among its wires (' || x.wires || '; vehicle_custom_circuits notes, cable_sizing_v5.py)'
  FROM (SELECT s.net_id, max(substring(c.notes FROM 'load ([0-9.]+) A')::numeric) AS load_a,
               max(substring(c.notes FROM 'cranking ([0-9.]+) A')::numeric) AS peak_a,
               string_agg(DISTINCT c.circuit_code || ' ' || substring(c.notes FROM 'load ([0-9.]+) A') || ' A', ', ') AS wires
        FROM public.harness_segments s JOIN public.vehicle_custom_circuits c ON c.id = s.vehicle_custom_circuit_id
        WHERE s.vehicle_id = p_vehicle_id AND NOT s.is_superseded AND c.notes ~ '^sized from physics [0-9-]+: load [0-9.]+ A'
          AND s.net_id IN (SELECT net_id FROM refold_net)
        GROUP BY s.net_id) x
  WHERE n.id = x.net_id;

  prot := public.fold_harness_net_protection(p_vehicle_id);
  RETURN jsonb_build_object('nodes', n_comp, 'nets_superseded', n_old, 'nets_created', n_new, 'segments_repointed', n_seg, 'protection', prot);
END $function$;

CREATE OR REPLACE FUNCTION public.resync_harness_segments(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE rewired int; retired int; from_moved int; to_moved int; replanned int; left_ int;
BEGIN
  -- 1. Segments on a superseded wire move to its live successor.
  WITH RECURSIVE chain(start_id, cur_id, depth) AS (
    SELECT c.id, c.superseded_by, 1
    FROM public.vehicle_custom_circuits c
    WHERE coalesce(c.is_superseded, false) AND c.superseded_by IS NOT NULL
      AND c.id IN (SELECT vehicle_custom_circuit_id FROM public.harness_segments WHERE vehicle_id = p_vehicle_id AND NOT is_superseded)
    UNION ALL
    SELECT ch.start_id, c.superseded_by, ch.depth + 1
    FROM chain ch JOIN public.vehicle_custom_circuits c ON c.id = ch.cur_id
    WHERE coalesce(c.is_superseded, false) AND c.superseded_by IS NOT NULL AND ch.depth < 20),
  succ AS (
    SELECT DISTINCT ON (ch.start_id) ch.start_id, ch.cur_id
    FROM chain ch JOIN public.vehicle_custom_circuits c ON c.id = ch.cur_id
    WHERE NOT coalesce(c.is_superseded, false)
    ORDER BY ch.start_id, ch.depth)
  UPDATE public.harness_segments s
  SET vehicle_custom_circuit_id = succ.cur_id,
      method = s.method || '; moved to the wire''s successor row (resync_harness_segments)'
  FROM succ
  WHERE s.vehicle_custom_circuit_id = succ.start_id AND s.vehicle_id = p_vehicle_id AND NOT s.is_superseded;
  GET DIAGNOSTICS rewired = ROW_COUNT;

  -- 2. Segments whose wire left the design (superseded, no live successor) leave the live model.
  UPDATE public.harness_segments s
  SET is_superseded = true,
      design_note = concat_ws('; ', s.design_note, 'its wire left the design: superseded with no live successor (resync_harness_segments)')
  FROM public.vehicle_custom_circuits c
  WHERE c.id = s.vehicle_custom_circuit_id AND coalesce(c.is_superseded, false)
    AND s.vehicle_id = p_vehicle_id AND NOT s.is_superseded;
  GET DIAGNOSTICS retired = ROW_COUNT;

  -- 3. Segment ends on a superseded wire end move to the live end of the same wire at the same plug, when exactly one.
  WITH moves AS (
    SELECT s.id AS segment_id, (array_agg(n.id))[1] AS new_id
    FROM public.harness_segments s
    JOIN public.wire_termination_specs o ON o.id = s.from_termination_id AND coalesce(o.is_superseded, false)
    JOIN public.harness_endpoints oe ON oe.id = o.endpoint_id
    JOIN public.wire_termination_specs n ON n.circuit_id = s.vehicle_custom_circuit_id AND NOT coalesce(n.is_superseded, false)
    JOIN public.harness_endpoints ne ON ne.id = n.endpoint_id AND ne.code = oe.code
    WHERE s.vehicle_id = p_vehicle_id AND NOT s.is_superseded
    GROUP BY s.id HAVING count(*) = 1)
  UPDATE public.harness_segments s SET from_termination_id = m.new_id FROM moves m WHERE s.id = m.segment_id;
  GET DIAGNOSTICS from_moved = ROW_COUNT;
  WITH moves AS (
    SELECT s.id AS segment_id, (array_agg(n.id))[1] AS new_id
    FROM public.harness_segments s
    JOIN public.wire_termination_specs o ON o.id = s.to_termination_id AND coalesce(o.is_superseded, false)
    JOIN public.harness_endpoints oe ON oe.id = o.endpoint_id
    JOIN public.wire_termination_specs n ON n.circuit_id = s.vehicle_custom_circuit_id AND NOT coalesce(n.is_superseded, false)
    JOIN public.harness_endpoints ne ON ne.id = n.endpoint_id AND ne.code = oe.code
    WHERE s.vehicle_id = p_vehicle_id AND NOT s.is_superseded
    GROUP BY s.id HAVING count(*) = 1)
  UPDATE public.harness_segments s SET to_termination_id = m.new_id FROM moves m WHERE s.id = m.segment_id;
  GET DIAGNOSTICS to_moved = ROW_COUNT;

  -- 4. A wire's only segment, still on the legacy zone estimate, takes the successor wire's planned length.
  UPDATE public.harness_segments s
  SET planned_length_ft = c.planned_length_ft
  FROM public.vehicle_custom_circuits c
  WHERE c.id = s.vehicle_custom_circuit_id AND s.vehicle_id = p_vehicle_id AND NOT s.is_superseded
    AND s.planned_length_method LIKE 'whole-wire zone estimate from the legacy row%'
    AND s.planned_length_ft IS DISTINCT FROM c.planned_length_ft
    AND NOT EXISTS (SELECT 1 FROM public.harness_segments o WHERE o.vehicle_custom_circuit_id = s.vehicle_custom_circuit_id AND o.id <> s.id AND NOT o.is_superseded);
  GET DIAGNOSTICS replanned = ROW_COUNT;

  SELECT count(*) INTO left_ FROM public.harness_segments s
  WHERE s.vehicle_id = p_vehicle_id AND NOT s.is_superseded
    AND (EXISTS (SELECT 1 FROM public.vehicle_custom_circuits c WHERE c.id = s.vehicle_custom_circuit_id AND coalesce(c.is_superseded, false))
      OR EXISTS (SELECT 1 FROM public.wire_termination_specs t WHERE t.id IN (s.from_termination_id, s.to_termination_id) AND coalesce(t.is_superseded, false)));

  RETURN jsonb_build_object('segments_moved_to_successor', rewired, 'segments_retired', retired,
                            'ends_moved', from_moved + to_moved, 'segments_replanned', replanned, 'segments_still_on_superseded_rows', left_);
END
$function$;

CREATE OR REPLACE FUNCTION public.route_harness_segments(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE n_changed int; n_iter int := 0; n_routed int; n_rerouted int; n_kept int; n_same int; n_unjoined int; n_unplaced int;
BEGIN
  CREATE TEMP TABLE IF NOT EXISTS rt_edge (a text, b text, landmark_id uuid, w numeric) ON COMMIT DROP;
  CREATE TEMP TABLE IF NOT EXISTS rt_seg (seg_id uuid PRIMARY KEY, a text, b text) ON COMMIT DROP;
  CREATE TEMP TABLE IF NOT EXISTS rt_dist (src text, node text, d numeric, prev_node text, prev_lm uuid, PRIMARY KEY (src, node)) ON COMMIT DROP;
  CREATE TEMP TABLE IF NOT EXISTS rt_path (seg_id uuid, seq int, landmark_id uuid) ON COMMIT DROP;
  TRUNCATE rt_edge, rt_seg, rt_dist, rt_path;

  -- the graph: live branches between live points, both ways, on point codes
  INSERT INTO rt_edge
  SELECT x.a, x.b, l.id, l.distance_in
  FROM public.vehicle_harness_landmarks l
  JOIN public.harness_topology_nodes f ON f.id = l.from_node_id
  JOIN public.harness_topology_nodes t ON t.id = l.to_node_id
  CROSS JOIN LATERAL (VALUES (f.node_code, t.node_code), (t.node_code, f.node_code)) x(a, b)
  WHERE l.vehicle_id = p_vehicle_id AND NOT l.is_superseded AND l.distance_in > 0 AND f.node_code <> t.node_code
    AND EXISTS (SELECT 1 FROM public.harness_topology_nodes lf WHERE lf.vehicle_id = p_vehicle_id AND lf.node_code = f.node_code AND NOT lf.is_superseded AND lf.pos_x_m IS NOT NULL)
    AND EXISTS (SELECT 1 FROM public.harness_topology_nodes lt WHERE lt.vehicle_id = p_vehicle_id AND lt.node_code = t.node_code AND NOT lt.is_superseded AND lt.pos_x_m IS NOT NULL);

  -- each live segment's two plugs' standing points
  INSERT INTO rt_seg
  SELECT s.id, na.node_code, nb.node_code
  FROM public.harness_segments s
  JOIN public.wire_termination_specs ta ON ta.id = s.from_termination_id
  JOIN public.harness_endpoints ea ON ea.id = ta.endpoint_id
  JOIN public.wire_termination_specs tb ON tb.id = s.to_termination_id
  JOIN public.harness_endpoints eb ON eb.id = tb.endpoint_id
  LEFT JOIN public.harness_topology_nodes na ON na.id = ea.topology_node_id AND NOT na.is_superseded AND na.pos_x_m IS NOT NULL
  LEFT JOIN public.harness_topology_nodes nb ON nb.id = eb.topology_node_id AND NOT nb.is_superseded AND nb.pos_x_m IS NOT NULL
  WHERE s.vehicle_id = p_vehicle_id AND NOT s.is_superseded;
  SELECT count(*) FILTER (WHERE a IS NULL OR b IS NULL), count(*) FILTER (WHERE a = b) INTO n_unplaced, n_same FROM rt_seg;

  -- shortest paths from every source point a segment needs, by repeated relaxation
  INSERT INTO rt_dist SELECT DISTINCT a, a, 0::numeric, NULL::text, NULL::uuid FROM rt_seg WHERE a IS NOT NULL AND b IS NOT NULL AND a <> b;
  LOOP
    n_iter := n_iter + 1;
    INSERT INTO rt_dist (src, node, d, prev_node, prev_lm)
    SELECT DISTINCT ON (d.src, e.b) d.src, e.b, d.d + e.w, d.node, e.landmark_id
    FROM rt_dist d JOIN rt_edge e ON e.a = d.node
    ORDER BY d.src, e.b, d.d + e.w, e.landmark_id
    ON CONFLICT (src, node) DO UPDATE SET d = EXCLUDED.d, prev_node = EXCLUDED.prev_node, prev_lm = EXCLUDED.prev_lm
    WHERE EXCLUDED.d < rt_dist.d - 0.0001;
    GET DIAGNOSTICS n_changed = ROW_COUNT;
    EXIT WHEN n_changed = 0 OR n_iter > 200;
  END LOOP;

  -- each segment's path, walked back from its far point
  WITH RECURSIVE walk(seg_id, src, node, lm, depth) AS (
    SELECT s.seg_id, s.a, d.prev_node, d.prev_lm, 1
    FROM rt_seg s JOIN rt_dist d ON d.src = s.a AND d.node = s.b
    WHERE s.a <> s.b AND d.prev_lm IS NOT NULL
    UNION ALL
    SELECT w.seg_id, w.src, d.prev_node, d.prev_lm, w.depth + 1
    FROM walk w JOIN rt_dist d ON d.src = w.src AND d.node = w.node
    WHERE d.prev_lm IS NOT NULL AND w.depth < 100)
  INSERT INTO rt_path
  SELECT seg_id, row_number() OVER (PARTITION BY seg_id ORDER BY depth DESC), lm FROM walk;
  SELECT count(*) INTO n_unjoined FROM rt_seg s
  WHERE s.a IS NOT NULL AND s.b IS NOT NULL AND s.a <> s.b AND NOT EXISTS (SELECT 1 FROM rt_path p WHERE p.seg_id = s.seg_id);

  -- write where the path is new or changed
  CREATE TEMP TABLE IF NOT EXISTS rt_change (seg_id uuid PRIMARY KEY, had boolean) ON COMMIT DROP;
  TRUNCATE rt_change;
  INSERT INTO rt_change
  SELECT p.seg_id, EXISTS (SELECT 1 FROM public.harness_routings r WHERE r.segment_id = p.seg_id AND NOT r.is_superseded)
  FROM (SELECT DISTINCT seg_id FROM rt_path) p
  WHERE (SELECT array_agg(landmark_id ORDER BY seq) FROM rt_path q WHERE q.seg_id = p.seg_id)
        IS DISTINCT FROM (SELECT array_agg(r.landmark_id ORDER BY r.seq) FROM public.harness_routings r WHERE r.segment_id = p.seg_id AND NOT r.is_superseded);
  SELECT count(*) FILTER (WHERE NOT had), count(*) FILTER (WHERE had) INTO n_routed, n_rerouted FROM rt_change;
  SELECT count(DISTINCT seg_id) - n_routed - n_rerouted INTO n_kept FROM rt_path;

  UPDATE public.harness_routings r SET is_superseded = true
  FROM rt_change c WHERE r.segment_id = c.seg_id AND NOT r.is_superseded;
  INSERT INTO public.harness_routings (segment_id, landmark_id, seq, source, observed_at, trust)
  SELECT p.seg_id, p.landmark_id, p.seq, 'route_harness_segments: the shortest chain of live branches between the plugs'' standing points (RSI pass 33)',
         now(), 'T3'
  FROM rt_path p JOIN rt_change c ON c.seg_id = p.seg_id;

  RETURN jsonb_build_object('segments_routed', n_routed, 'segments_rerouted', n_rerouted, 'segments_unchanged', n_kept,
                            'segments_plugs_share_a_point', n_same, 'segments_points_not_joined', n_unjoined,
                            'segments_with_an_unplaced_plug', n_unplaced, 'relaxation_rounds', n_iter);
END $function$;

CREATE OR REPLACE FUNCTION public.update_harness_updated_at()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
  NEW.updated_at = now();
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.vein_append_only()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
BEGIN
  RAISE EXCEPTION '% is append-only: register a new version or append a new run', TG_TABLE_NAME;
END;
$function$;

CREATE OR REPLACE FUNCTION public.harness_model_in_scope(p_vehicle_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
 SELECT EXISTS (SELECT FROM public.vehicles v JOIN public.harness_designs d ON d.vehicle_id=v.id
  WHERE v.id=p_vehicle_id AND v.is_public IS TRUE AND v.deleted_at IS NULL
   AND v.id::text NOT LIKE '9cf5b7a4%');
$function$;

CREATE OR REPLACE FUNCTION public.model_fold_config()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN coalesce((select config_value from public.platform_config where config_key = 'model_fold' limit 1), '{}'::jsonb);
END;
$function$;

SET check_function_bodies = on;

CREATE TRIGGER harness_model_catalog_changed AFTER UPDATE OF part_number ON public.catalog_parts FOR EACH ROW EXECUTE FUNCTION harness_model_source_changed();

CREATE TRIGGER harness_model_catalog_inserted AFTER INSERT OR DELETE ON public.catalog_parts FOR EACH ROW EXECUTE FUNCTION harness_model_source_changed();

CREATE TRIGGER harness_build_events_append_only BEFORE DELETE OR UPDATE ON public.harness_build_events FOR EACH ROW EXECUTE FUNCTION vein_append_only();

CREATE TRIGGER harness_model_build_events_changed AFTER INSERT OR DELETE OR UPDATE ON public.harness_build_events FOR EACH ROW EXECUTE FUNCTION harness_model_source_changed();

CREATE TRIGGER harness_designs_updated_at BEFORE UPDATE ON public.harness_designs FOR EACH ROW EXECUTE FUNCTION update_harness_updated_at();

CREATE TRIGGER harness_model_designs_changed AFTER INSERT OR DELETE OR UPDATE ON public.harness_designs FOR EACH ROW EXECUTE FUNCTION harness_model_source_changed();

CREATE TRIGGER harness_endpoint_device_scope BEFORE INSERT OR UPDATE OF design_id, manifest_device_id, device_vehicle_id ON public.harness_endpoints FOR EACH ROW EXECUTE FUNCTION harness_endpoint_device_scope();

ALTER TABLE public.harness_endpoints ENABLE ALWAYS TRIGGER harness_endpoint_device_scope;

CREATE TRIGGER harness_endpoints_updated_at BEFORE UPDATE ON public.harness_endpoints FOR EACH ROW EXECUTE FUNCTION update_harness_updated_at();

CREATE TRIGGER harness_model_endpoints_changed AFTER INSERT OR DELETE OR UPDATE ON public.harness_endpoints FOR EACH ROW EXECUTE FUNCTION harness_model_source_changed();

CREATE TRIGGER harness_model_evidence_changed AFTER INSERT OR DELETE OR UPDATE ON public.harness_evidence FOR EACH ROW EXECUTE FUNCTION harness_model_source_changed();

CREATE TRIGGER harness_model_nets_changed AFTER INSERT OR DELETE OR UPDATE ON public.harness_nets FOR EACH ROW EXECUTE FUNCTION harness_model_source_changed();

CREATE TRIGGER harness_model_segments_changed AFTER INSERT OR DELETE OR UPDATE ON public.harness_segments FOR EACH ROW EXECUTE FUNCTION harness_model_source_changed();

CREATE TRIGGER harness_model_signals_changed AFTER INSERT OR DELETE OR UPDATE ON public.harness_signals FOR EACH ROW EXECUTE FUNCTION harness_model_source_changed();

CREATE TRIGGER harness_model_splice_members_changed AFTER INSERT OR DELETE OR UPDATE ON public.harness_splice_members FOR EACH ROW EXECUTE FUNCTION harness_model_source_changed();

CREATE TRIGGER harness_splice_members_append_only BEFORE DELETE OR UPDATE ON public.harness_splice_members FOR EACH ROW EXECUTE FUNCTION vein_append_only();

CREATE TRIGGER harness_model_splices_changed AFTER INSERT OR DELETE OR UPDATE ON public.harness_splices FOR EACH ROW EXECUTE FUNCTION harness_model_source_changed();

CREATE TRIGGER build_manifest_purchase_review_guard BEFORE INSERT OR DELETE OR UPDATE ON public.vehicle_build_manifest FOR EACH ROW EXECUTE FUNCTION guard_build_manifest_purchase_review();

ALTER TABLE public.vehicle_build_manifest ENABLE ALWAYS TRIGGER build_manifest_purchase_review_guard;

CREATE TRIGGER trg_manifest_wiring_stale AFTER INSERT OR DELETE OR UPDATE ON public.vehicle_build_manifest FOR EACH ROW EXECUTE FUNCTION mark_wiring_overlay_stale();

CREATE TRIGGER harness_model_circuits_changed AFTER INSERT OR DELETE OR UPDATE ON public.vehicle_custom_circuits FOR EACH ROW EXECUTE FUNCTION harness_model_source_changed();

CREATE TRIGGER vehicle_custom_circuits_log_build_state AFTER UPDATE OF build_state ON public.vehicle_custom_circuits FOR EACH ROW EXECUTE FUNCTION log_harness_build_event();

CREATE TRIGGER harness_model_overlays_changed AFTER INSERT OR DELETE OR UPDATE ON public.vehicle_wiring_overlays FOR EACH ROW EXECUTE FUNCTION harness_model_source_changed();

CREATE TRIGGER harness_model_terminations_changed AFTER INSERT OR DELETE OR UPDATE ON public.wire_termination_specs FOR EACH ROW EXECUTE FUNCTION harness_model_source_changed();

CREATE TRIGGER set_wire_termination_specs_updated_at BEFORE UPDATE ON public.wire_termination_specs FOR EACH ROW EXECUTE FUNCTION digital_twin_set_updated_at();

CREATE VIEW public.v_harness_splice_check AS
 WITH m AS (
         SELECT h.vehicle_id,
            h.id AS splice_id,
            h.splice_code,
            h.placement,
            h.part_number,
            h.part_id,
            h.endpoint_id,
            h.cavity,
            COALESCE((mm.side)::integer, 0) AS side,
            mm.ordinal,
            mm.member_label,
            COALESCE((c.wire_gauge_awg)::numeric, ("substring"(mm.member_label, '^([0-9]+) AWG'::text))::numeric) AS awg,
            (p.application_data -> 'cma_by_awg'::text) AS cma_table
           FROM ((((harness_splices h
             JOIN vehicles v ON (((v.id = h.vehicle_id) AND (v.is_public IS TRUE))))
             JOIN harness_splice_members mm ON ((mm.splice_id = h.id)))
             LEFT JOIN vehicle_custom_circuits c ON ((c.id = mm.circuit_id)))
             LEFT JOIN catalog_parts p ON ((p.id = h.part_id)))
          WHERE (NOT h.is_superseded)
        ), mc AS (
         SELECT m.vehicle_id,
            m.splice_id,
            m.splice_code,
            m.placement,
            m.part_number,
            m.part_id,
            m.endpoint_id,
            m.cavity,
            m.side,
            m.ordinal,
            m.member_label,
            m.awg,
            m.cma_table,
                CASE
                    WHEN (m.awg IS NULL) THEN NULL::numeric
                    WHEN (m.cma_table ? ((m.awg)::integer)::text) THEN ((m.cma_table ->> ((m.awg)::integer)::text))::numeric
                    ELSE power(((5)::numeric * power((92)::numeric, (((36)::numeric - m.awg) / (39)::numeric))), (2)::numeric)
                END AS cma,
            ((m.awg IS NOT NULL) AND (m.cma_table IS NOT NULL) AND (NOT (m.cma_table ? ((m.awg)::integer)::text))) AS formula_fallback
           FROM m
        ), sides AS (
         SELECT mc.vehicle_id,
            mc.splice_id,
            mc.splice_code,
            mc.placement,
            mc.part_number,
            mc.part_id,
            mc.endpoint_id,
            mc.cavity,
            mc.side,
            count(*) AS conductors,
            count(*) FILTER (WHERE (mc.awg IS NULL)) AS gauges_unknown,
            string_agg((mc.member_label ||
                CASE
                    WHEN ((mc.awg IS NOT NULL) AND (mc.member_label !~ '^[0-9]+ AWG'::text)) THEN ((' ('::text || mc.awg) || ' AWG)'::text)
                    ELSE ''::text
                END), ', '::text ORDER BY mc.ordinal) AS conductors_named,
            round(sum(mc.cma)) AS circular_mils,
            bool_or((mc.cma_table IS NOT NULL)) AS maker_table,
            bool_or(mc.formula_fallback) AS any_fallback
           FROM mc
          GROUP BY mc.vehicle_id, mc.splice_id, mc.splice_code, mc.placement, mc.part_number, mc.part_id, mc.endpoint_id, mc.cavity, mc.side
        ), rng AS (
         SELECT p.id,
                CASE
                    WHEN (jsonb_typeof((p.application_data -> 'range_cma'::text)) = 'array'::text) THEN (((p.application_data -> 'range_cma'::text) ->> 0))::numeric
                    ELSE round(power(((5)::numeric * power((92)::numeric, (((36)::numeric - GREATEST((((p.application_data -> 'range_awg'::text) ->> 0))::numeric, (((p.application_data -> 'range_awg'::text) ->> 1))::numeric)) / (39)::numeric))), (2)::numeric))
                END AS min_cm,
                CASE
                    WHEN (jsonb_typeof((p.application_data -> 'range_cma'::text)) = 'array'::text) THEN (((p.application_data -> 'range_cma'::text) ->> 1))::numeric
                    ELSE round(power(((5)::numeric * power((92)::numeric, (((36)::numeric - LEAST((((p.application_data -> 'range_awg'::text) ->> 0))::numeric, (((p.application_data -> 'range_awg'::text) ->> 1))::numeric)) / (39)::numeric))), (2)::numeric))
                END AS max_cm,
            (jsonb_typeof((p.application_data -> 'range_cma'::text)) = 'array'::text) AS maker_range
           FROM catalog_parts p
          WHERE ((jsonb_typeof((p.application_data -> 'range_cma'::text)) = 'array'::text) OR ((jsonb_typeof((p.application_data -> 'range_awg'::text)) = 'array'::text) AND (jsonb_array_length((p.application_data -> 'range_awg'::text)) = 2)))
        ), pin_lead AS (
         SELECT DISTINCT h.endpoint_id,
            h.cavity
           FROM (harness_splices h
             JOIN harness_splice_members mm ON ((mm.splice_id = h.id)))
          WHERE ((NOT h.is_superseded) AND (h.placement = 'at_pin'::text) AND (mm.circuit_id IS NULL) AND (mm.member_label ~* '\mpin lead\M'::text))
        )
 SELECT s.vehicle_id,
    s.splice_id,
    s.splice_code,
    s.placement,
    s.part_number,
    s.side,
    s.conductors,
    s.conductors_named,
    s.gauges_unknown,
    s.circular_mils,
    r.min_cm AS part_min_circular_mils,
    r.max_cm AS part_max_circular_mils,
        CASE
            WHEN (r.id IS NULL) THEN 'part range unknown'::text
            WHEN (s.circular_mils > (r.max_cm * 1.005)) THEN 'over the crimp range'::text
            WHEN (s.gauges_unknown > 0) THEN 'gauge unknown'::text
            WHEN ((s.placement = 'at_pin'::text) AND (pl.endpoint_id IS NULL)) THEN 'lead into the pin not named'::text
            WHEN (s.circular_mils < (r.min_cm * 0.995)) THEN 'under the crimp range'::text
            ELSE 'fits'::text
        END AS status,
        CASE
            WHEN (r.id IS NULL) THEN NULL::text
            WHEN (r.maker_range AND s.maker_table AND (NOT s.any_fallback)) THEN 'maker: CMA range and CMA per gauge (TE/Raychem SCD)'::text
            WHEN (r.maker_range AND s.maker_table) THEN 'maker: CMA range and CMA per gauge; AWG formula for a gauge the maker''s table lacks'::text
            WHEN r.maker_range THEN 'maker CMA range; AWG formula for the conductors'::text
            ELSE 'AWG formula against the crimp tool''s AWG cavity range'::text
        END AS area_basis
   FROM ((sides s
     LEFT JOIN rng r ON ((r.id = s.part_id)))
     LEFT JOIN pin_lead pl ON (((pl.endpoint_id = s.endpoint_id) AND (pl.cavity = s.cavity))));

CREATE VIEW public.v_harness_route_length_check AS
 SELECT s.vehicle_id,
    s.id AS segment_id,
    c.circuit_code,
    c.harness_section,
    r.route_in,
    round((r.route_in / 12.0), 2) AS route_ft,
    r.branches,
    s.planned_length_ft AS planned_ft,
    s.planned_length_method,
    round((s.planned_length_ft / NULLIF((r.route_in / 12.0), (0)::numeric)), 2) AS planned_over_route
   FROM (((harness_segments s
     JOIN vehicles v ON (((v.id = s.vehicle_id) AND (v.is_public IS TRUE))))
     JOIN vehicle_custom_circuits c ON ((c.id = s.vehicle_custom_circuit_id)))
     JOIN LATERAL ( SELECT sum(l.distance_in) AS route_in,
            count(*) AS branches
           FROM (harness_routings h
             JOIN vehicle_harness_landmarks l ON ((l.id = h.landmark_id)))
          WHERE ((h.segment_id = s.id) AND (NOT h.is_superseded))) r ON ((r.branches > 0)))
  WHERE (NOT s.is_superseded);

CREATE VIEW public.v_harness_pdm_protection_check AS
 WITH w AS (
         SELECT o.vehicle_id,
            c.id AS wire_id,
            c.circuit_code,
            ((COALESCE("substring"(c.from_component, '(PDM15|PDM30):OUT[0-9]+'::text), "substring"(c.from_component, 'SPL-(PDM15|PDM30)-OUT[0-9]+'::text)) || ' OUT'::text) || COALESCE("substring"(c.from_component, '(?:PDM15|PDM30):OUT([0-9]+)'::text), "substring"(c.from_component, 'SPL-(?:PDM15|PDM30)-OUT([0-9]+)'::text))) AS declared_output
           FROM ((vehicle_custom_circuits c
             JOIN vehicle_wiring_overlays o ON ((o.id = c.overlay_id)))
             JOIN vehicles v ON (((v.id = o.vehicle_id) AND (v.is_public IS TRUE))))
          WHERE ((NOT COALESCE(c.is_superseded, false)) AND (c.design_status = 'decided'::text) AND (c.from_component ~ '(PDM15|PDM30):OUT[0-9]+|SPL-(PDM15|PDM30)-OUT[0-9]+'::text))
        )
 SELECT w.vehicle_id,
    w.wire_id,
    w.circuit_code,
    w.declared_output,
    p.protected_by,
    COALESCE((w.declared_output = ANY (p.outputs)), false) AS agrees
   FROM (w
     LEFT JOIN LATERAL ( SELECT string_agg(DISTINCT ((replace(u.model, 'MoTeC '::text, ''::text) || ' OUT'::text) || ch.channel_number), ', '::text) AS protected_by,
            array_agg(DISTINCT ((replace(u.model, 'MoTeC '::text, ''::text) || ' OUT'::text) || ch.channel_number)) AS outputs
           FROM (((harness_segments s
             JOIN harness_nets n ON (((n.id = s.net_id) AND (NOT n.is_superseded))))
             JOIN pdm_channels ch ON ((ch.id = ANY (COALESCE(n.protection_pdm_channel_ids, ARRAY[n.protection_pdm_channel_id])))))
             JOIN pdm_units u ON ((u.id = ch.pdm_unit_id)))
          WHERE ((s.vehicle_custom_circuit_id = w.wire_id) AND (NOT s.is_superseded))) p ON (true));

CREATE VIEW public.v_harness_pin_occupancy AS
 WITH occ AS (
         SELECT s.vehicle_id,
            e.id AS endpoint_id,
            e.code AS plug,
            regexp_replace(btrim(t.cavity), '^([A-Za-z]+)_?0*([0-9]+)$'::text, '\1\2'::text) AS cavity,
            count(DISTINCT c.id) AS wires,
            string_agg(DISTINCT c.circuit_code, ', '::text) AS wire_codes,
            array_agg(DISTINCT c.id) AS wire_ids
           FROM ((((harness_segments s
             JOIN vehicles v ON (((v.id = s.vehicle_id) AND (v.is_public IS TRUE))))
             JOIN vehicle_custom_circuits c ON (((c.id = s.vehicle_custom_circuit_id) AND (c.design_status = 'decided'::text) AND (NOT COALESCE(c.is_superseded, false)))))
             JOIN wire_termination_specs t ON ((((t.id = s.from_termination_id) OR (t.id = s.to_termination_id)) AND (NOT COALESCE(t.is_superseded, false)))))
             JOIN harness_endpoints e ON (((e.id = t.endpoint_id) AND (e.node_kind = 'terminals'::text))))
          WHERE ((NOT s.is_superseded) AND (btrim(COALESCE(t.cavity, ''::text)) <> ''::text) AND (t.cavity !~* '(stud|lug|post|ring|eyelet)'::text))
          GROUP BY s.vehicle_id, e.id, e.code, (regexp_replace(btrim(t.cavity), '^([A-Za-z]+)_?0*([0-9]+)$'::text, '\1\2'::text))
        )
 SELECT o.vehicle_id,
    o.endpoint_id,
    o.plug,
    o.cavity,
    o.wires,
    o.wire_codes,
    sp.splices,
    COALESCE(sp.wires_in_a_splice, (0)::bigint) AS wires_in_a_splice
   FROM (occ o
     LEFT JOIN LATERAL ( SELECT string_agg(DISTINCT h.splice_code, ', '::text) AS splices,
            count(DISTINCT m.circuit_id) FILTER (WHERE (m.circuit_id = ANY (o.wire_ids))) AS wires_in_a_splice
           FROM (harness_splices h
             LEFT JOIN harness_splice_members m ON ((m.splice_id = h.id)))
          WHERE ((h.endpoint_id = o.endpoint_id) AND (h.cavity = o.cavity) AND (h.placement = 'at_pin'::text) AND (NOT h.is_superseded))
         HAVING (count(*) > 0)) sp ON (true));

CREATE VIEW public.v_harness_factory_residual AS
 WITH veh AS (
         SELECT o.vehicle_id,
            o.factory_generation,
            v.year
           FROM (vehicle_wiring_overlays o
             JOIN vehicles v ON ((v.id = o.vehicle_id)))
          WHERE ((v.is_public IS TRUE) AND (o.factory_generation IS NOT NULL) AND (v.year IS NOT NULL))
        ), base AS (
         SELECT veh.vehicle_id,
            f.gm_circuit_number AS gm,
            array_agg(f.circuit_code ORDER BY f.circuit_code) AS factory_codes
           FROM (veh
             JOIN factory_harness_circuits f ON (((f.generation = veh.factory_generation) AND (f.year_range @> veh.year))))
          WHERE (f.gm_circuit_number IS NOT NULL)
          GROUP BY veh.vehicle_id, f.gm_circuit_number
        ), cite AS (
         SELECT h.vehicle_id,
            (n.gm)::integer AS gm,
            h.row_id AS termination_id
           FROM ((harness_evidence h
             JOIN vehicle_observations o ON (((o.id = h.observation_id) AND (NOT COALESCE(o.is_superseded, false)))))
             CROSS JOIN LATERAL jsonb_array_elements_text(COALESCE((o.structured_data -> 'gm_circuits'::text), '[]'::jsonb)) n(gm))
          WHERE ((h.row_kind = 'termination'::text) AND ((o.structured_data ->> 'property_key'::text) = 'factory circuit'::text) AND (h.vehicle_id IN ( SELECT veh.vehicle_id
                   FROM veh)))
        ), cited AS (
         SELECT c_1.vehicle_id,
            c_1.gm,
            count(DISTINCT c_1.termination_id) AS wire_ends,
            count(DISTINCT s.net_id) AS nets
           FROM (cite c_1
             LEFT JOIN harness_segments s ON (((NOT s.is_superseded) AND ((c_1.termination_id = s.from_termination_id) OR (c_1.termination_id = s.to_termination_id)))))
          GROUP BY c_1.vehicle_id, c_1.gm
        )
 SELECT COALESCE(b.vehicle_id, c.vehicle_id) AS vehicle_id,
    COALESCE(b.gm, c.gm) AS gm_circuit_number,
    b.factory_codes,
        CASE
            WHEN ((b.gm IS NOT NULL) AND (c.gm IS NOT NULL)) THEN 'carried'::text
            WHEN (b.gm IS NOT NULL) THEN 'unassessed'::text
            ELSE 'baseline gap'::text
        END AS status,
    COALESCE(c.wire_ends, (0)::bigint) AS wire_ends,
    COALESCE(c.nets, (0)::bigint) AS nets,
    g.wire_color AS gm_wire_color,
    g.wire_color_stripe AS gm_wire_stripe,
    g.circuit_name AS gm_circuit_name
   FROM ((base b
     FULL JOIN cited c ON (((c.vehicle_id = b.vehicle_id) AND (c.gm = b.gm))))
     LEFT JOIN gm_circuit_identification g ON ((g.circuit_number = COALESCE(b.gm, c.gm))));

CREATE VIEW public.v_harness_segment_geometry AS
 SELECT s.id AS segment_id,
    s.vehicle_id,
    s.net_id,
    c.circuit_code,
    ef.code AS from_plug,
    et.code AS to_plug,
    round((sqrt(((power((nf.pos_x_m - nt.pos_x_m), (2)::numeric) + power((nf.pos_y_m - nt.pos_y_m), (2)::numeric)) + power((nf.pos_z_m - nt.pos_z_m), (2)::numeric))) * 3.28084), 2) AS straight_ft,
    s.planned_length_ft AS planned_ft,
    s.planned_length_method,
    nf.pos_source AS from_pos_source,
    nt.pos_source AS to_pos_source,
    nf.node_code AS from_point,
    nt.node_code AS to_point
   FROM ((((((((harness_segments s
     JOIN vehicles v ON (((v.id = s.vehicle_id) AND (v.is_public IS TRUE))))
     LEFT JOIN vehicle_custom_circuits c ON ((c.id = s.vehicle_custom_circuit_id)))
     LEFT JOIN wire_termination_specs tf ON ((tf.id = s.from_termination_id)))
     LEFT JOIN harness_endpoints ef ON ((ef.id = tf.endpoint_id)))
     LEFT JOIN harness_topology_nodes nf ON (((nf.id = ef.topology_node_id) AND (NOT nf.is_superseded))))
     LEFT JOIN wire_termination_specs tt ON ((tt.id = s.to_termination_id)))
     LEFT JOIN harness_endpoints et ON ((et.id = tt.endpoint_id)))
     LEFT JOIN harness_topology_nodes nt ON (((nt.id = et.topology_node_id) AND (NOT nt.is_superseded))))
  WHERE (NOT s.is_superseded);

CREATE VIEW public.v_harness_coverage AS
 SELECT x.vehicle_id,
    x.layer,
    x.measure,
    x.numerator,
    x.denominator,
    g.grain
   FROM (( WITH seg AS (
                 SELECT s.id,
                    s.vehicle_id,
                    s.net_id,
                    s.from_termination_id,
                    s.to_termination_id,
                    s.wire_part_id,
                    s.gauge_awg,
                    s.colour,
                    s.planned_length_ft,
                    s.planned_length_method,
                    s.measured_length_ft,
                    s.measured_at,
                    s.build_state,
                    s.source,
                    s.method,
                    s.observed_at,
                    s.trust,
                    s.is_superseded,
                    s.superseded_by,
                    s.created_at,
                    s.vehicle_custom_circuit_id,
                    s.design_status,
                    s.design_note
                   FROM (harness_segments s
                     JOIN vehicles v ON ((v.id = s.vehicle_id)))
                  WHERE ((NOT s.is_superseded) AND (v.is_public IS TRUE))
                ), ends AS (
                 SELECT t.id,
                    t.vehicle_id,
                    t.wire_number,
                    t.endpoint_side,
                    t.connector_housing_pn,
                    t.connector_housing_catalog_id,
                    t.connector_family,
                    t.connector_pin_count,
                    t.terminal_contact_pn,
                    t.terminal_contact_catalog_id,
                    t.contact_gender,
                    t.pin_seal_pn,
                    t.pin_seal_catalog_id,
                    t.wedge_lock_pn,
                    t.wedge_lock_catalog_id,
                    t.crimp_tool_pn,
                    t.crimp_tool_catalog_id,
                    t.heat_shrink_pn,
                    t.heat_shrink_size,
                    t.heat_shrink_catalog_id,
                    t.label_text,
                    t.label_pn,
                    t.label_catalog_id,
                    t.boot_pn,
                    t.boot_catalog_id,
                    t.loom_type,
                    t.ready_to_terminate,
                    t.in_stock,
                    t.qty_on_hand,
                    t.qty_needed,
                    t.notes,
                    t.created_at,
                    t.updated_at,
                    t.circuit_id,
                    t.endpoint_id,
                    t.wire_code,
                    t.cavity,
                    t.source,
                    t.method,
                    t.observed_at,
                    t.trust,
                    t.confidence_score,
                    t.is_superseded,
                    t.superseded_by,
                    t.cavity_layout_id
                   FROM (wire_termination_specs t
                     JOIN vehicles v ON ((v.id = t.vehicle_id)))
                  WHERE ((NOT COALESCE(t.is_superseded, false)) AND (v.is_public IS TRUE) AND (EXISTS ( SELECT 1
                           FROM seg
                          WHERE ((t.id = seg.from_termination_id) OR (t.id = seg.to_termination_id)))))
                ), nets AS (
                 SELECT n.id,
                    n.vehicle_id,
                    n.net_code,
                    n.signal_id,
                    n.function,
                    n.nominal_current_a,
                    n.peak_current_a,
                    n.duty,
                    n.protection_pdm_channel_id,
                    n.protection_fuse_part_id,
                    n.protection_setting_a,
                    n.source,
                    n.method,
                    n.observed_at,
                    n.trust,
                    n.is_superseded,
                    n.superseded_by,
                    n.created_at,
                    n.protection_pdm_channel_ids
                   FROM (harness_nets n
                     JOIN vehicles v ON ((v.id = n.vehicle_id)))
                  WHERE ((NOT n.is_superseded) AND (v.is_public IS TRUE))
                ), base AS (
                 SELECT o.vehicle_id,
                    f.id,
                    f.generation,
                    f.year_range,
                    f.model_applicability,
                    f.option_dependency,
                    f.circuit_code,
                    f.circuit_name,
                    f.system_category,
                    f.wire_color_gm,
                    f.wire_color_stripe,
                    f.wire_color_description,
                    f.wire_gauge_awg,
                    f.wire_type,
                    f.from_component,
                    f.from_connector,
                    f.from_pin,
                    f.from_location_zone,
                    f.to_component,
                    f.to_connector,
                    f.to_pin,
                    f.to_location_zone,
                    f.fuse_position,
                    f.fuse_rating_amps,
                    f.fuse_type,
                    f.routing_description,
                    f.passes_through_bulkhead,
                    f.bulkhead_pin,
                    f.length_typical_ft,
                    f.known_failure_modes,
                    f.failure_severity,
                    f.failure_notes,
                    f.source_document,
                    f.source_page,
                    f.notes,
                    f.created_at,
                    f.updated_at,
                    f.gm_circuit_number
                   FROM ((vehicle_wiring_overlays o
                     JOIN vehicles v ON ((v.id = o.vehicle_id)))
                     JOIN factory_harness_circuits f ON (((f.generation = o.factory_generation) AND (f.year_range @> v.year))))
                  WHERE (v.is_public IS TRUE)
                ), res AS (
                 SELECT v_harness_factory_residual.vehicle_id,
                    v_harness_factory_residual.gm_circuit_number,
                    v_harness_factory_residual.factory_codes,
                    v_harness_factory_residual.status,
                    v_harness_factory_residual.wire_ends,
                    v_harness_factory_residual.nets,
                    v_harness_factory_residual.gm_wire_color,
                    v_harness_factory_residual.gm_wire_stripe,
                    v_harness_factory_residual.gm_circuit_name
                   FROM v_harness_factory_residual
                ), wires AS (
                 SELECT c.id,
                    o.vehicle_id
                   FROM ((vehicle_custom_circuits c
                     JOIN vehicle_wiring_overlays o ON ((o.id = c.overlay_id)))
                     JOIN vehicles v ON ((v.id = o.vehicle_id)))
                  WHERE ((NOT COALESCE(c.is_superseded, false)) AND (c.design_status = 'decided'::text) AND (v.is_public IS TRUE))
                ), pdmch AS (
                 SELECT u.vehicle_id,
                    ch.id,
                    ch.pdm_unit_id,
                    ch.channel_number,
                    ch.channel_group_name,
                    ch.fuse_rating_amps,
                    ch.trigger_logic,
                    ch.notes,
                    ch.created_at,
                    ch.updated_at,
                    ch.max_current_setting_a,
                    ch.load_a,
                    ch.setting_status,
                    ch.setting_basis,
                    ch.setting_loads,
                    ch.setting_source,
                    ch.setting_observed_at
                   FROM ((pdm_channels ch
                     JOIN pdm_units u ON ((u.id = ch.pdm_unit_id)))
                     JOIN vehicles v ON ((v.id = u.vehicle_id)))
                  WHERE ((v.is_public IS TRUE) AND (ch.setting_status IS NOT NULL))
                ), loose_ends AS (
                 SELECT t.vehicle_id,
                    (EXISTS ( SELECT 1
                           FROM seg s
                          WHERE ((s.vehicle_custom_circuit_id = c.id) AND ((t.id = s.from_termination_id) OR (t.id = s.to_termination_id))))) AS on_segment
                   FROM (((wire_termination_specs t
                     JOIN vehicles v ON (((v.id = t.vehicle_id) AND (v.is_public IS TRUE))))
                     JOIN vehicle_custom_circuits c ON (((c.id = t.circuit_id) AND (NOT COALESCE(c.is_superseded, false)) AND (c.design_status = 'decided'::text))))
                     JOIN harness_endpoints e ON ((e.id = t.endpoint_id)))
                  WHERE ((NOT COALESCE(t.is_superseded, false)) AND (NOT ((e.code ~~* '%GROMMET%'::text) OR (e.code = ANY (ARRAY['AMP-PASS'::text, 'Firewall'::text])))) AND (EXISTS ( SELECT 1
                           FROM seg s
                          WHERE (s.vehicle_custom_circuit_id = c.id))))
                ), endpts AS (
                 SELECT t.vehicle_id,
                    t.id,
                    n.id AS node_id,
                    n.pos_x_m
                   FROM ((ends t
                     LEFT JOIN harness_endpoints e ON ((e.id = t.endpoint_id)))
                     LEFT JOIN harness_topology_nodes n ON (((n.id = e.topology_node_id) AND (NOT n.is_superseded))))
                )
         SELECT seg.vehicle_id,
            'fold'::text AS layer,
            'segments decided'::text AS measure,
            count(*) FILTER (WHERE (seg.design_status = 'decided'::text)) AS numerator,
            count(*) AS denominator
           FROM seg
          GROUP BY seg.vehicle_id
        UNION ALL
         SELECT seg.vehicle_id,
            'fold'::text,
            'segments with both ends known'::text,
            count(*) FILTER (WHERE ((seg.from_termination_id IS NOT NULL) AND (seg.to_termination_id IS NOT NULL))) AS count,
            count(*) AS count
           FROM seg
          GROUP BY seg.vehicle_id
        UNION ALL
         SELECT seg.vehicle_id,
            'key'::text,
            'segments keyed to a wire part'::text,
            count(seg.wire_part_id) AS count,
            count(*) AS count
           FROM seg
          GROUP BY seg.vehicle_id
        UNION ALL
         SELECT seg.vehicle_id,
            'prediction'::text,
            'segments with a planned length'::text,
            count(seg.planned_length_ft) AS count,
            count(*) AS count
           FROM seg
          GROUP BY seg.vehicle_id
        UNION ALL
         SELECT seg.vehicle_id,
            'outcome'::text,
            'segments measured as cut'::text,
            count(seg.measured_length_ft) AS count,
            count(*) AS count
           FROM seg
          GROUP BY seg.vehicle_id
        UNION ALL
         SELECT s.vehicle_id,
            'key'::text,
            'segments carrying an option link'::text,
            count(DISTINCT l.segment_id) AS count,
            count(DISTINCT s.id) AS count
           FROM (seg s
             LEFT JOIN wiring_decision_links l ON ((l.segment_id = s.id)))
          GROUP BY s.vehicle_id
        UNION ALL
         SELECT s.vehicle_id,
            'dimension'::text,
            'segments routed over topology'::text,
            count(DISTINCT r.segment_id) AS count,
            count(DISTINCT s.id) AS count
           FROM (seg s
             LEFT JOIN harness_routings r ON (((r.segment_id = s.id) AND (NOT r.is_superseded))))
          GROUP BY s.vehicle_id
        UNION ALL
         SELECT ends.vehicle_id,
            'key'::text,
            'wire ends keyed to a cavity'::text,
            count(ends.cavity_layout_id) AS count,
            count(*) AS count
           FROM ends
          GROUP BY ends.vehicle_id
        UNION ALL
         SELECT ends.vehicle_id,
            'key'::text,
            'wire ends keyed to a terminal part'::text,
            count(ends.terminal_contact_catalog_id) AS count,
            count(*) AS count
           FROM ends
          GROUP BY ends.vehicle_id
        UNION ALL
         SELECT ends.vehicle_id,
            'key'::text,
            'wire ends keyed to a crimp tool'::text,
            count(ends.crimp_tool_catalog_id) AS count,
            count(*) AS count
           FROM ends
          GROUP BY ends.vehicle_id
        UNION ALL
         SELECT e.vehicle_id,
            'log'::text,
            'wire ends with cited evidence'::text,
            count(DISTINCT h.row_id) FILTER (WHERE (h.relation = 'supports'::text)) AS count,
            count(DISTINCT e.id) AS count
           FROM (ends e
             LEFT JOIN harness_evidence h ON (((h.row_kind = 'termination'::text) AND (h.row_id = e.id))))
          GROUP BY e.vehicle_id
        UNION ALL
         SELECT nets.vehicle_id,
            'fold'::text,
            'nets with protection'::text,
            count(*) FILTER (WHERE ((nets.protection_pdm_channel_id IS NOT NULL) OR (nets.protection_fuse_part_id IS NOT NULL))) AS count,
            count(*) AS count
           FROM nets
          GROUP BY nets.vehicle_id
        UNION ALL
         SELECT nets.vehicle_id,
            'fold'::text,
            'nets with a load model'::text,
            count(nets.nominal_current_a) AS count,
            count(*) AS count
           FROM nets
          GROUP BY nets.vehicle_id
        UNION ALL
         SELECT base.vehicle_id,
            'baseline'::text,
            'factory circuits keyed to a GM circuit number'::text,
            count(base.gm_circuit_number) AS count,
            count(*) AS count
           FROM base
          GROUP BY base.vehicle_id
        UNION ALL
         SELECT res.vehicle_id,
            'residual'::text,
            'factory GM circuits carried by the build'::text,
            count(*) FILTER (WHERE (res.status = 'carried'::text)) AS count,
            count(*) FILTER (WHERE (res.status <> 'baseline gap'::text)) AS count
           FROM res
          GROUP BY res.vehicle_id
        UNION ALL
         SELECT res.vehicle_id,
            'residual'::text,
            'GM circuits the build cites that the baseline cannot key'::text,
            count(*) FILTER (WHERE (res.status = 'baseline gap'::text)) AS count,
            count(*) FILTER (WHERE (res.status <> 'unassessed'::text)) AS count
           FROM res
          GROUP BY res.vehicle_id
        UNION ALL
         SELECT n.vehicle_id,
            'residual'::text,
            'nets carrying a factory circuit'::text,
            count(DISTINCT n.id) FILTER (WHERE (EXISTS ( SELECT 1
                   FROM ((harness_segments s
                     JOIN harness_evidence h ON (((h.row_kind = 'termination'::text) AND ((h.row_id = s.from_termination_id) OR (h.row_id = s.to_termination_id)))))
                     JOIN vehicle_observations o ON (((o.id = h.observation_id) AND (NOT COALESCE(o.is_superseded, false)))))
                  WHERE ((s.net_id = n.id) AND (NOT s.is_superseded) AND ((o.structured_data ->> 'property_key'::text) = 'factory circuit'::text))))) AS count,
            count(DISTINCT n.id) AS count
           FROM nets n
          GROUP BY n.vehicle_id
        UNION ALL
         SELECT res.vehicle_id,
            'dimension'::text,
            'GM circuits the build cites, named in the circuit dictionary'::text,
            count(*) FILTER (WHERE ((res.status <> 'unassessed'::text) AND (res.gm_circuit_name IS NOT NULL))) AS count,
            count(*) FILTER (WHERE (res.status <> 'unassessed'::text)) AS count
           FROM res
          GROUP BY res.vehicle_id
        UNION ALL
         SELECT n.vehicle_id,
            'fold'::text,
            'nets that join a supply to ground (must be 0)'::text,
            count(*) FILTER (WHERE ((EXISTS ( SELECT 1
                   FROM ((harness_segments s
                     JOIN wire_termination_specs t ON (((t.id = s.from_termination_id) OR (t.id = s.to_termination_id))))
                     JOIN harness_endpoints e ON ((e.id = t.endpoint_id)))
                  WHERE ((s.net_id = n.id) AND (NOT s.is_superseded) AND ((t.cavity ~~* '+ post%'::text) OR ((e.code ~ '^PDM(15|30)-[AB]$'::text) AND (EXISTS ( SELECT 1
                           FROM device_pin_maps p
                          WHERE ((p.device_model = split_part(e.code, '-'::text, 1)) AND (regexp_replace(upper(p.pin_number), '^([A-Z]+)0*([0-9]+)$'::text, '\1\2'::text) = regexp_replace(upper(t.cavity), '^([A-Z]+)0*([0-9]+)$'::text, '\1\2'::text)) AND (COALESCE("substring"(p.pin_function, '^OUT([0-9]+)'::text), "substring"(p.pin_function, '^Output ([0-9]+)'::text)) IS NOT NULL))))))))) AND (EXISTS ( SELECT 1
                   FROM (harness_segments s
                     JOIN wire_termination_specs t ON (((t.id = s.from_termination_id) OR (t.id = s.to_termination_id))))
                  WHERE ((s.net_id = n.id) AND (NOT s.is_superseded) AND (t.cavity ~~* '- post%'::text)))))) AS count,
            count(*) AS count
           FROM nets n
          GROUP BY n.vehicle_id
        UNION ALL
         SELECT g_1.vehicle_id,
            'dimension'::text,
            'segments with both plugs at a standing position'::text,
            count(*) FILTER (WHERE (g_1.straight_ft IS NOT NULL)) AS count,
            count(*) AS count
           FROM v_harness_segment_geometry g_1
          GROUP BY g_1.vehicle_id
        UNION ALL
         SELECT g_1.vehicle_id,
            'prediction'::text,
            'segments planned shorter than the straight line between their plugs (must be 0)'::text,
            count(*) FILTER (WHERE (g_1.planned_ft < g_1.straight_ft)) AS count,
            count(*) FILTER (WHERE ((g_1.planned_ft IS NOT NULL) AND (g_1.straight_ft IS NOT NULL))) AS count
           FROM v_harness_segment_geometry g_1
          GROUP BY g_1.vehicle_id
        UNION ALL
         SELECT w.vehicle_id,
            'outcome'::text,
            'decided wires with a recorded build step'::text,
            count(*) FILTER (WHERE (EXISTS ( SELECT 1
                   FROM harness_build_events e
                  WHERE (e.circuit_id = w.id)))) AS count,
            count(*) AS count
           FROM wires w
          GROUP BY w.vehicle_id
        UNION ALL
         SELECT s.vehicle_id,
            'fold'::text,
            'live segments on superseded legacy rows (must be 0)'::text,
            count(*) FILTER (WHERE ((EXISTS ( SELECT 1
                   FROM vehicle_custom_circuits c
                  WHERE ((c.id = s.vehicle_custom_circuit_id) AND COALESCE(c.is_superseded, false)))) OR (EXISTS ( SELECT 1
                   FROM wire_termination_specs t
                  WHERE ((t.id = ANY (ARRAY[s.from_termination_id, s.to_termination_id])) AND COALESCE(t.is_superseded, false)))))) AS count,
            count(*) AS count
           FROM seg s
          GROUP BY s.vehicle_id
        UNION ALL
         SELECT endpts.vehicle_id,
            'dimension'::text,
            'wire ends at a topology node'::text,
            count(endpts.node_id) AS count,
            count(*) AS count
           FROM endpts
          GROUP BY endpts.vehicle_id
        UNION ALL
         SELECT endpts.vehicle_id,
            'dimension'::text,
            'wire ends at a node not yet placed'::text,
            count(*) FILTER (WHERE ((endpts.node_id IS NOT NULL) AND (endpts.pos_x_m IS NULL))) AS count,
            count(*) AS count
           FROM endpts
          GROUP BY endpts.vehicle_id
        UNION ALL
         SELECT v_harness_pdm_protection_check.vehicle_id,
            'residual'::text,
            'PDM-fed wires not protected by the output the design names (must be 0)'::text,
            count(*) FILTER (WHERE (NOT v_harness_pdm_protection_check.agrees)) AS count,
            count(*) AS count
           FROM v_harness_pdm_protection_check
          GROUP BY v_harness_pdm_protection_check.vehicle_id
        UNION ALL
         SELECT v_harness_pin_occupancy.vehicle_id,
            'fold'::text,
            'pin cavities shared by several wires'::text,
            count(*) FILTER (WHERE (v_harness_pin_occupancy.wires > 1)) AS count,
            count(*) AS count
           FROM v_harness_pin_occupancy
          GROUP BY v_harness_pin_occupancy.vehicle_id
        UNION ALL
         SELECT nets.vehicle_id,
            'prediction'::text,
            'PDM-fed nets with a programmed limit'::text,
            count(nets.protection_setting_a) FILTER (WHERE (nets.protection_pdm_channel_id IS NOT NULL)) AS count,
            count(*) FILTER (WHERE (nets.protection_pdm_channel_id IS NOT NULL)) AS count
           FROM nets
          GROUP BY nets.vehicle_id
        UNION ALL
         SELECT nets.vehicle_id,
            'fold'::text,
            'PDM-fed nets with a load'::text,
            count(nets.nominal_current_a) FILTER (WHERE (nets.protection_pdm_channel_id IS NOT NULL)) AS count,
            count(*) FILTER (WHERE (nets.protection_pdm_channel_id IS NOT NULL)) AS count
           FROM nets
          GROUP BY nets.vehicle_id
        UNION ALL
         SELECT pdmch.vehicle_id,
            'log'::text,
            'PDM outputs still waiting on a cited load current'::text,
            count(*) FILTER (WHERE (pdmch.setting_status = 'open'::text)) AS count,
            count(*) AS count
           FROM pdmch
          GROUP BY pdmch.vehicle_id
        UNION ALL
         SELECT pdmch.vehicle_id,
            'residual'::text,
            'PDM outputs whose load needs more than the output or its wire allows (must be 0)'::text,
            count(*) FILTER (WHERE (pdmch.setting_status = 'conflict'::text)) AS count,
            count(*) AS count
           FROM pdmch
          GROUP BY pdmch.vehicle_id
        UNION ALL
         SELECT h.vehicle_id,
            'key'::text,
            'splice members keyed to a live wire'::text,
            count(m.circuit_id) AS count,
            count(m.id) AS count
           FROM ((harness_splices h
             JOIN vehicles v ON (((v.id = h.vehicle_id) AND (v.is_public IS TRUE))))
             JOIN harness_splice_members m ON ((m.splice_id = h.id)))
          WHERE (NOT h.is_superseded)
          GROUP BY h.vehicle_id
        UNION ALL
         SELECT v_harness_pin_occupancy.vehicle_id,
            'residual'::text,
            'pin cavities shared by several wires with no splice the design names (must be 0)'::text,
            count(*) FILTER (WHERE ((v_harness_pin_occupancy.wires > 1) AND (v_harness_pin_occupancy.wires_in_a_splice < v_harness_pin_occupancy.wires))) AS count,
            count(*) FILTER (WHERE (v_harness_pin_occupancy.wires > 1)) AS count
           FROM v_harness_pin_occupancy
          GROUP BY v_harness_pin_occupancy.vehicle_id
        UNION ALL
         SELECT h.vehicle_id,
            'fold'::text,
            'spliced pins whose lead into the pin the design names'::text,
            count(DISTINCT ((COALESCE((h.endpoint_id)::text, split_part(h.at_label, ' '::text, 1)) || ' '::text) || h.cavity)) FILTER (WHERE (EXISTS ( SELECT 1
                   FROM (harness_splices h2
                     JOIN harness_splice_members m ON ((m.splice_id = h2.id)))
                  WHERE ((NOT h2.is_superseded) AND (h2.placement = 'at_pin'::text) AND (h2.vehicle_id = h.vehicle_id) AND (h2.endpoint_id = h.endpoint_id) AND (h2.cavity = h.cavity) AND (m.circuit_id IS NULL) AND (m.member_label ~* '\mpin lead\M'::text))))) AS count,
            count(DISTINCT ((COALESCE((h.endpoint_id)::text, split_part(h.at_label, ' '::text, 1)) || ' '::text) || h.cavity)) AS count
           FROM (harness_splices h
             JOIN vehicles v ON (((v.id = h.vehicle_id) AND (v.is_public IS TRUE))))
          WHERE ((NOT h.is_superseded) AND (h.placement = 'at_pin'::text))
          GROUP BY h.vehicle_id
        UNION ALL
         SELECT v_harness_splice_check.vehicle_id,
            'residual'::text,
            'splice sides outside the part''s crimp range (must be 0)'::text,
            count(*) FILTER (WHERE (v_harness_splice_check.status = ANY (ARRAY['over the crimp range'::text, 'under the crimp range'::text]))) AS count,
            count(*) FILTER (WHERE (v_harness_splice_check.status = ANY (ARRAY['fits'::text, 'over the crimp range'::text, 'under the crimp range'::text]))) AS count
           FROM v_harness_splice_check
          GROUP BY v_harness_splice_check.vehicle_id
        UNION ALL
         SELECT v_harness_splice_check.vehicle_id,
            'log'::text,
            'splice sides the fill check cannot settle yet'::text,
            count(*) FILTER (WHERE (v_harness_splice_check.status <> ALL (ARRAY['fits'::text, 'over the crimp range'::text, 'under the crimp range'::text]))) AS count,
            count(*) AS count
           FROM v_harness_splice_check
          GROUP BY v_harness_splice_check.vehicle_id
        UNION ALL
         SELECT loose_ends.vehicle_id,
            'fold'::text,
            'wire ends of decided wires on no live segment (must be 0)'::text,
            count(*) FILTER (WHERE (NOT loose_ends.on_segment)) AS count,
            count(*) AS count
           FROM loose_ends
          GROUP BY loose_ends.vehicle_id
        UNION ALL
         SELECT v_harness_route_length_check.vehicle_id,
            'residual'::text,
            'routed segments planned shorter than their route (must be 0)'::text,
            count(*) FILTER (WHERE (v_harness_route_length_check.planned_ft < v_harness_route_length_check.route_ft)) AS count,
            count(*) FILTER (WHERE (v_harness_route_length_check.planned_ft IS NOT NULL)) AS count
           FROM v_harness_route_length_check
          GROUP BY v_harness_route_length_check.vehicle_id
        UNION ALL
         SELECT o.vehicle_id,
            'fold'::text,
            'decided wires with no live segment (must be 0)'::text,
            count(*) FILTER (WHERE (NOT (EXISTS ( SELECT 1
                   FROM harness_segments s
                  WHERE ((s.vehicle_custom_circuit_id = c.id) AND (NOT s.is_superseded)))))) AS count,
            count(*) AS count
           FROM ((vehicle_custom_circuits c
             JOIN vehicle_wiring_overlays o ON ((o.id = c.overlay_id)))
             JOIN vehicles v ON (((v.id = o.vehicle_id) AND (v.is_public IS TRUE))))
          WHERE ((NOT COALESCE(c.is_superseded, false)) AND (c.design_status = 'decided'::text) AND (EXISTS ( SELECT 1
                   FROM harness_segments s0
                  WHERE (s0.vehicle_id = o.vehicle_id))))
          GROUP BY o.vehicle_id) x
     LEFT JOIN ( VALUES ('segments decided'::text,'segments'::text), ('segments with both ends known'::text,'segments'::text), ('segments keyed to a wire part'::text,'segments'::text), ('segments with a planned length'::text,'segments'::text), ('segments measured as cut'::text,'segments'::text), ('segments carrying an option link'::text,'segments'::text), ('segments routed over topology'::text,'segments'::text), ('wire ends keyed to a cavity'::text,'wire ends'::text), ('wire ends keyed to a terminal part'::text,'wire ends'::text), ('wire ends keyed to a crimp tool'::text,'wire ends'::text), ('wire ends with cited evidence'::text,'wire ends'::text), ('nets with protection'::text,'nets'::text), ('nets with a load model'::text,'nets'::text), ('factory circuits keyed to a GM circuit number'::text,'factory circuits'::text), ('factory GM circuits carried by the build'::text,'GM circuits'::text), ('GM circuits the build cites that the baseline cannot key'::text,'GM circuits'::text), ('nets carrying a factory circuit'::text,'nets'::text), ('GM circuits the build cites, named in the circuit dictionary'::text,'GM circuits'::text), ('nets that join a supply to ground (must be 0)'::text,'nets'::text), ('segments with both plugs at a standing position'::text,'segments'::text), ('segments planned shorter than the straight line between their plugs (must be 0)'::text,'segments'::text), ('decided wires with a recorded build step'::text,'wires'::text), ('live segments on superseded legacy rows (must be 0)'::text,'segments'::text), ('wire ends at a topology node'::text,'wire ends'::text), ('wire ends at a node not yet placed'::text,'wire ends'::text), ('PDM-fed wires not protected by the output the design names (must be 0)'::text,'wires'::text), ('pin cavities shared by several wires'::text,'cavities'::text), ('PDM-fed nets with a programmed limit'::text,'nets'::text), ('PDM-fed nets with a load'::text,'nets'::text), ('PDM outputs still waiting on a cited load current'::text,'PDM outputs'::text), ('PDM outputs whose load needs more than the output or its wire allows (must be 0)'::text,'PDM outputs'::text), ('splice members keyed to a live wire'::text,'splice members'::text), ('pin cavities shared by several wires with no splice the design names (must be 0)'::text,'cavities'::text), ('spliced pins whose lead into the pin the design names'::text,'pins'::text), ('splice sides outside the part''s crimp range (must be 0)'::text,'splice sides'::text), ('splice sides the fill check cannot settle yet'::text,'splice sides'::text), ('wire ends of decided wires on no live segment (must be 0)'::text,'wire ends'::text), ('decided wires with no live segment (must be 0)'::text,'wires'::text), ('routed segments planned shorter than their route (must be 0)'::text,'segments'::text)) g(measure, grain) ON ((g.measure = x.measure)));

REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON ALL TABLES IN SCHEMA public FROM anon, authenticated;

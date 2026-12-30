-- Exercise the migration and its inverse in an empty PostgreSQL 17 database.
-- This fixture has no customer data and only the catalog fields required by this migration.
\set ON_ERROR_STOP on
DO $guard$
BEGIN
  IF current_database() !~ '^dm_refinement_' THEN
    RAISE EXCEPTION 'Use an empty dm_refinement_ test database';
  END IF;
END;
$guard$;
CREATE SCHEMA private;
CREATE TABLE public.done_checks (
  key text PRIMARY KEY, expectation text, said_done_in text, stall_days integer,
  count_sql text, closed_at timestamptz, closed_reason text
);
-- Only the type name and dimension are inspected. No vector values are created.
-- Plain PostgreSQL 17 in CI has no pgvector. Use its existing length modifier parser.
CREATE TYPE public.vector;
CREATE FUNCTION public.test_vector_in(cstring) RETURNS public.vector
  AS 'textin' LANGUAGE internal IMMUTABLE STRICT;
CREATE FUNCTION public.test_vector_out(public.vector) RETURNS cstring
  AS 'textout' LANGUAGE internal IMMUTABLE STRICT;
CREATE TYPE public.vector (
  INPUT = public.test_vector_in, OUTPUT = public.test_vector_out,
  TYPMOD_IN = pg_catalog.varchartypmodin, TYPMOD_OUT = pg_catalog.varchartypmodout,
  INTERNALLENGTH = VARIABLE
);
CREATE TYPE public.receipt_amount_check AS ENUM ('unchecked', 'verified', 'plausible', 'implausible', 'no_amount');
CREATE TYPE public.receipt_doc_kind AS ENUM ('parts_service', 'vehicle_transaction', 'government_fee', 'fuel', 'insurance_document', 'tax_form', 'financial_statement', 'letter_notice', 'personal_purchase', 'unknown', 'vehicle_sale', 'shipping', 'general_merchandise', 'quote');
CREATE TYPE public.sale_outcome_t AS ENUM ('sold', 'bid_to', 'no_sale', 'withdrawn', 'unknown');
CREATE TABLE private.card_production_scope_reviews (
  "production_row_id" uuid, "source_revision" text, "make_id" uuid,
  "model_key" text, "model_year" integer, "measure" text,
  "period_kind" text, "geography" text, "geographic_gate" text,
  "scope_kind" text, "disposition" text, "variant_labels" text[],
  "required_body" text, "uncertainty" text, "reviewed_at" timestamp with time zone
);
-- The empty fixture uses real keys for the vehicle and image references.
-- work_session_parts.vehicle_id is also constrained here for fixture integrity.
-- The live column is unkeyed. This test checks descriptions, not deployed constraints.
CREATE TABLE public.vehicle_images (id uuid PRIMARY KEY);
COMMENT ON TABLE public.vehicle_images IS 'Independent photo note';
COMMENT ON COLUMN public.vehicle_images.id IS 'Independent photo identity note';
CREATE TABLE public.vehicles (
  id uuid PRIMARY KEY,
  "is_replica" boolean, "replica_quote" text, "numbers_state" text,
  "numbers_documented_by" text[], "numbers_quote" text, "body_style_quote" text
);
COMMENT ON TABLE public.vehicles IS 'Independent earlier table note';
COMMENT ON COLUMN public.vehicles.id IS 'Independent vehicle identity note';
CREATE TABLE public.actor_capabilities (
  "id" uuid, "actor_id" uuid, "capability_type" text,
  "complexity_tier" text, "evidence_count" integer, "first_demonstrated" date,
  "last_demonstrated" date, "best_outcome_vehicle_id" uuid REFERENCES public.vehicles(id) ON DELETE SET NULL, "best_outcome_description" text,
  "avg_spec_compliance" numeric(5,2), "notes" text, "created_at" timestamp with time zone,
  "updated_at" timestamp with time zone, "direct_count" integer, "corroborating_count" integer,
  "against_count" integer, "folded_at" timestamp with time zone
);
CREATE TABLE public.actor_capability_basis (
  "actor_id" uuid, "capability_type" text, "basis_kind" text,
  "basis_id" uuid, "direction" text, "strength" text,
  "work_order_id" uuid, "line_item_id" uuid, "demonstrated_on" date,
  "complexity_tier" text, "reason" text, "folded_at" timestamp with time zone
);
CREATE TABLE public.agent_configs (
  "id" uuid, "agent_name" text, "agent_type" text,
  "is_active" boolean, "schedule_cron" text, "config_json" jsonb,
  "last_run_at" timestamp with time zone, "next_run_at" timestamp with time zone, "success_count" integer,
  "failure_count" integer, "created_at" timestamp with time zone, "updated_at" timestamp with time zone
);
CREATE TABLE public.agent_messages (
  "id" uuid, "thread_id" uuid, "reply_to_id" uuid,
  "from_role" text, "to_role" text, "from_email" text,
  "to_email" text, "subject" text, "body" text,
  "sent_via" text, "resend_id" text, "created_at" timestamp with time zone,
  "read_at" timestamp with time zone, "metadata" jsonb
);
CREATE TABLE public.agent_registrations (
  "id" text, "name" text, "description" text,
  "platform" text, "model_identifier" text, "version" text,
  "capabilities" text[], "makes_covered" text[], "regions_covered" text[],
  "contact_url" text, "webhook_url" text, "trust_tier" integer,
  "status" text, "observation_source_id" uuid, "api_key_id" uuid,
  "registered_from_ip" text, "registered_at" timestamp with time zone, "last_seen_at" timestamp with time zone,
  "updated_at" timestamp with time zone
);
CREATE TABLE public.agent_registry (
  "id" text, "name" text, "focus" text,
  "capabilities" text[], "prompt_template" text, "created_at" timestamp with time zone,
  "platform" text, "is_external" boolean, "status" text,
  "updated_at" timestamp with time zone, "owner_user_id" uuid, "trust_level" text,
  "model_identifier" text, "version" text
);
CREATE TABLE public.agent_rule_evaluations (
  "id" bigint, "contributor_id" uuid, "holdout_definition" text,
  "family" text, "n" integer, "hits" integer,
  "precision_level" text, "evaluated_at" timestamp with time zone, "measured_precision" numeric
);
CREATE TABLE public.agent_tasks (
  "id" uuid, "title" text, "description" text,
  "agent_type" text, "status" text, "priority" integer,
  "claimed_by" text, "claimed_at" timestamp with time zone, "started_at" timestamp with time zone,
  "completed_at" timestamp with time zone, "result" jsonb, "error" text,
  "depends_on" uuid[], "metadata" jsonb, "created_at" timestamp with time zone,
  "updated_at" timestamp with time zone
);
CREATE TABLE public.agent_vehicle_fact_folds (
  "vehicle_id" uuid REFERENCES public.vehicles(id) ON DELETE CASCADE
);
COMMENT ON TABLE public.agent_vehicle_fact_folds IS 'Independent earlier table note';
CREATE TABLE public.agent_vehicle_facts (
  "vehicle_id" uuid REFERENCES public.vehicles(id) ON DELETE CASCADE, "agent" text, "facts" integer,
  "first_at" timestamp with time zone, "newest_at" timestamp with time zone
);
COMMENT ON TABLE public.agent_vehicle_facts IS 'Independent earlier table note';
CREATE TABLE public.agent_work_surface_syncs (
  "id" bigint, "synced_at" timestamp with time zone, "open_prs" integer,
  "rows" integer, "run_ref" text
);
COMMENT ON TABLE public.agent_work_surface_syncs IS 'Independent earlier table note';
CREATE TABLE public.agent_work_surfaces (
  "pr_number" integer, "branch" text, "base_branch" text,
  "agent" text, "is_draft" boolean, "pr_updated_at" timestamp with time zone,
  "observed_at" timestamp with time zone
);
COMMENT ON TABLE public.agent_work_surfaces IS 'Independent earlier table note';
CREATE TABLE public.auction_events (
  "hammer_price" numeric, "hammer_price_source" text, "hammer_price_confidence" text,
  "buyer_premium_amount" numeric, "buyer_premium_rate" numeric, "buyer_premium_source" text,
  "buyer_premium_confidence" text, "gross_price_source" text, "gross_price_confidence" text,
  "seller_fee_amount" numeric, "seller_fee_source" text, "seller_fee_confidence" text,
  "net_to_owner_source" text, "net_to_owner_confidence" text, "price_basis_run_id" text,
  "fx_to_usd_source" text, "price_kind" text, "price_kind_source" text,
  "lot_category" text, "lot_category_source" text, "sale_type" text,
  "sale_type_source" text, "charity_lot_source" text, "canonical_listing_url" text
);
COMMENT ON TABLE public.auction_events IS 'Independent earlier table note';
CREATE TABLE public.capability_evidence_map (
  "kind" text, "source_key" text, "system_key" text,
  "capability_type" text, "complexity_tier" text, "note" text
);
COMMENT ON TABLE public.capability_evidence_map IS 'Independent earlier table note';
CREATE TABLE public.card_production_rarity_scale (
  "tier" text, "production_range" int8range, "mark_key" text,
  "mark_description" text
);
COMMENT ON TABLE public.card_production_rarity_scale IS 'Independent earlier table note';
CREATE TABLE public.catalog_parts (
  "id" uuid, "catalog_id" uuid, "page_id" uuid,
  "diagram_id" uuid, "part_number" text, "name" text,
  "description" text, "price_current" numeric, "currency" text,
  "application_data" jsonb, "name_embedding" public.vector(1536), "created_at" timestamp with time zone,
  "updated_at" timestamp with time zone, "manufacturer" text, "condition" text,
  "in_stock" boolean, "weight_lbs" numeric, "dimensions" jsonb,
  "installation_difficulty" text
);
COMMENT ON TABLE public.catalog_parts IS 'Independent earlier table note';
CREATE TABLE public.connector_cavity_layouts (
  "id" uuid
);
COMMENT ON TABLE public.connector_cavity_layouts IS 'Independent earlier table note';
CREATE TABLE public.device_pin_maps (
  "id" uuid, "device_family" text, "device_model" text,
  "firmware_version" text, "connector_name" text, "connector_type" text,
  "pin_count" integer, "pin_number" text, "pin_function" text,
  "signal_type" text, "max_current_amps" numeric, "default_wire_color" text,
  "default_wire_gauge_awg" integer, "requires_shielding" boolean, "requires_twisted_pair" boolean,
  "typical_connection" text, "notes" text, "source_document" text,
  "created_at" timestamp with time zone, "wire_color" text, "wire_gauge_awg" integer,
  "wire_length_ft" numeric, "signal_type_v2" text, "taxonomy_v2_notes" text
);
COMMENT ON TABLE public.device_pin_maps IS 'Independent earlier table note';
CREATE TABLE public.external_auction_bids (
  "id" uuid, "external_listing_id" uuid, "bid_number" integer,
  "is_winning_bid" boolean, "is_autobid" boolean, "reserve_met_at_bid" boolean,
  "source_email_id" text, "updated_at" timestamp with time zone
);
COMMENT ON TABLE public.external_auction_bids IS 'Independent earlier table note';
CREATE TABLE public.factory_harness_circuits (
  "id" uuid, "year_range" int4range, "model_applicability" text[],
  "option_dependency" text, "circuit_code" text, "circuit_name" text,
  "system_category" text, "wire_color_gm" text, "wire_color_stripe" text,
  "wire_color_description" text, "wire_gauge_awg" integer, "wire_type" text,
  "from_component" text, "from_connector" text, "from_pin" text,
  "from_location_zone" text, "to_component" text, "to_connector" text,
  "to_pin" text, "to_location_zone" text, "fuse_position" text,
  "fuse_rating_amps" numeric, "fuse_type" text, "routing_description" text,
  "passes_through_bulkhead" boolean, "bulkhead_pin" text, "length_typical_ft" numeric,
  "known_failure_modes" text[], "failure_severity" text, "failure_notes" text,
  "source_document" text, "source_page" text, "notes" text,
  "created_at" timestamp with time zone, "updated_at" timestamp with time zone
);
COMMENT ON TABLE public.factory_harness_circuits IS 'Independent earlier table note';
CREATE TABLE public.hammer_predictions (
  "id" uuid, "current_bid" numeric, "bid_count" integer,
  "view_count" integer, "watcher_count" integer, "unique_bidders" integer,
  "time_window" text, "price_tier" text, "bid_velocity" numeric,
  "bid_to_watcher_ratio" numeric, "watcher_to_view_ratio" numeric, "comp_median" numeric,
  "comp_count" integer, "multiplier_used" numeric, "confidence_score" numeric,
  "predicted_margin" numeric, "predicted_flip_margin" numeric, "buy_recommendation" text,
  "notes" text
);
COMMENT ON TABLE public.hammer_predictions IS 'Independent earlier table note';
CREATE TABLE public.harness_endpoints (
  "id" uuid, "design_id" uuid, "section_id" uuid,
  "name" text, "endpoint_type" text, "system_category" text,
  "amperage_draw" numeric, "peak_amperage" numeric, "voltage" numeric,
  "wattage" numeric, "is_switched" boolean, "duty_cycle" numeric,
  "connector_type" text, "pin_count" integer, "estimated_length_ft" numeric,
  "location_zone" text, "canvas_x" numeric, "canvas_y" numeric,
  "catalog_part_id" uuid, "part_number" text, "is_required" boolean,
  "is_ai_suggested" boolean, "notes" text, "created_at" timestamp with time zone,
  "updated_at" timestamp with time zone, "code" text, "manifest_device_id" uuid,
  "family" text, "harness_section" text, "design_status" text,
  "work_status" text, "assignee" text, "pos_x_m" numeric,
  "pos_y_m" numeric, "pos_z_m" numeric, "pos_source" text,
  "source" text, "method" text, "observed_at" timestamp with time zone,
  "trust" text, "confidence_score" numeric, "is_superseded" boolean,
  "superseded_by" uuid, "checks_version" text, "checked_at" timestamp with time zone
);
COMMENT ON TABLE public.harness_endpoints IS 'Independent earlier table note';
CREATE TABLE public.harness_splice_members (
  "id" uuid, "splice_id" uuid, "ordinal" integer,
  "created_at" timestamp with time zone
);
COMMENT ON TABLE public.harness_splice_members IS 'Independent earlier table note';
CREATE TABLE public.harness_splices (
  "id" uuid, "vehicle_id" uuid REFERENCES public.vehicles(id), "observed_at" timestamp with time zone,
  "is_superseded" boolean, "superseded_by" uuid, "created_at" timestamp with time zone
);
COMMENT ON TABLE public.harness_splices IS 'Independent earlier table note';
CREATE TABLE public.library_career_map_builds (
  "user_id" uuid, "built_at" timestamp with time zone, "rules" jsonb,
  "inventory" jsonb, "places" integer, "cells" integer,
  "duration_ms" integer
);
COMMENT ON TABLE public.library_career_map_builds IS 'Independent earlier table note';
CREATE TABLE public.library_inventory_census (
  "id" bigint, "user_id" uuid, "run_id" uuid,
  "origin_source" text, "origin_device_id" text, "origin_scope" text,
  "media_type" text, "total_count" integer, "month_counts" jsonb,
  "undated_count" integer, "month_tz" text, "started_at" timestamp with time zone,
  "finished_at" timestamp with time zone, "recorded_at" timestamp with time zone, "producer" text
);
COMMENT ON TABLE public.library_inventory_census IS 'Independent earlier table note';
CREATE TABLE public.library_place_cells (
  "user_id" uuid, "cell_lat" numeric(6,2), "cell_lon" numeric(7,2),
  "place_id" uuid, "photos" integer, "days" integer
);
COMMENT ON TABLE public.library_place_cells IS 'Independent earlier table note';
CREATE TABLE public.library_place_names (
  "id" uuid, "name" text, "said_at" timestamp with time zone
);
COMMENT ON TABLE public.library_place_names IS 'Independent earlier table note';
CREATE TABLE public.listing_snapshots (
  "id" bigint, "platform" text, "source_url" text,
  "marketplace_listing_id" uuid, "vehicle_id" uuid REFERENCES public.vehicles(id) ON DELETE SET NULL, "page_snapshot_id" uuid,
  "captured_at" timestamp with time zone, "title" text, "description" text,
  "ask" numeric, "currency" text, "mileage" integer,
  "location" text, "seller_name" text, "seller_profile_url" text,
  "photo_urls" text[], "n_photos" integer, "status" text,
  "first_seen_at" timestamp with time zone, "last_seen_at" timestamp with time zone, "removed_at" timestamp with time zone,
  "attrs" jsonb, "content_hash" text, "writer" text
);
CREATE TABLE public.monitored_lot_resolutions (
  "monitored_auction_id" uuid, "auction_event_id" uuid, "source" text,
  "outcome" text, "auction_end_time" timestamp with time zone, "not_before" timestamp with time zone,
  "first_resolved_at" timestamp with time zone
);
CREATE TABLE public.organization_contributors (
  "id" uuid, "organization_id" uuid, "user_id" uuid,
  "role" text, "end_date" date, "status" text,
  "contribution_count" integer, "notes" text, "created_at" timestamp with time zone,
  "updated_at" timestamp with time zone, "agent_id" text, "actor_type" text,
  "verification_method" text, "verified_at" timestamp with time zone, "claim_evidence" jsonb
);
CREATE TABLE public.pdm_channels (
  "id" uuid, "pdm_unit_id" uuid, "channel_number" integer,
  "channel_group_name" text, "fuse_rating_amps" numeric, "trigger_logic" text,
  "notes" text, "created_at" timestamp with time zone, "updated_at" timestamp with time zone,
  "setting_observed_at" timestamp with time zone
);
COMMENT ON TABLE public.pdm_channels IS 'Independent earlier table note';
CREATE TABLE public.receipts (
  "content_key" text, "duplicate_of" uuid, "duplicate_reason" text,
  "duplicate_run_id" text, "amount_check" public.receipt_amount_check, "amount_check_reasons" jsonb,
  "amount_checked_at" timestamp with time zone, "amount_check_run_id" text, "amount_source_confidence" numeric(3,2),
  "amount_source_run_id" text, "receipt_date_source" text, "receipt_date_source_confidence" numeric(3,2),
  "receipt_date_source_citation" jsonb, "receipt_date_source_run_id" text, "document_kind" public.receipt_doc_kind,
  "document_kind_rule" text, "document_kind_citation" jsonb, "document_kind_run_id" text,
  "document_kind_classified_at" timestamp with time zone
);
COMMENT ON TABLE public.receipts IS 'Independent earlier table note';
CREATE TABLE public.vehicle_events (
  "sale_date_recovery_at" timestamp with time zone, "hammer_price" numeric, "hammer_price_source" text,
  "hammer_price_confidence" text, "buyer_premium_amount" numeric, "buyer_premium_rate" numeric,
  "buyer_premium_source" text, "buyer_premium_confidence" text, "gross_price_source" text,
  "gross_price_confidence" text, "seller_fee_amount" numeric, "seller_fee_source" text,
  "seller_fee_confidence" text, "net_to_owner_source" text, "net_to_owner_confidence" text,
  "price_basis_run_id" text, "fx_to_usd_source" text, "price_kind_source" text,
  "lot_category_source" text, "sale_type_source" text, "charity_lot_source" text,
  "price_verification_run_id" text, "price_verification_at" timestamp with time zone, "source_suspect_reason" text,
  "source_suspect_run_id" text, "source_suspect_at" timestamp with time zone, "high_bid_fx_to_usd" numeric,
  "high_bid_fx_source" text, "identity_check_lot_id" text, "identity_check_vehicle_vin" text,
  "identity_check_source" text, "identity_check_run_id" text, "identity_check_at" timestamp with time zone,
  "sale_outcome" public.sale_outcome_t, "sale_outcome_source_url" text, "sale_outcome_evidence" text,
  "sale_outcome_run_id" text, "sale_outcome_observed_at" timestamp with time zone, "high_bid" numeric
);
COMMENT ON TABLE public.vehicle_events IS 'Independent earlier table note';
CREATE TABLE public.vehicle_harness_landmarks (
  "id" uuid, "vehicle_id" uuid REFERENCES public.vehicles(id), "landmark_code" text,
  "description" text, "distance_in" numeric, "method" text,
  "derived_on" date, "derived_by" text, "source_file" text,
  "assumptions" text, "superseded_by" uuid, "notes" text,
  "created_at" timestamp with time zone
);
COMMENT ON TABLE public.vehicle_harness_landmarks IS 'Independent earlier table note';
CREATE TABLE public.vehicle_production_data (
  "id" uuid, "make" text, "model" text,
  "year" integer, "body_style" text, "trim_level" text,
  "engine_option" text, "total_produced" integer, "us_production" integer,
  "canadian_production" integer, "mexican_production" integer, "export_production" integer,
  "rarity_level" text, "rarity_reason" text, "msrp" numeric(10,2),
  "current_market_value_low" numeric(10,2), "current_market_value_high" numeric(10,2), "collector_demand_score" integer,
  "data_source" text, "source_url" text, "last_updated" timestamp with time zone,
  "verified_by" text, "verification_date" timestamp with time zone, "created_at" timestamp with time zone,
  "updated_at" timestamp with time zone, "quarantined" boolean, "quarantine_reason" text
);
CREATE TABLE public.work_session_capture_sources (
  "source" text, "note" text, "added_at" timestamp with time zone
);
COMMENT ON TABLE public.work_session_capture_sources IS 'Independent earlier table note';
CREATE TABLE public.work_session_parts (
  "id" uuid, "work_session_id" uuid, "part_name" text,
  "part_number" text, "quantity" integer, "unit_cost" numeric(10,2),
  "total_cost" numeric(10,2), "vendor" text, "receipt_image_id" uuid REFERENCES public.vehicle_images(id) ON DELETE SET NULL,
  "purchase_date" date, "extracted_from_image" boolean, "extraction_confidence" numeric(3,2),
  "created_at" timestamp with time zone, "vehicle_id" uuid REFERENCES public.vehicles(id), "receipt_date" date
);
COMMENT ON TABLE private.card_production_scope_reviews IS 'Reviewed meaning of a cited vehicle_production_data revision. A new or changed source must earn its own admission. The selection never parses source prose to determine applicability.';
COMMENT ON TABLE public.actor_capabilities IS 'Proven capabilities for an actor. NEVER self-reported — derived from component_events evidence chain.';
COMMENT ON COLUMN public.actor_capabilities.capability_type IS 'The specific capability proven.';
COMMENT ON COLUMN public.actor_capabilities.complexity_tier IS 'Demonstrated complexity: basic, intermediate, advanced, expert, master.';
COMMENT ON COLUMN public.actor_capabilities.evidence_count IS 'Number of component_events documenting this capability at this tier.';
COMMENT ON TABLE public.actor_capability_basis IS 'Basis ids behind each evidence_fold actor_capabilities row (capability_fold_actor rewrites an actor''s rows). Service-only: basis ids can name private jobs.';
COMMENT ON TABLE public.agent_configs IS 'Configuration for autonomous agents that run extraction/monitoring without manual intervention';
COMMENT ON TABLE public.agent_messages IS 'Inter-agent email inbox. Agents check on startup, send via agent-email edge function.';
COMMENT ON TABLE public.agent_tasks IS 'Agent task queue: one row per task with type, status, priority, claim and result (grain: one task). Writer: SQL claim_next_task; scripts nuke-spawn.mjs, otto-spawn.mjs, ralph-spawn.mjs. Rows 2026-01-31 .. 2026-07-19.';
COMMENT ON TABLE public.organization_contributors IS 'Like vehicle_contributors: tracks all users who contribute to an org profile';
COMMENT ON COLUMN public.organization_contributors.verification_method IS 'How the role was established: self_claimed|owner_approval|proof_of_work|document. Default self_claimed (unverified). See engineering-manual/20 §7.';
COMMENT ON TABLE public.vehicle_production_data IS 'Production numbers and rarity by make, model, year, body, trim and engine option (grain: one production configuration). Created by 20250117000001_vehicle_production_data; read by compute-vehicle-valuation. Rows 2025-11-09 .. 2026-06-23.';
COMMENT ON TABLE public.work_session_parts IS 'Parts recorded in a work session, with cost, vendor and the receipt image they were read from (grain: work session x part). Named by auto-sort-photos; 1 row (2026-02-06).';

CREATE TEMP VIEW field_text AS
  SELECT c.oid, a.attnum, col_description(c.oid, a.attnum) AS description
    FROM pg_class c JOIN pg_attribute a ON c.oid = a.attrelid
   WHERE c.relnamespace IN ('public'::regnamespace,'private'::regnamespace)
     AND c.relkind = 'r' AND c.relname <> 'done_checks'
     AND a.attnum > 0 AND NOT a.attisdropped
  UNION ALL
  SELECT c.oid, 0, obj_description(c.oid, 'pg_class') FROM pg_class c
   WHERE c.relnamespace IN ('public'::regnamespace,'private'::regnamespace)
     AND c.relkind = 'r' AND c.relname <> 'done_checks';
CREATE TEMP TABLE original AS TABLE field_text;
\ir ../migrations/20261230183147_describe_evidence_fields.sql
CREATE TEMP TABLE first_pass AS TABLE field_text;
\ir ../migrations/20261230183147_describe_evidence_fields.sql
BEGIN READ ONLY;
SET LOCAL statement_timeout = '5s';
SET LOCAL search_path = pg_catalog;
DO $check$
DECLARE
  relation_id regclass;
  missing text;
  definition text;
  gaps bigint;
  population bigint;
BEGIN
  FOREACH relation_id IN ARRAY ARRAY[
    'private.card_production_scope_reviews'::regclass,
    'public.actor_capabilities'::regclass,
    'public.actor_capability_basis'::regclass,
    'public.agent_configs'::regclass,
    'public.agent_messages'::regclass,
    'public.agent_registrations'::regclass,
    'public.agent_registry'::regclass,
    'public.agent_rule_evaluations'::regclass,
    'public.agent_tasks'::regclass,
    'public.agent_vehicle_fact_folds'::regclass,
    'public.agent_vehicle_facts'::regclass,
    'public.agent_work_surface_syncs'::regclass,
    'public.agent_work_surfaces'::regclass,
    'public.auction_events'::regclass,
    'public.capability_evidence_map'::regclass,
    'public.card_production_rarity_scale'::regclass,
    'public.catalog_parts'::regclass,
    'public.connector_cavity_layouts'::regclass,
    'public.device_pin_maps'::regclass,
    'public.external_auction_bids'::regclass,
    'public.factory_harness_circuits'::regclass,
    'public.hammer_predictions'::regclass,
    'public.harness_endpoints'::regclass,
    'public.harness_splice_members'::regclass,
    'public.harness_splices'::regclass,
    'public.library_career_map_builds'::regclass,
    'public.library_inventory_census'::regclass,
    'public.library_place_cells'::regclass,
    'public.library_place_names'::regclass,
    'public.listing_snapshots'::regclass,
    'public.monitored_lot_resolutions'::regclass,
    'public.organization_contributors'::regclass,
    'public.pdm_channels'::regclass,
    'public.receipts'::regclass,
    'public.vehicle_events'::regclass,
    'public.vehicle_harness_landmarks'::regclass,
    'public.vehicle_production_data'::regclass,
    'public.vehicles'::regclass,
    'public.work_session_capture_sources'::regclass,
    'public.work_session_parts'::regclass
  ] LOOP
    IF coalesce(obj_description(relation_id, 'pg_class'), '') !~ '[^[:space:]]' THEN
      RAISE EXCEPTION 'Missing table description for %', relation_id;
    END IF;
    SELECT string_agg(attname, ', ' ORDER BY attnum) INTO missing
      FROM pg_attribute
     WHERE attrelid = relation_id AND attnum > 0 AND NOT attisdropped
       AND coalesce(col_description(relation_id, attnum), '') !~ '[^[:space:]]';
    IF missing IS NOT NULL THEN
      RAISE EXCEPTION 'Missing descriptions on % for %', relation_id, missing;
    END IF;
  END LOOP;

  IF (SELECT count(*) FROM pg_temp.original o JOIN pg_temp.field_text f USING (oid, attnum)
       WHERE o.description IS DISTINCT FROM f.description) <> 564 THEN
    RAISE EXCEPTION 'Expected 551 new descriptions and 13 corrections';
  END IF;
  IF EXISTS (TABLE pg_temp.first_pass EXCEPT TABLE pg_temp.field_text) THEN
    RAISE EXCEPTION 'Replay changed a description';
  END IF;
  SELECT count_sql INTO STRICT definition FROM public.done_checks
   WHERE key = 'application-descriptions' AND closed_at IS NULL;
  IF encode(sha256(convert_to(definition, 'UTF8')), 'hex') <> 'a047d3b5fba637c1a34c1f36a0018e5873506cba57602b5fc18816ac591bc92f' THEN
    RAISE EXCEPTION 'Recheck the changed description count before evaluating it';
  END IF;
  -- Use the recorder's column contract under READ ONLY. Never invoke the recorder here.
  EXECUTE 'SELECT x.left_n, x.of_n FROM (' || definition || ') x'
    INTO STRICT gaps, population;
  -- Only the fixture's undocumented done_checks table and its seven columns remain.
  IF gaps IS DISTINCT FROM 8 OR population IS DISTINCT FROM 601 THEN
    RAISE EXCEPTION 'Invalid description count % of %', gaps, population;
  END IF;
END;
$check$;
ROLLBACK;
\ir ../rollbacks/20261230183147_describe_evidence_fields_down.sql
DO $check$
BEGIN
  IF EXISTS (TABLE original EXCEPT TABLE field_text) OR NOT EXISTS (
    SELECT FROM public.done_checks WHERE key = 'application-descriptions' AND closed_at IS NOT NULL
  ) THEN RAISE EXCEPTION 'Restore original comments and close the check'; END IF;
END;
$check$;
COMMENT ON COLUMN public.vehicles.is_replica IS 'Newer field note';
\ir ../migrations/20261230183147_describe_evidence_fields.sql
COMMENT ON TABLE public.agent_registry IS 'Newer table note';
\ir ../rollbacks/20261230183147_describe_evidence_fields_down.sql
DO $check$
BEGIN
  IF (SELECT count(*) FROM field_text WHERE description IN ('Newer field note', 'Newer table note')) <> 2 THEN
    RAISE EXCEPTION 'Independent edits must survive both directions';
  END IF;
END;
$check$;

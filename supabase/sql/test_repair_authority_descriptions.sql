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
-- These three parent keys are fixture scaffolding. The real image link is validated at submission.
CREATE TABLE public.vehicles (id uuid PRIMARY KEY);
CREATE TABLE public.vehicle_observations (id uuid PRIMARY KEY);
CREATE TABLE public.vehicle_images (id uuid PRIMARY KEY);
CREATE TABLE public.work_order_assignments (
  "id" uuid,
  "work_order_id" uuid,
  "technician_id" uuid,
  "job_op_code" text,
  "role" text,
  "status" text,
  "offered_at" timestamp with time zone,
  "accepted_at" timestamp with time zone,
  "declined_at" timestamp with time zone,
  "decline_reason" text,
  "started_at" timestamp with time zone,
  "completed_at" timestamp with time zone,
  "payout_type" text,
  "payout_rate" numeric(10,2),
  "payout_percentage" numeric(5,2),
  "estimated_payout" numeric(10,2),
  "actual_payout" numeric(10,2),
  "payout_status" text,
  "paid_at" timestamp with time zone,
  "notes" text,
  "created_at" timestamp with time zone,
  "updated_at" timestamp with time zone
);
CREATE TABLE public.work_order_completion_acceptances (
  "id" uuid,
  "work_order_id" uuid,
  "completion_id" uuid,
  "completion_hash" text,
  "signer_user_id" uuid,
  "signer_role" text,
  "signed_at" timestamp with time zone,
  "recorded_at" timestamp with time zone
);
COMMENT ON TABLE public.work_order_completion_acceptances IS 'Existing table note';
CREATE TABLE public.work_order_completion_attestations (
  "id" uuid,
  "work_order_id" uuid,
  "signer_user_id" uuid,
  "signer_role" text,
  "scope_basis" text,
  "quote_id" uuid,
  "quote_hash" text,
  "scope_hash" text,
  "evidence" jsonb,
  "completion_hash" text,
  "signed_at" timestamp with time zone,
  "recorded_at" timestamp with time zone
);
COMMENT ON TABLE public.work_order_completion_attestations IS 'Existing table note';
CREATE TABLE public.work_order_edit_log (
  "id" uuid,
  "table_name" text,
  "row_id" uuid,
  "field_name" text,
  "old_value" text,
  "new_value" text,
  "edited_by" uuid,
  "edited_at" timestamp with time zone,
  "source" text
);
CREATE TABLE public.work_order_evidence_attachments (
  "id" uuid,
  "work_order_id" uuid,
  "attached_by_user_id" uuid,
  "attacher_role" text,
  "operation_id" uuid,
  "image_count" integer,
  "attached_at" timestamp with time zone,
  "recorded_at" timestamp with time zone
);
COMMENT ON TABLE public.work_order_evidence_attachments IS 'Existing table note';
CREATE TABLE public.work_order_evidence_images (
  "attachment_id" uuid,
  "work_order_id" uuid,
  "image_id" uuid REFERENCES public.vehicle_images(id)
);
COMMENT ON TABLE public.work_order_evidence_images IS 'Existing table note';
CREATE TABLE public.work_order_labor (
  "id" uuid,
  "task_name" text,
  "task_category" text,
  "hours" numeric(5,2),
  "hourly_rate" numeric(10,2),
  "total_cost" numeric(10,2),
  "difficulty_rating" integer,
  "notes" text,
  "industry_standard_hours" numeric(5,2),
  "ai_estimated" boolean,
  "added_by" uuid,
  "created_at" timestamp with time zone,
  "difficulty_multiplier" numeric,
  "location_multiplier" numeric,
  "time_multiplier" numeric,
  "skill_multiplier" numeric,
  "work_order_id" uuid,
  "job_op_code" text,
  "comp_reason" text,
  "comp_retail_value" numeric(10,2),
  "status" text,
  "updated_by" uuid,
  "updated_at" timestamp with time zone
);
COMMENT ON TABLE public.work_order_labor IS 'Existing table note';
CREATE TABLE public.work_order_line_items (
  "id" uuid,
  "work_order_id" uuid,
  "component_table" text,
  "component_id" uuid,
  "line_number" integer,
  "task_type" text,
  "task_description" text,
  "actor_id" uuid,
  "parts_used" jsonb,
  "hours_labor" numeric(6,2),
  "labor_rate_cents" integer,
  "parts_cost_cents" integer,
  "total_cost_cents" integer,
  "status" text,
  "component_event_id" uuid,
  "notes" text,
  "created_at" timestamp with time zone,
  "updated_at" timestamp with time zone
);
COMMENT ON TABLE public.work_order_line_items IS 'Existing table note';
CREATE TABLE public.work_order_part_products (
  "id" uuid,
  "work_order_part_id" uuid,
  "catalog_part_id" uuid,
  "match_basis" text,
  "evidence_url" text,
  "method" text,
  "captured_at" timestamp with time zone,
  "recorded_at" timestamp with time zone,
  "superseded_at" timestamp with time zone,
  "superseded_by" uuid
);
COMMENT ON TABLE public.work_order_part_products IS 'Existing table note';
CREATE TABLE public.work_order_parts (
  "id" uuid,
  "part_name" text,
  "part_number" text,
  "brand" text,
  "category" text,
  "quantity" integer,
  "unit_price" numeric(10,2),
  "total_price" numeric(10,2),
  "supplier" text,
  "buy_url" text,
  "image_url" text,
  "notes" text,
  "ai_extracted" boolean,
  "user_verified" boolean,
  "added_by" uuid,
  "created_at" timestamp with time zone,
  "priority" text,
  "status" text,
  "saved_for_later" boolean,
  "work_order_id" uuid,
  "job_op_code" text,
  "comp_reason" text,
  "comp_retail_value" numeric(10,2),
  "is_taxable" boolean,
  "updated_by" uuid,
  "updated_at" timestamp with time zone
);
COMMENT ON TABLE public.work_order_parts IS 'Parts used in a work order or work timeline event, with part number, quantity, price, supplier and verification flags (grain: event x part). Created by 20251102000009_work_order_research_system; writers generate-work-logs, mcp-connector; SQL sync_work_order_to_timeline. Rows 2026-02-04 .. 2026-04-06. Amounts are private.';
CREATE TABLE public.work_order_quote_acceptances (
  "quote_id" uuid
);
COMMENT ON TABLE public.work_order_quote_acceptances IS 'Existing table note';
CREATE TABLE public.work_order_quote_release_terms (
  "quote_id" uuid,
  "conditions" jsonb,
  "recorded_at" timestamp with time zone
);
COMMENT ON TABLE public.work_order_quote_release_terms IS 'Existing table note';
CREATE TABLE public.work_order_scalar_corrections (
  "id" uuid,
  "work_order_id" uuid,
  "column_name" text,
  "old_value" numeric,
  "new_value" numeric,
  "reason" text,
  "migration_version" text,
  "applied_at" timestamp with time zone,
  "old_ref" uuid,
  "new_ref" uuid,
  "evidence" jsonb,
  "actor_user_id" uuid,
  "writer" text,
  "reverses_correction_id" uuid,
  "metadata_before" jsonb
);
COMMENT ON TABLE public.work_order_scalar_corrections IS 'Existing table note';
CREATE TABLE public.work_order_status_history (
  "id" uuid,
  "work_order_id" uuid,
  "old_status" text,
  "new_status" text,
  "changed_by" uuid,
  "created_at" timestamp with time zone
);
COMMENT ON TABLE public.work_order_status_history IS 'Existing table note';
CREATE TABLE public.work_order_work_starts (
  "id" uuid,
  "work_order_id" uuid,
  "assignment_id" uuid,
  "signer_user_id" uuid,
  "signer_role" text,
  "terms_basis" text,
  "terms_hash" text,
  "quote_id" uuid,
  "started_at" timestamp with time zone,
  "recorded_at" timestamp with time zone
);
COMMENT ON TABLE public.work_order_work_starts IS 'Existing table note';
CREATE TABLE public.work_orders (
  "id" uuid,
  "organization_id" uuid,
  "customer_id" uuid,
  "vehicle_id" uuid REFERENCES public.vehicles(id),
  "request_source" text,
  "customer_name" text,
  "customer_phone" text,
  "customer_email" text,
  "title" text,
  "description" text,
  "urgency" text,
  "estimated_hours" numeric(5,2),
  "estimated_labor_cost" numeric(10,2),
  "estimated_parts_cost" numeric(10,2),
  "estimated_total" numeric(10,2),
  "quoted_at" timestamp with time zone,
  "quoted_by" uuid,
  "actual_hours" numeric(5,2),
  "actual_labor_cost" numeric(10,2),
  "actual_parts_cost" numeric(10,2),
  "actual_total" numeric(10,2),
  "status" text,
  "scheduled_start" timestamp with time zone,
  "scheduled_end" timestamp with time zone,
  "actual_start" timestamp with time zone,
  "actual_end" timestamp with time zone,
  "sms_conversation_id" text,
  "original_sms_body" text,
  "images" text[],
  "notes" text,
  "internal_notes" text,
  "created_at" timestamp with time zone,
  "updated_at" timestamp with time zone,
  "originator_organization_id" uuid,
  "transfer_id" uuid,
  "obligation_id" uuid,
  "org_id" uuid,
  "deposit_cents" integer,
  "currency" text,
  "estimated_days" integer,
  "actual_days" integer,
  "approved_at" timestamp with time zone,
  "started_at" timestamp with time zone,
  "completed_at" timestamp with time zone,
  "warranty_until" date,
  "satisfaction_notes" text,
  "metadata" jsonb,
  "request_observation_id" uuid REFERENCES public.vehicle_observations(id),
  "request_visibility" text
);
COMMENT ON TABLE public.work_orders IS 'Existing table note';
COMMENT ON COLUMN public.work_orders."org_id" IS 'FK to organizations(id). Digital twin alias for organization_id. The shop/org performing the work.';
COMMENT ON COLUMN public.work_orders."request_observation_id" IS 'Sign observation that created this work order (inspection request). Set only at insert; immutable.';
COMMENT ON COLUMN public.work_orders."request_visibility" IS 'Set by post_work_request only: open (requirements listed in open_requirements_read on public vehicles) or invite_only (not listed). Null for other work orders (listed as before). Immutable.';
CREATE TEMP VIEW field_text AS
  SELECT c.oid, a.attnum, col_description(c.oid, a.attnum) AS description
    FROM pg_class c JOIN pg_attribute a ON c.oid = a.attrelid
   WHERE c.relnamespace = 'public'::regnamespace AND c.relname LIKE 'work_order%'
     AND c.relkind = 'r' AND a.attnum > 0 AND NOT a.attisdropped
  UNION ALL
  SELECT c.oid, 0, obj_description(c.oid, 'pg_class') FROM pg_class c
   WHERE c.relnamespace = 'public'::regnamespace AND c.relname LIKE 'work_order%' AND c.relkind = 'r';
CREATE TEMP TABLE original AS TABLE field_text;
\ir ../migrations/20261230212517_describe_repair_authority.sql
CREATE TEMP TABLE first_pass AS TABLE field_text;
\ir ../migrations/20261230212517_describe_repair_authority.sql
DO $verify$
BEGIN
  IF (SELECT count(*) FROM (TABLE first_pass EXCEPT TABLE original) changed) <> 226 THEN
    RAISE EXCEPTION 'Expected 222 new descriptions and four corrections';
  END IF;
  IF EXISTS (TABLE first_pass EXCEPT TABLE field_text) OR EXISTS (TABLE field_text EXCEPT TABLE first_pass) THEN
    RAISE EXCEPTION 'Reapplication changed descriptions';
  END IF;
END;
$verify$;
-- Read only the catalog.
BEGIN READ ONLY;
SET LOCAL statement_timeout = '5s';
SET LOCAL search_path = pg_catalog;
DO $check$
DECLARE
  relation_id regclass;
  missing text;
BEGIN
  FOREACH relation_id IN ARRAY ARRAY[
    'public.work_order_assignments'::regclass,
    'public.work_order_completion_acceptances'::regclass,
    'public.work_order_completion_attestations'::regclass,
    'public.work_order_edit_log'::regclass,
    'public.work_order_evidence_attachments'::regclass,
    'public.work_order_evidence_images'::regclass,
    'public.work_order_labor'::regclass,
    'public.work_order_line_items'::regclass,
    'public.work_order_part_products'::regclass,
    'public.work_order_parts'::regclass,
    'public.work_order_quote_acceptances'::regclass,
    'public.work_order_quote_release_terms'::regclass,
    'public.work_order_scalar_corrections'::regclass,
    'public.work_order_status_history'::regclass,
    'public.work_order_work_starts'::regclass,
    'public.work_orders'::regclass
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
END;
$check$;
ROLLBACK;
\ir ../rollbacks/20261230212517_describe_repair_authority_down.sql
DO $verify$
BEGIN
  IF EXISTS (TABLE original EXCEPT TABLE field_text) OR EXISTS (TABLE field_text EXCEPT TABLE original) THEN
    RAISE EXCEPTION 'Rollback must restore the original descriptions';
  END IF;
END;
$verify$;
COMMENT ON COLUMN public.work_orders.request_visibility IS 'Independent correction';
\ir ../migrations/20261230212517_describe_repair_authority.sql
DO $verify$
BEGIN
  IF NOT EXISTS (SELECT FROM field_text WHERE description = 'Independent correction') THEN
    RAISE EXCEPTION 'Migration overwrote a newer correction';
  END IF;
END;
$verify$;
COMMENT ON TABLE public.work_order_assignments IS 'Newer table note';
\ir ../rollbacks/20261230212517_describe_repair_authority_down.sql
DO $verify$
BEGIN
  IF (SELECT count(*) FROM field_text WHERE description IN ('Independent correction', 'Newer table note')) <> 2 THEN
    RAISE EXCEPTION 'Independent edits must survive both directions';
  END IF;
END;
$verify$;

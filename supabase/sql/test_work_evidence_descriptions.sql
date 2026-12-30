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
-- Only the catalog fields needed by these comments are present.
-- Empty fixture parents keep these identifiers keyed during the contract.
-- This tests comment behavior only. Read pg_constraint for deployed relationships.
CREATE TABLE public.receipts (id uuid PRIMARY KEY);
CREATE TABLE public.vehicles (id uuid PRIMARY KEY);
CREATE TABLE public.vehicle_images (id uuid PRIMARY KEY);
CREATE TABLE public.vehicle_observations (id uuid PRIMARY KEY);
CREATE TABLE public.equipment (
  "id" uuid,
  "name" text,
  "category" text,
  "manufacturer" text,
  "model" text,
  "serial_number" text,
  "purchase_date" date,
  "purchase_cost" numeric(10,2),
  "est_useful_life_hours" numeric(10,1),
  "est_useful_life_years" numeric(5,1),
  "hours_used_observed" numeric(10,1),
  "hours_used_last_computed_at" timestamp with time zone,
  "current_value_computed" numeric(10,2),
  "status" text,
  "notes" text,
  "source" text,
  "created_at" timestamp with time zone,
  "updated_at" timestamp with time zone,
  "declared_by_user_id" uuid,
  "evidence" jsonb
);
COMMENT ON TABLE public.equipment IS 'Shop equipment ledger. current_value_computed depreciates from purchase_cost × (1 - hours_used_observed / est_useful_life_hours). hours_used_observed is accumulated from equipment_usage_evidence rows (photo-derived). See encyclopedia chapter 05 "How it depreciates assets".';
CREATE TABLE public.equipment_usage_evidence (
  "id" uuid,
  "equipment_id" uuid,
  "derived_from_image_id" uuid REFERENCES public.vehicle_images(id),
  "vehicle_id" uuid REFERENCES public.vehicles(id),
  "technician_id" uuid,
  "observed_at" timestamp with time zone,
  "use_context" text,
  "estimated_use_minutes" integer,
  "visible_state" text,
  "notes" text,
  "source_method" text,
  "confidence" numeric(3,2),
  "created_at" timestamp with time zone
);
COMMENT ON TABLE public.equipment_usage_evidence IS 'Per-photo equipment-visible atoms. The cascade target for "tool X is visible in photo Y → +1 use-evidence". Aggregated to update equipment.hours_used_observed.';
CREATE TABLE public.receipt_relation_rules (
  "rule_key" text,
  "relation" text,
  "establishes" boolean,
  "params" jsonb,
  "description" text
);
CREATE TABLE public.receipt_relations (
  "id" bigint,
  "receipt_id" uuid REFERENCES public.receipts(id),
  "related_receipt_id" uuid REFERENCES public.receipts(id),
  "rule_key" text,
  "basis_ref" jsonb,
  "run_id" text,
  "created_at" timestamp with time zone,
  "retired_at" timestamp with time zone
);
COMMENT ON TABLE public.receipt_relations IS 'receipt_relations_v1: receipt -> receipt edges by rule row (receipt_relation_rules). Written only by receipt_relations_fold; retired, never deleted.';
CREATE TABLE public.receipt_source_custody_rules (
  "custody_state" text,
  "rank" integer,
  "source_pattern" text,
  "unattended_readable" boolean,
  "description" text
);
CREATE TABLE public.receipt_vendor_specialties (
  "id" bigint,
  "vendor_slug" text,
  "vendor_pattern" text,
  "make" text,
  "model_pattern" text,
  "year_min" integer,
  "year_max" integer,
  "vehicle_class" text,
  "citation_url" text,
  "citation_quote" text,
  "fetched_at" date
);
CREATE TABLE public.technician_work_evidence (
  "id" uuid,
  "technician_id" uuid,
  "derived_from_image_id" uuid REFERENCES public.vehicle_images(id),
  "derived_from_observation_id" uuid REFERENCES public.vehicle_observations(id),
  "vehicle_id" uuid REFERENCES public.vehicles(id),
  "observed_at" timestamp with time zone,
  "specialty" text,
  "operation" text,
  "duration_minutes" integer,
  "tier_signal" text,
  "tools_visible" jsonb,
  "ppe_visible" jsonb,
  "notes" text,
  "source_method" text,
  "source_model" text,
  "confidence" numeric(3,2),
  "created_at" timestamp with time zone
);
COMMENT ON TABLE public.technician_work_evidence IS 'Per-photo technician work evidence: one row per photo or observation that shows a technician doing an operation, with specialty, duration and tools visible (grain: technician x source photo). Writer: SQL cascade_technician_evidence (20260523080100_technicians_table). Event time = observed_at; rows 2026-05-29 .. 2026-07-11.';
CREATE TABLE public.technicians (
  "id" uuid,
  "name" character varying(255),
  "license_number" character varying(255),
  "certification_level" character varying(255),
  "specializations" character varying(255)[],
  "shop_id" uuid,
  "hourly_rate_cents" integer,
  "experience_years" integer,
  "contact_info" jsonb,
  "active" boolean,
  "inserted_at" timestamp(0) without time zone,
  "updated_at" timestamp(0) without time zone,
  "contact_id" uuid,
  "user_id" uuid,
  "display_name" text,
  "tier_inferred" text,
  "tier_multiplier" numeric(4,2),
  "tier_evidence_count" integer,
  "tier_last_computed_at" timestamp with time zone,
  "claimed_hourly_rate" numeric(8,2),
  "inferred_hourly_rate" numeric(8,2),
  "inferred_rate_confidence" text,
  "specialties_jsonb" jsonb,
  "pace_metrics" jsonb,
  "geography_history" jsonb,
  "vehicle_makes_touched" jsonb,
  "tool_usage_summary" jsonb,
  "ppe_compliance" jsonb,
  "vehicles_touched_count" integer,
  "clients_served_count" integer,
  "certifications_jsonb" jsonb,
  "source" text,
  "rate_delta" numeric
);
COMMENT ON TABLE public.technicians IS 'Technician entity: one row per technician with certifications, specializations, shop and claimed and inferred hourly rate (grain: one technician); 3 tables key to it. Created by 20260523080100_technicians_table; read by api-v1-business-data. Contact columns are private.';
CREATE TABLE public.work_order_invoices (
  "id" uuid,
  "work_order_id" uuid,
  "version" integer,
  "issuer_user_id" uuid,
  "issuer_role" text,
  "issuer_organization_id" uuid,
  "quote_id" uuid,
  "quote_hash" text,
  "currency" text,
  "lines" jsonb,
  "total" numeric,
  "changes_from_quote" jsonb,
  "due_at" timestamp with time zone,
  "invoice_hash" text,
  "issued_at" timestamp with time zone,
  "recorded_at" timestamp with time zone
);
COMMENT ON TABLE public.work_order_invoices IS 'Existing table note';
CREATE TABLE public.work_order_payment_witnesses (
  "id" uuid,
  "work_order_id" uuid,
  "invoice_id" uuid,
  "invoice_hash" text,
  "witness_user_id" uuid,
  "witness_side" text,
  "witness_role" text,
  "amount" numeric,
  "currency" text,
  "method" text,
  "paid_at" timestamp with time zone,
  "reference" text,
  "witnessed_at" timestamp with time zone,
  "recorded_at" timestamp with time zone
);
COMMENT ON TABLE public.work_order_payment_witnesses IS 'Existing table note';
CREATE TEMP VIEW field_text AS
  SELECT c.oid, a.attnum, col_description(c.oid, a.attnum) AS description
    FROM pg_class c JOIN pg_attribute a ON c.oid = a.attrelid
   WHERE c.relnamespace = 'public'::regnamespace AND c.relname IN ('equipment', 'equipment_usage_evidence', 'receipt_relation_rules',
      'receipt_relations', 'receipt_source_custody_rules', 'receipt_vendor_specialties',
      'technician_work_evidence', 'technicians', 'work_order_invoices',
      'work_order_payment_witnesses')
     AND c.relkind = 'r' AND a.attnum > 0 AND NOT a.attisdropped
  UNION ALL
  SELECT c.oid, 0, obj_description(c.oid, 'pg_class') FROM pg_class c
   WHERE c.relnamespace = 'public'::regnamespace AND c.relname IN ('equipment', 'equipment_usage_evidence', 'receipt_relation_rules',
      'receipt_relations', 'receipt_source_custody_rules', 'receipt_vendor_specialties',
      'technician_work_evidence', 'technicians', 'work_order_invoices',
      'work_order_payment_witnesses') AND c.relkind = 'r';
CREATE TEMP TABLE original AS TABLE field_text;
\ir ../migrations/20261230231847_work_evidence_descriptions.sql
CREATE TEMP TABLE first_pass AS TABLE field_text;
\ir ../migrations/20261230231847_work_evidence_descriptions.sql
DO $verify$
BEGIN
  IF (SELECT count(*) FROM (TABLE first_pass EXCEPT TABLE original) changed) <> 150 THEN
    RAISE EXCEPTION 'Expected 145 new descriptions and five corrections';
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
    'public.equipment'::regclass,
    'public.equipment_usage_evidence'::regclass,
    'public.receipt_relation_rules'::regclass,
    'public.receipt_relations'::regclass,
    'public.receipt_source_custody_rules'::regclass,
    'public.receipt_vendor_specialties'::regclass,
    'public.technician_work_evidence'::regclass,
    'public.technicians'::regclass,
    'public.work_order_invoices'::regclass,
    'public.work_order_payment_witnesses'::regclass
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
\ir ../rollbacks/20261230231847_work_evidence_descriptions_down.sql
DO $verify$
BEGIN
  IF EXISTS (TABLE original EXCEPT TABLE field_text) OR EXISTS (TABLE field_text EXCEPT TABLE original) THEN
    RAISE EXCEPTION 'Rollback must restore the original descriptions';
  END IF;
END;
$verify$;
COMMENT ON COLUMN public.technician_work_evidence.duration_minutes IS 'Independent correction';
\ir ../migrations/20261230231847_work_evidence_descriptions.sql
DO $verify$
BEGIN
  IF NOT EXISTS (SELECT FROM field_text WHERE description = 'Independent correction') THEN
    RAISE EXCEPTION 'Migration overwrote a newer correction';
  END IF;
END;
$verify$;
COMMENT ON TABLE public.receipt_vendor_specialties IS 'Newer table note';
\ir ../rollbacks/20261230231847_work_evidence_descriptions_down.sql
DO $verify$
BEGIN
  IF (SELECT count(*) FROM field_text WHERE description IN ('Independent correction', 'Newer table note')) <> 2 THEN
    RAISE EXCEPTION 'Independent edits must survive both directions';
  END IF;
END;
$verify$;

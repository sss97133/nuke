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
-- Only the catalog fields needed by the migration and their parent keys are present.
CREATE TABLE public.vehicles (id uuid PRIMARY KEY);
CREATE TABLE public.receipts (id uuid PRIMARY KEY);
CREATE TABLE public.organization_images (id uuid PRIMARY KEY);
CREATE TABLE public.contractor_work_contributions (
  "id" uuid,
  "contractor_user_id" uuid,
  "organization_id" uuid,
  "work_description" text,
  "work_category" text,
  "work_date" date,
  "labor_hours" numeric,
  "hourly_rate" numeric,
  "total_labor_value" numeric,
  "materials_cost" numeric,
  "total_value" numeric,
  "source_image_id" uuid REFERENCES public.organization_images(id),
  "source_document_url" text,
  "extracted_from_ocr" boolean,
  "vehicle_id" uuid REFERENCES public.vehicles(id),
  "vehicle_name" text,
  "is_public" boolean,
  "show_financial_details" boolean,
  "show_on_contractor_profile" boolean,
  "verified_by_shop" boolean,
  "verified_at" timestamp with time zone,
  "confidence_score" integer,
  "metadata" jsonb,
  "created_at" timestamp with time zone,
  "updated_at" timestamp with time zone,
  "contractor_hourly_rate" numeric
);
COMMENT ON TABLE public.contractor_work_contributions IS 'Existing table note';
COMMENT ON COLUMN public.contractor_work_contributions."contractor_hourly_rate" IS 'What the contractor was actually paid per hour (e.g., €30-35)';
CREATE TABLE public.provider_record_confirmations (
  "id" uuid,
  "user_id" uuid,
  "source_kind" text,
  "source_id" uuid,
  "snapshot" jsonb,
  "snapshot_hash" text,
  "rung" text,
  "signed_at" timestamp with time zone
);
COMMENT ON TABLE public.provider_record_confirmations IS 'An account''s signed confirmation of its own legacy provider record (contractor_work_contributions, technicians) as shown. Rung self_confirmed; not skill evidence. Immutable.';
CREATE TABLE public.receipt_items (
  "id" uuid,
  "receipt_id" uuid REFERENCES public.receipts(id),
  "line_number" integer,
  "description" text,
  "part_number" text,
  "vendor_sku" text,
  "category" text,
  "quantity" numeric,
  "unit_price" numeric,
  "total_price" numeric,
  "created_at" timestamp with time zone
);
COMMENT ON TABLE public.receipt_items IS 'Line items parsed from receipt OCR (grain: receipt x line). Writer: SQL extract_parts_from_ocr; read by forensic-deal-jacket. Rows 2026-05-03 .. 2026-05-08. Amounts are private.';
CREATE TABLE public.receipt_vehicle_links (
  "id" uuid,
  "receipt_id" uuid REFERENCES public.receipts(id),
  "vehicle_id" uuid REFERENCES public.vehicles(id),
  "user_id" uuid,
  "status" text,
  "basis" text,
  "basis_ref" jsonb,
  "confidence" numeric,
  "hold_reason" text,
  "tie_kind" text,
  "type_gate" text,
  "page_date" date,
  "page_date_source" text,
  "run_id" text,
  "created_at" timestamp with time zone,
  "retired_at" timestamp with time zone
);
CREATE TEMP VIEW field_text AS
  SELECT c.oid, a.attnum, col_description(c.oid, a.attnum) AS description
    FROM pg_class c JOIN pg_attribute a ON c.oid = a.attrelid
   WHERE c.relnamespace = 'public'::regnamespace AND c.relname IN ('contractor_work_contributions','provider_record_confirmations','receipt_items','receipt_vehicle_links')
     AND c.relkind = 'r' AND a.attnum > 0 AND NOT a.attisdropped
  UNION ALL
  SELECT c.oid, 0, obj_description(c.oid, 'pg_class') FROM pg_class c
   WHERE c.relnamespace = 'public'::regnamespace AND c.relname IN ('contractor_work_contributions','provider_record_confirmations','receipt_items','receipt_vehicle_links') AND c.relkind = 'r';
CREATE TEMP TABLE original AS TABLE field_text;
\ir ../migrations/20261230220837_work_history_descriptions.sql
CREATE TEMP TABLE first_pass AS TABLE field_text;
\ir ../migrations/20261230220837_work_history_descriptions.sql
DO $verify$
BEGIN
  IF (SELECT count(*) FROM (TABLE first_pass EXCEPT TABLE original) changed) <> 64 THEN
    RAISE EXCEPTION 'Expected 61 new descriptions and three corrections';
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
    'public.contractor_work_contributions'::regclass,
    'public.provider_record_confirmations'::regclass,
    'public.receipt_items'::regclass,
    'public.receipt_vehicle_links'::regclass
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
\ir ../rollbacks/20261230220837_work_history_descriptions_down.sql
DO $verify$
BEGIN
  IF EXISTS (TABLE original EXCEPT TABLE field_text) OR EXISTS (TABLE field_text EXCEPT TABLE original) THEN
    RAISE EXCEPTION 'Rollback must restore the original descriptions';
  END IF;
END;
$verify$;
COMMENT ON COLUMN public.contractor_work_contributions.contractor_hourly_rate IS 'Independent correction';
\ir ../migrations/20261230220837_work_history_descriptions.sql
DO $verify$
BEGIN
  IF NOT EXISTS (SELECT FROM field_text WHERE description = 'Independent correction') THEN
    RAISE EXCEPTION 'Migration overwrote a newer correction';
  END IF;
END;
$verify$;
COMMENT ON TABLE public.receipt_vehicle_links IS 'Newer table note';
\ir ../rollbacks/20261230220837_work_history_descriptions_down.sql
DO $verify$
BEGIN
  IF (SELECT count(*) FROM field_text WHERE description IN ('Independent correction', 'Newer table note')) <> 2 THEN
    RAISE EXCEPTION 'Independent edits must survive both directions';
  END IF;
END;
$verify$;

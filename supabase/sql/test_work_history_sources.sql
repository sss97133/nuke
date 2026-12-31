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
CREATE TABLE public.receipts (id uuid PRIMARY KEY);
CREATE TYPE public.receipt_doc_kind AS ENUM ('parts_service', 'vehicle_transaction', 'government_fee', 'fuel', 'insurance_document', 'tax_form', 'financial_statement', 'letter_notice', 'personal_purchase', 'unknown', 'vehicle_sale', 'shipping', 'general_merchandise', 'quote');
CREATE TABLE public.organization_images (
  "id" uuid,
  "organization_id" uuid,
  "user_id" uuid,
  "image_url" text,
  "thumbnail_url" text,
  "medium_url" text,
  "large_url" text,
  "taken_at" timestamp with time zone,
  "uploaded_at" timestamp with time zone,
  "caption" text,
  "is_primary" boolean,
  "category" text,
  "exif_data" jsonb,
  "latitude" numeric(10,8),
  "longitude" numeric(11,8),
  "location_name" text,
  "timeline_event_id" uuid,
  "created_at" timestamp with time zone,
  "updated_at" timestamp with time zone,
  "ai_scanned" boolean,
  "ai_scan_date" timestamp with time zone,
  "ai_description" text,
  "ai_confidence" numeric(3,2),
  "is_sensitive" boolean,
  "sensitivity_type" text,
  "visibility_level" text,
  "blur_preview" boolean,
  "contains_financial_data" boolean,
  "ai_analysis" jsonb,
  "ai_tags" text[],
  "processed_at" timestamp with time zone,
  "queued_for_analysis" boolean,
  "analysis_attempts" integer,
  "last_analysis_attempt" timestamp with time zone
);
COMMENT ON TABLE public.organization_images IS 'Like vehicle_images: photo uploads tied to orgs with GPS for auto-tagging';
COMMENT ON COLUMN public.organization_images."is_sensitive" IS 'Marks image as containing sensitive/private information';
COMMENT ON COLUMN public.organization_images."sensitivity_type" IS 'Type of sensitive data: work_order, financial, internal_only, proprietary';
COMMENT ON COLUMN public.organization_images."visibility_level" IS 'Who can see this image: public, internal_only (org members), owner_only, contributor_only';
COMMENT ON COLUMN public.organization_images."blur_preview" IS 'Show blurred thumbnail until clicked to reveal';
COMMENT ON COLUMN public.organization_images."contains_financial_data" IS 'Quick flag for images containing pricing/invoice data';
CREATE TABLE public.receipt_document_kind_rules (
  "rule_id" text,
  "priority" integer,
  "kind" public.receipt_doc_kind,
  "pattern" text,
  "note" text,
  "created_at" timestamp with time zone,
  "amount_min" numeric,
  "amount_max" numeric
);
COMMENT ON TABLE public.receipt_document_kind_rules IS 'Ordered case-insensitive regex rules; first match by priority wins. vendor = vendor_name, doctype = extracted document_type, text = first 400 chars of OCR text (whitespace collapsed).';
CREATE TABLE public.receipt_itemisation_outcomes (
  "receipt_id" uuid REFERENCES public.receipts(id),
  "outcome" text,
  "source_key" text,
  "sibling_receipt_id" uuid REFERENCES public.receipts(id),
  "lines" integer,
  "input_md5" text,
  "run_id" text,
  "decided_at" timestamp with time zone
);
COMMENT ON TABLE public.receipt_itemisation_outcomes IS 'What receipt_itemise_retained() decided for a receipt''s current stored reading (grain: one receipt; input_md5 = md5 of raw_extraction || raw_json, so a re-read reopens it). Outcomes other than itemised are the re-read work list. Service only; counts are safe to publish, rows are not.';
CREATE TABLE public.receipt_line_sources (
  "source_key" text,
  "json_root" text,
  "json_path" text[],
  "priority" integer,
  "requires_reconcile" boolean,
  "description_keys" text[],
  "part_number_keys" text[],
  "quantity_keys" text[],
  "unit_price_keys" text[],
  "total_keys" text[],
  "category_keys" text[],
  "active" boolean,
  "note" text,
  "created_at" timestamp with time zone
);
COMMENT ON TABLE public.receipt_line_sources IS 'Existing table note';
CREATE TEMP VIEW field_text AS
  SELECT c.oid, a.attnum, col_description(c.oid, a.attnum) AS description
    FROM pg_class c JOIN pg_attribute a ON c.oid = a.attrelid
   WHERE c.relnamespace = 'public'::regnamespace AND c.relname IN ('organization_images','receipt_document_kind_rules','receipt_itemisation_outcomes','receipt_line_sources')
     AND c.relkind = 'r' AND a.attnum > 0 AND NOT a.attisdropped
  UNION ALL
  SELECT c.oid, 0, obj_description(c.oid, 'pg_class') FROM pg_class c
   WHERE c.relnamespace = 'public'::regnamespace AND c.relname IN ('organization_images','receipt_document_kind_rules','receipt_itemisation_outcomes','receipt_line_sources') AND c.relkind = 'r';
CREATE TEMP TABLE original AS TABLE field_text;
\ir ../migrations/20261230223147_work_history_sources.sql
CREATE TEMP TABLE first_pass AS TABLE field_text;
\ir ../migrations/20261230223147_work_history_sources.sql
DO $verify$
BEGIN
  IF (SELECT count(*) FROM (TABLE first_pass EXCEPT TABLE original) changed) <> 67 THEN
    RAISE EXCEPTION 'Expected 59 new descriptions and eight corrections';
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
    'public.organization_images'::regclass,
    'public.receipt_document_kind_rules'::regclass,
    'public.receipt_itemisation_outcomes'::regclass,
    'public.receipt_line_sources'::regclass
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
\ir ../rollbacks/20261230223147_work_history_sources_down.sql
DO $verify$
BEGIN
  IF EXISTS (TABLE original EXCEPT TABLE field_text) OR EXISTS (TABLE field_text EXCEPT TABLE original) THEN
    RAISE EXCEPTION 'Rollback must restore the original descriptions';
  END IF;
END;
$verify$;
COMMENT ON COLUMN public.receipt_line_sources.source_key IS 'Independent correction';
\ir ../migrations/20261230223147_work_history_sources.sql
DO $verify$
BEGIN
  IF NOT EXISTS (SELECT FROM field_text WHERE description = 'Independent correction') THEN
    RAISE EXCEPTION 'Migration overwrote a newer correction';
  END IF;
END;
$verify$;
COMMENT ON TABLE public.receipt_itemisation_outcomes IS 'Newer table note';
\ir ../rollbacks/20261230223147_work_history_sources_down.sql
DO $verify$
BEGIN
  IF (SELECT count(*) FROM field_text WHERE description IN ('Independent correction', 'Newer table note')) <> 2 THEN
    RAISE EXCEPTION 'Independent edits must survive both directions';
  END IF;
END;
$verify$;

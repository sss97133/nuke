-- PG17, empty disposable dm_refinement_* database only. Proves 20261231133300_composed_description_no_price.sql: the composed text
-- never holds a price (sold, asking, or one left in the old text), keeps identity, place and photo count, and the refresh
-- job rewrites an old template row once, keeping its original.
\set ON_ERROR_STOP on
DO $$ BEGIN IF current_database() NOT LIKE 'dm_refinement_%' THEN RAISE EXCEPTION 'disposable database only'; END IF; END $$;
CREATE TABLE public.vehicles (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), k text, year int, make text, model text, sale_status text,
  sale_price numeric, sale_date date, asking_price numeric, city text, state text, image_count int, description text, description_source text,
  description_generated_at timestamptz, provenance_metadata jsonb, owner_id uuid, user_id uuid, uploaded_by uuid, deleted_at timestamptz, merged_into_vehicle_id uuid REFERENCES public.vehicles(id));
CREATE TABLE public.financial_documents (owner_id uuid);
SET check_function_bodies = on;
\set part `sed -n '/^CREATE OR REPLACE FUNCTION public.refresh_template_descriptions/,/^\$\$;/p' supabase/migrations/20261103180000_refresh_composed_descriptions.sql`
:part
\ir ../migrations/20261231133300_composed_description_no_price.sql

INSERT INTO financial_documents VALUES ('00000000-0000-0000-0000-0000000000a1');
INSERT INTO vehicles (k, year, make, model, sale_status, sale_price, sale_date, asking_price, city, state, image_count, description, owner_id) VALUES
 ('old_template', 1960, 'Example', 'Coupe', 'sold', 577500, '2026-03-05', NULL, NULL, NULL, 100,
   '1960 Example Coupe. listed at $577,500. sourced from gooding. 100 photos on file.', '00000000-0000-0000-0000-0000000000a1'),
 ('sold', 1970, 'Example', 'Two', 'sold', 31000, '2026-06-01', NULL, 'Reno', 'NV', 1, '1970 Example Two. Sold Jun 2026 for $31,000. 1 photo on file.', NULL),
 ('asking', 1971, 'Example', 'Three', 'for_sale', NULL, NULL, 9500, NULL, NULL, 4, NULL, NULL),
 ('place_in_text', 1972, 'Example', 'Four', NULL, NULL, NULL, NULL, NULL, NULL, 0, '1972 Example Four. located in Tulsa, OK. sourced from x. 3 photos on file.', NULL);

DO $$ DECLARE a jsonb; r jsonb; BEGIN
  SELECT jsonb_object_agg(k, compose_vehicle_description(id)) INTO a FROM vehicles;
  ASSERT a = '{"old_template": "1960 Example Coupe. 100 photos on file.", "sold": "1970 Example Two. Located in Reno, NV. 1 photo on file.",
    "asking": "1971 Example Three. 4 photos on file.", "place_in_text": "1972 Example Four. Located in Tulsa, OK."}'::jsonb, a::text;
  r := refresh_template_descriptions(NULL, true, 300);
  ASSERT (r->>'rewritten')::int = 1, r::text;
  ASSERT (SELECT description = '1960 Example Coupe. 100 photos on file.' AND description_source = 'composed_from_record'
            AND provenance_metadata#>>'{description_composed,original}' LIKE '%listed at $577,500%' FROM vehicles WHERE k = 'old_template');
  ASSERT (refresh_template_descriptions(NULL, true, 300)->>'rewritten')::int = 0, 'a second run changes nothing';
END $$;
SELECT 'composed description without a price: ok';

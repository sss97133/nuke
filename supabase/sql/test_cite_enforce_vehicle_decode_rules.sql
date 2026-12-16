-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
-- Run: scripts/ci/run-db-contracts.sh test_cite_enforce_vehicle_decode_rules.sql
-- Contract for 20261216110000_cite_enforce_vehicle_decode_rules.sql: every vehicle_decode_rules row gets a provenance_kind
-- (source_document for an outside citation, repo_definition for the 7 rows citing nuke.ag/market), provenance_kind is NOT
-- NULL, a new row with an outside citation is stamped source_document, a row citing nuke.ag or with no citation is refused,
-- readers see the same rows, and the rollback removes the enforcement and restores the registry row.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 dm_refinement_* database';
  END IF;
END $$;
DO $$ DECLARE r text; BEGIN
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated', 'service_role'] LOOP
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I NOLOGIN', r); END IF;
  END LOOP;
END $$;
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
END $$;
CREATE FUNCTION pg_temp.fails(p_sql text, p_state text) RETURNS boolean LANGUAGE plpgsql AS $$ BEGIN
  EXECUTE p_sql; RETURN false;
EXCEPTION WHEN OTHERS THEN RETURN SQLSTATE = p_state; END $$;

\ir ../migrations/20261215204500_reference_citations.sql

-- vehicle_decode_rules as it stands live before gb28 (columns and citation constraints).
CREATE TABLE public.library_documents (id uuid PRIMARY KEY DEFAULT gen_random_uuid());
CREATE TABLE public.service_manual_chunks (id uuid PRIMARY KEY DEFAULT gen_random_uuid());
CREATE TABLE public.vehicle_decode_rules (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  rule_key text NOT NULL CHECK (rule_key ~ '^[a-z][a-z0-9_]*$'),
  make text, model text, code text, year_min integer, year_max integer,
  qualifiers jsonb NOT NULL DEFAULT '{}'::jsonb,
  value jsonb NOT NULL CHECK (jsonb_typeof(value) = 'object'),
  citation_url text CHECK (citation_url ~ '^https?://'),
  citation_title text, citation_locator text, cited_on date,
  created_at timestamptz NOT NULL DEFAULT now(),
  superseded_by uuid REFERENCES public.vehicle_decode_rules (id), superseded_at timestamptz,
  citation_class text NOT NULL DEFAULT 'web_reference' CHECK (citation_class IN ('web_reference', 'factory_document', 'uploaded_document')),
  citation_document_id uuid REFERENCES public.library_documents (id),
  citation_chunk_id uuid REFERENCES public.service_manual_chunks (id),
  citation_page integer,
  CONSTRAINT vehicle_decode_rules_citation_keyed CHECK (CASE citation_class WHEN 'web_reference' THEN citation_url IS NOT NULL
                             ELSE citation_document_id IS NOT NULL AND citation_chunk_id IS NOT NULL END)
);
SELECT public.register_reference_table('vehicle_decode_rules', 'enforced', 'world_fact', 'citation_class', NULL);

INSERT INTO public.vehicle_decode_rules (rule_key, make, code, year_min, year_max, value, citation_url, citation_title, source_kind) VALUES
  ('vin_engine_char', 'Lincoln', 'B', 1962, 1962, '{"displacement_ci": 406}', 'https://www.tpocr.com/lincolnvin2.html', 'TPOCR 1962', 'secondary'),
  ('vin_engine_char', 'Pontiac', 'Y', 1973, 1973, '{"displacement_ci": 455}', 'https://wwfirebirds.com/x.pdf', 'WW Firebirds', NULL),
  ('model_text_token', 'Chevrolet', 'ck', 1960, 1998, '{"slot": "x"}', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', 'Wikipedia', NULL);
INSERT INTO public.vehicle_decode_rules (rule_key, code, year_min, year_max, value, citation_url, citation_title)
SELECT 'truck_text_token', 'x' || g, 1947, 2006, '{"exclude": "x"}', 'https://nuke.ag/market', 'Nuke: wording measured on stored sold listings, 2026-12-13 (counts in the migration header)'
FROM generate_series(1, 5) g;
INSERT INTO public.vehicle_decode_rules (rule_key, code, year_min, year_max, value, citation_url, citation_title) VALUES
  ('truck_candidate', 'model_text', 1947, 2006, '{"pattern": "truck"}', 'https://nuke.ag/market', 'Nuke: wording measured on stored sold listings'),
  ('truck_candidate', 'vin', 1960, 2006, '{"pattern": "^C"}', 'https://nuke.ag/market', 'Nuke: wording measured on stored sold listings');

SELECT pg_temp.ok('before: an uncited web row is already refused by citation_keyed', pg_temp.fails($$INSERT INTO public.vehicle_decode_rules (rule_key, value) VALUES ('vin_engine_char', '{}')$$, '23514'));
SELECT pg_temp.ok('before: a nuke.ag self-citation is admitted', (SELECT count(*) = 7 FROM public.vehicle_decode_rules WHERE citation_url = 'https://nuke.ag/market'));

\ir ../migrations/20261216110000_cite_enforce_vehicle_decode_rules.sql

SELECT pg_temp.ok('outside citations are source_document', (SELECT count(*) = 3 FROM public.vehicle_decode_rules WHERE provenance_kind = 'source_document'));
SELECT pg_temp.ok('the 7 nuke.ag rows are repo_definition naming the migration', (SELECT count(*) = 7 FROM public.vehicle_decode_rules WHERE provenance_kind = 'repo_definition' AND provenance_ref LIKE 'supabase/migrations/20261213171300_gm_truck_nomenclature_decode.sql@07ed529d6%'));
SELECT pg_temp.ok('no row lacks provenance', (SELECT count(*) = 0 FROM public.vehicle_decode_rules WHERE provenance_kind IS NULL));
SELECT pg_temp.ok('citations unchanged', (SELECT count(*) = 10 AND count(citation_url) = 10 FROM public.vehicle_decode_rules));
SELECT pg_temp.ok('provenance_kind is NOT NULL', (SELECT attnotnull FROM pg_attribute WHERE attrelid = 'public.vehicle_decode_rules'::regclass AND attname = 'provenance_kind'));
SELECT pg_temp.ok('registry stays enforced with a gb28 reason', (SELECT status = 'enforced' AND reason LIKE 'enforced 2026-12-16 (gb28)%' FROM public.reference_table_registry WHERE table_name = 'vehicle_decode_rules'));
SELECT pg_temp.ok('no registry violations', NOT EXISTS (SELECT 1 FROM public.reference_table_registry_violations()));

-- writers that do not name provenance (promote, migrations) keep working when they cite an outside source
INSERT INTO public.vehicle_decode_rules (rule_key, make, code, year_min, year_max, value, citation_url, citation_title)
VALUES ('vin_engine_char', 'Ford', 'A', 1966, 1966, '{"displacement_ci": 289}', 'https://americancarclassics.com/ford/mustang/vin-decoder/', 'ACC');
SELECT pg_temp.ok('new outside-cited row stamped source_document', (SELECT provenance_kind = 'source_document' FROM public.vehicle_decode_rules WHERE make = 'Ford' AND code = 'A'));
INSERT INTO public.library_documents (id) VALUES ('11111111-1111-1111-1111-111111111111');
INSERT INTO public.service_manual_chunks (id) VALUES ('22222222-2222-2222-2222-222222222222');
INSERT INTO public.vehicle_decode_rules (rule_key, make, code, value, citation_class, citation_document_id, citation_chunk_id)
VALUES ('vin_engine_char', 'Ford', 'C', '{"displacement_ci": 289}', 'factory_document', '11111111-1111-1111-1111-111111111111', '22222222-2222-2222-2222-222222222222');
SELECT pg_temp.ok('new document-cited row stamped source_document', (SELECT provenance_kind = 'source_document' FROM public.vehicle_decode_rules WHERE make = 'Ford' AND code = 'C'));

SELECT pg_temp.ok('a new nuke.ag self-citation is refused', pg_temp.fails($$INSERT INTO public.vehicle_decode_rules (rule_key, code, value, citation_url) VALUES ('truck_text_token', 'xnew', '{}', 'https://nuke.ag/market')$$, '23514'));
SELECT pg_temp.ok('a new uncited row is refused', pg_temp.fails($$INSERT INTO public.vehicle_decode_rules (rule_key, value) VALUES ('vin_engine_char', '{}')$$, '23514'));
SELECT pg_temp.ok('repo_definition without a path@commit ref is refused', pg_temp.fails($$INSERT INTO public.vehicle_decode_rules (rule_key, code, value, citation_url, provenance_kind, provenance_ref) VALUES ('truck_text_token', 'xnew2', '{}', 'https://nuke.ag/market', 'repo_definition', 'somewhere')$$, '23514'));
SELECT pg_temp.ok('source_document on a nuke.ag citation is refused', pg_temp.fails($$INSERT INTO public.vehicle_decode_rules (rule_key, code, value, citation_url, provenance_kind) VALUES ('truck_text_token', 'xnew3', '{}', 'https://nuke.ag/market', 'source_document')$$, '23514'));
SELECT pg_temp.ok('generated/unknown provenance is refused', pg_temp.fails($$INSERT INTO public.vehicle_decode_rules (rule_key, code, value, citation_url, provenance_kind) VALUES ('truck_text_token', 'xnew4', '{}', 'https://example.org/a', 'unknown')$$, '23514'));
UPDATE public.vehicle_decode_rules SET provenance_kind = NULL WHERE make = 'Lincoln';
SELECT pg_temp.ok('cleared provenance on an outside-cited row is restamped source_document', (SELECT provenance_kind = 'source_document' FROM public.vehicle_decode_rules WHERE make = 'Lincoln'));
SELECT pg_temp.ok('clearing provenance on a nuke.ag row is refused', pg_temp.fails($$UPDATE public.vehicle_decode_rules SET provenance_kind = NULL WHERE code = 'x5'$$, '23514'));
SELECT pg_temp.ok('repointing an outside citation to nuke.ag is refused', pg_temp.fails($$UPDATE public.vehicle_decode_rules SET citation_url = 'https://www.nuke.ag/market' WHERE make = 'Lincoln'$$, '23514'));
INSERT INTO public.vehicle_decode_rules (rule_key, code, value, citation_url, provenance_kind, provenance_ref)
VALUES ('truck_text_token', 'xrepo', '{}', 'https://nuke.ag/market', 'repo_definition', 'supabase/migrations/20261213171300_gm_truck_nomenclature_decode.sql@07ed529d6');
SELECT pg_temp.ok('a nuke.ag row that names its committed repo definition is admitted', (SELECT provenance_kind = 'repo_definition' FROM public.vehicle_decode_rules WHERE code = 'xrepo'));

\ir ../rollbacks/20261216110000_cite_enforce_vehicle_decode_rules_down.sql

SELECT pg_temp.ok('rollback drops the provenance columns', NOT EXISTS (SELECT 1 FROM pg_attribute WHERE attrelid = 'public.vehicle_decode_rules'::regclass AND attname IN ('provenance_kind', 'provenance_ref') AND NOT attisdropped));
SELECT pg_temp.ok('rollback drops the trigger', NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgrelid = 'public.vehicle_decode_rules'::regclass AND tgname = 'trg_vehicle_decode_rules_provenance'));
SELECT pg_temp.ok('rollback restores the registry row', (SELECT status = 'enforced' AND citation_column = 'citation_class' AND reason IS NULL FROM public.reference_table_registry WHERE table_name = 'vehicle_decode_rules'));
SELECT pg_temp.ok('rollback keeps every row and citation', (SELECT count(*) = 13 AND count(citation_url) = 12 FROM public.vehicle_decode_rules));
SELECT 'cite enforce vehicle_decode_rules contract: ok';

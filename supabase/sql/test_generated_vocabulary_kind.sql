-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
-- Run: scripts/ci/run-db-contracts.sh test_generated_vocabulary_kind.sql
-- Contract for 20261216070000_generated_vocabulary_kind.sql: kind generated_vocabulary is enforced on
-- "cited, or generated with provenance_ref generated_by:<path>@<commit>"; unknown-writer rows block enforcement;
-- condition_aliases and question_taxonomy leave the waiting state; condition_taxonomy stays there because of its one
-- unknown row; the rollback restores the registry functions and kinds.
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
\ir ../migrations/20261216061000_vocabulary_provenance_kind.sql

-- The three tables as production has them after 20261216061100.
CREATE TABLE public.condition_taxonomy (descriptor_id serial PRIMARY KEY, canonical_key text UNIQUE, taxonomy_version text, citation text);
CREATE TABLE public.condition_aliases (alias_key text PRIMARY KEY, descriptor_id int REFERENCES public.condition_taxonomy, taxonomy_version text, citation text);
CREATE TABLE public.question_taxonomy (id text PRIMARY KEY, citation text);
SELECT public.add_vocabulary_provenance('condition_taxonomy');
SELECT public.add_vocabulary_provenance('condition_aliases');
SELECT public.add_vocabulary_provenance('question_taxonomy');
INSERT INTO public.condition_taxonomy (canonical_key, taxonomy_version, citation, provenance_kind) VALUES ('cited.one', 'v1', 'supabase/migrations/x.sql@abc1234: defined', 'repo_definition');
INSERT INTO public.condition_taxonomy (canonical_key, taxonomy_version, provenance_kind, provenance_ref) VALUES
  ('gen.one', 'v2_2026_03', 'generated', 'generated_by:scripts/expand-condition-taxonomy.py@58bebe4fa expanded'),
  ('exterior.assessed.baseline', 'v1_2026_03', 'unknown', 'unknown: absent from seed migration and every repo script');
INSERT INTO public.condition_aliases (alias_key, taxonomy_version, citation, provenance_kind) VALUES ('rust', 'v1', 'supabase/migrations/x.sql@abc1234: defined', 'repo_definition');
INSERT INTO public.condition_aliases (alias_key, taxonomy_version, provenance_kind, provenance_ref) VALUES ('gen_alias', 'v2_2026_03', 'generated', 'generated_by:scripts/expand-condition-taxonomy.py@58bebe4fa expanded');
INSERT INTO public.question_taxonomy (id, citation, provenance_kind) VALUES ('q.cited', 'scripts/question-taxonomy-discovery.mjs@5b0c340e1: defined', 'repo_definition');
INSERT INTO public.question_taxonomy (id, provenance_kind, provenance_ref) VALUES ('q.gen', 'generated', 'generated_by:scripts/question-taxonomy-discovery.mjs@5b0c340e1 LLM pipeline');
INSERT INTO public.reference_table_registry (table_name, status, kind, citation_column, grandfathered, reason) VALUES
  ('condition_taxonomy', 'debt', 'mapping', 'citation', true, 'fixture: waiting on citations, grandfathered for the contract'),
  ('condition_aliases', 'debt', 'mapping', 'citation', true, 'fixture: waiting on citations, grandfathered for the contract'),
  ('question_taxonomy', 'debt', 'mapping', 'citation', true, 'fixture: waiting on citations, grandfathered for the contract');

\ir ../migrations/20261216070000_generated_vocabulary_kind.sql

SELECT pg_temp.ok('condition_aliases is enforced as generated_vocabulary', (SELECT status = 'enforced' AND kind = 'generated_vocabulary' FROM public.reference_table_registry WHERE table_name = 'condition_aliases'));
SELECT pg_temp.ok('question_taxonomy is enforced as generated_vocabulary', (SELECT status = 'enforced' AND kind = 'generated_vocabulary' FROM public.reference_table_registry WHERE table_name = 'question_taxonomy'));
SELECT pg_temp.ok('condition_taxonomy takes the kind but stays waiting because of its unknown row', (SELECT status = 'debt' AND kind = 'generated_vocabulary' FROM public.reference_table_registry WHERE table_name = 'condition_taxonomy'));
SELECT pg_temp.ok('citation stays nullable on an enforced generated vocabulary', NOT (SELECT attnotnull FROM pg_attribute WHERE attrelid = 'public.condition_aliases'::regclass AND attname = 'citation'));
SELECT pg_temp.ok('no registry violations', NOT EXISTS (SELECT 1 FROM public.reference_table_registry_violations()));
SELECT pg_temp.ok('assay passes', public.assay_reference_table_registry() LIKE 'ok:%');

SELECT pg_temp.ok('a new generated alias with a valid ref is accepted', NOT pg_temp.fails($$INSERT INTO public.condition_aliases (alias_key, provenance_kind, provenance_ref) VALUES ('new_gen', 'generated', 'generated_by:scripts/expand-condition-taxonomy.py@58bebe4fa run')$$, '23514'));
SELECT pg_temp.ok('a new cited alias is accepted', NOT pg_temp.fails($$INSERT INTO public.condition_aliases (alias_key, citation, provenance_kind) VALUES ('new_cited', 'docs/x.md@abc1234: defined', 'repo_definition')$$, '23514'));
SELECT pg_temp.ok('a new alias with no citation and no provenance is refused', pg_temp.fails($$INSERT INTO public.condition_aliases (alias_key) VALUES ('bare')$$, '23514'));
SELECT pg_temp.ok('a new alias whose writer is unknown is refused', pg_temp.fails($$INSERT INTO public.condition_aliases (alias_key, provenance_kind, provenance_ref) VALUES ('unk', 'unknown', 'unknown: nothing in the repo records the writer')$$, '23514'));
SELECT pg_temp.ok('a generated alias whose ref lacks a commit is refused', pg_temp.fails($$INSERT INTO public.condition_aliases (alias_key, provenance_kind, provenance_ref) VALUES ('nocommit', 'generated', 'generated_by:scripts/expand-condition-taxonomy.py')$$, '23514'));
SELECT pg_temp.ok('a generated question row with a valid ref is accepted', NOT pg_temp.fails($$INSERT INTO public.question_taxonomy (id, provenance_kind, provenance_ref) VALUES ('q.new', 'generated', 'generated_by:scripts/question-taxonomy-discovery.mjs@5b0c340e1 LLM pipeline')$$, '23514'));

SELECT pg_temp.ok('condition_taxonomy cannot be enforced while its unknown row remains', pg_temp.fails($$SELECT public.register_reference_table('condition_taxonomy', 'enforced', 'generated_vocabulary', 'citation', 'try')$$, '23514'));
UPDATE public.condition_taxonomy SET provenance_kind = 'generated', provenance_ref = 'generated_by:scripts/bulk-bridge.py@3c657beeb baseline descriptor' WHERE canonical_key = 'exterior.assessed.baseline';
SELECT public.register_reference_table('condition_taxonomy', 'enforced', 'generated_vocabulary', 'citation', 'fixture: every row cited or generated');
SELECT pg_temp.ok('once that row names its generator, condition_taxonomy is enforced', (SELECT status = 'enforced' FROM public.reference_table_registry WHERE table_name = 'condition_taxonomy') AND NOT EXISTS (SELECT 1 FROM public.reference_table_registry_violations()));
ALTER TABLE public.condition_aliases DROP CONSTRAINT condition_aliases_genvoc_chk;
SELECT pg_temp.ok('a dropped generated-vocabulary CHECK is reported as a violation', EXISTS (SELECT 1 FROM public.reference_table_registry_violations() WHERE table_name = 'condition_aliases' AND problem LIKE 'generated_vocabulary:%'));
SELECT pg_temp.ok('an ordinary enforced table is still checked for NOT NULL citation', NOT EXISTS (SELECT 1 FROM public.reference_table_registry_violations() WHERE problem LIKE 'enforced:%' AND table_name IN ('condition_aliases','question_taxonomy')));

\ir ../rollbacks/20261216070000_generated_vocabulary_kind_down.sql

SELECT pg_temp.ok('rollback restores the three tables to mapping', (SELECT count(*) = 3 FROM public.reference_table_registry WHERE table_name IN ('condition_taxonomy','condition_aliases','question_taxonomy') AND kind = 'mapping'));
SELECT pg_temp.ok('rollback drops the generated-vocabulary functions', NOT EXISTS (SELECT 1 FROM pg_proc WHERE proname IN ('enforce_generated_vocabulary','generated_vocabulary_unaccounted','generated_vocabulary_check_name','generated_vocabulary_ref_pattern')));
SELECT pg_temp.ok('rollback restores the kind list', pg_get_constraintdef((SELECT oid FROM pg_constraint WHERE conname = 'reference_table_registry_kind_check')) NOT LIKE '%generated_vocabulary%');
SELECT pg_temp.ok('rollback restores the violations function', (SELECT prosrc NOT LIKE '%generated_vocabulary%' FROM pg_proc WHERE proname = 'reference_table_registry_violations'));
SELECT 'generated vocabulary kind contract: ok';

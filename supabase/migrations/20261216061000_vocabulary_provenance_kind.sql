-- Vocabulary provenance: a typed record of where each row of a Nuke-defined vocabulary came from.
-- A citation says who defined a row. Some rows have no human-authored definition: a script or a model
-- wrote them at runtime, or nobody recorded the writer. Those must not get a made-up citation, so this
-- adds provenance_kind + provenance_ref beside the citation column:
--   source_document  cited to a document (catalog, web page) the row was read from
--   repo_definition  cited to a literal definition in a repo file at a commit
--   live_migration   cited to an INSERT in a migration that was applied live but never committed
--   generated        no citation; provenance_ref = 'generated_by:<path>@<commit> ...' names the writer
--   unknown          no citation; provenance_ref says what was searched and not found
-- The CHECKs tie the two together: a cited row cannot claim generated/unknown, an uncited row must say which.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '50s';

CREATE OR REPLACE FUNCTION public.add_vocabulary_provenance(p_table text, p_citation_column text DEFAULT 'citation')
RETURNS void
LANGUAGE plpgsql
SET search_path = pg_catalog, public
AS $fn$
DECLARE
  t regclass := to_regclass(format('public.%I', p_table));
BEGIN
  IF t IS NULL THEN
    RAISE EXCEPTION 'table public.% does not exist', p_table USING ERRCODE = 'undefined_table';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_attribute WHERE attrelid = t AND attname = p_citation_column AND NOT attisdropped) THEN
    RAISE EXCEPTION 'public.% has no column %', p_table, p_citation_column USING ERRCODE = 'undefined_column';
  END IF;
  EXECUTE format('ALTER TABLE %s ADD COLUMN IF NOT EXISTS provenance_kind text, ADD COLUMN IF NOT EXISTS provenance_ref text', t);
  EXECUTE format('ALTER TABLE %s DROP CONSTRAINT IF EXISTS %I, DROP CONSTRAINT IF EXISTS %I, DROP CONSTRAINT IF EXISTS %I',
    t, p_table || '_provenance_kind_chk', p_table || '_provenance_cited_chk', p_table || '_provenance_ref_chk');
  EXECUTE format($c$ALTER TABLE %s
    ADD CONSTRAINT %I CHECK (provenance_kind IS NULL OR provenance_kind IN ('source_document','repo_definition','live_migration','generated','unknown')),
    ADD CONSTRAINT %I CHECK (provenance_kind IS NULL OR ((provenance_kind IN ('generated','unknown')) = (%I IS NULL))),
    ADD CONSTRAINT %I CHECK (
      (provenance_kind IS DISTINCT FROM 'generated' OR provenance_ref ~ '^generated_by:[^@ ]+@[0-9a-f]{7,40}( |$)')
      AND (provenance_kind IS DISTINCT FROM 'unknown' OR length(btrim(coalesce(provenance_ref, ''))) >= 20))$c$,
    t, p_table || '_provenance_kind_chk', p_table || '_provenance_cited_chk', p_citation_column, p_table || '_provenance_ref_chk');
  EXECUTE format('COMMENT ON COLUMN %s.provenance_kind IS %L', t,
    'Where this row came from: source_document | repo_definition | live_migration (cited) or generated | unknown (no citation). See add_vocabulary_provenance().');
  EXECUTE format('COMMENT ON COLUMN %s.provenance_ref IS %L', t,
    'For generated rows: generated_by:<path>@<commit> and how it ran. For unknown rows: what was searched. Optional for cited rows.');
END
$fn$;

COMMENT ON FUNCTION public.add_vocabulary_provenance(text, text) IS
  'Adds provenance_kind/provenance_ref with CHECKs to a Nuke-defined vocabulary table, so rows a script or model generated (or whose writer is unknown) say so instead of carrying an invented citation.';
REVOKE ALL ON FUNCTION public.add_vocabulary_provenance(text, text) FROM PUBLIC, anon, authenticated;

DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['condition_taxonomy','condition_aliases','subject_taxonomy','question_taxonomy','session_type_taxonomy',
    'code_validation_rules','field_decay_rules','vehicle_resolver_aliases','angle_taxonomy','angle_aliases','component_assembly_map'] LOOP
    IF to_regclass(format('public.%I', t)) IS NOT NULL THEN PERFORM public.add_vocabulary_provenance(t); END IF;
  END LOOP;
END $$;

COMMIT;

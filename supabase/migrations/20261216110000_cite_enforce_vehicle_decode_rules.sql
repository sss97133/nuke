-- gb28: Postgres enforces that every vehicle_decode_rules row is cited to something outside Nuke's own say-so.
-- Audit 2026-12-16: 3,654 rows, all citation_class 'web_reference' with an http(s) citation_url and a citation_title.
-- The registry (20261215204500) lists the table enforced on citation_class, which is a class label defaulting to
-- 'web_reference', not the citation. 7 rows (2 truck_candidate, 5 truck_text_token, from 20261213171300 #4939) cite
-- https://nuke.ag/market, "Nuke: wording measured on stored sold listings": Nuke's own measurement, not an outside
-- source. Their real source is the committed migration that defines them, so they become repo_definition rows with
-- provenance_ref <path>@<commit>. Every other row is source_document. No citation is invented or changed.
-- provenance_kind / provenance_ref reuse the vocabulary provenance vocabulary (20261216061000).
-- A BEFORE INSERT OR UPDATE trigger fills provenance for a writer that does not name it (vehicle_decode_rule_promote,
-- migrations): an outside citation -> source_document; a nuke.ag citation -> refused. The CHECK then holds for every row.
-- Reference data only: no vehicle, listing or decode output row is touched; readers do not read the new columns.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '50s';

ALTER TABLE public.vehicle_decode_rules
  ADD COLUMN IF NOT EXISTS provenance_kind text,
  ADD COLUMN IF NOT EXISTS provenance_ref text;

COMMENT ON COLUMN public.vehicle_decode_rules.provenance_kind IS
  'Where the rule came from: source_document (citation_url is an outside page or document, or citation_document_id names a library document) or repo_definition (the rule is defined in a committed repo file; provenance_ref = <path>@<commit>). Filled by trg_vehicle_decode_rules_provenance when a writer leaves it NULL.';
COMMENT ON COLUMN public.vehicle_decode_rules.provenance_ref IS
  'For repo_definition rows: <path>@<commit> of the file that defines the rule, optionally followed by a note.';

-- The 7 self-cited rows: defined by the committed migration, so repo_definition.
UPDATE public.vehicle_decode_rules
   SET provenance_kind = 'repo_definition',
       provenance_ref = 'supabase/migrations/20261213171300_gm_truck_nomenclature_decode.sql@07ed529d6 citation_url https://nuke.ag/market is Nuke''s own wording measured on stored sold listings (counts in the migration header), not an outside source'
 WHERE citation_url ~* '^https?://([^/]*\.)?nuke\.ag([:/]|$)'
   AND provenance_kind IS NULL;

UPDATE public.vehicle_decode_rules
   SET provenance_kind = 'source_document'
 WHERE provenance_kind IS NULL
   AND ((citation_class = 'web_reference' AND citation_url ~ '^https?://')
        OR (citation_class <> 'web_reference' AND citation_document_id IS NOT NULL AND citation_chunk_id IS NOT NULL));

DO $$ DECLARE n int; BEGIN
  SELECT count(*) INTO n FROM public.vehicle_decode_rules WHERE provenance_kind IS NULL;
  IF n <> 0 THEN RAISE EXCEPTION 'vehicle_decode_rules: % rows have no citation to classify', n; END IF;
  SELECT count(*) INTO n FROM public.vehicle_decode_rules WHERE provenance_kind = 'repo_definition';
  IF n <> 7 THEN RAISE EXCEPTION 'vehicle_decode_rules: expected 7 repo_definition rows, found %', n; END IF;
END $$;

CREATE OR REPLACE FUNCTION public.vehicle_decode_rules_provenance_fill() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog, public AS $f$
BEGIN
  IF NEW.provenance_kind IS NULL THEN
    IF NEW.citation_url ~* '^https?://([^/]*\.)?nuke\.ag([:/]|$)' THEN
      RAISE EXCEPTION 'vehicle_decode_rules: citation_url % is Nuke itself, not a source; cite an outside source, or name the committed repo definition (provenance_kind = repo_definition, provenance_ref = <path>@<commit>)', NEW.citation_url
        USING ERRCODE = 'check_violation';
    END IF;
    IF (NEW.citation_class = 'web_reference' AND NEW.citation_url ~ '^https?://')
       OR (NEW.citation_class <> 'web_reference' AND NEW.citation_document_id IS NOT NULL AND NEW.citation_chunk_id IS NOT NULL) THEN
      NEW.provenance_kind := 'source_document';
    ELSE
      RAISE EXCEPTION 'vehicle_decode_rules: a decode rule needs a citation (citation_url, or citation_document_id + citation_chunk_id)'
        USING ERRCODE = 'check_violation';
    END IF;
  END IF;
  RETURN NEW;
END $f$;
REVOKE ALL ON FUNCTION public.vehicle_decode_rules_provenance_fill() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_vehicle_decode_rules_provenance ON public.vehicle_decode_rules;
CREATE TRIGGER trg_vehicle_decode_rules_provenance
  BEFORE INSERT OR UPDATE OF citation_url, citation_class, citation_document_id, citation_chunk_id, provenance_kind, provenance_ref
  ON public.vehicle_decode_rules
  FOR EACH ROW EXECUTE FUNCTION public.vehicle_decode_rules_provenance_fill();

ALTER TABLE public.vehicle_decode_rules
  DROP CONSTRAINT IF EXISTS vehicle_decode_rules_provenance_kind_chk,
  DROP CONSTRAINT IF EXISTS vehicle_decode_rules_provenance_cited_chk;
ALTER TABLE public.vehicle_decode_rules
  ADD CONSTRAINT vehicle_decode_rules_provenance_kind_chk
    CHECK (provenance_kind IS NOT NULL AND provenance_kind IN ('source_document', 'repo_definition')) NOT VALID,
  ADD CONSTRAINT vehicle_decode_rules_provenance_cited_chk
    CHECK (
      (provenance_kind = 'source_document'
        AND ((citation_class = 'web_reference' AND citation_url ~ '^https?://'
              AND citation_url !~* '^https?://([^/]*\.)?nuke\.ag([:/]|$)')
          OR (citation_class <> 'web_reference' AND citation_document_id IS NOT NULL AND citation_chunk_id IS NOT NULL)))
      OR (provenance_kind = 'repo_definition'
        AND provenance_ref ~ '^(supabase|scripts|docs|yono|tools)/[^ @]+@[0-9a-f]{7,40}( |$)')
    ) NOT VALID;
ALTER TABLE public.vehicle_decode_rules VALIDATE CONSTRAINT vehicle_decode_rules_provenance_kind_chk;
ALTER TABLE public.vehicle_decode_rules VALIDATE CONSTRAINT vehicle_decode_rules_provenance_cited_chk;
ALTER TABLE public.vehicle_decode_rules ALTER COLUMN provenance_kind SET NOT NULL;

-- Registry: enforced on the citation itself is not expressible in one column (web URL or document), so the registry keeps
-- citation_class and the row-level guarantee is provenance_kind NOT NULL + the cited CHECK above.
UPDATE public.reference_table_registry
   SET status = 'enforced',
       reason = 'enforced 2026-12-16 (gb28): all 3654 rows cited; 3647 source_document (outside citation_url or library document), 7 repo_definition (truck rules citing nuke.ag/market, defined in 20261213171300@07ed529d6). provenance_kind NOT NULL + vehicle_decode_rules_provenance_cited_chk refuse an uncited or self-cited row.'
 WHERE table_name = 'vehicle_decode_rules';

DO $$ DECLARE v text; BEGIN
  SELECT string_agg(table_name || ': ' || problem, '; ') INTO v FROM public.reference_table_registry_violations();
  IF v IS NOT NULL THEN RAISE EXCEPTION 'registry violations: %', v; END IF;
END $$;

COMMIT;

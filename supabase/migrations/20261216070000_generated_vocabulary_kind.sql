-- generated_vocabulary: a registry kind for Nuke vocabularies whose rows a script or model wrote at runtime.
-- Such a row has no human-authored definition to cite, so it is enforced on its provenance instead of on citation:
-- every row must be either cited (citation non-blank) or generated with provenance_kind = 'generated' and
-- provenance_ref matching generated_by:<path>@<commit>. A row whose writer is unknown satisfies neither, so a table
-- that still has one cannot be enforced and stays where it is.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '50s';

ALTER TABLE public.reference_table_registry DROP CONSTRAINT reference_table_registry_kind_check;
ALTER TABLE public.reference_table_registry ADD CONSTRAINT reference_table_registry_kind_check
  CHECK (kind IN ('world_fact', 'policy', 'mapping', 'derived', 'operational', 'scratch', 'generated_vocabulary'));

-- The generated_by form, shared by the row CHECKs added in 20261216061000.
CREATE OR REPLACE FUNCTION public.generated_vocabulary_ref_pattern() RETURNS text
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$ SELECT '^generated_by:[^@ ]+@[0-9a-f]{7,40}( |$)'::text $$;

CREATE OR REPLACE FUNCTION public.generated_vocabulary_check_name(p_table text) RETURNS text
LANGUAGE sql STABLE SET search_path = pg_catalog, public AS $f$
  SELECT c.conname::text FROM pg_constraint c
   WHERE c.conrelid = to_regclass(format('public.%I', p_table)) AND c.contype = 'c' AND c.convalidated
     AND c.conname = left(p_table, 50) || '_genvoc_chk'
$f$;

-- Rows that are neither cited nor generated with a valid ref (unknown writer, or no provenance at all).
CREATE OR REPLACE FUNCTION public.generated_vocabulary_unaccounted(p_table text, p_column text DEFAULT 'citation') RETURNS bigint
LANGUAGE plpgsql STABLE SET search_path = pg_catalog, public AS $f$
DECLARE n bigint;
BEGIN
  EXECUTE format($q$SELECT count(*) FROM public.%I
     WHERE NOT (coalesce(length(btrim(%I)), 0) > 0)
       AND NOT (provenance_kind IS NOT DISTINCT FROM 'generated' AND coalesce(provenance_ref ~ %L, false))$q$,
    p_table, p_column, public.generated_vocabulary_ref_pattern()) INTO n;
  RETURN n;
END $f$;

CREATE OR REPLACE FUNCTION public.enforce_generated_vocabulary(p_table text, p_column text DEFAULT 'citation') RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog, public AS $f$
DECLARE
  v_rel regclass := to_regclass(format('public.%I', p_table));
  v_con text := left(p_table, 50) || '_genvoc_chk';
  n bigint;
BEGIN
  IF v_rel IS NULL THEN RAISE EXCEPTION 'reference table public.% does not exist', p_table USING ERRCODE = 'undefined_table'; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_attribute WHERE attrelid = v_rel AND attname = p_column AND NOT attisdropped) THEN
    RAISE EXCEPTION 'public.% has no column %', p_table, p_column USING ERRCODE = 'undefined_column';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_attribute WHERE attrelid = v_rel AND attname = 'provenance_kind' AND NOT attisdropped)
     OR NOT EXISTS (SELECT 1 FROM pg_attribute WHERE attrelid = v_rel AND attname = 'provenance_ref' AND NOT attisdropped) THEN
    RAISE EXCEPTION 'public.% has no provenance_kind/provenance_ref (add_vocabulary_provenance)', p_table USING ERRCODE = 'undefined_column';
  END IF;
  n := public.generated_vocabulary_unaccounted(p_table, p_column);
  IF n > 0 THEN
    RAISE EXCEPTION 'public.% has % rows that are neither cited nor generated with a valid generated_by ref', p_table, n USING ERRCODE = 'check_violation';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = v_rel AND conname = v_con) THEN
    EXECUTE format($c$ALTER TABLE %s ADD CONSTRAINT %I CHECK (
        coalesce(length(btrim(%I)), 0) > 0
        OR (provenance_kind IS NOT DISTINCT FROM 'generated' AND coalesce(provenance_ref ~ %L, false))) NOT VALID$c$,
      v_rel, v_con, p_column, public.generated_vocabulary_ref_pattern());
  END IF;
  EXECUTE format('ALTER TABLE %s VALIDATE CONSTRAINT %I', v_rel, v_con);
END $f$;

CREATE OR REPLACE FUNCTION public.register_reference_table(p_table text, p_status text, p_kind text,
  p_citation_column text DEFAULT NULL, p_reason text DEFAULT NULL, p_uncited_marker text DEFAULT NULL) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog, public AS $f$
DECLARE v_enf jsonb; v_added text[] := '{}';
BEGIN
  IF to_regclass(format('public.%I', p_table)) IS NULL THEN
    RAISE EXCEPTION 'reference table public.% does not exist', p_table USING ERRCODE = 'undefined_table';
  END IF;
  IF p_status = 'enforced' AND p_kind = 'generated_vocabulary' THEN
    IF p_citation_column IS NULL THEN RAISE EXCEPTION 'an enforced generated vocabulary needs its citation column' USING ERRCODE = 'check_violation'; END IF;
    PERFORM public.enforce_generated_vocabulary(p_table, p_citation_column);
  ELSIF p_status = 'enforced' THEN
    IF p_citation_column IS NULL THEN RAISE EXCEPTION 'an enforced reference table needs its citation column' USING ERRCODE = 'check_violation'; END IF;
    v_enf := public.enforce_reference_citation(p_table, p_citation_column);
    IF p_kind = 'world_fact' THEN v_added := public.add_citation_provenance_columns(p_table); END IF;
  END IF;
  INSERT INTO public.reference_table_registry AS r (table_name, status, kind, citation_column, uncited_marker, grandfathered, reason, added_columns, set_not_null)
  VALUES (p_table, p_status, p_kind, p_citation_column, p_uncited_marker, p_status NOT IN ('enforced', 'exempt'), p_reason, v_added, coalesce((v_enf ->> 'set_not_null')::boolean, false))
  ON CONFLICT (table_name) DO UPDATE SET status = EXCLUDED.status, kind = EXCLUDED.kind, citation_column = EXCLUDED.citation_column,
    uncited_marker = EXCLUDED.uncited_marker, grandfathered = r.grandfathered OR EXCLUDED.grandfathered, reason = EXCLUDED.reason,
    added_columns = (SELECT coalesce(array_agg(DISTINCT c), '{}') FROM unnest(r.added_columns || EXCLUDED.added_columns) c),
    set_not_null = r.set_not_null OR EXCLUDED.set_not_null;
END $f$;
COMMENT ON FUNCTION public.register_reference_table(text, text, text, text, text, text) IS
  'Rule 3. Register a reference table. enforced: makes the citation column NOT NULL + non-blank (world_fact also gets cited_on / source_kind). enforced + generated_vocabulary: citation stays nullable; every row must be cited or generated with provenance_ref generated_by:<path>@<commit>. exempt: needs a reason of 20+ chars. grandfathered status, only the migration that introduced the registry may use it.';

CREATE OR REPLACE FUNCTION public.reference_table_registry_violations()
 RETURNS TABLE(table_name text, problem text)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE g record;
BEGIN
  RETURN QUERY
  SELECT r.table_name, 'registered but the table no longer exists'::text FROM public.reference_table_registry r
   WHERE to_regclass(format('public.%I', r.table_name)) IS NULL
  UNION ALL
  SELECT r.table_name, 'enforced: citation column ' || r.citation_column || ' is missing' FROM public.reference_table_registry r
   WHERE r.status = 'enforced' AND r.kind <> 'generated_vocabulary' AND to_regclass(format('public.%I', r.table_name)) IS NOT NULL
     AND NOT EXISTS (SELECT 1 FROM pg_attribute a WHERE a.attrelid = to_regclass(format('public.%I', r.table_name)) AND a.attname = r.citation_column AND a.attnum > 0 AND NOT a.attisdropped)
  UNION ALL
  SELECT r.table_name, 'enforced: citation column ' || r.citation_column || ' is nullable' FROM public.reference_table_registry r
    JOIN pg_attribute a ON a.attrelid = to_regclass(format('public.%I', r.table_name)) AND a.attname = r.citation_column AND a.attnum > 0 AND NOT a.attisdropped
   WHERE r.status = 'enforced' AND r.kind <> 'generated_vocabulary' AND NOT a.attnotnull
  UNION ALL
  SELECT r.table_name, 'enforced: no validated CHECK (length(btrim(' || r.citation_column || ')) > 0)' FROM public.reference_table_registry r
    JOIN pg_attribute a ON a.attrelid = to_regclass(format('public.%I', r.table_name)) AND a.attname = r.citation_column AND a.attnum > 0 AND NOT a.attisdropped
   WHERE r.status = 'enforced' AND r.kind <> 'generated_vocabulary' AND public.reference_citation_check_name(r.table_name, r.citation_column) IS NULL
  UNION ALL
  SELECT r.table_name, 'world_fact: missing ' || c.col || ' column' FROM public.reference_table_registry r
    CROSS JOIN (VALUES ('cited_on', 'date'), ('source_kind', 'text')) AS c(col, ty)
   WHERE r.status = 'enforced' AND r.kind = 'world_fact' AND to_regclass(format('public.%I', r.table_name)) IS NOT NULL
     AND NOT EXISTS (SELECT 1 FROM pg_attribute a WHERE a.attrelid = to_regclass(format('public.%I', r.table_name)) AND a.attname = c.col AND a.atttypid = c.ty::regtype AND NOT a.attisdropped)
  UNION ALL
  SELECT r.table_name, 'generated_vocabulary: no validated CHECK that every row is cited or generated with a generated_by ref' FROM public.reference_table_registry r
   WHERE r.status = 'enforced' AND r.kind = 'generated_vocabulary' AND to_regclass(format('public.%I', r.table_name)) IS NOT NULL
     AND public.generated_vocabulary_check_name(r.table_name) IS NULL
  UNION ALL
  SELECT t.relname::text, 'matches the reference-table naming scope but is not in reference_table_registry (register_reference_table)'
    FROM pg_class t WHERE t.relnamespace = 'public'::regnamespace AND t.relkind IN ('r', 'p')
     AND t.relname ~ public.reference_table_scope_pattern()
     AND NOT EXISTS (SELECT 1 FROM public.reference_table_registry r WHERE r.table_name = t.relname);

  FOR g IN SELECT x.table_name AS t, x.citation_column AS c FROM public.reference_table_registry x
            WHERE x.status = 'enforced' AND x.kind = 'generated_vocabulary' AND to_regclass(format('public.%I', x.table_name)) IS NOT NULL LOOP
    IF public.generated_vocabulary_unaccounted(g.t, g.c) > 0 THEN
      table_name := g.t; problem := 'generated_vocabulary: rows that are neither cited nor generated with a valid generated_by ref';
      RETURN NEXT;
    END IF;
  END LOOP;
END $function$;

REVOKE ALL ON FUNCTION public.enforce_generated_vocabulary(text, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.generated_vocabulary_unaccounted(text, text) FROM PUBLIC, anon, authenticated;

-- Move the vocabularies with generated rows under the new kind.
SELECT public.register_reference_table('condition_aliases', 'enforced', 'generated_vocabulary', 'citation',
  'generated vocabulary: 198 cited rows; 101 uncited rows were generated by scripts/expand-condition-taxonomy.py and carry provenance_ref generated_by:scripts/expand-condition-taxonomy.py@58bebe4fa');
SELECT public.register_reference_table('question_taxonomy', 'enforced', 'generated_vocabulary', 'citation',
  'generated vocabulary: 2 cited rows; 60 uncited rows were generated by scripts/question-taxonomy-discovery.mjs and carry provenance_ref generated_by:scripts/question-taxonomy-discovery.mjs@5b0c340e1');
UPDATE public.reference_table_registry
   SET kind = 'generated_vocabulary',
       reason = 'generated vocabulary, not enforced yet: 132 uncited rows were generated by scripts/expand-condition-taxonomy.py (provenance_ref generated_by:...), but exterior.assessed.baseline (v1_2026_03) is uncited with no recorded writer; enforce once no such row remains. reference_table_citation_audit() gives the live count.'
 WHERE table_name = 'condition_taxonomy' AND status <> 'enforced' AND status <> 'exempt';

DO $$ DECLARE n int; BEGIN
  SELECT count(*) INTO n FROM public.condition_aliases WHERE provenance_kind = 'generated';
  IF n < 1 THEN RAISE EXCEPTION 'condition_aliases: no generated rows'; END IF;
  SELECT count(*) INTO n FROM public.question_taxonomy WHERE provenance_kind = 'generated';
  IF n < 1 THEN RAISE EXCEPTION 'question_taxonomy: no generated rows'; END IF;
END $$;

DO $$ DECLARE v text; BEGIN
  SELECT string_agg(table_name || ': ' || problem, '; ') INTO v FROM public.reference_table_registry_violations();
  IF v IS NOT NULL THEN RAISE EXCEPTION 'registry violations: %', v; END IF;
END $$;

COMMIT;

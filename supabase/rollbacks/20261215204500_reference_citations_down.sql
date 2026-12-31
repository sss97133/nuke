-- Rollback for 20261215204500_reference_citations.sql: removes the registry, its functions and cron job, and undoes what
-- enforcing did to the registered tables (the *_cited_chk CHECKs, NOT NULLs it added, columns it added).
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '50s';
DO $$ BEGIN
  IF to_regnamespace('cron') IS NOT NULL THEN
    PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'reference-table-registry-assay';
  END IF;
END $$;
DO $$ DECLARE r record; c text; BEGIN
  IF to_regclass('public.reference_table_registry') IS NOT NULL THEN
    FOR r IN SELECT * FROM public.reference_table_registry WHERE status = 'enforced' AND to_regclass(format('public.%I', table_name)) IS NOT NULL LOOP
      EXECUTE format('ALTER TABLE public.%I DROP CONSTRAINT IF EXISTS %I', r.table_name, left(r.table_name, 50) || '_cited_chk');
      IF r.set_not_null THEN EXECUTE format('ALTER TABLE public.%I ALTER COLUMN %I DROP NOT NULL', r.table_name, r.citation_column); END IF;
      FOREACH c IN ARRAY r.added_columns LOOP
        EXECUTE format('ALTER TABLE public.%I DROP COLUMN IF EXISTS %I', r.table_name, c);
      END LOOP;
    END LOOP;
  END IF;
END $$;
DROP FUNCTION IF EXISTS public.assay_reference_table_registry();
DROP FUNCTION IF EXISTS public.reference_table_citation_audit();
DROP FUNCTION IF EXISTS public.reference_table_registry_violations();
DROP FUNCTION IF EXISTS public.register_reference_table(text, text, text, text, text, text);
DROP FUNCTION IF EXISTS public.add_citation_provenance_columns(text);
DROP FUNCTION IF EXISTS public.enforce_reference_citation(text, text);
DROP FUNCTION IF EXISTS public.reference_citation_check_name(text, text);
DROP FUNCTION IF EXISTS public.reference_table_scope_pattern();
DROP TABLE IF EXISTS public.reference_table_registry;
COMMIT;

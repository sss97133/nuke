-- Rollback of 20261216061000_vocabulary_provenance_kind.sql and 20261216061100_vocabulary_provenance_backfill.sql.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '50s';

-- Un-enforce first (drops NOT NULL + the blank CHECK), then clear the citations the backfill wrote.
SELECT public.register_reference_table('field_decay_rules', 'debt', 'policy', 'citation', 'citation column added 2026-12-16: 33 of 33 rows are uncited because no repo INSERT or page read names them; reference_table_citation_audit() gives the live count. Enforce once it is 0.', NULL);
SELECT public.register_reference_table('session_type_taxonomy', 'debt', 'mapping', 'citation', 'citation column added 2026-12-16: 14 of 14 rows are uncited because no repo INSERT or page read names them; reference_table_citation_audit() gives the live count. Enforce once it is 0.', NULL);
SELECT public.register_reference_table('component_assembly_map', 'debt', 'mapping', 'citation', 'citation column added 2026-12-16: 20 of 23 rows are uncited because no repo INSERT or page read names them; reference_table_citation_audit() gives the live count. Enforce once it is 0.', NULL);
DO $$ DECLARE t text; c text; BEGIN
  FOREACH t IN ARRAY ARRAY['field_decay_rules','session_type_taxonomy','component_assembly_map'] LOOP
    SELECT conname INTO c FROM pg_constraint WHERE conrelid = format('public.%I', t)::regclass AND contype = 'c'
       AND pg_get_constraintdef(oid) ~ 'length\(btrim\(citation\)\)';
    IF c IS NOT NULL THEN EXECUTE format('ALTER TABLE public.%I DROP CONSTRAINT %I', t, c); END IF;
    EXECUTE format('ALTER TABLE public.%I ALTER COLUMN citation DROP NOT NULL', t);
  END LOOP;
END $$;

DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['condition_taxonomy','condition_aliases','subject_taxonomy','question_taxonomy','session_type_taxonomy','code_validation_rules','field_decay_rules','vehicle_resolver_aliases','angle_taxonomy','angle_aliases','component_assembly_map'] LOOP
    IF to_regclass(format('public.%I', t)) IS NOT NULL THEN
      EXECUTE format('ALTER TABLE public.%I DROP CONSTRAINT IF EXISTS %I, DROP CONSTRAINT IF EXISTS %I, DROP CONSTRAINT IF EXISTS %I',
        t, t || '_provenance_kind_chk', t || '_provenance_cited_chk', t || '_provenance_ref_chk');
    END IF;
  END LOOP;
END $$;

UPDATE public.field_decay_rules SET citation = NULL WHERE provenance_kind = 'live_migration';
UPDATE public.session_type_taxonomy SET citation = NULL WHERE provenance_kind = 'live_migration';
UPDATE public.vehicle_resolver_aliases SET citation = NULL WHERE provenance_kind = 'live_migration';
UPDATE public.condition_taxonomy SET citation = NULL WHERE provenance_kind = 'live_migration' OR citation LIKE 'yono/condition_spectrometer.py@aa829b92b:%';
UPDATE public.condition_aliases SET citation = NULL WHERE provenance_kind = 'live_migration' OR citation LIKE 'yono/condition_spectrometer.py@aa829b92b:%';
UPDATE public.component_assembly_map SET citation = NULL WHERE provenance_kind = 'source_document';

CREATE OR REPLACE FUNCTION public.project_reference_assembly(p_observation_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'extensions'
AS $function$
DECLARE o public.vehicle_observations%ROWTYPE; d public.reference_documents%ROWTYPE; e jsonb; a jsonb; h text; row_id uuid; actual_id uuid;
BEGIN
 IF auth.role() IS DISTINCT FROM 'service_role' THEN RAISE EXCEPTION 'Service role required' USING ERRCODE='42501'; END IF;
 SELECT * INTO o FROM public.vehicle_observations WHERE id=p_observation_id;
 SELECT * INTO d FROM public.reference_documents WHERE id=o.citation_document_id;
 IF d.id IS NULL THEN RAISE EXCEPTION 'Reference observation unavailable'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('reference-assembly:'||p_observation_id::text,0));
 PERFORM 1 FROM storage.buckets WHERE id='reference-docs' FOR SHARE;
 PERFORM 1 FROM storage.objects WHERE bucket_id='reference-docs' AND 'reference-docs/'||name=d.file_path FOR SHARE;
 PERFORM 1 FROM public.reference_documents WHERE id=d.id FOR SHARE;
 PERFORM 1 FROM public.vehicle_observations WHERE id=p_observation_id FOR SHARE;
 e:=public.reference_assembly_evidence(p_observation_id);
 IF e IS NULL OR e#>>'{source,document_id}' IS DISTINCT FROM d.id::text THEN RAISE EXCEPTION 'Reference source changed or unqualified'; END IF;
 a:=e->'assembly'; h:=encode(extensions.digest(a::text,'sha256'),'hex');
 SELECT id INTO row_id FROM public.component_assembly_map WHERE source_observation_id=p_observation_id
  AND reference_document_id=d.id AND source_payload_sha256=h;
 IF FOUND THEN
  IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(public.get_all_assemblies_for_vehicle((a#>>'{application,year_start}')::int,a#>>'{application,model}')) x
   WHERE x->>'assembly_id'=row_id::text) THEN RAISE EXCEPTION 'Projected assembly no longer agrees with its source'; END IF;
  RETURN jsonb_build_object('success',true,'assembly_id',row_id,'observation_id',p_observation_id,'document_id',d.id,'duplicate',true);
 END IF;
 INSERT INTO public.component_assembly_map(assembly_name,assembly_category,assembly_description,sub_components,catalog_part_map,
  application_years,application_models,source_observation_id,reference_document_id,source_payload_sha256)
 VALUES(a->>'name',a->>'category',a->>'description',(SELECT jsonb_agg(p->>'key') FROM jsonb_array_elements(a->'positions') p),
  (SELECT jsonb_object_agg(p->>'key',p) FROM jsonb_array_elements(a->'positions') p),
  (a#>>'{application,year_start}')||'-'||(a#>>'{application,year_end}'),ARRAY[a#>>'{application,model}'],p_observation_id,d.id,h)
 RETURNING id INTO row_id;
 RETURN jsonb_build_object('success',true,'assembly_id',row_id,'observation_id',p_observation_id,'document_id',d.id,'duplicate',false);
END $function$;

DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['condition_taxonomy','condition_aliases','subject_taxonomy','question_taxonomy','session_type_taxonomy','code_validation_rules','field_decay_rules','vehicle_resolver_aliases','angle_taxonomy','angle_aliases','component_assembly_map'] LOOP
    IF to_regclass(format('public.%I', t)) IS NOT NULL THEN
      EXECUTE format('ALTER TABLE public.%I DROP COLUMN IF EXISTS provenance_kind, DROP COLUMN IF EXISTS provenance_ref', t);
    END IF;
  END LOOP;
END $$;
DROP FUNCTION IF EXISTS public.add_vocabulary_provenance(text, text);

UPDATE public.reference_table_registry SET reason = 'citation column added 2026-12-16: 60 of 62 rows are uncited because no repo INSERT or page read names them; reference_table_citation_audit() gives the live count. Enforce once it is 0.' WHERE table_name = 'question_taxonomy';
UPDATE public.reference_table_registry SET reason = 'citation column added 2026-12-16: 106 of 106 rows are uncited because no repo INSERT or page read names them; reference_table_citation_audit() gives the live count. Enforce once it is 0.' WHERE table_name = 'subject_taxonomy';
UPDATE public.reference_table_registry SET reason = 'citation column added 2026-12-16: 59 of 59 rows are uncited because no repo INSERT or page read names them; reference_table_citation_audit() gives the live count. Enforce once it is 0.' WHERE table_name = 'vehicle_resolver_aliases';
UPDATE public.reference_table_registry SET reason = 'citation column added 2026-12-16: 19 of 26 rows are uncited because no repo INSERT or page read names them; reference_table_citation_audit() gives the live count. Enforce once it is 0.' WHERE table_name = 'angle_aliases';
UPDATE public.reference_table_registry SET reason = 'citation column added 2026-12-16: 9 of 27 rows are uncited because no repo INSERT or page read names them; reference_table_citation_audit() gives the live count. Enforce once it is 0.' WHERE table_name = 'angle_taxonomy';
UPDATE public.reference_table_registry SET reason = 'citation column added 2026-12-16: 132 of 299 rows are uncited because no repo INSERT or page read names them; reference_table_citation_audit() gives the live count. Enforce once it is 0.' WHERE table_name = 'condition_aliases';
UPDATE public.reference_table_registry SET reason = 'citation column added 2026-12-16: 202 of 218 rows are uncited because no repo INSERT or page read names them; reference_table_citation_audit() gives the live count. Enforce once it is 0.' WHERE table_name = 'condition_taxonomy';
UPDATE public.reference_table_registry SET reason = 'citation column added 2026-12-16: 63 of 63 rows are uncited because no repo INSERT or page read names them; reference_table_citation_audit() gives the live count. Enforce once it is 0.' WHERE table_name = 'code_validation_rules';
COMMIT;

-- Provenance backfill for the Nuke-defined vocabularies (uses add_vocabulary_provenance from 20261216061000).
-- Each uncited row is traced to its writer:
--   * rows whose literal tuple is in a migration applied live but never committed get a live_migration citation;
--     the match is checked here against supabase_migrations.schema_migrations, whitespace-insensitive.
--   * rows that are literal in a repo file get a repo_definition citation (path@commit).
--   * component_assembly_map rows projected from a reference document get that document as their citation,
--     and project_reference_assembly now writes it for new rows.
--   * rows a script or model generated keep citation NULL with provenance_kind 'generated' and generated_by:<path>@<commit>.
--   * rows whose writer is not recorded anywhere keep citation NULL with provenance_kind 'unknown'.
-- field_decay_rules, session_type_taxonomy and component_assembly_map end with every row cited and are enforced.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '50s';

-- 1. Rows from migrations applied live (verified tuple by tuple).
UPDATE public.field_decay_rules f
   SET citation = 'live_migration:20261021205611_trust_slice1: row literal in its INSERT INTO field_decay_rules (applied live, never committed to the repo)',
       provenance_kind = 'live_migration', provenance_ref = 'supabase_migrations.schema_migrations version 20261021205611'
 WHERE f.citation IS NULL
   AND strpos((SELECT regexp_replace(array_to_string(statements, ' '), '\s+', '', 'g') FROM supabase_migrations.schema_migrations WHERE version = '20261021205611'), regexp_replace(format('(%L,%L,', f.field_name, f.family), '\s+', '', 'g')) > 0;

UPDATE public.session_type_taxonomy s
   SET citation = 'live_migration:20260313210607_image_sessions_and_descriptions: row literal in its INSERT INTO session_type_taxonomy (applied live, never committed to the repo)',
       provenance_kind = 'live_migration', provenance_ref = 'supabase_migrations.schema_migrations version 20260313210607'
 WHERE s.citation IS NULL
   AND strpos((SELECT regexp_replace(array_to_string(statements, ' '), '\s+', '', 'g') FROM supabase_migrations.schema_migrations WHERE version = '20260313210607'), regexp_replace(format('(%L,%L,', s.canonical_key, s.display_label), '\s+', '', 'g')) > 0;

UPDATE public.vehicle_resolver_aliases v
   SET citation = 'live_migration:20260328030410_create_contact_vehicle_resolver: row literal in its INSERT INTO vehicle_resolver_aliases (applied live, never committed to the repo)',
       provenance_kind = 'live_migration', provenance_ref = 'supabase_migrations.schema_migrations version 20260328030410'
 WHERE v.citation IS NULL
   AND strpos((SELECT regexp_replace(array_to_string(statements, ' '), '\s+', '', 'g') FROM supabase_migrations.schema_migrations WHERE version = '20260328030410'), regexp_replace(format('(%L,%L,%L,%L)', v.vehicle_id::text, v.alias, v.alias_type, v.source), '\s+', '', 'g')) > 0;

UPDATE public.condition_taxonomy c
   SET citation = 'live_migration:20260309050032_seed_condition_taxonomy: row literal in its INSERT INTO condition_taxonomy (applied live, never committed to the repo)',
       provenance_kind = 'live_migration', provenance_ref = 'supabase_migrations.schema_migrations version 20260309050032'
 WHERE c.citation IS NULL AND c.taxonomy_version = 'v1_2026_03'
   AND strpos((SELECT regexp_replace(array_to_string(statements, ' '), '\s+', '', 'g') FROM supabase_migrations.schema_migrations WHERE version = '20260309050032'), regexp_replace(format('(%L,%L,', c.canonical_key, c.domain), '\s+', '', 'g')) > 0;

UPDATE public.condition_aliases a
   SET citation = 'live_migration:20260309050032_seed_condition_taxonomy: row literal in its INSERT INTO condition_aliases (applied live, never committed to the repo)',
       provenance_kind = 'live_migration', provenance_ref = 'supabase_migrations.schema_migrations version 20260309050032'
  FROM public.condition_taxonomy t
 WHERE t.descriptor_id = a.descriptor_id AND a.citation IS NULL AND a.taxonomy_version = 'v1_2026_03'
   AND strpos((SELECT regexp_replace(array_to_string(statements, ' '), '\s+', '', 'g') FROM supabase_migrations.schema_migrations WHERE version = '20260309050032'),
              format('(%L,(SELECTdescriptor_idFROMcondition_taxonomyWHEREcanonical_key=%L),', a.alias_key, t.canonical_key)) > 0;

-- 2. Rows literal in yono/condition_spectrometer.py at its first commit (damage_mapping_rules / mod_mapping_rules:
--    flag -> canonical_key). Its phase-5 run wrote them as v_auto_20260308_2249 before the file was committed.
UPDATE public.condition_taxonomy c
   SET citation = 'yono/condition_spectrometer.py@aa829b92b: ' || c.canonical_key || ' is a literal target key in its flag mapping rules (phase 5 wrote the row as taxonomy_version ' || c.taxonomy_version || ')',
       provenance_kind = 'repo_definition'
 WHERE c.citation IS NULL AND c.canonical_key IN ('structural.fire.evidence', 'structural.flood.evidence', 'structural.frame.damage', 'exterior.body.hail_damage', 'exterior.paint.blistering', 'interior.upholstery.tear', 'exterior.metal.surface_oxidation', 'exterior.trim.absent', 'interior.comfort.ac_added', 'exterior.bed.liner', 'mechanical.engine.camshaft_modified', 'mechanical.brakes.disc_conversion', 'interior.electronics.gauges_aftermarket', 'mechanical.exhaust.headers_aftermarket', 'mechanical.engine.intake_modified', 'exterior.accessories.light_bar', 'mechanical.transmission.overdrive_added', 'mechanical.steering.power_added', 'interior.electronics.stereo_aftermarket', 'mechanical.engine.forced_induction', 'exterior.accessories.tonneau_cover', 'exterior.accessories.winch');

UPDATE public.condition_aliases a
   SET citation = 'yono/condition_spectrometer.py@aa829b92b: its flag mapping rules map "' || a.alias_key || '" to ' || t.canonical_key || ' (written as taxonomy_version ' || a.taxonomy_version || ')',
       provenance_kind = 'repo_definition'
  FROM public.condition_taxonomy t, (VALUES ('carpet_stain', 'interior.carpet.staining'), ('chrome_pit', 'exterior.chrome.pitting'), ('clear_coat_peel', 'exterior.paint.delamination'), ('dash_crack', 'interior.dashboard.cracking'), ('deep_rust', 'exterior.metal.perforation'), ('fire_damage', 'structural.fire.evidence'), ('flood_damage', 'structural.flood.evidence'), ('frame_damage', 'structural.frame.damage'), ('headliner_sag', 'interior.headliner.sagging'), ('paint_bubble', 'exterior.paint.blistering'), ('trim_missing', 'exterior.trim.absent'), ('water_damage', 'exterior.surface.water_damage'), ('air_conditioning', 'interior.comfort.ac_added'), ('bed_liner', 'exterior.bed.liner'), ('cam', 'mechanical.engine.camshaft_modified'), ('disc_brakes', 'mechanical.brakes.disc_conversion'), ('gauges', 'interior.electronics.gauges_aftermarket'), ('headers', 'mechanical.exhaust.headers_aftermarket'), ('intake', 'mechanical.engine.intake_modified'), ('overdrive', 'mechanical.transmission.overdrive_added'), ('power_steering', 'mechanical.steering.power_added'), ('stereo', 'interior.electronics.stereo_aftermarket'), ('supercharger', 'mechanical.engine.forced_induction'), ('tonneau', 'exterior.accessories.tonneau_cover'), ('turbo', 'mechanical.engine.forced_induction')) m(alias_key, canonical_key)
 WHERE t.descriptor_id = a.descriptor_id AND a.citation IS NULL AND m.alias_key = a.alias_key AND m.canonical_key = t.canonical_key;

-- 3. Reference-document projections: the document the assembly was read from is the citation.
UPDATE public.component_assembly_map c
   SET citation = 'reference_documents:' || d.slug || ' "' || d.title || '" ' || coalesce(d.source_url, d.file_path)
                  || ' sha256:' || coalesce(d.file_hash, 'none') || ': projected by project_reference_assembly from observation ' || c.source_observation_id,
       provenance_kind = 'source_document', provenance_ref = 'reference_documents.id ' || d.id
  FROM public.reference_documents d
 WHERE d.id = c.reference_document_id AND c.citation IS NULL AND c.source_observation_id IS NOT NULL;

-- 4. Generated rows: no citation, the writer is named.
UPDATE public.condition_taxonomy SET provenance_kind = 'generated',
       provenance_ref = 'generated_by:scripts/expand-condition-taxonomy.py@58bebe4fa expanded from condition_knowledge as taxonomy_version v2_2026_03'
 WHERE citation IS NULL AND taxonomy_version = 'v2_2026_03';
UPDATE public.condition_aliases SET provenance_kind = 'generated',
       provenance_ref = 'generated_by:scripts/expand-condition-taxonomy.py@58bebe4fa expanded from condition_knowledge as taxonomy_version v2_2026_03'
 WHERE citation IS NULL AND taxonomy_version = 'v2_2026_03';
UPDATE public.question_taxonomy SET provenance_kind = 'generated',
       provenance_ref = 'generated_by:scripts/question-taxonomy-discovery.mjs@5b0c340e1 LLM pipeline (Gemini Flash discovery, Sonnet consolidation) over auction comment questions, upserted 2026-03-29'
 WHERE citation IS NULL;

-- 5. Writer not recorded in any migration (repo or live), script, or doc.
UPDATE public.condition_taxonomy SET provenance_kind = 'unknown',
       provenance_ref = 'unknown: taxonomy_version ' || taxonomy_version || ' row absent from seed migration 20260309050032 and from every repo script'
 WHERE citation IS NULL AND provenance_kind IS NULL;
UPDATE public.condition_aliases SET provenance_kind = 'unknown',
       provenance_ref = 'unknown: taxonomy_version ' || taxonomy_version || ' row absent from seed migration 20260309050032 and from every repo script'
 WHERE citation IS NULL AND provenance_kind IS NULL;
UPDATE public.vehicle_resolver_aliases v SET provenance_kind = 'unknown',
       provenance_ref = 'unknown: alias, alias_type and source are in live migration 20260328030410, but for another vehicle_id; a write that is not recorded moved it to this vehicle'
 WHERE v.citation IS NULL
   AND strpos((SELECT regexp_replace(array_to_string(statements, ' '), '\s+', '', 'g') FROM supabase_migrations.schema_migrations WHERE version = '20260328030410'), regexp_replace(format('%L,%L,%L)', v.alias, v.alias_type, v.source), '\s+', '', 'g')) > 0;
UPDATE public.vehicle_resolver_aliases SET provenance_kind = 'unknown',
       provenance_ref = 'unknown: written ' || to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD') || ' (source ' || coalesce(source, 'null') || ') by code that is not in the repo or any migration'
 WHERE citation IS NULL AND provenance_kind IS NULL;
UPDATE public.subject_taxonomy SET provenance_kind = 'unknown',
       provenance_ref = 'unknown: bulk insert ' || to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD') || '; no repo or live migration, script, or doc defines it'
 WHERE citation IS NULL;
UPDATE public.code_validation_rules SET provenance_kind = 'unknown',
       provenance_ref = 'unknown: inserted ' || to_char(created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD') || '; scripts/validate-extractions.mjs only reads it, no writer in the repo or any migration'
 WHERE citation IS NULL;
UPDATE public.angle_taxonomy SET provenance_kind = 'unknown',
       provenance_ref = 'unknown: bulk insert 2025-12-16 with no migration or writer; docs/features/IMAGE_ANGLE_TAXONOMY.md lists labels only'
 WHERE citation IS NULL;
UPDATE public.angle_aliases SET provenance_kind = 'unknown',
       provenance_ref = 'unknown: bulk insert 2025-12-16 with no migration or writer; docs/features/IMAGE_ANGLE_TAXONOMY.md does not map aliases'
 WHERE citation IS NULL;

-- 6. Rows already cited: type them from the citation form.
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['condition_taxonomy','condition_aliases','subject_taxonomy','question_taxonomy','session_type_taxonomy',
    'code_validation_rules','field_decay_rules','vehicle_resolver_aliases','angle_taxonomy','angle_aliases','component_assembly_map'] LOOP
    EXECUTE format($u$UPDATE public.%I SET provenance_kind = CASE
        WHEN citation ~ '^(supabase|scripts|yono|docs|src|tools)/[^ ]+@[0-9a-f]{7,40}' THEN 'repo_definition'
        WHEN citation ~ '^live_migration:' THEN 'live_migration'
        WHEN citation ~ '^(reference_documents:|https?://)' THEN 'source_document' END
      WHERE citation IS NOT NULL AND provenance_kind IS NULL$u$, t);
  END LOOP;
END $$;

-- 7. New projections carry their document citation.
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
  application_years,application_models,source_observation_id,reference_document_id,source_payload_sha256,citation,provenance_kind,provenance_ref)
 VALUES(a->>'name',a->>'category',a->>'description',(SELECT jsonb_agg(p->>'key') FROM jsonb_array_elements(a->'positions') p),
  (SELECT jsonb_object_agg(p->>'key',p) FROM jsonb_array_elements(a->'positions') p),
  (a#>>'{application,year_start}')||'-'||(a#>>'{application,year_end}'),ARRAY[a#>>'{application,model}'],p_observation_id,d.id,h,
  'reference_documents:'||d.slug||' "'||d.title||'" '||coalesce(d.source_url,d.file_path)||' sha256:'||coalesce(d.file_hash,'none')
   ||': projected by project_reference_assembly from observation '||p_observation_id,
  'source_document','reference_documents.id '||d.id)
 RETURNING id INTO row_id;
 RETURN jsonb_build_object('success',true,'assembly_id',row_id,'observation_id',p_observation_id,'document_id',d.id,'duplicate',false);
END $function$;

-- 8. Expected outcome, then enforce the tables that are fully cited.
DO $$
DECLARE n int;
BEGIN
  SELECT count(*) INTO n FROM public.field_decay_rules WHERE citation IS NULL;      IF n <> 0 THEN RAISE EXCEPTION 'field_decay_rules: % uncited', n; END IF;
  SELECT count(*) INTO n FROM public.session_type_taxonomy WHERE citation IS NULL;  IF n <> 0 THEN RAISE EXCEPTION 'session_type_taxonomy: % uncited', n; END IF;
  SELECT count(*) INTO n FROM public.component_assembly_map WHERE citation IS NULL; IF n <> 0 THEN RAISE EXCEPTION 'component_assembly_map: % uncited', n; END IF;
  SELECT count(*) INTO n FROM public.vehicle_resolver_aliases WHERE provenance_kind = 'live_migration'; IF n < 32 THEN RAISE EXCEPTION 'vehicle_resolver_aliases: only % live rows matched', n; END IF;
  SELECT count(*) INTO n FROM public.condition_taxonomy WHERE provenance_kind = 'live_migration'; IF n < 47 THEN RAISE EXCEPTION 'condition_taxonomy: only % seed rows matched', n; END IF;
  SELECT count(*) INTO n FROM public.condition_aliases WHERE provenance_kind = 'live_migration'; IF n < 6 THEN RAISE EXCEPTION 'condition_aliases: only % seed rows matched', n; END IF;
END $$;

SELECT public.register_reference_table('field_decay_rules', 'enforced', 'policy', 'citation',
  'every row cited to live migration 20261021205611_trust_slice1, tuple-matched against schema_migrations', NULL);
SELECT public.register_reference_table('session_type_taxonomy', 'enforced', 'mapping', 'citation',
  'every row cited to live migration 20260313210607_image_sessions_and_descriptions, tuple-matched against schema_migrations', NULL);
SELECT public.register_reference_table('component_assembly_map', 'enforced', 'mapping', 'citation',
  'repo seed rows cite their migration; projected rows cite their reference document, and project_reference_assembly writes it', NULL);

-- 9. The tables still waiting on citations say why, per provenance kind.
DO $$
DECLARE r record; n int; m int; g int; u int;
BEGIN
  FOR r IN SELECT table_name FROM public.reference_table_registry
            WHERE table_name IN ('condition_taxonomy','condition_aliases','subject_taxonomy','question_taxonomy',
                                 'code_validation_rules','vehicle_resolver_aliases','angle_taxonomy','angle_aliases')
              AND status NOT IN ('enforced','exempt') LOOP
    EXECUTE format('SELECT count(*) FILTER (WHERE citation IS NULL), count(*), count(*) FILTER (WHERE provenance_kind = ''generated''), count(*) FILTER (WHERE provenance_kind = ''unknown'') FROM public.%I', r.table_name)
      INTO n, m, g, u;
    UPDATE public.reference_table_registry SET reason = format(
      'citation column added 2026-12-16: %s of %s rows are uncited: %s generated by a script or model (provenance_ref names it), %s with no recorded writer; reference_table_citation_audit() gives the live count. Enforce once it is 0.',
      n, m, g, u)
     WHERE table_name = r.table_name;
  END LOOP;
END $$;

DO $$ DECLARE v text; BEGIN
  SELECT string_agg(table_name || ': ' || problem, '; ') INTO v FROM public.reference_table_registry_violations();
  IF v IS NOT NULL THEN RAISE EXCEPTION 'registry violations: %', v; END IF;
END $$;

COMMIT;

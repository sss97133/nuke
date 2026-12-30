-- Stack registry: S62 version 4. The roles a person held are read where the person's roles are.
--
-- Defect: versions 1 to 3 read "roles held, with dates" from person_organization_roles. That table names other companies' staff
-- (11 rows, none with a date, none about an account holder: read 2026-12-30), so the need read as met. A person's own roles are in
-- organization_contributors, and until 20261230083500 their dates were the day each row was typed.
-- Fix: version 4 measures organization_contributors.start_date (met at 90% filled). It reads 2 of 10, which is the truth.
-- Contract: supabase/sql/test_stack_registry.sql applies this file last. Append-only: a mistake is corrected by version 5. Idempotent.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

INSERT INTO public.stacks
  (stack_id, version, name, question, family, path, external_dimensions, who_cares, scoring, status,
   thesis_vein_id, thesis_vein_version, source, supersedes_version, registered_by)
SELECT s.stack_id, 4, s.name, s.question, s.family, s.path, s.external_dimensions, s.who_cares, s.scoring, s.status,
       s.thesis_vein_id, s.thesis_vein_version,
       'Migration 20261230084000: reads the roles a person held from organization_contributors. Version 3 source: ' || s.source,
       3, 'claude-code (Opus 5.6), for the owner'
  FROM public.stacks s WHERE s.stack_id = 'S62' AND s.version = 3
ON CONFLICT (stack_id, version) DO NOTHING;

INSERT INTO public.stack_needs (stack_id, version, layer, kind, object, denominator, fresh_within, note)
SELECT n.stack_id, 4, n.layer, n.kind, n.object, n.denominator, n.fresh_within, n.note
  FROM public.stack_needs n WHERE n.stack_id = 'S62' AND n.version = 3 AND n.object <> 'person_organization_roles'
UNION ALL
SELECT 'S62', 4, 'dimension', 'column', 'organization_contributors.start_date', NULL, NULL,
       'roles held, with the date each began as the person said it. The first photographed day at the place is on the career map: show it beside the question, do not write it here'
 WHERE EXISTS (SELECT 1 FROM public.stacks s WHERE s.stack_id = 'S62' AND s.version = 4)
ON CONFLICT (stack_id, version, layer, object) DO NOTHING;
COMMIT;

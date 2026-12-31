-- Undo 20261231215500_rocker_floor_pillar_places.sql. Claims that name these places keep their key; the registry then no
-- longer knows it, as before. The state is retired, not deleted, because claims can stand on it.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
DROP FUNCTION IF EXISTS public.map_resolve_key(text, text);
DROP TABLE IF EXISTS public.subject_taxonomy_aliases;
DROP FUNCTION IF EXISTS public.map_label_norm(text);
DELETE FROM public.reference_table_registry WHERE table_name = 'subject_taxonomy_aliases';
DELETE FROM public.pipeline_registry WHERE table_name = 'subject_taxonomy_aliases';
DELETE FROM public.subject_taxonomy
WHERE subject_key IN ('exterior.rocker', 'interior.floor', 'interior.cargo.floor', 'exterior.pillar.front');
UPDATE public.condition_taxonomy SET deprecated_at = now()
WHERE canonical_key = 'exterior.body.panel_replaced' AND deprecated_at IS NULL;
COMMIT;

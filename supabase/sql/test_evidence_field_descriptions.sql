-- Run after 20261230183147_describe_evidence_fields.sql. Read only the catalog.
-- A future field in one of these paths needs an explanation alongside its writer.
BEGIN READ ONLY;
SET LOCAL statement_timeout = '5s';
SET LOCAL search_path = pg_catalog;
DO $check$
DECLARE
  relation_id regclass;
  missing text;
BEGIN
  FOREACH relation_id IN ARRAY ARRAY[
    'private.card_production_scope_reviews'::regclass,
    'public.actor_capabilities'::regclass,
    'public.actor_capability_basis'::regclass,
    'public.agent_configs'::regclass,
    'public.agent_messages'::regclass,
    'public.agent_registrations'::regclass,
    'public.agent_registry'::regclass,
    'public.agent_rule_evaluations'::regclass,
    'public.agent_tasks'::regclass,
    'public.agent_vehicle_fact_folds'::regclass,
    'public.agent_vehicle_facts'::regclass,
    'public.agent_work_surface_syncs'::regclass,
    'public.agent_work_surfaces'::regclass,
    'public.capability_evidence_map'::regclass,
    'public.card_production_rarity_scale'::regclass,
    'public.library_career_map_builds'::regclass,
    'public.library_inventory_census'::regclass,
    'public.library_place_cells'::regclass,
    'public.library_place_names'::regclass,
    'public.organization_contributors'::regclass,
    'public.vehicle_production_data'::regclass,
    'public.work_session_capture_sources'::regclass,
    'public.work_session_parts'::regclass
  ] LOOP
    IF nullif(btrim(obj_description(relation_id, 'pg_class')), '') IS NULL THEN
      RAISE EXCEPTION 'Missing table description for %', relation_id;
    END IF;
    SELECT string_agg(attname, ', ' ORDER BY attnum) INTO missing
      FROM pg_attribute
     WHERE attrelid = relation_id AND attnum > 0 AND NOT attisdropped
       AND nullif(btrim(col_description(relation_id, attnum)), '') IS NULL;
    IF missing IS NOT NULL THEN
      RAISE EXCEPTION 'Missing descriptions on % for %', relation_id, missing;
    END IF;
  END LOOP;
END;
$check$;
ROLLBACK;

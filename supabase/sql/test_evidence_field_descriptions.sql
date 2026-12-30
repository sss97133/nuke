-- Run after 20261230183147_describe_evidence_fields.sql. Check the catalog and its daily count definition.
-- A future field in one of these paths needs an explanation alongside its writer.
BEGIN READ ONLY;
SET LOCAL statement_timeout = '5s';
SET LOCAL search_path = pg_catalog;
DO $check$
DECLARE
  relation_id regclass;
  missing text;
  definition text;
  gaps bigint;
  population bigint;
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
    IF coalesce(obj_description(relation_id, 'pg_class'), '') !~ '[^[:space:]]' THEN
      RAISE EXCEPTION 'Missing table description for %', relation_id;
    END IF;
    SELECT string_agg(attname, ', ' ORDER BY attnum) INTO missing
      FROM pg_attribute
     WHERE attrelid = relation_id AND attnum > 0 AND NOT attisdropped
       AND coalesce(col_description(relation_id, attnum), '') !~ '[^[:space:]]';
    IF missing IS NOT NULL THEN
      RAISE EXCEPTION 'Missing descriptions on % for %', relation_id, missing;
    END IF;
  END LOOP;

  SELECT count_sql INTO STRICT definition FROM public.done_checks
   WHERE key = 'application-descriptions' AND closed_at IS NULL;
  IF encode(sha256(convert_to(definition, 'UTF8')), 'hex') <> 'a047d3b5fba637c1a34c1f36a0018e5873506cba57602b5fc18816ac591bc92f' THEN
    RAISE EXCEPTION 'Recheck the changed description count before evaluating it';
  END IF;
  -- Use the recorder's column contract under READ ONLY. Never invoke the recorder here.
  EXECUTE 'SELECT x.left_n, x.of_n FROM (' || definition || ') x'
    INTO STRICT gaps, population;
  IF (population > 0 AND gaps BETWEEN 0 AND population) IS NOT TRUE THEN
    RAISE EXCEPTION 'Invalid description count % of %', gaps, population;
  END IF;
END;
$check$;
ROLLBACK;

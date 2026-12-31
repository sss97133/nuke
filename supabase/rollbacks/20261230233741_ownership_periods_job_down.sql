-- Undo 20261230233741_ownership_periods_job.sql: no job, no step function, and the writer as 20261020350000 left it. The periods and flags
-- written since stay: each is what the writer derives from the lots. Its row in job_registry stays too: the guard there refuses a delete.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
SELECT cron.unschedule(j.jobname) FROM cron.job j WHERE j.jobname = 'fold-ownership-periods';
UPDATE public.platform_config SET config_value = jsonb_set(config_value, '{jobs}', (config_value -> 'jobs') - 'fold-ownership-periods')
 WHERE config_key = 'auction_close_yield' AND (config_value -> 'jobs') ? 'fold-ownership-periods';
DROP FUNCTION IF EXISTS public.fold_vehicle_ownership_periods_tick(integer, integer);
DELETE FROM public.listing_place_writer_cursors WHERE writer = 'fold_vehicle_ownership_periods';
DO $patch$
DECLARE
  c_new constant regprocedure := to_regprocedure('public.fold_vehicle_ownership_periods(uuid,integer,boolean,uuid[])');
  -- the same list as in the migration, read from the right to the left
  c_edits constant text[] := ARRAY[
    ARRAY['p_apply boolean DEFAULT false)', 'p_apply boolean DEFAULT false, p_ids uuid[] DEFAULT NULL::uuid[])'],
    ARRAY[E'  SELECT array_agg(t.vehicle_id ORDER BY t.vehicle_id) INTO v_ids FROM (\n',
          E'  -- p_ids names the cars instead, each once.\n  IF cardinality(p_ids) > 2000 THEN\n    RAISE EXCEPTION ''p_ids takes 2000 cars at most'';\n  END IF;\n  IF p_ids IS NOT NULL THEN\n'
          '    SELECT array_agg(DISTINCT i.id) INTO v_ids FROM unnest(p_ids) AS i (id) WHERE i.id IS NOT NULL;\n  ELSE\n  SELECT array_agg(t.vehicle_id ORDER BY t.vehicle_id) INTO v_ids FROM (\n'],
    ARRAY[E'     GROUP BY a.vehicle_id ORDER BY a.vehicle_id LIMIT p_limit) t;\n', E'     GROUP BY a.vehicle_id ORDER BY a.vehicle_id LIMIT p_limit) t;\n  END IF;\n'],
    ARRAY['PERFORM 1 FROM public.vehicles WHERE id = ANY (v_ids) ORDER BY id FOR KEY SHARE;',
          'PERFORM 1 FROM public.vehicles WHERE id IN (SELECT p.vehicle_id FROM _fold_plan p WHERE p.kind = ''period'' AND NOT EXISTS (SELECT 1 FROM _fold_live l WHERE l.vehicle_id = p.vehicle_id AND l.fold_key = p.fold_key AND l.fold_hash = p.fold_hash)) ORDER BY id FOR KEY SHARE;'],
    ARRAY['WHERE id IN (SELECT owner_identity_id FROM _fold_plan WHERE kind = ''period'') ORDER BY id FOR KEY SHARE;',
          'WHERE id IN (SELECT p.owner_identity_id FROM _fold_plan p WHERE p.kind = ''period'' AND NOT EXISTS (SELECT 1 FROM _fold_live l WHERE l.vehicle_id = p.vehicle_id AND l.fold_key = p.fold_key AND l.fold_hash = p.fold_hash)) ORDER BY id FOR KEY SHARE;']];
  v_def text;
  e text[];
BEGIN
  IF c_new IS NULL THEN RETURN; END IF;
  v_def := pg_get_functiondef(c_new);
  FOREACH e SLICE 1 IN ARRAY c_edits LOOP
    IF length(v_def) - length(replace(v_def, e[2], '')) <> length(e[2]) THEN
      RAISE EXCEPTION 'fold_vehicle_ownership_periods has moved on: undo it by hand (%)', e[2];
    END IF;
    v_def := replace(v_def, e[2], e[1]);
  END LOOP;
  DROP FUNCTION public.fold_vehicle_ownership_periods(uuid, integer, boolean, uuid[]);
  EXECUTE v_def;
END $patch$;
REVOKE ALL ON FUNCTION public.fold_vehicle_ownership_periods(uuid, integer, boolean) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fold_vehicle_ownership_periods(uuid, integer, boolean) TO service_role;
COMMIT;

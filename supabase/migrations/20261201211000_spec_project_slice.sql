-- spec_project_v1 slice (20261201211000): the producer from 20261201203000 aggregates every active
-- data_set_members row (about 4.8M) on each call, which cannot finish inside the 10 s role timeout or a
-- 170 s transaction timeout, so no dry run or batch could run. p_slice (0..255) restricts a run to the
-- vehicle ids whose first byte equals the slice (index data_set_members_vehicle_idx); one slice takes
-- well under a second. Behavior with p_slice NULL is unchanged. Backup and revert-by-run are unchanged.
-- Nothing is applied by this file. REVERT: re-apply the spec_project_v1 body of 20261201203000
-- (DROP FUNCTION public.spec_project_v1(boolean, integer, text, uuid, integer) first).

begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';

DROP FUNCTION IF EXISTS public.spec_project_v1(boolean, integer, text, uuid);

CREATE OR REPLACE FUNCTION public.spec_project_v1(
  p_dry_run boolean DEFAULT true,
  p_limit integer DEFAULT 500,
  p_run_id text DEFAULT NULL,
  p_vehicle_id uuid DEFAULT NULL,
  p_slice integer DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE v_run text;
        v_n int := 0;
        v_eligible int;
        r record;
        v_old text;
        v_lo uuid;
        v_hi uuid;
BEGIN
  IF p_limit IS NULL OR p_limit < 1 OR p_limit > 500 THEN
    RAISE EXCEPTION 'spec_project_v1: p_limit must be 1..500';
  END IF;
  IF p_slice IS NOT NULL AND (p_slice < 0 OR p_slice > 255) THEN
    RAISE EXCEPTION 'spec_project_v1: p_slice must be 0..255';
  END IF;
  v_run := coalesce(nullif(p_run_id, ''), 'spec_project_v1');
  IF p_slice IS NOT NULL THEN
    v_lo := (lpad(to_hex(p_slice), 2, '0') || '000000-0000-0000-0000-000000000000')::uuid;
    v_hi := (lpad(to_hex(p_slice), 2, '0') || 'ffffff-ffff-ffff-ffff-ffffffffffff')::uuid;
  END IF;

  WITH winners AS (
    SELECT m.vehicle_id, map.column_name, map.value_mode, map.set_kind,
           (array_agg(s.set_key ORDER BY m.confidence DESC, s.id))[1] AS set_key,
           (array_agg(s.id ORDER BY m.confidence DESC, s.id))[1] AS set_id,
           max(m.confidence) AS confidence
      FROM public.data_set_members m
      JOIN public.data_sets s ON s.id = m.set_id
      JOIN public.spec_project_column_map map ON map.set_kind = s.set_kind
      JOIN public.vehicles v ON v.id = m.vehicle_id
     WHERE m.state = 'active'
       AND m.member_type = 'vehicle'
       AND m.confidence >= map.min_confidence
       AND (p_vehicle_id IS NULL OR m.vehicle_id = p_vehicle_id)
       AND (p_slice IS NULL OR (m.vehicle_id >= v_lo AND m.vehicle_id <= v_hi))
       AND (v.deleted_at IS NULL)
     GROUP BY m.vehicle_id, map.column_name, map.value_mode, map.set_kind
    HAVING count(DISTINCT s.set_key) = 1
  ), proposed AS (
    SELECT w.*, public.spec_project_value_v1(w.set_key, w.value_mode) AS new_value
      FROM winners w
  )
  SELECT count(*) INTO v_eligible
    FROM proposed p
    JOIN public.vehicles v ON v.id = p.vehicle_id
   WHERE p.new_value IS NOT NULL
     AND CASE p.column_name
           WHEN 'engine_code' THEN v.engine_code IS NULL
           WHEN 'engine_displacement' THEN v.engine_displacement IS NULL
           WHEN 'transmission_model' THEN v.transmission_model IS NULL
           WHEN 'transmission_speeds' THEN v.transmission_speeds IS NULL
           WHEN 'paint_code' THEN v.paint_code IS NULL
           WHEN 'transmission_type' THEN v.transmission_type IS NULL
         END;

  IF p_dry_run THEN
    INSERT INTO public.spec_project_runs (run_id, dry_run, finished_at, receipt)
    VALUES (v_run || ':dry:' || to_char(clock_timestamp(), 'YYYYMMDDHH24MISSUS'), true, now(),
            jsonb_build_object('eligible_fills', v_eligible, 'limit', p_limit))
    ON CONFLICT (run_id) DO UPDATE SET receipt = excluded.receipt, finished_at = now();
    RETURN jsonb_build_object('ok', true, 'dry_run', true, 'eligible_fills', v_eligible, 'limit', p_limit);
  END IF;

  INSERT INTO public.spec_project_runs (run_id, dry_run)
  VALUES (v_run, false)
  ON CONFLICT (run_id) DO UPDATE SET dry_run = false, reverted_at = NULL
   WHERE spec_project_runs.reverted_at IS NOT NULL OR spec_project_runs.dry_run;

  FOR r IN
    WITH winners AS (
      SELECT m.vehicle_id, map.column_name, map.value_mode,
             (array_agg(s.set_key ORDER BY m.confidence DESC, s.id))[1] AS set_key,
             (array_agg(s.id ORDER BY m.confidence DESC, s.id))[1] AS set_id,
             max(m.confidence) AS confidence
        FROM public.data_set_members m
        JOIN public.data_sets s ON s.id = m.set_id
        JOIN public.spec_project_column_map map ON map.set_kind = s.set_kind
        JOIN public.vehicles v ON v.id = m.vehicle_id
       WHERE m.state = 'active'
         AND m.member_type = 'vehicle'
         AND m.confidence >= map.min_confidence
         AND (p_vehicle_id IS NULL OR m.vehicle_id = p_vehicle_id)
       AND (p_slice IS NULL OR (m.vehicle_id >= v_lo AND m.vehicle_id <= v_hi))
         AND v.deleted_at IS NULL
       GROUP BY m.vehicle_id, map.column_name, map.value_mode
      HAVING count(DISTINCT s.set_key) = 1
    ), proposed AS (
      SELECT w.*, public.spec_project_value_v1(w.set_key, w.value_mode) AS new_value
        FROM winners w
    )
    SELECT p.*
      FROM proposed p
      JOIN public.vehicles v ON v.id = p.vehicle_id
     WHERE p.new_value IS NOT NULL
       AND CASE p.column_name
             WHEN 'engine_code' THEN v.engine_code IS NULL
             WHEN 'engine_displacement' THEN v.engine_displacement IS NULL
             WHEN 'transmission_model' THEN v.transmission_model IS NULL
             WHEN 'transmission_speeds' THEN v.transmission_speeds IS NULL
             WHEN 'paint_code' THEN v.paint_code IS NULL
             WHEN 'transmission_type' THEN v.transmission_type IS NULL
           END
     ORDER BY p.vehicle_id, p.column_name
     LIMIT p_limit
  LOOP
    EXECUTE format('SELECT %I::text FROM public.vehicles WHERE id = $1', r.column_name) INTO v_old USING r.vehicle_id;
    IF v_old IS NOT NULL THEN CONTINUE; END IF;
    INSERT INTO public.spec_project_backup (run_id, vehicle_id, column_name, old_value, new_value, set_id, confidence)
    VALUES (v_run, r.vehicle_id, r.column_name, v_old, r.new_value, r.set_id, r.confidence)
    ON CONFLICT (run_id, vehicle_id, column_name) DO NOTHING;
    IF r.column_name = 'transmission_speeds' THEN
      EXECUTE format('UPDATE public.vehicles SET %I = $1::integer WHERE id = $2 AND %I IS NULL', r.column_name, r.column_name)
        USING r.new_value, r.vehicle_id;
    ELSIF r.column_name = 'engine_code' THEN
      EXECUTE format('UPDATE public.vehicles SET %I = $1, engine_source = coalesce(engine_source, $2) WHERE id = $3 AND %I IS NULL', r.column_name, r.column_name)
        USING r.new_value, 'spec_project_v1:' || v_run, r.vehicle_id;
    ELSE
      EXECUTE format('UPDATE public.vehicles SET %I = $1 WHERE id = $2 AND %I IS NULL', r.column_name, r.column_name)
        USING r.new_value, r.vehicle_id;
    END IF;
    IF FOUND THEN v_n := v_n + 1; END IF;
  END LOOP;

  UPDATE public.spec_project_runs
     SET finished_at = now(),
         receipt = jsonb_build_object('filled', v_n, 'eligible_before', v_eligible, 'limit', p_limit)
   WHERE run_id = v_run;
  RETURN jsonb_build_object('ok', true, 'dry_run', false, 'run_id', v_run, 'filled', v_n, 'eligible_before', v_eligible);
END;
$fn$;
REVOKE ALL ON FUNCTION public.spec_project_v1(boolean, integer, text, uuid, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.spec_project_v1(boolean, integer, text, uuid, integer) TO service_role;
COMMENT ON FUNCTION public.spec_project_v1(boolean, integer, text, uuid, integer) IS
  'Fill null vehicles spec columns from a single winning active data-set membership. Dry run by default. p_slice (0..255) limits a run to vehicle ids whose first byte equals the slice, so a batch stays inside the statement timeout. 20261201211000.';

commit;

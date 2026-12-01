-- spec_project_v1 (20261201203000): fill null vehicles spec columns from a single winning
-- active data-set membership, as a versioned, revertible producer.
--
-- WHY. Memberships already hold asserted factory values (engine code, displacement, transmission
-- model, speeds, type, paint code) while the matching vehicles columns stay null. Projecting
-- noisy field_evidence (trim/model/series, an engine_type lettering miss) is out of scope: this
-- writer only reads active data_set_members at or above 0.6 confidence, and skips a kind when
-- the vehicle has two active set_keys (a conflict, including a Muncie vs M22 disagreement).
-- It is therefore safe to run before or after a polarity retire of non-asserted readings.
--
-- WHAT.
--   spec_project_v1(p_dry_run default true, p_limit default 500, p_run_id, p_vehicle_id):
--     backs current column values up, then fills only NULLs. Never overwrites a filled column.
--   spec_project_revert_v1(run) restores the backed-up values.
-- The migration does not apply the producer.
-- REVERT: supabase/sql/revert_20261201203000_spec_project.sql
--   (call spec_project_revert_v1 for each applied run first).
-- Contract: supabase/sql/test_spec_project.sql.

begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';

CREATE TABLE IF NOT EXISTS public.spec_project_column_map (
  column_name text PRIMARY KEY
    CHECK (column_name IN ('engine_code','engine_displacement','transmission_model','transmission_speeds','paint_code','transmission_type')),
  set_kind text NOT NULL,
  value_mode text NOT NULL CHECK (value_mode IN ('tail','tail_upper','tail_int')),
  min_confidence numeric NOT NULL DEFAULT 0.6
);
INSERT INTO public.spec_project_column_map (column_name, set_kind, value_mode, min_confidence) VALUES
  ('engine_code', 'engine_code', 'tail_upper', 0.6),
  ('engine_displacement', 'engine_cid', 'tail', 0.6),
  ('transmission_model', 'trans_model', 'tail_upper', 0.6),
  ('transmission_speeds', 'trans_speeds', 'tail_int', 0.6),
  ('paint_code', 'paint_code', 'tail_upper', 0.6),
  ('transmission_type', 'trans_type', 'tail_upper', 0.6)
ON CONFLICT (column_name) DO UPDATE SET set_kind = excluded.set_kind, value_mode = excluded.value_mode,
  min_confidence = excluded.min_confidence;
ALTER TABLE public.spec_project_column_map ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.spec_project_column_map FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.spec_project_column_map TO service_role;
COMMENT ON TABLE public.spec_project_column_map IS
  'set_kind to vehicles column map for spec_project_v1. Trim, model, series and engine_type are intentionally absent. 20261201203000.';

CREATE TABLE IF NOT EXISTS public.spec_project_runs (
  run_id text PRIMARY KEY,
  dry_run boolean NOT NULL,
  started_at timestamptz NOT NULL DEFAULT now(),
  finished_at timestamptz,
  reverted_at timestamptz,
  receipt jsonb NOT NULL DEFAULT '{}'::jsonb
);
ALTER TABLE public.spec_project_runs ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.spec_project_runs FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON public.spec_project_runs TO service_role;

CREATE TABLE IF NOT EXISTS public.spec_project_backup (
  run_id text NOT NULL REFERENCES public.spec_project_runs (run_id),
  vehicle_id uuid NOT NULL REFERENCES public.vehicles(id),
  column_name text NOT NULL,
  old_value text,
  new_value text NOT NULL,
  set_id uuid,
  confidence numeric,
  PRIMARY KEY (run_id, vehicle_id, column_name)
);
ALTER TABLE public.spec_project_backup ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.spec_project_backup FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.spec_project_backup TO service_role;

CREATE OR REPLACE FUNCTION public.spec_project_value_v1(p_set_key text, p_mode text)
RETURNS text
LANGUAGE sql
IMMUTABLE
PARALLEL SAFE
SET search_path TO 'public', 'pg_temp'
AS $fn$
  SELECT CASE p_mode
    WHEN 'tail' THEN nullif(btrim(regexp_replace(p_set_key, '^.*:', '')), '')
    WHEN 'tail_upper' THEN nullif(upper(btrim(regexp_replace(p_set_key, '^.*:', ''))), '')
    WHEN 'tail_int' THEN CASE WHEN btrim(regexp_replace(p_set_key, '^.*:', '')) ~ '^[0-9]+$'
                              THEN btrim(regexp_replace(p_set_key, '^.*:', '')) END
  END;
$fn$;
REVOKE ALL ON FUNCTION public.spec_project_value_v1(text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.spec_project_value_v1(text, text) TO service_role;

CREATE OR REPLACE FUNCTION public.spec_project_v1(
  p_dry_run boolean DEFAULT true,
  p_limit integer DEFAULT 500,
  p_run_id text DEFAULT NULL,
  p_vehicle_id uuid DEFAULT NULL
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
BEGIN
  IF p_limit IS NULL OR p_limit < 1 OR p_limit > 500 THEN
    RAISE EXCEPTION 'spec_project_v1: p_limit must be 1..500';
  END IF;
  v_run := coalesce(nullif(p_run_id, ''), 'spec_project_v1');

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
REVOKE ALL ON FUNCTION public.spec_project_v1(boolean, integer, text, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.spec_project_v1(boolean, integer, text, uuid) TO service_role;
COMMENT ON FUNCTION public.spec_project_v1(boolean, integer, text, uuid) IS
  'Fill null vehicles spec columns from a single winning active data-set membership. Dry run by default. 20261201203000.';

CREATE OR REPLACE FUNCTION public.spec_project_revert_v1(p_run_id text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE v_n int := 0;
        r record;
BEGIN
  IF p_run_id IS NULL THEN RAISE EXCEPTION 'spec_project_revert_v1: run_id required'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.spec_project_runs WHERE run_id = p_run_id AND dry_run = false AND reverted_at IS NULL) THEN
    RAISE EXCEPTION 'spec_project_revert_v1: no applied run %', p_run_id;
  END IF;
  FOR r IN SELECT * FROM public.spec_project_backup WHERE run_id = p_run_id LOOP
    IF r.column_name = 'transmission_speeds' THEN
      EXECUTE format('UPDATE public.vehicles SET %I = $1::integer WHERE id = $2 AND %I::text IS NOT DISTINCT FROM $3', r.column_name, r.column_name)
        USING r.old_value, r.vehicle_id, r.new_value;
    ELSIF r.column_name = 'engine_code' THEN
      EXECUTE format('UPDATE public.vehicles SET %I = $1, engine_source = CASE WHEN engine_source = $2 THEN NULL ELSE engine_source END WHERE id = $3 AND %I IS NOT DISTINCT FROM $4', r.column_name, r.column_name)
        USING r.old_value, 'spec_project_v1:' || p_run_id, r.vehicle_id, r.new_value;
    ELSE
      EXECUTE format('UPDATE public.vehicles SET %I = $1 WHERE id = $2 AND %I IS NOT DISTINCT FROM $3', r.column_name, r.column_name)
        USING r.old_value, r.vehicle_id, r.new_value;
    END IF;
    IF FOUND THEN v_n := v_n + 1; END IF;
  END LOOP;
  UPDATE public.spec_project_runs SET reverted_at = now() WHERE run_id = p_run_id;
  RETURN jsonb_build_object('ok', true, 'run_id', p_run_id, 'restored', v_n);
END;
$fn$;
REVOKE ALL ON FUNCTION public.spec_project_revert_v1(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.spec_project_revert_v1(text) TO service_role;
COMMENT ON FUNCTION public.spec_project_revert_v1(text) IS
  'Restore vehicles columns filled by spec_project_v1 for one run. 20261201203000.';

commit;

-- What the evaluator has stored is not a live row (20261231173100).
--
-- WHY   chat_changes_enter compares how the harness stands before and after, and undoes everything when more live rows than before name a row that stepped back. The first
--       rehearsal on the live database (2026-12-31 09:24Z) was undone for 20 keys of the evaluator's tables. A row there records one evaluation, or one sealed operating case, and
--       names the plugs, wires and ends it looked at then. It is right as it is, and it never moves on.
-- SHAPE _harness_stands leaves out the tables that hang, key by key, on harness_model_evaluations or harness_operating_case_revisions. The keys say which those are, so a table
--       the evaluator gets later is covered. A table whose own rows can step back (is_superseded) is always counted.
-- RULES No row changes, the grants stay (same signature).
-- Contract: supabase/sql/test_agent_chat_changes.sql. Undo: supabase/rollbacks/20261231173100_harness_stands_past_evaluations_down.sql.

DO $guard$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = '_harness_stands' AND md5(p.prosrc) = '24e2f92f51c9c889c542b638db738f29') THEN
    RAISE EXCEPTION '_harness_stands is not what this was written on: read it again first';
  END IF;
END $guard$;

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public._harness_stands(p_vehicle uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path TO 'public', 'pg_temp' AS $$
DECLARE r record; n bigint; board jsonb; old_ jsonb := '{}';
BEGIN
  SELECT coalesce(jsonb_object_agg(v.measure, jsonb_build_array(v.numerator, v.denominator)), '{}') INTO board FROM v_harness_coverage v WHERE v.vehicle_id = p_vehicle;
  FOR r IN
    WITH RECURSIVE past AS (  -- what hangs on a stored evaluation or a sealed operating case records that moment and goes on naming the rows it looked at
      SELECT to_regclass(x.name)::oid AS t FROM unnest(ARRAY['public.harness_model_evaluations', 'public.harness_operating_case_revisions']) x(name) WHERE to_regclass(x.name) IS NOT NULL
      UNION SELECT k.conrelid FROM past JOIN pg_constraint k ON k.contype = 'f' AND k.confrelid = past.t)
    SELECT c.conrelid::regclass::text AS child, a.attname AS col, t.table_name AS parent, t.car_column, t.car_table,
           EXISTS (SELECT 1 FROM pg_attribute h WHERE h.attrelid = c.conrelid AND h.attname = 'is_superseded' AND NOT h.attisdropped) AS child_history
    FROM agent_chat_change_targets t
    JOIN pg_constraint c ON c.contype = 'f' AND c.confrelid = to_regclass('public.' || quote_ident(t.table_name)) AND cardinality(c.conkey) = 1
    JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = c.conkey[1]
    WHERE t.history AND a.attname <> 'superseded_by'
      AND c.conrelid NOT IN ('public.wiring_decision_links'::regclass, 'public.wiring_decision_alternatives'::regclass, 'public.harness_splice_members'::regclass, 'public.harness_build_events'::regclass)  -- history of their own
      AND (c.conrelid NOT IN (SELECT p.t FROM past p) OR EXISTS (SELECT 1 FROM pg_attribute h WHERE h.attrelid = c.conrelid AND h.attname = 'is_superseded' AND NOT h.attisdropped))
    ORDER BY 1, 2
  LOOP
    EXECUTE format('SELECT count(*) FROM %s c JOIN public.%I p ON p.id = c.%I WHERE p.is_superseded AND %s AND %s', r.child, r.parent, r.col,
      CASE WHEN r.child_history THEN 'NOT c.is_superseded' ELSE 'true' END,
      CASE WHEN r.car_table IS NULL THEN format('p.%I = $1', r.car_column) ELSE format('p.%I IN (SELECT o.id FROM public.%I o WHERE o.vehicle_id = $1)', r.car_column, r.car_table) END)
      INTO n USING p_vehicle;
    old_ := old_ || jsonb_build_object(r.child || '.' || r.col, n);
  END LOOP;
  SELECT count(*) INTO n FROM wire_termination_specs t JOIN vehicle_custom_circuits c ON c.id = t.circuit_id
  WHERE t.vehicle_id = p_vehicle AND NOT t.is_superseded AND t.wire_code IS DISTINCT FROM c.circuit_code;
  RETURN jsonb_build_object('board', board, 'names_an_old_row', old_ || jsonb_build_object('wire ends that call their wire by another code', n));
END $$;

COMMIT;

-- Undo of 20261230135500_car_rows_follow_the_car.sql: every rule it narrowed reads again as it did, to the letter, and the watch, the event trigger and the
-- functions are as before. The event trigger goes first, or it would narrow each rule again as it is put back.
-- A narrowed rule is told by its text: the clause the migration writes, `vehicle_id IS NULL OR EXISTS (a car the reader may open)`. No rule had that clause
-- before (0 on 2026-12-30). Rules created since then under the trigger are opened too, because that is how their own migrations wrote them.
-- The rows in private_row_policy_copies move back with the rules where they were up to date.
DROP EVENT TRIGGER IF EXISTS car_rows_follow_the_car;

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
DO $watch$
DECLARE d text := pg_get_functiondef('public.private_row_exposure_watch()'::regprocedure); x record;
BEGIN
  IF strpos(d, 'car_rows_open()') = 0 THEN RETURN; END IF;
  FOR x IN SELECT * FROM (VALUES
      ('stale text; missing_h int; open_rules text;', 'stale text; missing_h int;'),
      (E'  -- car_rows_follow_the_car_v1 (20261230135500): read rules that cannot tell one car from another\n'
       || E'  SELECT string_agg(DISTINCT o.table_name, '', '') INTO open_rules FROM public.car_rows_open() o;\n', ''),
      (E'  IF n > 0 OR k > 0 OR j > 0 OR open_rules IS NOT NULL THEN\n', E'  IF n > 0 OR k > 0 OR j > 0 THEN\n'),
      (E',\n      ''rule does not look at the car (car_rows_open): '' || open_rules);\n', E');\n')) AS w (was, now_is)
  LOOP
    IF length(d) - length(replace(d, x.was, '')) <> length(x.was) THEN
      RAISE EXCEPTION 'private_row_exposure_watch: % is not in it once', quote_literal(x.was);
    END IF;
    d := replace(d, x.was, x.now_is);
  END LOOP;
  EXECUTE d;
END $watch$;
DELETE FROM public.private_row_probes WHERE owner_lane = 'car-rows' AND relation IN ('field_evidence', 'business_vehicle_fleet');
COMMIT;

SET lock_timeout = '2s';
DO $undo$
DECLARE r record; v_ids oid[]; v_was text; v_known text[]; v_left integer;
BEGIN
  FOR i IN 1..10 LOOP
    v_ids := ARRAY(SELECT p.oid FROM pg_policy p JOIN pg_class c ON c.oid = p.polrelid
                    WHERE c.relnamespace = 'public'::regnamespace AND p.polpermissive
                      AND pg_get_expr(p.polqual, p.polrelid) ~ '\(\((\w+) IS NULL\) OR \(EXISTS \( SELECT 1\s+FROM vehicles v\s+WHERE \(v\.id = \w+\.\1\)\)\)\)' ORDER BY c.relname);
    EXIT WHEN v_ids = '{}';
    IF i > 1 THEN PERFORM pg_sleep(4); END IF;
    FOR j IN 1..cardinality(v_ids) LOOP
      SELECT c.relname::text AS t, p.polname::text AS p, pg_get_expr(p.polqual, p.polrelid) AS q INTO r FROM pg_policy p JOIN pg_class c ON c.oid = p.polrelid WHERE p.oid = v_ids[j];
      -- the clause, once for each column that names a car: with AND before it, or all there is
      v_was := regexp_replace(r.q, '( AND )?\(\((\w+) IS NULL\) OR \(EXISTS \( SELECT 1\s+FROM vehicles v\s+WHERE \(v\.id = \w+\.\2\)\)\)\)', '', 'g');
      IF v_was ~ '^\(?\s*\)?$' THEN v_was := 'true'; END IF;
      BEGIN
        v_known := ARRAY(SELECT c.reader FROM public.private_row_policy_copies c
                          WHERE c.relation = r.t AND c.recorded_hash = (SELECT h.policy_hash FROM public.private_row_policy_hash(c.relation, c.policy_filter) h));
        EXECUTE format('ALTER POLICY %I ON public.%I USING (%s)', r.p, r.t, v_was);
        UPDATE public.private_row_policy_copies c SET recorded_at = now(), recorded_hash = (SELECT h.policy_hash FROM public.private_row_policy_hash(c.relation, c.policy_filter) h)
         WHERE c.relation = r.t AND c.reader = ANY (v_known);
      EXCEPTION WHEN lock_not_available OR deadlock_detected THEN NULL;
      END;
      COMMIT;
    END LOOP;
  END LOOP;
  IF v_ids <> '{}' THEN RAISE EXCEPTION 'busy, not undone yet: % rules', cardinality(v_ids); END IF;
END $undo$;

BEGIN;
DROP FUNCTION IF EXISTS public.car_rows_follow_the_car_on_ddl(), public.car_rows_follow_the_car(oid[]), public.car_rows_open(oid[]);
DROP TABLE IF EXISTS public.car_rows_open_on_purpose;
COMMIT;

-- A row about a car is as readable as the car: one rule for every table whose rows name one, and for every table made later.
--
-- WHY. vehicles decides who may open a car: anybody when it is public, otherwise the people tied to it. A table whose rows name a car carries a read rule of
-- its own, and since November those rules have been put under that decision a few tables at a time (20261223040000, 20261223130000, 20261224050000 and others).
-- A new table starts from nothing again. Here it becomes one rule, worked out from the catalog: it holds for every table there is and is applied to a new one as
-- it is made. A rule that looks at the car, at who is reading or at another table is somebody's decision and stays as it was written.
--
-- WHAT
--   car_rows_open()                lists those rules. By structure, from what each rule refers to (pg_depend), not by its text or name. It has to be empty.
--   car_rows_follow_the_car()      narrows them: the rule stays what it was AND the car is one the reader may open, looked up under the reader's own policies on
--                                  vehicles. A row that names no car stays as it was, and so does one that names its reader (a column that points at a person): what
--                                  somebody wrote stays theirs, whatever becomes of the car. Only the open rule changes. What another rule gives, it still gives.
--   car_rows_narrowed              what each rule said before and what it says since, one row each time. The undo reads it.
--   event trigger car_rows_follow_the_car   calls it when a policy is created or altered or a table is altered. Nobody has to know about it. It stops no command
--                                  but one: a read rule of vehicles that reads a table whose rule reads vehicles, which would stop every read of vehicles.
--   car_rows_open_on_purpose       the exceptions, one row per policy with its reason, written before the policy is. Five to start with.
--   private_row_exposure_watch()   (every four hours) fails while car_rows_open() lists anything.
--   By name                        field_evidence and business_vehicle_fleet, whose rules look at something, only not at the car. Both get a probe of their own
--                                  in private_row_probes, because structure cannot tell.
--   ORDER                          after 20261230141000, which gives the links of organizations to cars a flag the rule reads from the link itself. It stops before
--                                  anything is done where that is not there: looking the car up would cost a lookup for each of the 180,000 links of one shop.
--
-- WHO READS THESE TABLES. Visitors' direct reads since 2026-12-24 (pg_stat_statements) ask by one car or a list of cars, where the rule costs a key lookup a car.
--   What goes through many rows at once (the asks board, the card cohorts) reads three folds that hold public cars only: exceptions. The functions a visitor calls
--   with their own rights fetch 0 to 8 rows of these tables a call (market_pulse_live, get_org_page, vehicle_profile_read, vehicle_price_facts, popup_vehicle_intel;
--   pg_stat_xact_user_tables, 2026-12-30). As a visitor and as somebody signed in the planner looks each car up by its key, on every table over 180,000 rows
--   (EXPLAIN); it never reads vehicles whole. Edge functions use the service role, and definer functions run as the owner. Neither is bound by policies.
-- WHOSE CARS. All 166 columns point at vehicles: 151 by a validated foreign key, the others by a sample of 3,000 rows each; where one names a car that is no
--   longer there, the row goes with it.
-- LOCKS. One table at a time, each in a short transaction of its own; a table that is busy is tried again.
-- NOT CHANGED: no row, no grant, no rule for writing.
-- Contract: supabase/sql/test_private_row_reader_car_rows.sql. Undo: supabase/rollbacks/20261230135500_car_rows_follow_the_car_down.sql.
DO $guard$
BEGIN
  IF to_regclass('public.organization_vehicles') IS NOT NULL AND NOT EXISTS (
       SELECT 1 FROM pg_policy p WHERE p.polrelid = 'public.organization_vehicles'::regclass AND p.polname = 'organization_vehicles_read_public') THEN
    RAISE EXCEPTION 'car_rows_follow_the_car comes after 20261230141000 (organization_vehicles_read_split); nothing changed';
  END IF;
END $guard$;

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

CREATE TABLE IF NOT EXISTS public.car_rows_open_on_purpose (
  table_name text NOT NULL,
  policy_name text NOT NULL,
  reason text NOT NULL CHECK (length(btrim(reason)) >= 40),
  added_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (table_name, policy_name)
);
COMMENT ON TABLE public.car_rows_open_on_purpose IS
  'Read rules on tables whose rows name a car that may stay as they are written, each with its reason. A migration that makes such a rule writes this row first, then the policy. Read by car_rows_open().';
ALTER TABLE public.car_rows_open_on_purpose ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.car_rows_open_on_purpose FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.car_rows_open_on_purpose TO service_role;
INSERT INTO public.car_rows_open_on_purpose (table_name, policy_name, reason) VALUES
  ('classified_asks_live', 'classified_asks_live_read', 'Fold of the asks on sale now, read whole by classified_ask_finds(). classified_asks_live_refold_stage() admits public cars only.'),
  ('vehicle_card_cohort', 'vehicle_card_cohort_read', 'Fold of the cars like each card, read in bulk by classified_ask_finds() and card_cohort(). card_cohort_fold_run() admits public cars only.'),
  ('vehicle_card_face_fold', 'vehicle_card_face_fold_read', 'Fold of each card''s face, read by list on every feed. card_face_fold_run() admits public cars only and removes one that stops being public.'),
  ('organization_vehicles', 'organization_vehicles_read_public', 'The rule is vehicle_readable: whether the public may open the car, kept on the link by triggers on both tables (20261126071500), so that a shop with 180,000 links is not looked up car by car.'),
  ('vehicle_observations', 'vo_public_broadcast_read', 'What a public broadcast said is public, whatever car it names. On 2026-12-30 none of the 149 rows that name a car named one that belongs to a person.')
ON CONFLICT (table_name, policy_name) DO NOTHING;

CREATE TABLE IF NOT EXISTS public.car_rows_narrowed (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  table_name text NOT NULL,
  policy_name text NOT NULL,
  was text NOT NULL,
  became text NOT NULL,
  narrowed_at timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE public.car_rows_narrowed IS
  'Read rules that car_rows_follow_the_car() narrowed to the cars their reader may open: the rule before and after, one row each time. Append-only. Read by the undo of migration 20261230135500, and by whoever finds their rule changed.';
ALTER TABLE public.car_rows_narrowed ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.car_rows_narrowed FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.car_rows_narrowed TO service_role;

CREATE OR REPLACE FUNCTION public.car_rows_open(p_tables oid[] DEFAULT NULL)
 RETURNS TABLE(table_name text, policy_name text, rule text, car_columns text[])
 LANGUAGE sql STABLE SET search_path TO 'pg_catalog', 'public'
AS $fn$
  WITH car_tables AS MATERIALIZED (
    -- a row names its car in vehicle_id; a table without one, in the columns that point at vehicles
    SELECT c.oid, c.relname::text AS name, c.relrowsecurity, k.names, k.nums
      FROM pg_class c
     CROSS JOIN LATERAL (
       SELECT array_agg(a.attname::text ORDER BY a.attnum) AS names, array_agg(a.attnum::integer) AS nums
         FROM pg_attribute a
        WHERE a.attrelid = c.oid AND a.attnum > 0 AND NOT a.attisdropped AND a.atttypid = 'uuid'::regtype
          AND CASE WHEN EXISTS (SELECT 1 FROM pg_attribute i WHERE i.attrelid = c.oid AND i.attname = 'vehicle_id' AND i.atttypid = 'uuid'::regtype AND NOT i.attisdropped)
                   THEN a.attname = 'vehicle_id'
                   ELSE EXISTS (SELECT 1 FROM pg_constraint f WHERE f.conrelid = c.oid AND f.contype = 'f' AND f.confrelid = 'public.vehicles'::regclass
                                                                AND f.conkey = ARRAY[a.attnum]) END) k
     WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p') AND c.oid <> 'public.vehicles'::regclass
       AND (p_tables IS NULL OR c.oid = ANY (p_tables)) AND k.names IS NOT NULL
  )
  SELECT t.name, p.polname::text, r.rule, t.names
    FROM car_tables t
    JOIN pg_policy p ON p.polrelid = t.oid
   CROSS JOIN LATERAL (SELECT pg_get_expr(p.polqual, p.polrelid) AS rule) r
   WHERE p.polpermissive AND p.polcmd IN ('r', '*')
     AND (p.polroles = '{0}' OR p.polroles && ARRAY(SELECT o.oid FROM pg_roles o WHERE o.rolname IN ('anon', 'authenticated')))
     AND r.rule <> 'false'
     AND NOT EXISTS (SELECT 1 FROM public.car_rows_open_on_purpose x WHERE x.table_name = t.name AND x.policy_name = p.polname)
     -- it refers to neither the car, nor another table, nor who is asking (auth.uid()) or any function that could
     AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.classid = 'pg_policy'::regclass AND d.objid = p.oid
                        AND (d.refclassid = 'pg_class'::regclass AND (d.refobjid <> t.oid OR d.refobjsubid = ANY (t.nums))
                             OR d.refclassid = 'pg_proc'::regclass AND d.refobjid NOT IN (SELECT f FROM unnest(ARRAY[to_regprocedure('auth.role()'), to_regprocedure('auth.jwt()')]) f WHERE f IS NOT NULL)))
     -- a rule on the role alone is the server's own or an administrator's, unless it lets in everybody who is signed in, or everybody
     AND NOT (r.rule ~ 'auth\.(role|jwt)\(' AND r.rule !~ '''(anon|authenticated)''')
  UNION ALL
  SELECT t.name, NULL, 'row security is off', t.names
    FROM car_tables t
   WHERE NOT t.relrowsecurity AND (has_any_column_privilege('anon', t.oid, 'SELECT') OR has_any_column_privilege('authenticated', t.oid, 'SELECT'))
   ORDER BY 1, 2
$fn$;
COMMENT ON FUNCTION public.car_rows_open(oid[]) IS
  'Read rules for visitors or anybody signed in, on tables whose rows name a car, that look at neither the car, nor the reader, nor another table; less the ones in car_rows_open_on_purpose. All tables, or the ones given. Has to return nothing.';

CREATE OR REPLACE FUNCTION public.car_rows_follow_the_car(p_tables oid[] DEFAULT NULL)
 RETURNS integer LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public'
AS $fn$
DECLARE r record; v_car text; v_reader text; n integer := 0;
BEGIN
  FOR r IN SELECT o.* FROM public.car_rows_open(p_tables) o WHERE o.policy_name IS NOT NULL LOOP
    -- done since: of two open rules on one table, the first one's ALTER POLICY sets off the event trigger, which does the second
    CONTINUE WHEN (SELECT pg_get_expr(p.polqual, p.polrelid) FROM pg_policy p WHERE p.polrelid = format('public.%I', r.table_name)::regclass AND p.polname = r.policy_name) IS DISTINCT FROM r.rule;
    -- Tables that the policies of vehicles read, at any remove and through views: a rule there that reads vehicles would close a loop and stop every read of vehicles.
    IF EXISTS (
      WITH RECURSIVE reached(oid) AS (
        SELECT 'public.vehicles'::regclass::oid
        UNION
        SELECT d.refobjid FROM reached t
          JOIN LATERAL (SELECT 'pg_policy'::regclass::oid AS class, p.oid FROM pg_policy p WHERE p.polrelid = t.oid
                        UNION ALL SELECT 'pg_rewrite'::regclass::oid, w.oid FROM pg_rewrite w WHERE w.ev_class = t.oid) q ON true
          JOIN pg_depend d ON d.classid = q.class AND d.objid = q.oid AND d.refclassid = 'pg_class'::regclass AND d.refobjid <> t.oid)
      SELECT 1 FROM reached t WHERE t.oid = format('public.%I', r.table_name)::regclass) THEN
      RAISE EXCEPTION 'car_rows_follow_the_car: the policies of vehicles read public.% themselves, so its rule cannot read vehicles', r.table_name;
    END IF;
    SELECT string_agg(format('(%1$I IS NULL OR EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = %2$I.%1$I))', c, r.table_name), ' AND ')
      INTO v_car FROM unnest(r.car_columns) c;
    SELECT string_agg(format(' OR %I = (SELECT auth.uid())', a.attname), '' ORDER BY a.attnum) INTO v_reader
      FROM pg_constraint f JOIN pg_attribute a ON a.attrelid = f.conrelid AND a.attnum = f.conkey[1]
     WHERE f.conrelid = format('public.%I', r.table_name)::regclass AND f.contype = 'f' AND cardinality(f.conkey) = 1
       AND f.confrelid IN (to_regclass('auth.users'), to_regclass('public.profiles'));
    IF v_reader IS NOT NULL THEN v_car := '((' || v_car || ')' || v_reader || ')'; END IF;
    EXECUTE format('ALTER POLICY %I ON public.%I USING (%s)', r.policy_name, r.table_name, CASE r.rule WHEN 'true' THEN '' ELSE '(' || r.rule || ') AND ' END || v_car);
    INSERT INTO public.car_rows_narrowed (table_name, policy_name, was, became)
    SELECT r.table_name, r.policy_name, r.rule, pg_get_expr(p.polqual, p.polrelid) FROM pg_policy p
     WHERE p.polrelid = format('public.%I', r.table_name)::regclass AND p.polname = r.policy_name;
    n := n + 1;
  END LOOP;
  RETURN n;
END $fn$;
COMMENT ON FUNCTION public.car_rows_follow_the_car(oid[]) IS
  'Narrows every rule car_rows_open() lists (all tables, or the ones given): it stays what it was, for cars the reader may open and for rows that name the reader. Records each in car_rows_narrowed and returns how many it changed.';

CREATE OR REPLACE FUNCTION public.car_rows_follow_the_car_on_ddl()
 RETURNS event_trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $fn$
DECLARE v_tables oid[]; n integer;
BEGIN
  SELECT array_agg(DISTINCT CASE WHEN d.classid = 'pg_policy'::regclass THEN (SELECT p.polrelid FROM pg_policy p WHERE p.oid = d.objid) ELSE d.objid END)
    INTO v_tables FROM pg_event_trigger_ddl_commands() d WHERE d.classid IN ('pg_policy'::regclass, 'pg_class'::regclass);
  IF v_tables IS NULL THEN RETURN; END IF;
  BEGIN
    n := public.car_rows_follow_the_car(v_tables);
    IF n > 0 THEN
      RAISE NOTICE 'car_rows_follow_the_car: % read rule(s) on % now give the rows of cars the reader may open (car_rows_narrowed has the rule before). One that has to stay open takes its row in car_rows_open_on_purpose first.',
        n, (SELECT string_agg(t::regclass::text, ', ') FROM unnest(v_tables) t);
    END IF;
  EXCEPTION WHEN OTHERS THEN
    -- never in the way of somebody else's change: private_row_exposure_watch() fails on what is left
    RAISE WARNING 'car_rows_follow_the_car: % left as it is (%)', (SELECT string_agg(t::regclass::text, ', ') FROM unnest(v_tables) t), SQLERRM;
  END;
  -- One thing it does refuse. The rules of so many tables read vehicles that a read rule of vehicles which reads one of them closes a loop, and Postgres then refuses
  -- every read of vehicles, at the first visitor and not when the rule is written.
  IF EXISTS (
    WITH RECURSIVE reached(oid) AS (
      SELECT d.refobjid FROM pg_policy p
        JOIN pg_depend d ON d.classid = 'pg_policy'::regclass AND d.objid = p.oid AND d.refclassid = 'pg_class'::regclass AND d.refobjid <> p.polrelid
       WHERE p.polrelid = 'public.vehicles'::regclass AND p.polcmd IN ('r', '*')
      UNION
      SELECT d.refobjid FROM reached t
        JOIN LATERAL (SELECT 'pg_policy'::regclass::oid AS class, p.oid FROM pg_policy p WHERE p.polrelid = t.oid AND p.polcmd IN ('r', '*')
                      UNION ALL SELECT 'pg_rewrite'::regclass::oid, w.oid FROM pg_rewrite w WHERE w.ev_class = t.oid) q ON t.oid <> 'public.vehicles'::regclass
        JOIN pg_depend d ON d.classid = q.class AND d.objid = q.oid AND d.refclassid = 'pg_class'::regclass AND d.refobjid <> t.oid)
    SELECT 1 FROM reached t WHERE t.oid = 'public.vehicles'::regclass) THEN
    RAISE EXCEPTION 'this rule would stop every read of vehicles: a read rule of vehicles reads a table whose own read rule reads vehicles'
      USING ERRCODE = 'invalid_object_definition', HINT = 'Ask through a SECURITY DEFINER function instead, as vehicles_private_select does with vehicle_user_has_access().';
  END IF;
END $fn$;
REVOKE ALL ON FUNCTION public.car_rows_open(oid[]), public.car_rows_follow_the_car(oid[]), public.car_rows_follow_the_car_on_ddl() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.car_rows_open(oid[]) TO service_role;

DROP EVENT TRIGGER IF EXISTS car_rows_follow_the_car;
CREATE EVENT TRIGGER car_rows_follow_the_car ON ddl_command_end
  WHEN TAG IN ('CREATE POLICY', 'ALTER POLICY', 'ALTER TABLE')
  EXECUTE FUNCTION public.car_rows_follow_the_car_on_ddl();
COMMENT ON EVENT TRIGGER car_rows_follow_the_car IS
  'Narrows a read rule that cannot tell one car from another to the cars its reader may open, as it is created or altered. Exceptions: car_rows_open_on_purpose. Migration 20261230135500.';

-- The watch, as it stands, with one more thing to fail on.
DO $watch$
DECLARE d text := pg_get_functiondef('public.private_row_exposure_watch()'::regprocedure); x record;
BEGIN
  IF strpos(d, 'car_rows_open()') > 0 THEN RETURN; END IF;
  FOR x IN SELECT * FROM (VALUES
      ('stale text; missing_h int;', 'stale text; missing_h int; open_rules text;'),
      (E'  n := (r->>''exposed_relations'')::int;\n',
       E'  -- car_rows_follow_the_car_v1 (20261230135500): read rules that cannot tell one car from another\n'
       || E'  SELECT string_agg(DISTINCT o.table_name, '', '') INTO open_rules FROM public.car_rows_open() o;\n  n := (r->>''exposed_relations'')::int;\n'),
      (E'  IF n > 0 OR k > 0 OR j > 0 THEN\n', E'  IF n > 0 OR k > 0 OR j > 0 OR open_rules IS NOT NULL THEN\n'),
      (E'      CASE WHEN j > 0 THEN format(''missing over %s h: %s'', missing_h, stale) END);\n',
       E'      CASE WHEN j > 0 THEN format(''missing over %s h: %s'', missing_h, stale) END,\n      ''rule does not look at the car (car_rows_open): '' || open_rules);\n')) AS w (was, now_is)
  LOOP
    IF length(d) - length(replace(d, x.was, '')) <> length(x.was) THEN
      RAISE EXCEPTION 'private_row_exposure_watch is not the body this migration was built on: % is not in it once', quote_literal(x.was);
    END IF;
    d := replace(d, x.was, x.now_is);
  END LOOP;
  EXECUTE d;
END $watch$;
COMMIT;

-- By name, each in a short transaction of its own, before the rest.
--   field_evidence            the public half of its rule, for cars the reader may open; the half for people tied to the listing as it was.
--   business_vehicle_fleet    a collection shows its cars to the public; a private one it leaves out.
-- get_field_provenance() states the read rules of field_evidence itself and is on record as a copy (private_row_policy_copies). Read again 2026-12-30: it starts
-- from a car that is public and not deleted, or the caller's own, so it gives nothing this takes away. Its record moves with the rule, unless it had drifted before.
INSERT INTO public.private_row_probes (relation, subject_kind, subject_column, row_key, rank, owner_lane, sample_filter, note) VALUES
  ('field_evidence', 'vehicle', 'vehicle_id', 'id', 52, 'car-rows', 'NOT EXISTS (SELECT 1 FROM public.vehicles m WHERE m.id = x.vehicle_id AND m.is_public AND m.merged_into_vehicle_id IS NOT NULL)',
   'evidence about a car is readable where the car is'),
  ('business_vehicle_fleet', 'vehicle', 'vehicle_id', 'id', 53, 'car-rows', 'NOT EXISTS (SELECT 1 FROM public.vehicles m WHERE m.id = x.vehicle_id AND m.is_public AND m.merged_into_vehicle_id IS NOT NULL)',
   'a public collection lists the cars its reader may open')
ON CONFLICT DO NOTHING;
SET lock_timeout = '2s';
SET search_path TO pg_catalog, public;  -- as in car_rows_follow_the_car(): the text of a rule on record depends on it
DO $named$
DECLARE
  c_tied constant text := ' OR ((( SELECT auth.role() AS role) = ''authenticated''::text) AND vehicle_listing_viewer_tied(vehicle_id))';
  c_car constant text := '(vehicle_id IS NULL OR EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = %I.vehicle_id))';
  t text; v_todo text[] := ARRAY['field_evidence', 'business_vehicle_fleet']; v_busy text[]; v_rule text; v_known text[];
BEGIN
  FOR i IN 1..10 LOOP
    v_busy := '{}';
    FOREACH t IN ARRAY v_todo LOOP
      BEGIN
        v_known := ARRAY(SELECT c.reader FROM public.private_row_policy_copies c
                          WHERE c.relation = t AND c.reader = 'get_field_provenance(uuid,text)'
                            AND c.recorded_hash = (SELECT h.policy_hash FROM public.private_row_policy_hash(c.relation, c.policy_filter) h));
        IF t = 'field_evidence' THEN
          SELECT pg_get_expr(p.polqual, p.polrelid) INTO v_rule FROM pg_policy p WHERE p.polrelid = 'public.field_evidence'::regclass AND p.polname = 'Anyone can view evidence';
          IF v_rule IS NULL OR right(v_rule, length(c_tied) + 1) <> c_tied || ')' THEN
            RAISE EXCEPTION 'field_evidence: the public rule is not the one this was built on';
          ELSIF v_rule !~ 'FROM vehicles v' THEN
            EXECUTE format('ALTER POLICY %I ON public.field_evidence USING ((%s AND %s)%s)', 'Anyone can view evidence',
                           substr(v_rule, 2, length(v_rule) - length(c_tied) - 2), format(c_car, t), c_tied);
          END IF;
        ELSE
          SELECT pg_get_expr(p.polqual, p.polrelid) INTO v_rule FROM pg_policy p WHERE p.polrelid = 'public.business_vehicle_fleet'::regclass AND p.polname = 'Public can view collection fleet';
          IF v_rule IS NULL THEN
            RAISE EXCEPTION 'business_vehicle_fleet: the public rule is not there';
          ELSIF v_rule !~ 'FROM vehicles v' THEN
            EXECUTE format('ALTER POLICY %I ON public.business_vehicle_fleet USING ((%s) AND %s)', 'Public can view collection fleet', v_rule, format(c_car, t));
          END IF;
        END IF;
        INSERT INTO public.car_rows_narrowed (table_name, policy_name, was, became)
        SELECT t, p.polname, v_rule, pg_get_expr(p.polqual, p.polrelid) FROM pg_policy p
         WHERE p.polrelid = format('public.%I', t)::regclass AND p.polname IN ('Anyone can view evidence', 'Public can view collection fleet') AND pg_get_expr(p.polqual, p.polrelid) <> v_rule;
        UPDATE public.private_row_policy_copies c SET recorded_at = now(), recorded_hash = (SELECT h.policy_hash FROM public.private_row_policy_hash(c.relation, c.policy_filter) h)
         WHERE c.relation = t AND c.reader = ANY (v_known);
      EXCEPTION WHEN lock_not_available OR deadlock_detected THEN v_busy := v_busy || t;
      END;
      COMMIT;
    END LOOP;
    v_todo := v_busy;
    EXIT WHEN v_todo = '{}';
    PERFORM pg_sleep(4);
  END LOOP;
  IF v_todo <> '{}' THEN RAISE EXCEPTION 'busy, not done yet: %', array_to_string(v_todo, ', '); END IF;
END $named$;
RESET search_path;

-- Every other table there is, one short transaction each. What is still busy after ten rounds fails the file, which can be run again.
DO $apply$
DECLARE t text; v_todo text[]; v_left text;
BEGIN
  FOR i IN 1..10 LOOP
    v_todo := ARRAY(SELECT DISTINCT o.table_name FROM public.car_rows_open() o WHERE o.policy_name IS NOT NULL ORDER BY 1);
    EXIT WHEN v_todo = '{}';
    IF i > 1 THEN PERFORM pg_sleep(4); END IF;
    FOREACH t IN ARRAY v_todo LOOP
      BEGIN
        PERFORM public.car_rows_follow_the_car(ARRAY[format('public.%I', t)::regclass::oid]);
      EXCEPTION WHEN lock_not_available OR deadlock_detected THEN NULL;
      END;
      COMMIT;
    END LOOP;
  END LOOP;
  SELECT string_agg(DISTINCT o.table_name, ', ') INTO v_left FROM public.car_rows_open() o WHERE o.policy_name IS NOT NULL;
  IF v_left IS NOT NULL THEN RAISE EXCEPTION 'not done yet: %', v_left; END IF;
END $apply$;

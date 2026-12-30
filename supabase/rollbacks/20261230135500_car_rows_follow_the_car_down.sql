-- Undo of 20261230135500_car_rows_follow_the_car.sql: every rule it narrowed reads again as it did, to the letter, and the watch, the event trigger and the
-- functions are as before. It can be run again wherever it stops.
--   1  the event trigger goes first, or it would narrow each rule again as it is put back;
--   2  the rules. What each one said comes from car_rows_narrowed, the last row whose rule is still the one in force: a rule that somebody has changed or renamed
--      since is left as it is and named, and the register stays then, because nothing else knows what it said. Rules made since then are opened too, because that
--      is how their own migrations wrote them. The rows in private_row_policy_copies move back with the rules where they were up to date;
--   3  the watch. Where somebody has changed the lines this added to it, it stops here with the rules back and says what to do;
--   4  the functions and the registers. Exceptions that other migrations have made stay, and the table with them.
DROP EVENT TRIGGER IF EXISTS car_rows_follow_the_car;

SET lock_timeout = '2s';
SET search_path TO pg_catalog, public;  -- the record was written under this one, and a rule's text depends on it
DO $undo$
DECLARE r record; v_ids oid[]; v_known text[];
BEGIN
  IF to_regclass('public.car_rows_narrowed') IS NULL THEN RETURN; END IF;
  FOR i IN 1..10 LOOP
    v_ids := ARRAY(SELECT p.oid FROM pg_policy p JOIN pg_class c ON c.oid = p.polrelid
                    WHERE c.relnamespace = 'public'::regnamespace
                      AND EXISTS (SELECT 1 FROM public.car_rows_narrowed n WHERE n.table_name = c.relname AND n.policy_name = p.polname AND n.became = pg_get_expr(p.polqual, p.polrelid))
                    ORDER BY c.relname);
    EXIT WHEN v_ids = '{}';
    IF i > 1 THEN PERFORM pg_sleep(4); END IF;
    FOR j IN 1..cardinality(v_ids) LOOP
      SELECT n.table_name AS t, n.policy_name AS p, n.was INTO r
        FROM pg_policy p JOIN pg_class c ON c.oid = p.polrelid JOIN public.car_rows_narrowed n ON n.table_name = c.relname AND n.policy_name = p.polname AND n.became = pg_get_expr(p.polqual, p.polrelid)
       WHERE p.oid = v_ids[j] ORDER BY n.id DESC LIMIT 1;
      BEGIN
        v_known := ARRAY(SELECT c.reader FROM public.private_row_policy_copies c
                          WHERE c.relation = r.t AND c.recorded_hash = (SELECT h.policy_hash FROM public.private_row_policy_hash(c.relation, c.policy_filter) h));
        EXECUTE format('ALTER POLICY %I ON public.%I USING (%s)', r.p, r.t, r.was);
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
      RAISE EXCEPTION 'the rules are back as they were; private_row_exposure_watch() was changed since: take car_rows_open() out of it, then run this again (% is not in it once)', quote_literal(x.was);
    END IF;
    d := replace(d, x.was, x.now_is);
  END LOOP;
  EXECUTE d;
END $watch$;
DELETE FROM public.private_row_probes WHERE owner_lane = 'car-rows' AND relation IN ('field_evidence', 'business_vehicle_fleet');
COMMIT;

BEGIN;
DROP FUNCTION IF EXISTS public.car_rows_follow_the_car_on_ddl(), public.car_rows_follow_the_car(oid[]), public.car_rows_read_by_vehicles(text), public.car_rows_open(oid[]);
DO $registers$
DECLARE v_left text;
BEGIN
  IF to_regclass('public.car_rows_narrowed') IS NOT NULL THEN
    SELECT string_agg(DISTINCT n.table_name || '/' || n.policy_name, ', ') INTO v_left FROM public.car_rows_narrowed n
     WHERE NOT EXISTS (SELECT 1 FROM pg_policy p JOIN pg_class c ON c.oid = p.polrelid JOIN public.car_rows_narrowed x ON x.table_name = c.relname AND x.policy_name = p.polname AND x.was = pg_get_expr(p.polqual, p.polrelid)
                        WHERE c.relnamespace = 'public'::regnamespace AND x.table_name = n.table_name AND x.policy_name = n.policy_name);
    IF v_left IS NULL THEN DROP TABLE public.car_rows_narrowed;
    ELSE RAISE NOTICE 'changed, renamed or gone since, left as they are: %. car_rows_narrowed stays: it has what they said.', v_left; END IF;
  END IF;
  IF to_regclass('public.car_rows_open_on_purpose') IS NOT NULL THEN
    DELETE FROM public.car_rows_open_on_purpose WHERE (table_name, policy_name) IN (('classified_asks_live', 'classified_asks_live_read'), ('vehicle_card_cohort', 'vehicle_card_cohort_read'),
      ('vehicle_card_face_fold', 'vehicle_card_face_fold_read'), ('organization_vehicles', 'organization_vehicles_read_public'), ('vehicle_observations', 'vo_public_broadcast_read'),
      ('bat_listings', 'Anyone can view bat_listings'), ('record_prices', 'record_prices_read'), ('scrape_sources', 'Allow public read access to scrape_sources'));
    IF NOT EXISTS (SELECT 1 FROM public.car_rows_open_on_purpose) THEN DROP TABLE public.car_rows_open_on_purpose;
    ELSE RAISE NOTICE 'car_rows_open_on_purpose stays: % exception(s) of other migrations.', (SELECT count(*) FROM public.car_rows_open_on_purpose); END IF;
  END IF;
END $registers$;
COMMIT;
RESET search_path;

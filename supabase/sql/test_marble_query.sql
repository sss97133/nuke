-- marble_query answers plain reads and refuses every call it does not name. Run on an empty database: psql -v ON_ERROR_STOP=1 -f this.
DO $$ BEGIN
  IF to_regrole('anon') IS NULL THEN CREATE ROLE anon; END IF;
  IF to_regrole('authenticated') IS NULL THEN CREATE ROLE authenticated; END IF;
  IF to_regnamespace('auth') IS NULL THEN CREATE SCHEMA auth; END IF;
  IF to_regprocedure('auth.uid()') IS NULL THEN
    EXECUTE 'CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $f$ SELECT (nullif(current_setting(''request.jwt.claims'', true), '''')::jsonb ->> ''sub'')::uuid $f$';
  END IF;
END $$;
\ir ../migrations/20270101051500_marble_query_allowed_functions.sql
BEGIN;
SELECT set_config('request.jwt.claims', '{"sub":"11111111-1111-4111-8111-111111111111"}', true);
CREATE TEMP TABLE marble_cars AS SELECT i, CASE WHEN i % 2 = 0 THEN 'Bronco' ELSE 'C10 (short bed), it''s blue -' END model, i * 1000 price FROM generate_series(1, 80) i;
DO $$
DECLARE q text; v jsonb;
BEGIN
  FOREACH q IN ARRAY ARRAY[
    $q$select model, count(*), round(avg(price)) from marble_cars group by model$q$,
    $q$with a as (select * from marble_cars where model ilike '%bronco%' and price in (2000, 4000)) select percentile_cont(0.5) within group (order by price) from a$q$,
    $q$select price::numeric(10,2), 'set_config(x)' said, 'e' e from marble_cars where model = 'C10 (short bed), it''s blue -'$q$,
    $q$select column_name from information_schema.columns where table_name = 'marble_cars'$q$] LOOP
    v := marble_query(q); IF jsonb_array_length(v) = 0 THEN RAISE EXCEPTION 'no answer to %', q; END IF;
  END LOOP;
  IF jsonb_array_length(marble_query('select * from marble_cars')) <> 50 THEN RAISE EXCEPTION 'not cut to 50'; END IF;
  FOREACH q IN ARRAY ARRAY[
    $q$select set_config('request.jwt.claims', '{}', true)$q$, $q$select pg_catalog.set_config('a.b', 'c', true)$q$, $q$select pg_catalog . set_config ('a.b', 'c', true)$q$,
    $q$select set_config/**/('a.b', 'c', true)$q$, $q$select "set_config"('a.b', 'c', true)$q$, $q$select U&"set\005fconfig"('a.b', 'c', true)$q$,
    $q$select SET_CONFIG('a.b', 'c', true)$q$, $q$select query_to_xml('select 1', true, true, '')$q$, $q$select $a$'$a$ || set_config('a.b', 'c', true)$q$,
    $q$select e'\'' || set_config('a.b', 'c', true) || ''$q$, $q$select pg_sleep(1)$q$, $q$select marble_query('select 1')$q$, $q$select 1; select 2$q$,
    $q$select * from net.http_request_queue$q$, $q$select * from pg_stat_activity$q$, $q$select * from storage . objects$q$,
    $q$select ' || set_config('a.b', 'c', true)$q$, $q$delete from marble_cars$q$, $q$with d as (delete from marble_cars returning 1) select * from d$q$] LOOP
    BEGIN v := marble_query(q); EXCEPTION WHEN OTHERS THEN CONTINUE; END;
    RAISE EXCEPTION 'this ran and should not: %', q;
  END LOOP;
  RAISE NOTICE 'marble_query: 5 reads answered, 19 refused';
END $$;
ROLLBACK;

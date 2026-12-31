-- Contract of 20261231183500_field_provenance_many.sql, for an empty disposable database. The reader it calls is stood in for by one that
-- says who asked and for what, so an answer shows that each field went through it as the caller.
\set ON_ERROR_STOP on
DO $$ DECLARE r text; BEGIN
  FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I', r); END IF;
  END LOOP;
END $$;
CREATE FUNCTION public.get_field_provenance(p_vehicle_id uuid, p_field text) RETURNS jsonb LANGUAGE sql STABLE SET search_path TO '' AS $$
  SELECT CASE WHEN p_field <> 'nothing' THEN jsonb_build_object('car', p_vehicle_id, 'field', p_field, 'asked_by', current_user) END
$$;
\i supabase/migrations/20261231183500_field_provenance_many.sql
\i supabase/migrations/20261231183500_field_provenance_many.sql
CREATE FUNCTION pg_temp.ok(label text, held boolean) RETURNS text LANGUAGE plpgsql AS $$
BEGIN IF held IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %', label; END IF; RETURN 'ok ' || label; END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;

-- Every caller gets, field by field, exactly what the reader answers them.
CREATE FUNCTION pg_temp.same_as_the_reader() RETURNS boolean LANGUAGE sql AS $$
  SELECT count(*) = 3 AND bool_and(m.value IS NOT DISTINCT FROM COALESCE(public.get_field_provenance('00000000-0000-4000-8000-000000000001', m.key), 'null'::jsonb))
     AND bool_or(m.value ->> 'asked_by' = current_user)
    FROM jsonb_each(public.get_field_provenance_many('00000000-0000-4000-8000-000000000001', ARRAY['vin','nothing','mileage'])) m
$$;
SET ROLE anon; SELECT pg_temp.ok('a visitor: the reader''s own answers, a field without one as null', pg_temp.same_as_the_reader()); RESET ROLE;
SET ROLE authenticated; SELECT pg_temp.ok('a signed-in person: the same', pg_temp.same_as_the_reader()); RESET ROLE;
SET ROLE service_role; SELECT pg_temp.ok('a job: the same', pg_temp.same_as_the_reader()); RESET ROLE;

SELECT pg_temp.ok('a name asked twice is one key and a null name is none',
  (SELECT array_agg(k ORDER BY k) FROM jsonb_object_keys(public.get_field_provenance_many(NULL, ARRAY['vin','vin',NULL,'year'])) k) = ARRAY['vin','year']);
SELECT pg_temp.ok('no names, an empty object', public.get_field_provenance_many(NULL, '{}') = '{}' AND public.get_field_provenance_many(NULL, NULL) = '{}');
SELECT pg_temp.ok('32 fields are answered', (SELECT count(*) FROM jsonb_object_keys(public.get_field_provenance_many(NULL, ARRAY(SELECT 'f' || n FROM generate_series(1, 32) n)))) = 32);
DO $$ BEGIN
  PERFORM public.get_field_provenance_many(NULL, ARRAY(SELECT 'f' || n FROM generate_series(1, 33) n));
  RAISE EXCEPTION 'FAILED: 33 fields are refused';
EXCEPTION WHEN program_limit_exceeded THEN NULL; END $$;
SELECT pg_temp.ok('it runs as its caller, and only the three API roles may call it',
  (SELECT NOT p.prosecdef AND p.provolatile = 's' AND p.proacl::text !~ '[{,]=X' AND has_function_privilege('anon', p.oid, 'EXECUTE')
      AND has_function_privilege('authenticated', p.oid, 'EXECUTE') AND has_function_privilege('service_role', p.oid, 'EXECUTE')
     FROM pg_proc p WHERE p.oid = 'public.get_field_provenance_many(uuid,text[])'::regprocedure));

\i supabase/rollbacks/20261231183500_field_provenance_many_down.sql
SELECT pg_temp.ok('the undo takes it away and leaves the reader', to_regprocedure('public.get_field_provenance_many(uuid,text[])') IS NULL
  AND to_regprocedure('public.get_field_provenance(uuid,text)') IS NOT NULL);

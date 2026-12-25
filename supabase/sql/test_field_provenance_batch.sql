-- Contract for 20261225091500_field_provenance_batch and its undo. Run by scripts/ci/run-db-contracts.sh.
-- Checked: as each caller really runs it, every field of the batch is the text of the single call, on every made-up car
-- and one that does not exist; the page's nine fields together; the limit, null and empty lists; grants; replay, refusals, undo.
\set ON_ERROR_STOP on
\ir helpers/field_provenance_cars.sql
CREATE FUNCTION pg_temp.ok(p_what text, p_ok boolean) RETURNS text LANGUAGE plpgsql AS $$
BEGIN IF p_ok IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %', p_what; END IF; RETURN 'ok: ' || p_what; END $$;

\set ON_ERROR_STOP off
\ir ../migrations/20261225091500_field_provenance_batch.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT pg_temp.ok('refused without the shared reader', to_regprocedure('public.get_field_provenance_batch(uuid,text[])') IS NULL);
\ir ../migrations/20261225071500_vehicle_field_provenance_one_read.sql
\ir ../migrations/20261225091500_field_provenance_batch.sql
\ir ../migrations/20261225091500_field_provenance_batch.sql

CREATE TABLE public.batch_cars (id uuid PRIMARY KEY);
INSERT INTO public.batch_cars SELECT id FROM public.vehicles UNION SELECT '12121212-0000-4000-8000-000000000000';
-- Every known field in groups of 12, and the nine a car page asks for.
CREATE TABLE public.batch_lists (n int PRIMARY KEY, fields text[]);
INSERT INTO public.batch_lists SELECT g, array_agg(field) FROM (SELECT field, (row_number() OVER (ORDER BY md5(field)) - 1) / 12 g FROM public.wc_fields) f GROUP BY g;
INSERT INTO public.batch_lists VALUES (1000, '{engine_configuration,engine_displacement_l,vin,engine_size,transmission,drivetrain,mileage,factory_color,appearance}');
CREATE TABLE public.batch_answers (viewer text, vehicle uuid REFERENCES public.batch_cars(id), n int, field text, one text, many text, present boolean);
GRANT SELECT ON public.batch_cars, public.batch_lists TO anon, authenticated, service_role;
GRANT INSERT ON public.batch_answers TO anon, authenticated, service_role;
ANALYZE;
BEGIN;
SET LOCAL test.listing = 'enabled';
SET LOCAL test.capture = 'same';
DO $$ DECLARE v record; BEGIN
  FOR v IN SELECT * FROM public.wc_viewers LOOP
    PERFORM set_config('test.auth_role', v.auth_role, true);
    PERFORM set_config('test.auth_uid', v.uid, true);
    EXECUTE format('SET LOCAL ROLE %I', v.role_name);
    INSERT INTO public.batch_answers
    SELECT v.viewer, c.id, l.n, f, public.get_field_provenance(c.id, f)::text, nullif(b.p->f, 'null')::text, b.p ? f
    FROM public.batch_cars c CROSS JOIN public.batch_lists l
    CROSS JOIN LATERAL (SELECT public.get_field_provenance_batch(c.id, l.fields) p OFFSET 0) b CROSS JOIN unnest(l.fields) f;
    RESET ROLE;
  END LOOP;
END $$;
COMMIT;
SELECT pg_temp.ok(count(*) || ' answers are the same text as the single call', count(*) > 700 AND count(DISTINCT viewer) = (SELECT count(*) FROM public.wc_viewers)
  AND bool_and(present AND one IS NOT DISTINCT FROM many)) FROM public.batch_answers;
SELECT pg_temp.ok('answers, refusals to show and nulls are all among them', count(*) FILTER (WHERE one IS NULL) > 0
  AND count(*) FILTER (WHERE one::jsonb->'withheld' = 'true') > 0 AND count(*) FILTER (WHERE jsonb_array_length(one::jsonb->'observations') > 0) > 0) FROM public.batch_answers;
SELECT pg_temp.ok('the owner is told more than a visitor', count(*) > 0) FROM public.batch_answers a JOIN public.batch_answers b USING (vehicle, n, field)
WHERE a.viewer = 'owner' AND b.viewer = 'anon' AND a.many IS DISTINCT FROM b.many;

SELECT pg_temp.ok('an empty list is an empty object', public.get_field_provenance_batch('11111111-1111-1111-1111-111111111111', '{}') = '{}');
SELECT pg_temp.ok('a field named twice is answered once', public.get_field_provenance_batch('11111111-1111-1111-1111-111111111111', '{color,color}')
  = jsonb_build_object('color', public.get_field_provenance('11111111-1111-1111-1111-111111111111', 'color')));
DO $$ DECLARE f text[]; BEGIN
  FOR f IN SELECT v FROM (VALUES (NULL::text[]), (ARRAY['color', NULL]), ((SELECT array_agg('f' || n) FROM generate_series(1, 13) n))) x(v) LOOP
    BEGIN
      PERFORM public.get_field_provenance_batch('11111111-1111-1111-1111-111111111111', f);
      RAISE EXCEPTION 'accepted %', f;
    EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  END LOOP;
END $$;
SELECT pg_temp.ok('callers may run the batch and not the shared function', bool_and(has_function_privilege(r, 'public.get_field_provenance_batch(uuid,text[])', 'EXECUTE')
  AND NOT has_function_privilege(r, 'public.vehicle_field_provenance_read(uuid,text[],boolean)', 'EXECUTE'))) FROM unnest(ARRAY['anon', 'authenticated', 'service_role']) r;
SELECT pg_temp.ok('PUBLIC has no grant', NOT EXISTS (SELECT FROM pg_proc p, aclexplode(p.proacl) a
  WHERE p.oid = 'public.get_field_provenance_batch(uuid,text[])'::regprocedure AND a.grantee = 0));

\ir ../rollbacks/20261225091500_field_provenance_batch_down.sql
SELECT pg_temp.ok('the undo removes the batch and leaves the readers', to_regprocedure('public.get_field_provenance_batch(uuid,text[])') IS NULL
  AND (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.get_field_provenance(uuid,text)'::regprocedure) = 'a7244c0240cfbc7e8f3297ae9569c59c');
SELECT 'field provenance batch: all passed';

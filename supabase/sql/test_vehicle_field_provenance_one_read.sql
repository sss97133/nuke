-- Contract for 20261225071500_vehicle_field_provenance_one_read and its undo. Run by scripts/ci/run-db-contracts.sh.
-- Production's two readers over the made-up cars, callers and readings of the field provenance contracts.
-- Checked: get_field_provenance answers every field, car and caller (signed out, signed in, owner, service role, no
-- claims) as before, saved listing captures and the 1,000 reading limit included; many fields in one call equal one call
-- each; without observations only 'observations' changes; no caller can run the shared function itself; get_vehicle_specs
-- answers the same; settings, grants, owner and comments stay; the policy copies follow the rules; replay, refusal, undo.
\set ON_ERROR_STOP on
\ir helpers/field_provenance_cars.sql

-- Every caller asks every question. The saved listing capture then takes each shape the capture contract makes, for a visitor and the owner.
CREATE TABLE public.one_cars (id uuid PRIMARY KEY);
INSERT INTO public.one_cars SELECT id FROM public.vehicles UNION SELECT '12121212-0000-4000-8000-000000000000';
CREATE TABLE public.one_captures (c text PRIMARY KEY);
INSERT INTO public.one_captures SELECT unnest(ARRAY['same','url','value','quote','invalid','digest','clock','recapture','source_value','later','bad_parent',
  'independent','single','private','withdrawn','failed','unmatched']);
CREATE TABLE public.one_answers (phase text, capture text, viewer text, vehicle uuid REFERENCES public.one_cars(id), reader text, field text, p jsonb);
CREATE UNIQUE INDEX ON public.one_answers (phase, capture, viewer, vehicle, reader, field) NULLS NOT DISTINCT;
GRANT SELECT ON public.one_cars TO anon, authenticated, service_role;
GRANT INSERT ON public.one_answers TO anon, authenticated, service_role;
CREATE FUNCTION pg_temp.capture_all(p_phase text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE v record; c record;
BEGIN
  PERFORM set_config('test.listing', 'enabled', true);
  FOR c IN SELECT * FROM public.one_captures LOOP
    PERFORM set_config('test.capture', c.c, true);
    FOR v IN SELECT * FROM public.wc_viewers WHERE c.c = 'same' OR viewer IN ('anon', 'owner') LOOP
      PERFORM set_config('test.auth_role', v.auth_role, true);
      PERFORM set_config('test.auth_uid', v.uid, true);
      EXECUTE format('SET LOCAL ROLE %I', v.role_name);
      INSERT INTO public.one_answers
      SELECT p_phase, c.c, v.viewer, x.id, 'field', f.field, public.get_field_provenance(x.id, f.field)
      FROM public.one_cars x CROSS JOIN (SELECT field FROM public.wc_fields UNION ALL SELECT NULL) f
      WHERE c.c = 'same' OR x.id = '11111111-1111-1111-1111-111111111111';
      INSERT INTO public.one_answers
      SELECT p_phase, c.c, v.viewer, x.id, 'specs', NULL, (SELECT r FROM public.get_vehicle_specs(ARRAY[x.id], true, '{}') r)
      FROM public.one_cars x WHERE c.c = 'same' OR x.id = '11111111-1111-1111-1111-111111111111';
      RESET ROLE;
    END LOOP;
  END LOOP;
END $$;
CREATE FUNCTION pg_temp.differing(a text, b text) RETURNS bigint LANGUAGE sql AS $$
  SELECT count(*) FROM (SELECT * FROM public.one_answers WHERE phase = a) x
  FULL JOIN (SELECT * FROM public.one_answers WHERE phase = b) y
    ON (x.capture, x.viewer, x.vehicle, x.reader) = (y.capture, y.viewer, y.vehicle, y.reader) AND x.field IS NOT DISTINCT FROM y.field
  WHERE x.p IS DISTINCT FROM y.p OR x.phase IS NULL OR y.phase IS NULL $$;
CREATE FUNCTION pg_temp.ok(p_what text, p_ok boolean) RETURNS text LANGUAGE plpgsql AS $$
BEGIN IF p_ok IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %', p_what; END IF; RETURN 'ok: ' || p_what; END $$;
CREATE FUNCTION pg_temp.meta() RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_object_agg(proname, jsonb_build_array(proconfig, proacl::text, proowner::regrole, prosecdef, provolatile, obj_description(oid, 'pg_proc')))
  FROM pg_proc WHERE oid IN ('public.get_field_provenance(uuid,text)'::regprocedure, 'public.get_vehicle_specs(uuid[],boolean,jsonb)'::regprocedure) $$;
CREATE FUNCTION pg_temp.md5s() RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(md5(prosrc), ' ' ORDER BY proname) FROM pg_proc
  WHERE oid IN ('public.get_field_provenance(uuid,text)'::regprocedure, 'public.get_vehicle_specs(uuid[],boolean,jsonb)'::regprocedure) $$;
CREATE FUNCTION pg_temp.answer(p_capture text, p_viewer text, p_vehicle uuid, p_field text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT p FROM public.one_answers WHERE phase = 'before' AND reader = 'field' AND (capture, viewer, vehicle, field) = (p_capture, p_viewer, p_vehicle, p_field) $$;

ANALYZE;
BEGIN; SELECT pg_temp.capture_all('before'); COMMIT;
ANALYZE public.one_answers;
CREATE TEMP TABLE kept AS SELECT pg_temp.meta() m, (SELECT jsonb_agg(to_jsonb(c) ORDER BY to_jsonb(c)::text) FROM public.private_row_policy_copies c) copies;

-- The questions tell callers, captures and limits apart, so equal answers mean something.
SELECT pg_temp.ok('starts from the definitions production runs plus the redaction',
  pg_temp.md5s() = '106f4f01e0848f2d9ff916c6acf3815d 43b0889e59c8dc0520a87000ed5d5ae9');
SELECT pg_temp.ok('the owner and a visitor get different answers', count(*) > 0) FROM public.one_answers a JOIN public.one_answers b
  USING (phase, capture, vehicle, reader, field) WHERE a.viewer = 'owner' AND b.viewer = 'anon' AND a.p IS DISTINCT FROM b.p;
SELECT pg_temp.ok('the shape of the saved capture changes answers', count(DISTINCT md5(p)) > 1) FROM (
  SELECT string_agg(p::text, '|' ORDER BY field) p FROM public.one_answers WHERE viewer = 'anon' AND reader = 'field'
    AND vehicle = '11111111-1111-1111-1111-111111111111' GROUP BY capture) s;
SELECT pg_temp.ok('1,001 readings are refused, three are not',
  pg_temp.answer('same', 'anon', '22222222-2222-2222-2222-222222222222', 'image_visible_rust_severity')#>>'{coverage,status}' = 'refused_input_limit'
  AND jsonb_array_length(pg_temp.answer('same', 'anon', '22222222-2222-2222-2222-222222222222', 'image_visible_paint_stage')->'image_observations') = 3);
SELECT pg_temp.ok('a comment counts for amount and not for color',
  pg_temp.answer('same', 'anon', '11111111-1111-1111-1111-111111111111', 'amount')::text LIKE '%88888888-0000-4000-8000-000000009999%'
  AND pg_temp.answer('same', 'anon', '11111111-1111-1111-1111-111111111111', 'color')::text NOT LIKE '%88888888-0000-4000-8000-000000009999%');
SELECT pg_temp.ok('specs gives three photo properties on one car, and withholds the refused one on another',
  (SELECT count(DISTINCT t->>'property_key') FROM jsonb_array_elements(p->'typed_claims') t WHERE t->>'property_key' LIKE 'image_%') = n)
FROM (VALUES ('11111111-1111-1111-1111-111111111111'::uuid, 3), ('22222222-2222-2222-2222-222222222222', 1)) w(id, n)
JOIN public.one_answers ON vehicle = w.id AND phase = 'before' AND capture = 'same' AND viewer = 'anon' AND reader = 'specs';

\ir ../migrations/20261225071500_vehicle_field_provenance_one_read.sql
BEGIN; SELECT pg_temp.capture_all('after'); COMMIT;
ANALYZE public.one_answers;
SELECT pg_temp.ok(count(*) || ' answers of both readers are the same for every caller', pg_temp.differing('before', 'after') = 0 AND count(*) > 2500)
FROM public.one_answers WHERE phase = 'after';
SELECT pg_temp.ok('settings, grants, owner and comments stay', pg_temp.meta() = m) FROM kept;
SELECT pg_temp.ok('the policy copies name the function that holds them',
  (SELECT jsonb_agg(CASE WHEN c->>'reader' = 'get_field_provenance(uuid,text)' THEN c || '{"reader": "vehicle_field_provenance_read(uuid, text[], boolean)"}' ELSE c END
    ORDER BY c::text) FROM jsonb_array_elements(copies) c) @> (SELECT jsonb_agg(to_jsonb(c)) FROM public.private_row_policy_copies c)
  AND EXISTS (SELECT FROM public.private_row_policy_copies WHERE to_regprocedure('public.' || reader) = 'public.vehicle_field_provenance_read(uuid,text[],boolean)'::regprocedure)
  AND NOT EXISTS (SELECT FROM public.private_row_policy_copies WHERE reader LIKE 'get_field_provenance%')) FROM kept;

-- Many fields in one call, with and without the list of observations. Withheld and refused answers hold an empty list either way.
CREATE FUNCTION pg_temp.many(p_with boolean) RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE v record; c record; bad bigint := 0; n bigint; seen bigint := 0;
BEGIN
  FOR c IN SELECT * FROM public.one_captures LOOP
    PERFORM set_config('test.capture', c.c, true);
    FOR v IN SELECT * FROM public.wc_viewers WHERE c.c = 'same' OR viewer IN ('anon', 'owner') LOOP
      PERFORM set_config('test.auth_role', v.auth_role, true);
      PERFORM set_config('test.auth_uid', v.uid, true);
      SELECT count(*) FILTER (WHERE r.id IS NULL OR CASE WHEN p_with THEN a.p IS DISTINCT FROM r.provenance
          ELSE a.p - 'observations' IS DISTINCT FROM r.provenance - 'observations'
            OR r.provenance->'observations' IS DISTINCT FROM CASE WHEN a.p->'withheld' = 'true' OR a.p#>>'{coverage,status}' = 'refused_input_limit' THEN a.p->'observations'
              WHEN a.p ? 'observations' THEN 'null'::jsonb END END), count(*) + seen
      INTO n, seen
      FROM (SELECT * FROM public.one_answers WHERE phase = 'before' AND capture = c.c AND viewer = v.viewer AND reader = 'field') a
      LEFT JOIN (SELECT x.id, r.* FROM public.one_cars x CROSS JOIN LATERAL public.vehicle_field_provenance_read(x.id,
        (SELECT array_agg(field) || NULL::text || 'color'::text FROM public.wc_fields), p_with) r
        WHERE c.c = 'same' OR x.id = '11111111-1111-1111-1111-111111111111') r ON r.id = a.vehicle AND r.field IS NOT DISTINCT FROM a.field;
      bad := bad + n;
    END LOOP;
  END LOOP;
  IF seen < 2500 THEN RAISE EXCEPTION 'only % compared', seen; END IF;
  RETURN bad;
END $$;
BEGIN;
SET LOCAL test.listing = 'enabled';
SELECT pg_temp.ok('all fields in one call, one named twice, equal one call each', pg_temp.many(true) = 0);
SELECT pg_temp.ok('without observations only that list is left out', pg_temp.many(false) = 0);
COMMIT;

SELECT pg_temp.ok(r || ' may not run the shared function', NOT has_function_privilege(r, 'public.vehicle_field_provenance_read(uuid,text[],boolean)', 'EXECUTE'))
FROM unnest(ARRAY['anon', 'authenticated', 'service_role']) r;
DO $$ DECLARE r text; BEGIN
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated'] LOOP
    EXECUTE format('SET LOCAL ROLE %I', r);
    BEGIN
      PERFORM * FROM public.vehicle_field_provenance_read('11111111-1111-1111-1111-111111111111', ARRAY['color'], true);
      RAISE EXCEPTION '% ran the shared function', r;
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    RESET ROLE;
  END LOOP;
END $$;

-- A replay changes nothing.
CREATE TEMP TABLE replay AS SELECT pg_temp.md5s() s, pg_temp.meta() m;
\ir ../migrations/20261225071500_vehicle_field_provenance_one_read.sql
SELECT pg_temp.ok('a replay leaves the same definitions', pg_temp.md5s() = s AND pg_temp.meta() = m
  AND s = 'a7244c0240cfbc7e8f3297ae9569c59c 397171c3d8086f2ef9c60fd5100fd393') FROM replay;

\ir ../rollbacks/20261225071500_vehicle_field_provenance_one_read_down.sql
SELECT pg_temp.ok('the undo restores both definitions, the policy copies and the settings, and drops the shared function',
  pg_temp.md5s() = '106f4f01e0848f2d9ff916c6acf3815d 43b0889e59c8dc0520a87000ed5d5ae9' AND pg_temp.meta() = m
  AND copies = (SELECT jsonb_agg(to_jsonb(c) ORDER BY to_jsonb(c)::text) FROM public.private_row_policy_copies c)
  AND to_regprocedure('public.vehicle_field_provenance_read(uuid,text[],boolean)') IS NULL) FROM kept;

-- Either reader changed by someone else: refused, nothing written.
DO $$ BEGIN EXECUTE replace(pg_get_functiondef('public.get_field_provenance(uuid,text)'::regprocedure), 'limit 1001', 'limit 1002'); END $$;
\set ON_ERROR_STOP off
\ir ../migrations/20261225071500_vehicle_field_provenance_one_read.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT pg_temp.ok('a changed function is refused and left alone', prosrc LIKE '%limit 1002%'
  AND to_regprocedure('public.vehicle_field_provenance_read(uuid,text[],boolean)') IS NULL)
FROM pg_proc WHERE oid = 'public.get_field_provenance(uuid,text)'::regprocedure;
SELECT 'vehicle field provenance one read: all passed';

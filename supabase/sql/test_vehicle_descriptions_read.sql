-- PG17, empty disposable dm_refinement_* database only. Proves 20261223000500_vehicle_descriptions_read.sql: a signed-out
-- caller and a signed-in stranger read a public car's description without its phone number or e-mail address; the owner
-- and the service role read it as captured; private and deleted cars answer only to a tied caller; duplicates collapse;
-- more than 200 ids are refused; with every redaction rule disabled an outsider gets no text, never raw text.
-- Run: createdb dm_refinement_descriptions; psql -X -v ON_ERROR_STOP=1 -d dm_refinement_descriptions -f <this file>
\set ON_ERROR_STOP on
\ir test_projection_origin_metadata_leaves.sql

CREATE OR REPLACE FUNCTION public.vehicle_viewer_tied(p_vehicle_id uuid)
 RETURNS boolean LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $function$
BEGIN
  RETURN (SELECT CASE WHEN (SELECT auth.role()) = 'service_role' THEN true
                      WHEN (SELECT auth.uid()) IS NULL THEN false
                      ELSE coalesce((SELECT (SELECT auth.uid()) IN (v.owner_id, v.user_id, v.created_by_user_id, v.uploaded_by)
                                       FROM public.vehicles v WHERE v.id = p_vehicle_id), false) END);
END
$function$;
ALTER TABLE public.vehicles ADD COLUMN IF NOT EXISTS description text, ADD COLUMN IF NOT EXISTS description_source text,
  ADD COLUMN IF NOT EXISTS description_generated_at timestamptz, ADD COLUMN IF NOT EXISTS deleted_at timestamptz;

\ir ../migrations/20261223000500_vehicle_descriptions_read.sql
\ir ../migrations/20261223000500_vehicle_descriptions_read.sql
RESET statement_timeout; RESET lock_timeout;

CREATE TEMP TABLE cars AS SELECT k, gen_random_uuid() id, (SELECT min(id::text)::uuid FROM public.profiles) owner_id
  FROM unnest(ARRAY['open', 'private', 'deleted']) k;
INSERT INTO public.vehicles (id, is_public, owner_id, deleted_at, description, description_source)
  SELECT id, k <> 'private', owner_id, CASE WHEN k = 'deleted' THEN now() END,
         'Call (702) 555-0142 or a@b.invalid. Runs well.', 'user_input' FROM cars;
CREATE FUNCTION pg_temp.answers(p_role text, p_uid text) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
  PERFORM set_config('test.auth_role', p_role, true), set_config('test.auth_uid', p_uid, true),
          set_config('request.jwt.claim.role', p_role, true), set_config('request.jwt.claim.sub', p_uid, true),
          set_config('request.jwt.claims', jsonb_build_object('role', p_role, 'sub', nullif(p_uid, ''))::text, true);
  ASSERT auth.role() = p_role AND auth.uid() IS NOT DISTINCT FROM nullif(p_uid, '')::uuid, 'the fixture sees the caller';
  RETURN (SELECT jsonb_object_agg(c.k, r.description) FROM
    public.vehicle_descriptions_read((SELECT array_agg(id) || array_agg(id) FROM cars)) r JOIN cars c ON c.id = r.vehicle_id);
END $$;
DO $$ DECLARE a jsonb; stranger text := gen_random_uuid()::text; owner text := (SELECT min(owner_id::text) FROM cars); BEGIN
  FOREACH a IN ARRAY ARRAY[pg_temp.answers('anon', ''), pg_temp.answers('authenticated', stranger)] LOOP
    ASSERT (SELECT array_agg(k) = ARRAY['open'] FROM jsonb_object_keys(a) k), 'an outsider reads public live cars only';
    ASSERT a ->> 'open' !~ '555|a@b' AND a ->> 'open' LIKE 'Call [contact through Nuke]%Runs well.', 'contact replaced, text kept';
  END LOOP;
  FOREACH a IN ARRAY ARRAY[pg_temp.answers('authenticated', owner), pg_temp.answers('service_role', '')] LOOP
    ASSERT (SELECT count(*) = 3 FROM jsonb_each_text(a) e WHERE e.value LIKE 'Call (702) 555-0142 or a@b.invalid.%'), 'tied: as captured';
  END LOOP;
  PERFORM pg_temp.answers('anon', '');
  ASSERT (SELECT count(*) = 1 FROM public.vehicle_descriptions_read((SELECT array_agg(id) || array_agg(id) FROM cars))), 'duplicates collapse';
  ASSERT (SELECT count(*) = 0 FROM public.vehicle_descriptions_read(NULL)), 'null list answers no rows';
  BEGIN
    PERFORM public.vehicle_descriptions_read((SELECT array_agg(gen_random_uuid()) FROM generate_series(1, 201)));
    RAISE EXCEPTION 'accepted 201 ids';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  ASSERT has_function_privilege('anon', 'public.vehicle_descriptions_read(uuid[])', 'EXECUTE')
     AND NOT EXISTS (SELECT 1 FROM pg_proc p, aclexplode(p.proacl) x WHERE p.proname = 'vehicle_descriptions_read' AND x.grantee = 0), 'grants named, none to PUBLIC';
  UPDATE public.contact_redaction_rules SET enabled = false;
  a := pg_temp.answers('anon', '');
  ASSERT a ? 'open' AND a ->> 'open' IS NULL, 'no enabled rule: no text rather than raw text';
END $$;
SELECT 'PASS vehicle_descriptions_read' AS result;

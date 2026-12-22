-- PG17, empty disposable dm_refinement_* database only. Proves 20261222235000_public_prose_readers_redact_contact.sql:
-- a signed-out caller and a signed-in stranger get a description without its phone number or e-mail address from
-- get_vehicle_specs(uuid) and get_field_provenance(uuid, text); the owner and the service role get it as captured; a
-- ten-digit VIN is untouched; the patch keeps the function's settings, can run twice and refuses a body it does not know.
-- The two readers here are stand-ins with the live bodies' opening and closing lines, which is all the patch relies on.
-- The redactor, its rules and vehicle_viewer_tied are the real ones.
-- Run: createdb dm_refinement_prose; psql -X -v ON_ERROR_STOP=1 -d dm_refinement_prose -f <this file>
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

CREATE OR REPLACE FUNCTION public.get_vehicle_specs(p_vehicle_id uuid)
 RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO ''
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
DECLARE
  _res jsonb;
BEGIN
  SELECT jsonb_build_array(
    jsonb_build_object('field','vin','value','7025550148'),
    jsonb_build_object('field','description','value','Call (702) 555-0142 or a@b.invalid. Runs well.',
      'source_descriptions', jsonb_build_array(jsonb_build_object('text','ring 702.555.0143',
        'source_url','https://x.invalid/7025550161')))) INTO _res;
  RETURN _res;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_field_provenance(p_vehicle_id uuid, p_field text)
 RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
BEGIN
  RETURN (
    select case when p_field = 'missing' then null else jsonb_build_object('field', p_field,
      'value', case when p_field = 'vin' then '7025550148' else 'Call 702-555-0142' end, 'confidence', 0.9,
      'observations', jsonb_build_array(jsonb_build_object('id','7025550148','value','a@b.invalid'))) end
  );
END;
$function$;

\ir ../migrations/20261222235000_public_prose_readers_redact_contact.sql
CREATE TEMP TABLE first_run AS SELECT oid, md5(prosrc) m, proconfig FROM pg_proc WHERE proname IN ('get_vehicle_specs','get_field_provenance');
\ir ../migrations/20261222235000_public_prose_readers_redact_contact.sql
RESET statement_timeout; RESET lock_timeout;
DO $$ BEGIN
  ASSERT (SELECT count(*) = 2 AND bool_and(md5(p.prosrc) = f.m AND p.prosecdef AND p.provolatile = 's'
                                           AND 'search_path=""' = ANY (p.proconfig))
          FROM first_run f JOIN pg_proc p USING (oid)), 'a second run changes nothing; settings kept';
END $$;

CREATE TEMP TABLE prose_car AS SELECT gen_random_uuid() id, (SELECT min(id::text)::uuid FROM public.profiles) owner_id;
INSERT INTO public.vehicles (id, is_public, owner_id) SELECT id, true, owner_id FROM prose_car;
CREATE FUNCTION pg_temp.answers(p_role text, p_uid text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE r jsonb; v uuid := (SELECT id FROM prose_car);
BEGIN
  -- both spellings of the caller, whichever the fixture's auth.role() / auth.uid() read
  PERFORM set_config('test.auth_role', p_role, true), set_config('test.auth_uid', p_uid, true),
          set_config('request.jwt.claim.role', p_role, true), set_config('request.jwt.claim.sub', p_uid, true),
          set_config('request.jwt.claims', jsonb_build_object('role', p_role, 'sub', nullif(p_uid, ''))::text, true);
  ASSERT auth.role() = p_role AND auth.uid() IS NOT DISTINCT FROM nullif(p_uid, '')::uuid, 'the fixture sees the caller';
  RETURN jsonb_build_object('specs', public.get_vehicle_specs(v), 'desc', public.get_field_provenance(v, 'description'),
    'vin', public.get_field_provenance(v, 'vin'), 'missing', public.get_field_provenance(v, 'missing'));
END $$;
DO $$ DECLARE a jsonb; who text; BEGIN
  FOREACH who IN ARRAY ARRAY['anon', 'stranger'] LOOP
    a := pg_temp.answers(CASE who WHEN 'anon' THEN 'anon' ELSE 'authenticated' END,
                         CASE who WHEN 'anon' THEN '' ELSE gen_random_uuid()::text END);
    ASSERT (a -> 'specs' -> 1)::text || (a -> 'desc')::text !~ '555[-.]01|a@b[.]invalid', who || ': no contact in prose';
    ASSERT a -> 'desc' ->> 'value' = 'Call [contact through Nuke]', who || ': replaced, not dropped';
    ASSERT a -> 'specs' -> 0 ->> 'value' = '7025550148' AND a -> 'vin' ->> 'value' = '7025550148', who || ': VIN untouched';
    ASSERT a -> 'specs' -> 1 -> 'source_descriptions' -> 0 ->> 'source_url' = 'https://x.invalid/7025550161', who || ': source link kept';
    ASSERT a -> 'desc' -> 'confidence' = '0.9'::jsonb AND a -> 'missing' = 'null'::jsonb, who || ': rest unchanged';
  END LOOP;
  FOREACH who IN ARRAY ARRAY['owner', 'service'] LOOP
    a := pg_temp.answers(CASE who WHEN 'owner' THEN 'authenticated' ELSE 'service_role' END,
                         CASE who WHEN 'owner' THEN (SELECT owner_id::text FROM prose_car) ELSE '' END);
    ASSERT position('(702) 555-0142' in (a -> 'specs')::text) > 0 AND a -> 'desc' ->> 'value' = 'Call 702-555-0142', who || ': as captured';
  END LOOP;
END $$;

-- A body the patch does not know is refused, not half-patched.
CREATE OR REPLACE FUNCTION public.get_field_provenance(p_vehicle_id uuid, p_field text)
 RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $function$ select null::jsonb $function$;
\set ON_ERROR_STOP off
\ir ../migrations/20261222235000_public_prose_readers_redact_contact.sql
\set refused :ERROR
\set ON_ERROR_STOP on
RESET statement_timeout; RESET lock_timeout;
SELECT :'refused' = 'true' AS refused \gset
\if :refused
  SELECT 'PASS: public prose readers return no contact details to outsiders' AS result;
\else
  DO $$ BEGIN RAISE EXCEPTION 'an unknown body was not refused'; END $$;
\endif

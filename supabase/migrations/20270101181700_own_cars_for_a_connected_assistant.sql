-- A person's own assistant could write a fact to a car but could neither find nor start one: every tool that lists or opens
-- a car answers administrators only, so a new person's connection stopped there (walked live 2027-01-01,
-- scripts/connect/try-connect.mjs).
--
-- New, both for the connector's service key only, which passes the person its caller's credential resolved to:
--   my_cars_for(person)                  the cars account_own_cars() already calls theirs, with what is filed on each
--   start_my_vehicle_for(person, words)  start_my_vehicle() run as that person: same private car, same limits
-- No table is changed.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.my_cars_for(p_user uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' SET statement_timeout TO '8s'
AS $$
BEGIN
  IF coalesce(auth.role(), '') <> 'service_role' OR p_user IS NULL THEN RAISE EXCEPTION 'only for the person''s own assistant' USING ERRCODE = '42501'; END IF;
  RETURN (
    WITH own AS (SELECT c.vehicle_id, c.since, count(*) OVER () AS n FROM public.account_own_cars(p_user) c ORDER BY c.since DESC NULLS LAST, c.vehicle_id LIMIT 200)
    SELECT jsonb_build_object('as_of', now(), 'total', coalesce(max(o.n), 0), 'cars', coalesce(jsonb_agg(jsonb_build_object(
             'vehicle_id', v.id, 'year', v.year, 'make', v.make, 'model', v.model, 'vin', v.vin, 'public_page', coalesce(v.is_public, false), 'since', o.since,
             'my_photos', (SELECT count(*) FROM public.vehicle_images i WHERE i.vehicle_id = v.id AND i.user_id = p_user AND i.is_superseded IS NOT TRUE))
             ORDER BY o.since DESC NULLS LAST, v.id), '[]'::jsonb))
      FROM own o JOIN public.vehicles v ON v.id = o.vehicle_id);
END $$;
COMMENT ON FUNCTION public.my_cars_for(uuid) IS 'The cars that are one person''s own (account_own_cars), newest first, at most 200, with how many of their own photos are filed on each. For the connector''s service key, which passes the person the caller''s credential resolved to.';

CREATE OR REPLACE FUNCTION public.start_my_vehicle_for(p_user uuid, p_text text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp'
AS $$
BEGIN
  IF coalesce(auth.role(), '') <> 'service_role' OR p_user IS NULL THEN RAISE EXCEPTION 'only for the person''s own assistant' USING ERRCODE = '42501'; END IF;
  PERFORM set_config('request.jwt.claim.sub', p_user::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
  PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', p_user, 'role', 'authenticated')::text, true);
  RETURN public.start_my_vehicle(p_text);
END $$;
COMMENT ON FUNCTION public.start_my_vehicle_for(uuid, text) IS 'start_my_vehicle run as one person, for their own connected assistant: a private car from one line (year, make, model) or a VIN Nuke already holds, with the same hourly limit. Service key only.';

REVOKE ALL ON FUNCTION public.my_cars_for(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.start_my_vehicle_for(uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.my_cars_for(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.start_my_vehicle_for(uuid, text) TO service_role;
COMMIT;

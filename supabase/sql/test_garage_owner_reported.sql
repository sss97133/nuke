-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
-- PG17, empty disposable dm_refinement_* database only. Proves 20261225090300_garage_owner_reported.sql: a car someone
-- typed in as their own is 'owner_reported' to them, with or without photos; it is never 'owner', no recorded role loses
-- its word, nobody else is told, and the garage and the class price reader agree on which cars carry money.
-- Run: scripts/ci/run-db-contracts.sh test_garage_owner_reported.sql
\set ON_ERROR_STOP on
SET client_min_messages = notice;
DO $$ DECLARE r text; BEGIN
  IF current_database() NOT LIKE 'dm\_refinement\_%' OR current_setting('server_version_num')::int / 10000 <> 17
     OR EXISTS (SELECT 1 FROM pg_class WHERE relnamespace = 'public'::regnamespace) THEN
    RAISE EXCEPTION 'empty disposable PG17 dm_refinement database required';
  END IF;
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated', 'service_role'] LOOP
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I', r); END IF;
  END LOOP;
END $$;
CREATE FUNCTION public.t_assert(ok boolean, what text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF ok IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %', what; END IF; RAISE NOTICE 'ok: %', what; END $$;
CREATE SCHEMA auth;
GRANT USAGE ON SCHEMA public, auth TO anon, authenticated, service_role;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS
  $$ SELECT (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub')::uuid $$;
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS
  $$ SELECT nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role' $$;

-- Only the columns the two readers use. user_id is a stored copy of uploaded_by, as on production.
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, uploaded_by uuid, user_id uuid GENERATED ALWAYS AS (uploaded_by) STORED, owner_id uuid,
  profile_origin text, year integer, make text, model text, trim text, primary_image_url text, purchase_price numeric, image_count integer,
  is_public boolean, deleted_at timestamptz, merged_into_vehicle_id uuid REFERENCES public.vehicles);
CREATE TABLE public.vehicle_images (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid, vehicle_id uuid REFERENCES public.vehicles,
  image_url text, source text, ai_processing_status text, created_at timestamptz, taken_at timestamptz, is_superseded boolean);
CREATE TABLE public.vehicle_user_permissions (vehicle_id uuid REFERENCES public.vehicles, user_id uuid, role text, revoked_at timestamptz, is_active boolean);
CREATE TABLE public.ownership_verifications (vehicle_id uuid REFERENCES public.vehicles, user_id uuid, status text);
CREATE TABLE public.vehicle_ownerships (vehicle_id uuid REFERENCES public.vehicles, owner_profile_id uuid, is_current boolean);
CREATE TABLE public.discovered_vehicles (vehicle_id uuid REFERENCES public.vehicles, user_id uuid, is_active boolean, relationship_type text);
CREATE TABLE public.work_sessions (vehicle_id uuid REFERENCES public.vehicles, user_id uuid, session_date date);
CREATE TABLE public.vehicle_contributors (vehicle_id uuid REFERENCES public.vehicles, user_id uuid, status text);
CREATE TABLE public.vehicle_class_price (vehicle_id uuid REFERENCES public.vehicles, status text, value numeric, value_low numeric, value_high numeric,
  n integer, subject_coarse_class text, basis text, blocked_reason text, computed_at timestamptz);
CREATE TABLE public.vehicle_activity (vehicle_id uuid REFERENCES public.vehicles, last_activity_at timestamptz);
CREATE INDEX idx_vehicle_images_user_sync ON public.vehicle_images (user_id) INCLUDE (source, ai_processing_status, vehicle_id, created_at, taken_at);
CREATE INDEX idx_vehicle_images_created_at ON public.vehicle_images (vehicle_id, created_at DESC);
CREATE FUNCTION public.vehicle_image_gallery_eligible(public.vehicle_images) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT true $$;
\ir helpers/garage_photo_branch_live_20261224.sql
\ir ../migrations/20261224234000_garage_photo_branch.sql
-- The class price reader as it is live: it trusts the garage's word for which cars carry money.
CREATE FUNCTION public.get_vehicle_class_prices(p_vehicle_ids uuid[])
 RETURNS TABLE(vehicle_id uuid, status text, value numeric, value_low numeric, value_high numeric, n integer, subject_class text, basis text, blocked_reason text, computed_at timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET statement_timeout TO '10s'
AS $function$
BEGIN
  IF p_vehicle_ids IS NULL OR cardinality(p_vehicle_ids) > 500 THEN
    RAISE EXCEPTION 'get_vehicle_class_prices takes 0 to 500 vehicle ids' USING ERRCODE = '22023';
  END IF;
  RETURN QUERY
  WITH req AS (SELECT DISTINCT u AS id FROM unnest(p_vehicle_ids) u WHERE u IS NOT NULL),
  -- The garage's own tie: the vehicles get_user_garage returns to the caller's own account, with a relationship that
  -- carries money (its current_value gate); the service role reads any requested vehicle.
  tied AS (
    SELECT req.id FROM req WHERE coalesce(auth.role() = 'service_role', false)
    UNION
    SELECT g.vehicle_id FROM public.get_user_garage(auth.uid()) g
     WHERE auth.uid() IS NOT NULL AND g.relationship <> 'profile_record' AND g.vehicle_id IN (SELECT req.id FROM req)
  )
  SELECT p.vehicle_id, p.status, p.value, p.value_low, p.value_high, p.n, p.subject_coarse_class, p.basis,
         p.blocked_reason, p.computed_at
    FROM tied JOIN vehicle_class_price p ON p.vehicle_id = tied.id;
END;
$function$;
SELECT public.t_assert(
  (SELECT md5(prosrc) = '713a093f302de77d7bd3eba70e0d3f94' FROM pg_proc WHERE oid = 'public.get_user_garage(uuid)'::regprocedure)
  AND (SELECT md5(prosrc) = 'c099298c1f5bd032e0908247fab91f9d' FROM pg_proc WHERE oid = 'public.get_vehicle_class_prices(uuid[])'::regprocedure),
  'both readers start from the bodies read on production');

-- u(1) typed most of these in, u(2) typed one in that u(1) photographed, u(3) is a stranger.
CREATE FUNCTION public.u(n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('00000000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid $$;
INSERT INTO public.vehicles (id, uploaded_by, profile_origin, make, year, purchase_price, is_public, deleted_at, merged_into_vehicle_id)
SELECT public.u(100 + n), public.u(who), origin, what, 1960 + n, 1000 * n, n IN (4, 14), CASE WHEN what = 'deleted' THEN now() END,
       CASE WHEN what = 'merged' THEN public.u(113) END
FROM (VALUES (13, NULL, NULL, 'kept after a merge'),
  (1, 1, 'owner_typed', 'no photos'), (2, 1, 'owner_typed', 'photographed'), (3, 1, 'owner_typed', 'contributor'),
  (4, 1, 'owner_typed', 'permission'), (5, 1, 'owner_typed', 'title'), (15, 1, 'owner_typed', 'ownership row'),
  (6, 1, 'owner_typed', 'sold on'), (7, 1, 'owner_typed', 'consigned'), (8, 2, 'owner_typed', 'someone else''s'),
  (9, 1, 'user_input', 'added, not as mine'), (10, 1, NULL, 'no origin'), (11, 1, 'owner_typed', 'deleted'), (12, 1, 'owner_typed', 'merged'),
  (14, 1, 'owner_typed', 'public')) x(n, who, origin, what);
INSERT INTO public.vehicle_images (user_id, vehicle_id, image_url, created_at)
SELECT public.u(1), public.u(100 + n), 'img ' || n, now() - interval '3 days' FROM unnest(ARRAY[2, 8, 12]) n;
INSERT INTO public.vehicle_contributors VALUES (public.u(103), public.u(1), 'active');
INSERT INTO public.vehicle_user_permissions VALUES (public.u(104), public.u(1), 'owner', NULL, true),
  (public.u(106), public.u(1), 'previously_owned', NULL, true), (public.u(107), public.u(1), 'consigned', NULL, true);
INSERT INTO public.ownership_verifications VALUES (public.u(105), public.u(1), 'approved');
INSERT INTO public.vehicle_ownerships VALUES (public.u(115), public.u(1), true);
INSERT INTO public.vehicle_class_price (vehicle_id, status, value) SELECT id, 'priced', 7 * purchase_price FROM public.vehicles;
INSERT INTO public.vehicle_activity SELECT public.u(100 + n), now() - n * interval '1 day' FROM unnest(ARRAY[2, 9]) n;

CREATE TABLE public.t_seen (stage text, who text, o bigint, make text, relationship text, value numeric, paid numeric, rest jsonb, priced boolean);
CREATE TABLE public.t_shape (stage text, shape jsonb);
GRANT ALL ON public.t_seen TO authenticated, service_role;
CREATE FUNCTION public.t_record(p_stage text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE r record;
BEGIN
  FOR r IN SELECT * FROM (VALUES ('the person', 1, 1, 'authenticated'), ('the other account', 2, 2, 'authenticated'),
      ('a stranger', 3, 1, 'authenticated'), ('nobody signed in', NULL, 1, 'authenticated'), ('a job', NULL, 1, 'service_role')) x(who, n, asked, role) LOOP
    PERFORM set_config('request.jwt.claims', jsonb_strip_nulls(jsonb_build_object('sub', public.u(r.n), 'role', r.role))::text, true);
    EXECUTE format('SET LOCAL ROLE %I', r.role);
    INSERT INTO public.t_seen SELECT p_stage, r.who, g.ordinality, g.make, g.relationship, g.current_value, g.purchase_price,
        to_jsonb(g) - ARRAY['relationship', 'current_value', 'purchase_price'],
        EXISTS (SELECT FROM public.get_vehicle_class_prices(ARRAY[g.vehicle_id]))
      FROM public.get_user_garage(public.u(r.asked)) WITH ORDINALITY g;
    RESET ROLE;
  END LOOP;
  PERFORM set_config('request.jwt.claims', '', true);
  INSERT INTO public.t_shape SELECT p_stage, jsonb_build_array(prolang, provolatile, prosecdef, proisstrict, proparallel, procost, prorows, proconfig,
      proowner, proacl::text, pg_get_function_result(oid), pg_get_function_arguments(oid), obj_description(oid, 'pg_proc'))
    FROM pg_proc WHERE oid = 'public.get_user_garage(uuid)'::regprocedure;
END $$;
CREATE FUNCTION public.t_words(p_stage text, p_who text) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(make || '=' || relationship, ', ' ORDER BY make) FROM public.t_seen WHERE stage = p_stage AND who = p_who $$;

-- Before: a typed-in car has no word of its own.
SELECT public.t_record('before');
SELECT public.t_assert(public.t_words('before', 'the person') =
  'added, not as mine=profile_record, consigned=consigned, contributor=contributor, kept after a merge=documenting, no origin=profile_record, '
  'no photos=profile_record, ownership row=owner, permission=owner, photographed=documenting, public=profile_record, sold on=previously_owned, '
  'someone else''s=documenting, title=owner', 'before: a typed-in car is a profile added, or documented once photographed');
SELECT public.t_assert(public.t_words('before', 'the other account') = 'someone else''s=profile_record', 'before: the same for the other account');

\ir ../migrations/20261225090300_garage_owner_reported.sql
SELECT public.t_record('after');
\ir ../migrations/20261225090300_garage_owner_reported.sql
SELECT public.t_record('again');

SELECT public.t_assert(public.t_words('after', 'the person') =
  'added, not as mine=profile_record, consigned=consigned, contributor=owner_reported, kept after a merge=documenting, no origin=profile_record, '
  'no photos=owner_reported, ownership row=owner, permission=owner, photographed=owner_reported, public=owner_reported, sold on=previously_owned, '
  'someone else''s=documenting, title=owner', 'a typed-in car is reported by its owner; every recorded role, and every other car, keeps its word');
SELECT public.t_assert(public.t_words('after', 'a job') = public.t_words('after', 'the person'), 'a job reads the same words as the person');
SELECT public.t_assert(public.t_words('after', 'the other account') = 'someone else''s=owner_reported', 'each account reads it on the car it typed in, and only there');
SELECT public.t_assert(public.t_words('after', 'a stranger') = 'permission=owner' AND public.t_words('after', 'nobody signed in') = 'permission=owner',
  'nobody else is told, not even about a public car');
SELECT public.t_assert((SELECT count(*) FILTER (WHERE stage = 'before') = 8 AND count(*) FILTER (WHERE stage = 'after') = 8 FROM public.t_seen WHERE relationship = 'owner'),
  'no car becomes owned');
SELECT public.t_assert((SELECT count(*) = 29 AND bool_and(b.rest IS NOT DISTINCT FROM a.rest) FROM public.t_seen b
    FULL JOIN public.t_seen a ON a.who = b.who AND a.o = b.o AND a.stage = 'after' WHERE b.stage = 'before'),
  'same cars, same order and same other columns for every caller');
SELECT public.t_assert((SELECT count(*) = 2 FROM public.t_seen b JOIN public.t_seen a USING (who, make)
    WHERE b.stage = 'before' AND a.stage = 'after' AND who = 'the person' AND b.value IS NULL AND a.value IS NOT NULL AND a.paid IS NOT NULL)
  AND NOT EXISTS (SELECT FROM public.t_seen b JOIN public.t_seen a USING (who, make) WHERE b.stage = 'before' AND a.stage = 'after'
    AND (b.value IS NOT NULL OR a.relationship <> 'owner_reported') AND (b.value, b.paid) IS DISTINCT FROM (a.value, a.paid)),
  'only the reported cars without photos gain their price and what was paid');
SELECT public.t_assert(NOT EXISTS (SELECT FROM public.t_seen WHERE who IN ('the person', 'the other account') AND priced IS DISTINCT FROM (value IS NOT NULL)),
  'the class price reader answers for exactly the cars whose value the garage shows');
SELECT public.t_assert(NOT EXISTS (SELECT FROM public.t_seen a FULL JOIN public.t_seen b ON b.stage = 'again' AND a.who = b.who AND a.o = b.o
    WHERE a.stage = 'after' AND to_jsonb(a) - 'stage' IS DISTINCT FROM to_jsonb(b) - 'stage'), 'running it twice changes nothing');
SELECT public.t_assert((SELECT count(DISTINCT shape) = 1 AND count(*) = 3 FROM public.t_shape), 'settings, owner, grants, arguments and columns stay');

-- A body nobody has read is refused and left alone. The errors printed here are expected.
CREATE OR REPLACE FUNCTION public.get_user_garage(p_user_id uuid) RETURNS TABLE(vehicle_id uuid, year integer, make text, model text, trim_name text,
  image_url text, current_value numeric, purchase_price numeric, image_count bigint, relationship text, last_activity_at timestamptz)
  LANGUAGE sql STABLE AS $$ SELECT NULL::uuid, 1, '', '', '', '', 1::numeric, 1::numeric, 1::bigint, 'someone else''s change', now() $$;
\set ON_ERROR_STOP off
\ir ../migrations/20261225090300_garage_owner_reported.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT public.t_assert((SELECT prosrc LIKE '%someone else%' FROM pg_proc WHERE oid = 'public.get_user_garage(uuid)'::regprocedure),
  'a changed live body is refused, not overwritten');
\echo 'garage owner reported: pass'

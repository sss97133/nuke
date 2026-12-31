-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_vehicle_images_kept -f this-file.sql
-- Contract for 20261231235900_vehicle_images_kept.sql: the step from a marked copy to the photo that stays follows the whole
-- chain, stays on the car, ends on a loop and gives no row for a photo the gallery does not show; the sessions of a car show,
-- count and cover with those photos, each once, for a visitor whose row access hides the copy itself; a session with no photo
-- to show is left out, a set made by hand is not; a private car's photos stay with those who may read them.
-- guardrail-allow(center-key-fk): vehicle_images.vehicle_id: synthetic fixture table in a disposable test database
-- guardrail-allow(center-key-fk): image_sets.vehicle_id: synthetic fixture table in a disposable test database
-- guardrail-allow(center-key-fk): image_set_members.image_id: synthetic fixture table in a disposable test database
\set ON_ERROR_STOP on
SET client_min_messages = notice;
SET timezone = 'UTC';
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicle_images') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
END $$;
DO $$ BEGIN
  IF to_regrole('anon') IS NULL THEN CREATE ROLE anon; END IF;
  IF to_regrole('authenticated') IS NULL THEN CREATE ROLE authenticated; END IF;
  IF to_regrole('service_role') IS NULL THEN CREATE ROLE service_role BYPASSRLS; END IF;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;

-- the live shapes these functions read (2026-12-31), cut to the columns they touch, with the visitor's row access
CREATE TABLE public.vehicles(id uuid PRIMARY KEY, is_public boolean DEFAULT true, deleted_at timestamptz, owner_id uuid);
-- who may open a car, as live: everyone a public one, the server and those tied to it a private one, nobody a deleted one
CREATE SEQUENCE public.asked;
CREATE FUNCTION public.data_set_can_read_vehicle(p_vehicle uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT nextval('public.asked') > 0 AND EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = p_vehicle AND v.deleted_at IS NULL AND (v.is_public
    OR current_setting('request.jwt.claims', true)::jsonb ->> 'role' = 'service_role' OR (current_setting('request.jwt.claims', true)::jsonb ->> 'sub')::uuid = v.owner_id)) $$;
REVOKE ALL ON FUNCTION public.data_set_can_read_vehicle(uuid) FROM PUBLIC;
CREATE TABLE public.vehicle_images(id uuid PRIMARY KEY, vehicle_id uuid, image_url text, vision_gate_status text, exif_data jsonb,
  is_duplicate boolean DEFAULT false, duplicate_of uuid, is_superseded boolean DEFAULT false);
CREATE FUNCTION public.vehicle_image_gallery_eligible(public.vehicle_images) RETURNS boolean LANGUAGE sql STABLE AS
$$ SELECT coalesce(($1).is_duplicate, false) = false AND coalesce(($1).is_superseded, false) = false AND coalesce(($1).vision_gate_status, 'approved') = 'approved' $$;
CREATE TABLE public.image_sets(id uuid PRIMARY KEY, vehicle_id uuid, name text NOT NULL, created_at timestamptz DEFAULT now(), is_auto_session boolean DEFAULT false,
  session_type_key text, session_start timestamptz, session_end timestamptz, session_duration_minutes numeric, detection_method text, narrative text,
  predecessor_session_id uuid, successor_session_id uuid);
CREATE TABLE public.image_set_members(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), image_set_id uuid NOT NULL REFERENCES public.image_sets(id),
  image_id uuid NOT NULL REFERENCES public.vehicle_images(id), display_order integer DEFAULT 0, role text, UNIQUE (image_set_id, image_id));
CREATE TABLE public.session_type_taxonomy(canonical_key text PRIMARY KEY, display_label text NOT NULL, category text NOT NULL);
ALTER TABLE public.vehicle_images ENABLE ROW LEVEL SECURITY;
CREATE POLICY visitor ON public.vehicle_images FOR SELECT TO anon, authenticated USING (is_superseded IS NOT TRUE
  AND (vision_gate_status IS NULL OR vision_gate_status <> 'rejected_personal') AND EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = vehicle_id AND v.is_public));
CREATE POLICY owner ON public.vehicle_images FOR SELECT TO authenticated USING (EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = vehicle_id
  AND v.owner_id = (current_setting('request.jwt.claims', true)::jsonb ->> 'sub')::uuid));
GRANT SELECT ON public.vehicles, public.image_sets, public.image_set_members, public.session_type_taxonomy TO anon, authenticated, service_role;
GRANT SELECT ON public.vehicle_images TO service_role;
-- a visitor may not read every column of a photo, so a reader that runs as the visitor may not touch the whole row
GRANT SELECT (id, vehicle_id, image_url, vision_gate_status, is_duplicate, duplicate_of, is_superseded) ON public.vehicle_images TO anon, authenticated;

CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF condition IS NOT TRUE THEN RAISE EXCEPTION 'not ok: %', label; END IF; RAISE NOTICE 'ok: %', label; END $$;
CREATE FUNCTION pg_temp.i(n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('00000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
CREATE FUNCTION pg_temp.n(i uuid) RETURNS int LANGUAGE sql IMMUTABLE AS $$ SELECT right(i::text, 12)::int $$;
-- photo n of car n/100: marked as a copy of photo k, superseded, gate
CREATE FUNCTION pg_temp.photo(n int, k int DEFAULT NULL, superseded boolean DEFAULT false, gate text DEFAULT NULL, copy boolean DEFAULT NULL) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.vehicle_images(id, vehicle_id, image_url, is_duplicate, duplicate_of, is_superseded, vision_gate_status) -- ALLOW_RAW_TESTIMONY_WRITE: disposable fixture
  VALUES (pg_temp.i(n), pg_temp.i(9000 + n / 100), 'https://s/' || n, coalesce(copy, k IS NOT NULL), pg_temp.i(k), superseded, gate) $$;
-- set s of a car with photos in the order given; the photo named cover has the role
CREATE FUNCTION pg_temp.session(s int, car int, photos int[], cover int DEFAULT NULL, auto boolean DEFAULT true, kind text DEFAULT NULL) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.image_sets(id, vehicle_id, name, is_auto_session, session_type_key, session_start, session_end, session_duration_minutes)
  VALUES (pg_temp.i(s), pg_temp.i(9000 + car), 'set ' || s, auto, kind, timestamptz '2030-05-01 10:00+00' + s * interval '1 minute', timestamptz '2030-05-01 11:00+00', 7);
  INSERT INTO public.image_set_members(image_set_id, image_id, display_order, role) -- ALLOW_RAW_TESTIMONY_WRITE: disposable fixture
  SELECT pg_temp.i(s), pg_temp.i(p), o, CASE WHEN p = cover THEN 'cover' END FROM unnest(photos) WITH ORDINALITY u(p, o) $$;
SET check_function_bodies = off; -- the two readers come with the files below
-- the sessions of a car as 'set:count[photos]cover', in the order returned
CREATE FUNCTION pg_temp.sessions(car int, manual boolean DEFAULT false) RETURNS text LANGUAGE sql AS $$
  SELECT coalesce(string_agg(pg_temp.n(g.session_id) || ':' || g.image_count || '[' || coalesce((SELECT string_agg(pg_temp.n(p)::text, ',' ORDER BY o)
      FROM unnest(g.image_ids) WITH ORDINALITY u(p, o)), '') || ']' || coalesce(replace(g.cover_image_url, 'https://s/', ''), '-') || '/' || coalesce(pg_temp.n(g.cover_image_id)::text, '-'), ' ' ORDER BY g.ord), 'none')
    FROM public.get_vehicle_sessions(pg_temp.i(9000 + car), manual) WITH ORDINALITY g(session_id, session_name, session_type_key, session_type_label, session_type_category,
      session_start, session_end, duration_minutes, image_count, cover_image_url, cover_image_id, narrative, detection_method, is_auto_session, predecessor_session_id,
      successor_session_id, image_ids, ord) $$;
CREATE FUNCTION pg_temp.kept(photos int[]) RETURNS text LANGUAGE sql AS $$
  SELECT coalesce(string_agg(pg_temp.n(image_id) || '>' || pg_temp.n(kept_id), ' ' ORDER BY image_id), 'none')
    FROM public.vehicle_images_kept((SELECT array_agg(pg_temp.i(p)) FROM unnest(photos) p)) $$;
SET check_function_bodies = on;

INSERT INTO public.vehicles VALUES (pg_temp.i(9001), true, NULL, NULL), (pg_temp.i(9002), false, NULL, pg_temp.i(700)), (pg_temp.i(9003), true, NULL, NULL), (pg_temp.i(9004), true, now(), NULL);
INSERT INTO public.session_type_taxonomy VALUES ('teardown', 'Teardown', 'restoration');
SET client_min_messages = warning;
SELECT pg_temp.photo(111), pg_temp.photo(112, 111), pg_temp.photo(113, 112, true), pg_temp.photo(114), pg_temp.photo(115, 114, true),
       pg_temp.photo(116, gate => 'rejected_personal'), pg_temp.photo(117, 116), pg_temp.photo(301), pg_temp.photo(118, 301), pg_temp.photo(119, 120), pg_temp.photo(120, 119),
       pg_temp.photo(121, copy => true), pg_temp.photo(122, 111, copy => false), pg_temp.photo(211), pg_temp.photo(212, 211), pg_temp.photo(411), pg_temp.photo(412, 411);
SELECT pg_temp.session(501, 1, ARRAY[112, 113, 111], 113, kind => 'teardown'), pg_temp.session(502, 1, ARRAY[115]), pg_temp.session(503, 1, ARRAY[116, 117]),
       pg_temp.session(504, 1, ARRAY[118, 119, 120, 121]), pg_temp.session(505, 1, ARRAY[114, 111, 117, 122], 111), pg_temp.session(506, 1, ARRAY[]::int[], auto => false),
       pg_temp.session(507, 1, ARRAY[113], auto => false), pg_temp.session(508, 2, ARRAY[212]), pg_temp.session(509, 1, ARRAY[301, 118]), pg_temp.session(510, 1, ARRAY[]::int[]);
\i supabase/rollbacks/20261231235900_vehicle_images_kept_down.sql
SET client_min_messages = notice;

SELECT pg_temp.ok('the down file holds the body this change was made from', (SELECT left(md5(prosrc), 12) = '4db7bf6381b4' FROM pg_proc
  WHERE oid = 'public.get_vehicle_sessions(uuid,boolean)'::regprocedure));
SET ROLE anon;
SELECT pg_temp.ok('before: a session listed and counted its members as stored', pg_temp.sessions(1) LIKE '%502:1[115]-/115%');
RESET ROLE;
SET client_min_messages = warning;
\i supabase/migrations/20261231235900_vehicle_images_kept.sql
SET client_min_messages = notice;

-- the step
SELECT pg_temp.ok('a photo that is no copy stands for itself, a copy for the photo that stays, through the whole chain', pg_temp.kept(ARRAY[111, 112, 113, 114, 115]) = '111>111 112>111 113>111 114>114 115>114');
SELECT pg_temp.ok('a copy of a photo the gallery does not show has no row, nor has that photo', pg_temp.kept(ARRAY[116, 117]) = 'none');
SELECT pg_temp.ok('a photo that stays on another car does not stand in', pg_temp.kept(ARRAY[118]) = 'none');
SELECT pg_temp.ok('two copies that name each other, and a copy that names no photo, end with no row', pg_temp.kept(ARRAY[119, 120, 121]) = 'none');
SELECT pg_temp.ok('a name left behind on a photo that is no copy is not followed', pg_temp.kept(ARRAY[122]) = '122>122');
SELECT pg_temp.ok('one row for each photo asked, however often it is named', pg_temp.kept(ARRAY[112, 112, 999]) = '112>111');
DO $$ BEGIN
  PERFORM setval('public.asked', 100);
  PERFORM pg_temp.kept(ARRAY[111, 112, 113, 114, 115, 122, 301]);
END $$;
SELECT pg_temp.ok('who may open a car is asked once for each car, not once for each photo', (SELECT last_value = 102 FROM public.asked));
SELECT pg_temp.ok('no photo asked, no row', pg_temp.kept(ARRAY[]::int[]) = 'none' AND (SELECT count(*) = 0 FROM public.vehicle_images_kept(NULL)) AND (SELECT count(*) = 0 FROM public.vehicle_images_kept('{}')));
SET ROLE anon;
SELECT pg_temp.ok('a visitor follows a copy whose own row they may not read', (SELECT count(*) = 0 FROM public.vehicle_images WHERE id = pg_temp.i(113)) AND pg_temp.kept(ARRAY[113, 115]) = '113>111 115>114');

-- the sessions, as a visitor
SELECT pg_temp.ok('three members of one shot are one photo, and it is the cover', pg_temp.sessions(1) LIKE '501:1[111]111/111 %');
SELECT pg_temp.ok('a session of copies shows the photo that stays', pg_temp.sessions(1) LIKE '%502:1[114]114/114%');
SELECT pg_temp.ok('the order and the cover of the members carry over, and the count is the photos shown', pg_temp.sessions(1) LIKE '%505:3[114,111,122]111/111%');
SELECT pg_temp.ok('nothing else is listed: not a session of hidden photos, of loops, of another car''s photos, or of none', pg_temp.sessions(1) = '501:1[111]111/111 502:1[114]114/114 505:3[114,111,122]111/111');
SELECT pg_temp.ok('sets made by hand come only when asked for, an empty one too', pg_temp.sessions(1, true) = '501:1[111]111/111 502:1[114]114/114 505:3[114,111,122]111/111 506:0[]-/- 507:1[111]111/111');
SELECT pg_temp.ok('a visitor sees no session of a private car, and learns no step on it', pg_temp.sessions(2) = 'none' AND pg_temp.kept(ARRAY[211, 212]) = 'none');
SELECT pg_temp.ok('type, label, category and length are kept', (SELECT (session_type_key, session_type_label, session_type_category, duration_minutes) = ('teardown', 'Teardown', 'restoration', 7::numeric)
  FROM public.get_vehicle_sessions(pg_temp.i(9001)) WHERE session_id = pg_temp.i(501)) AND (SELECT (session_type_label, session_type_category) = ('Unclassified', 'documentation')
  FROM public.get_vehicle_sessions(pg_temp.i(9001)) WHERE session_id = pg_temp.i(502)));
RESET ROLE;
SET ROLE authenticated;
SET request.jwt.claims = '{"role": "authenticated", "sub": "00000000-0000-4000-8000-000000000701"}';
SELECT pg_temp.ok('someone else who is signed in sees none of it either', pg_temp.sessions(2) = 'none' AND pg_temp.kept(ARRAY[211, 212]) = 'none');
SET request.jwt.claims = '{"role": "authenticated", "sub": "00000000-0000-4000-8000-000000000700"}';
SELECT pg_temp.ok('its owner sees the session', pg_temp.sessions(2) = '508:1[211]211/211' AND pg_temp.kept(ARRAY[211, 212]) = '211>211 212>211');
RESET ROLE;
SET ROLE service_role;
SET request.jwt.claims = '{"role": "service_role"}';
SELECT pg_temp.ok('so does the server', pg_temp.sessions(2) = '508:1[211]211/211' AND pg_temp.kept(ARRAY[211, 212]) = '211>211 212>211');
SELECT pg_temp.ok('a deleted car gives nothing to anyone', pg_temp.kept(ARRAY[411, 412]) = 'none');
RESET ROLE;
RESET request.jwt.claims;

SELECT pg_temp.ok('the step runs with its own rights and a fixed path, the sessions with the caller''s', (SELECT bool_and(CASE proname WHEN 'vehicle_images_kept' THEN prosecdef ELSE NOT prosecdef END
  AND proconfig IS NOT DISTINCT FROM ARRAY['search_path=""'] AND provolatile = 's') AND count(*) = 2 FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND proname IN ('vehicle_images_kept', 'get_vehicle_sessions')));
SELECT pg_temp.ok('visitors, members and jobs may call both, the step by name and not through PUBLIC', (SELECT bool_and(has_function_privilege(r, f, 'execute')) FROM unnest(ARRAY['anon', 'authenticated', 'service_role']) r,
  unnest(ARRAY['public.vehicle_images_kept(uuid[])', 'public.get_vehicle_sessions(uuid,boolean)']) f)
  AND NOT EXISTS (SELECT 1 FROM pg_proc p, aclexplode(p.proacl) g WHERE p.oid = 'public.vehicle_images_kept(uuid[])'::regprocedure AND g.grantee = 0));

SET client_min_messages = warning;
\i supabase/rollbacks/20261231235900_vehicle_images_kept_down.sql
SET client_min_messages = notice;
SELECT pg_temp.ok('the down file takes both back', to_regprocedure('public.vehicle_images_kept(uuid[])') IS NULL AND (SELECT left(md5(prosrc), 12) = '4db7bf6381b4' AND proconfig IS NULL FROM pg_proc
  WHERE oid = 'public.get_vehicle_sessions(uuid,boolean)'::regprocedure));

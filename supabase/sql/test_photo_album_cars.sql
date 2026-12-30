-- Isolated PostgreSQL 17 contract for 20261230193000_photo_album_cars.sql: which car each phone album of a person stands for, and the fold
-- that writes it to the evidence store.
-- Invented people, cars, albums and photos in a disposable database. -- ALLOW_RAW_TESTIMONY_WRITE
--   scripts/ci/run-db-contracts.sh test_photo_album_cars.sql   (a superuser: the API sessions below switch session authorization)
-- Sections: a photo row meets the library; who is in an album; the verdicts; who may write; the first fold; again; a photo filed later; a car
-- leaves; cars merged and deleted; a changed number; an album gone; who may read; a second apply, a moved-on guard, the rollback.
\set ON_ERROR_STOP on
\set VERBOSITY terse
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
     OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty, disposable PG17 database named dm_refinement_*';
  END IF;
END $$;
SET TimeZone = 'UTC';
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
  IF NOT (SELECT rolbypassrls FROM pg_roles WHERE rolname = 'service_role') THEN ALTER ROLE service_role BYPASSRLS; END IF;  -- as live
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticator') THEN CREATE ROLE authenticator LOGIN NOINHERIT; END IF;
END $$;
GRANT anon, authenticated, service_role TO authenticator;
-- Live's default privileges: a new table is open to the API roles, a new function to service_role, until the migration says otherwise.
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON FUNCTIONS TO service_role;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
CREATE FUNCTION public.t_ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
  RAISE NOTICE 'PASS %', label;
END $$;
CREATE FUNCTION public.k(n integer) RETURNS uuid LANGUAGE sql IMMUTABLE RETURN md5(n::text)::uuid;
CREATE FUNCTION public.n(id uuid) RETURNS integer LANGUAGE sql IMMUTABLE AS $$ SELECT i FROM generate_series(1, 999) i WHERE k(i) = id $$;

CREATE SCHEMA auth;
CREATE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('request.jwt.claims', true), '')::jsonb $$;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT (auth.jwt() ->> 'sub')::uuid $$;
GRANT USAGE ON SCHEMA auth TO PUBLIC;

-- Live shapes (prod, 2026-12-30) of what the fold reads, with the foreign keys live has. Three links have none there:
-- guardrail-allow(center-key-fk): vehicles.merged_into_vehicle_id: disposable fixture; production has no foreign key on it (pg_constraint 2026-12-30)
-- guardrail-allow(center-key-fk): album_sync_map.vehicle_id: disposable fixture; production has no foreign key on it (pg_constraint 2026-12-30), and an album whose car is gone is a case below
-- guardrail-allow(center-key-fk): reattribution_audit.old_observation_id: disposable fixture; production has no foreign key on it (pg_constraint 2026-12-30)
CREATE TYPE public.vision_gate_status AS ENUM ('pending', 'approved', 'rejected_misattributed', 'rejected_personal');
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, year integer, make text, model text, status text DEFAULT 'active', deleted_at timestamptz, merged_into_vehicle_id uuid);
CREATE TABLE public.vehicle_images (id uuid PRIMARY KEY, user_id uuid, vehicle_id uuid REFERENCES public.vehicles (id) ON DELETE RESTRICT, source text, taken_at timestamptz, exif_data jsonb,
  is_superseded boolean, vision_gate_status public.vision_gate_status);
CREATE TABLE public.library_inventory (user_id uuid, asset_local_id text, creation_date timestamptz, PRIMARY KEY (user_id, asset_local_id));
CREATE TABLE public.image_sets (id uuid PRIMARY KEY, user_id uuid, name text, metadata jsonb, source_contract text, source_observed_at timestamptz);
CREATE TABLE public.album_sync_map (id uuid PRIMARY KEY, user_id uuid, apple_album_id text, apple_album_name text, vehicle_id uuid,
  image_set_id uuid REFERENCES public.image_sets (id) ON DELETE SET NULL, UNIQUE (user_id, apple_album_id));
ALTER TABLE public.album_sync_map ENABLE ROW LEVEL SECURITY;
CREATE POLICY "Users can manage own album map" ON public.album_sync_map USING (user_id = (SELECT auth.uid()));
CREATE TABLE public.canonical_makes (canonical_name text, display_name text);
CREATE TABLE public.make_alias_ref (alias_text text, canonical_make text, relation_type text, kind text, retired_at timestamptz);
CREATE TABLE public.reattribution_audit (old_observation_id uuid, new_vehicle_id uuid REFERENCES public.vehicles (id), reason text);
CREATE TABLE public.photo_adjacency_rules (rule_key text PRIMARY KEY, num_value numeric, text_values text[], enabled boolean NOT NULL DEFAULT true, note text NOT NULL,
  updated_at timestamptz NOT NULL DEFAULT now());
INSERT INTO public.photo_adjacency_rules (rule_key, num_value, note) VALUES ('window_s', 900, 'the filer''s own');
INSERT INTO public.canonical_makes VALUES ('Chevrolet', 'Chevrolet'), ('GMC', 'GMC'), ('Ford', 'Ford'), ('AM General', 'AM General'), ('Pontiac', 'Pontiac'), ('Rover', 'Rover'), ('Land Rover', 'Land Rover');
INSERT INTO public.make_alias_ref VALUES ('chevy', 'chevrolet', 'same_make', 'alias', NULL), ('am', 'am general', 'same_make', 'truncated_make', NULL);
CREATE FUNCTION public.make_canonical_key(p_make text, p_year integer DEFAULT NULL) RETURNS text LANGUAGE sql STABLE AS $$
  SELECT coalesce((SELECT r.canonical_make FROM public.make_alias_ref r WHERE r.alias_text = lower(btrim(p_make)) LIMIT 1), lower(btrim(p_make))) $$;
-- The live body, with the one merge it holds.
CREATE FUNCTION public.vehicle_merge_terminal(p_vehicle_id uuid) RETURNS uuid LANGUAGE plpgsql STABLE SET search_path TO 'public' AS $$
DECLARE c_held_merges CONSTANT uuid[] := ARRAY['eeb9fa61-01e8-49a6-8eab-a7cc0e23d30f']::uuid[]; v uuid := p_vehicle_id; v_next uuid; v_deleted_at timestamptz; v_status text;
BEGIN
  IF p_vehicle_id IS NULL THEN RETURN NULL; END IF;
  FOR i IN 1..10 LOOP
    IF v = ANY (c_held_merges) THEN RETURN NULL; END IF;
    SELECT x.merged_into_vehicle_id, x.deleted_at, x.status INTO v_next, v_deleted_at, v_status FROM vehicles x WHERE x.id = v;
    IF NOT FOUND THEN RETURN NULL; END IF;
    IF v_next IS NULL THEN
      IF v_deleted_at IS NOT NULL OR v_status IN ('deleted', 'merged') THEN RETURN NULL; END IF;
      RETURN v;
    END IF;
    v := v_next;
  END LOOP;
  RETURN NULL;
END $$;
\ir ../migrations/20261021220000_image_evidence_tables.sql
\ir ../migrations/20261126074500_evidence_guard_refuse_agent_decisions.sql
CREATE TEMP TABLE start_state AS SELECT md5(prosrc) AS body, proacl::text AS acl FROM pg_proc WHERE oid = 'public.evidence_writer_names()'::regprocedure;
\ir ../migrations/20261230193000_photo_album_cars.sql

-- A photo row meets the library ------------------------------------------------------------------------------------------------------------
-- Person 1's phone lists items a1..; person 2's phone has one of the same moment.
CREATE FUNCTION public.at(s numeric) RETURNS timestamptz LANGUAGE sql IMMUTABLE AS $$ SELECT '2031-05-01 12:00:00+00'::timestamptz + make_interval(secs => s::double precision) $$;
INSERT INTO public.library_inventory VALUES (k(1), 'a1', at(1.123)), (k(1), 'a2', at(2.500)), (k(1), 'a3', at(3.700)), (k(1), 'a4', at(4.200)), (k(1), 'a5', at(4.800)),
  (k(1), 'a6', at(5.000)), (k(1), 'a7', at(5.400)), (k(1), 'a8', NULL), (k(2), 'b1', at(9.250));
INSERT INTO public.vehicle_images (id, user_id, source, taken_at, exif_data, is_superseded) VALUES
  (k(101), k(1), 'capture_relay_ios', at(700), '{"uuid": "a1"}', NULL),      -- the phone's id decides, whatever the time says
  (k(102), k(1), 'user_upload', at(2.500), NULL, false),                      -- the same millisecond
  (k(103), k(1), 'user_upload', at(2.499), NULL, false),                      -- cut down one
  (k(104), k(1), 'user_upload', at(2.501), NULL, false),                      -- rounded up one
  (k(105), k(1), 'user_upload', at(2.502), NULL, false),                      -- two away is another moment
  (k(106), k(1), 'user_upload', at(3), NULL, false),                          -- a whole second with one item in it
  (k(107), k(1), 'user_upload', at(4), NULL, false),                          -- a whole second with two
  (k(108), k(1), 'user_upload', at(5), NULL, false),                          -- a whole second, and an item of that exact millisecond
  (k(109), k(1), 'user_upload', at(9.250), NULL, false),                      -- another person's item
  (k(110), k(1), 'user_upload', at(2.500), NULL, true),                       -- a superseded row
  (k(111), k(1), 'iphoto', at(2.500), '{"uuid": "a1"}', false),               -- an id that is not the phone's: the time decides
  (k(112), k(1), 'capture_relay_ios', NULL, '{"uuid": "zz"}', false),         -- an id the library list does not hold yet
  (k(113), k(1), 'user_upload', NULL, NULL, false);
SELECT public.t_ok('a row meets its library item by id, then by the millisecond, then by the second', (
  SELECT string_agg(n(i.image_id) || i.item || left(i.met_by, 1), ' ' ORDER BY i.image_id = k(107), n(i.image_id), i.item) FROM public.photo_library_items(k(1)) i)
  = '101a1i 102a2t 103a2t 104a2t 106a3s 108a6t 111a2t 112zzi 107a4s 107a5s');

-- Who is in an album -----------------------------------------------------------------------------------------------------------------------
CREATE FUNCTION public.t_album(n integer, person integer, name text, items text[], said timestamptz DEFAULT '2031-06-02 03:04:05+00') RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.image_sets VALUES (k(n + 100), k(person), name, jsonb_build_object('capture', jsonb_build_object('album', jsonb_build_object('name', name,
    'photos', (SELECT coalesce(jsonb_agg(jsonb_build_object('local_id', i)), '[]') FROM unnest(items) i)))), 'photokit_album_v1', said);
  INSERT INTO public.album_sync_map VALUES (k(n), k(person), 'ios-source:x:' || n, name, NULL, k(n + 100)) $$;
SELECT public.t_album(201, 1, 'Holiday', ARRAY['a1', 'a2', 'a4']), public.t_album(202, 1, 'Dogs', ARRAY['a4', 'a5', 'zz']);
SELECT public.t_ok('a row is in an album only when every item it can be is in it', (
  SELECT string_agg(n(m.album_id) || ':' || n(m.image_id), ' ' ORDER BY n(m.album_id), n(m.image_id)) FROM public.photo_album_members(k(1)) m)
  = '201:101 201:102 201:103 201:104 201:111 202:107 202:112');
SELECT public.t_ok('two rows of one picture say so', (SELECT count(DISTINCT m.picture) = 2 FROM public.photo_album_members(k(1)) m WHERE m.album_id = k(201)));
SELECT public.t_ok('another person has none of it', NOT EXISTS (SELECT 1 FROM public.photo_album_members(k(2))));

-- The verdicts, person 3 -------------------------------------------------------------------------------------------------------------------
INSERT INTO public.vehicles (id, year, make, status, deleted_at, merged_into_vehicle_id) VALUES
  (k(1), 1955, 'Chevrolet', 'active', NULL, NULL), (k(2), 1956, 'GMC', 'active', NULL, NULL), (k(3), 1947, 'Ford', 'active', NULL, NULL), (k(4), 1955, 'Chevy', 'merged', now(), k(1)),
  (k(5), 1955, 'Chevrolet', 'active', now(), NULL), (k(6), NULL, NULL, 'active', NULL, NULL), (k(7), 1951, 'Pontiac', 'active', NULL, NULL), (k(8), 1951, 'Land Rover', 'active', NULL, NULL);
-- One album from a list of filings: cars[i] is the car picture i is on.
CREATE FUNCTION public.t_filed(n integer, name text, cars integer[]) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.vehicle_images (id, user_id, vehicle_id, source, exif_data) SELECT md5(n || '/' || i)::uuid, k(3), k(cars[i]), 'capture_relay_ios', jsonb_build_object('uuid', n || '/' || i)
    FROM generate_subscripts(cars, 1) i;
  SELECT public.t_album(n, 3, name, (SELECT array_agg(n || '/' || i) FROM generate_subscripts(cars, 1) i)) $$;
SELECT public.t_filed(301, '1955 Chevy 3100 green', '{1,1,1,1,1}'), public.t_filed(302, ' 1955 chevrolet 3100', '{1,1,1,1}'), public.t_filed(303, '1955 Chevrolet 3100', '{1,1,1,1,1,1,1,1,3,3}'),
  public.t_filed(304, '1955 Chevrolet 3100', '{1,1,1,1,1,1,1,3,3}'), public.t_filed(305, '1955 Chevrolet 150', '{2,2,2,2,2}'), public.t_filed(306, '1958 GMC 150', '{2,2,2,2,2}'),
  public.t_filed(307, '1955 Ford', '{1,1,1,1,1}'), public.t_filed(308, '1947 mystery', '{6,6,6,6,6}'), public.t_filed(309, 'Paint work', '{3,3,3,3,3,3}'), public.t_filed(310, '1955', '{1,1,1,1,1}'),
  public.t_filed(311, '1955 Chevrolet 3100', '{4,4,4,1,1}'), public.t_filed(312, '1955 Chevrolet 3100', '{5,5,5,5,5,1}'), public.t_filed(313, '1951 trans am', '{7,7,7,7,7}'), public.t_filed(314, '1951 land rover', '{8,8,8,8,8}');
SELECT public.t_album(315, 3, '1955 Chevrolet 3100 nothing in it', '{}'), public.t_album(316, 3, '1955 Chevrolet 3100 not here yet', '{q1,q2}'), public.t_album(317, 3, 'Cats', '{q3}');
INSERT INTO public.album_sync_map VALUES (k(318), k(3), 'from-the-mac', '1955 Chevrolet 3100', k(999), NULL);  -- no list was ever sent, and its car is gone
CREATE FUNCTION public.t_said(person integer) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(concat_ws(' ', n(c.album_id), c.verdict, coalesce(n(c.vehicle_id)::text, '-') || CASE WHEN c.is_lead THEN '*' ELSE '' END, c.on_car || '/' || c.filed,
           CASE WHEN c.on_gone_car > 0 THEN 'gone ' || c.on_gone_car END), E'\n' ORDER BY n(c.album_id), NOT c.is_lead, n(c.vehicle_id)) FROM public.photo_album_cars(k(person)) c $$;
SELECT public.t_ok('each album gets its verdict and its counts', public.t_said(3) = concat_ws(E'\n', '301 settled 1* 5/5', '302 too_few 1* 4/4', '303 settled 1* 8/10', '303 settled 3 2/10',
  '304 several_cars 1* 7/9', '304 several_cars 3 2/9', '305 settled 2* 5/5', '306 name_contradicts 2* 5/5', '307 name_contradicts 1* 5/5', '308 name_contradicts 6* 5/5', '309 no_car_named 3* 6/6',
  '310 no_car_named 1* 5/5', '311 settled 1* 5/5', '312 too_few 1* 1/1 gone 5', '313 settled 7* 5/5', '314 settled 8* 5/5', '315 too_few -* 0/0', '316 too_few -* 0/0', '317 no_car_named -* 0/0'));
SELECT public.t_ok('the name check says what it could not check', (SELECT array_agg(n(c.album_id) || coalesce(c.year_fits::text, '?') || coalesce(c.make_fits::text, '?') ORDER BY n(c.album_id))
  FROM public.photo_album_cars(k(3)) c WHERE c.is_lead AND n(c.album_id) IN (301, 305, 306, 307, 308, 309, 313, 314))
  = '{301truetrue,305truetrue,306falsetrue,307truefalse,308??,309??,313true?,314truetrue}');
SELECT public.t_ok('listed and met are counted apart', (SELECT bool_and(c.listed = 2 AND c.met = 0) FROM public.photo_album_cars(k(3)) c WHERE c.album_id = k(316)));
BEGIN;
-- Three rows of one picture are one filing; the same picture on a second car is a filing there too.
INSERT INTO public.vehicle_images (id, user_id, vehicle_id, source, exif_data) SELECT md5('again' || i)::uuid, k(3), k(1), 'capture_relay_ios', '{"uuid": "302/1"}' FROM generate_series(1, 3) i;
INSERT INTO public.vehicle_images (id, user_id, vehicle_id, source, exif_data) SELECT md5('both' || i)::uuid, k(3), k(3), 'capture_relay_ios', jsonb_build_object('uuid', '301/' || i) FROM generate_series(1, 4) i;
SELECT public.t_ok('copies are not witnesses, and a picture on two cars settles neither', public.t_said(3) ~ '302 too_few 1\* 4/4' AND public.t_said(3) ~ '301 several_cars 1\* 5/9\n301 several_cars 3 4/9');
ROLLBACK;
BEGIN;
-- A filing the album itself made, a photo refused from its car, a superseded row: none counts.
INSERT INTO public.reattribution_audit SELECT md5('301/1')::uuid, k(1), 'signal=device_album_map; confidence=0.9';
UPDATE public.vehicle_images SET vision_gate_status = 'rejected_misattributed' WHERE id = md5('303/1')::uuid;
UPDATE public.vehicle_images SET is_superseded = true WHERE id = md5('305/1')::uuid;
SELECT public.t_ok('an album is no witness for itself, nor is a refused photo', public.t_said(3) ~ '301 too_few 1\* 4/4' AND public.t_said(3) ~ '303 several_cars 1\* 7/9' AND public.t_said(3) ~ '305 too_few 2\* 4/4');
ROLLBACK;
BEGIN;
UPDATE public.photo_adjacency_rules SET enabled = false WHERE rule_key = 'album_same_make';
SELECT public.t_ok('without the twin makes, two known makes that differ contradict', public.t_said(3) ~ '305 name_contradicts');
UPDATE public.photo_adjacency_rules SET enabled = false WHERE rule_key = 'album_least_filings';
SELECT public.t_ok('a rule switched off settles nothing', public.t_said(3) !~ 'settled');
ROLLBACK;

-- Who may write ----------------------------------------------------------------------------------------------------------------------------
\set ON_ERROR_STOP off
SELECT public.fold_photo_evidence(k(3));
SELECT public.t_ok('the owner''s own session is refused', :'LAST_ERROR_MESSAGE' LIKE '%only by the evidence writers through the API%');
SET SESSION AUTHORIZATION authenticator;
SET ROLE authenticated;
SELECT public.fold_photo_evidence(public.k(3));
\set one :LAST_ERROR_MESSAGE
SET ROLE service_role;
SELECT public.fold_photo_album_cars(public.k(3));
\set two :LAST_ERROR_MESSAGE
SELECT public.fold_photo_evidence(NULL);
\set three :LAST_ERROR_MESSAGE
DO $$ BEGIN PERFORM public.fold_photo_evidence(public.k(3)); END $$;
\set four :LAST_ERROR_MESSAGE
RESET ROLE;
RESET SESSION AUTHORIZATION;
\set ON_ERROR_STOP on
SELECT public.t_ok('a signed-in person may not run it', :'one' LIKE 'permission denied%'), public.t_ok('the service may not run the step alone', :'two' LIKE 'permission denied%'),
  public.t_ok('it asks whose photos', :'three' LIKE '%name the person%'), public.t_ok('nor may other code call it for the service', :'four' LIKE '%not an evidence writer%');
SELECT public.t_ok('none of that wrote a row', NOT EXISTS (SELECT 1 FROM public.evidence_links) AND NOT EXISTS (SELECT 1 FROM public.evidence_runs));

-- The first fold ---------------------------------------------------------------------------------------------------------------------------
-- As a job calls it: the API's session, the service role, the function at the top.
\set as_job 'SET SESSION AUTHORIZATION authenticator; SET ROLE service_role;'
\set as_me 'RESET ROLE; RESET SESSION AUTHORIZATION;'
:as_job
SELECT public.fold_photo_evidence(public.k(3)) AS said \gset
:as_me
CREATE FUNCTION public.t_rows(person integer) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(concat_ws(' ', n(v.album_id), v.verdict, coalesce(n(v.vehicle_id)::text, '-') || CASE WHEN v.is_lead THEN '*' ELSE '' END, v.on_car || '/' || v.filed,
           CASE WHEN v.on_gone_car > 0 THEN 'gone ' || v.on_gone_car END), E'\n' ORDER BY n(v.album_id), NOT v.is_lead, n(v.vehicle_id)) FROM public.v_photo_album_cars v WHERE v.user_id = k(person) $$;
SELECT public.t_ok('the rows are the fold', public.t_rows(3) = public.t_said(3));
SELECT public.t_ok('it says what it wrote', :'said'::jsonb -> 'album_cars' @> '{"albums": 17, "settled": 6, "several_cars": 1, "name_contradicts": 3, "too_few": 4, "no_car_named": 3, "rows_written": 19, "rows_ended": 0}');
SELECT public.t_ok('one run, closed, with the numbers it judged by', (SELECT count(*) = 1 AND bool_and(r.status = 'done' AND r.pass = 'photos_album' AND r.user_id = k(3)
  AND r.config @> '{"album_least_filings": 5, "album_share": 0.8, "album_year_within": 1, "album_same_make": ["chevrolet", "gmc"]}' AND r.id = (:'said'::jsonb #>> '{album_cars,run_id}')::uuid
  AND r.counts = (:'said'::jsonb -> 'album_cars') - 'run_id') FROM public.evidence_runs r));
SELECT public.t_ok('a row carries its counts, its rule, its source and when the phone sent it', (SELECT l.role = 'supports' AND l.confidence = 0.75 AND l.source_key = 'album_sync_map:' || k(303)
  AND l.evidence = jsonb_build_array(jsonb_build_object('kind', 'photos_album', 'ref', k(403), 'rule', 'album_car.v1/5/0.8/1', 'verdict', 'settled', 'lead', true, 'listed', 10, 'met', 10, 'filed', 10, 'on_car', 8,
    'share', 0.8, 'cars', 2, 'on_gone_car', 0, 'year_fits', true, 'make_fits', true, 'read_at', '2031-06-02T03:04:05+00:00'))
  FROM public.evidence_links l WHERE l.source_row_id = k(303) AND l.vehicle_id = k(1)));
SELECT public.t_ok('only a settled car is supported, and only a contradicted one spoken against', (SELECT bool_and((l.role = 'supports') = (v.verdict = 'settled' AND v.is_lead)
  AND (l.role = 'contradicts') = (v.verdict = 'name_contradicts' AND v.is_lead)) FROM public.evidence_links l JOIN public.v_photo_album_cars v ON v.link_id = l.id));
SELECT public.t_ok('no row names a car that is gone, and the album whose list never came has none', NOT EXISTS (SELECT 1 FROM public.evidence_links l WHERE l.vehicle_id IS NOT NULL
  AND public.vehicle_merge_terminal(l.vehicle_id) IS DISTINCT FROM l.vehicle_id) AND NOT EXISTS (SELECT 1 FROM public.evidence_links l WHERE l.source_row_id = k(318)));
SELECT public.t_ok('no photo, car or album was touched', (SELECT count(*) = 0 FROM public.album_sync_map a WHERE a.vehicle_id IS NOT NULL AND a.id <> k(318)));

-- Again ------------------------------------------------------------------------------------------------------------------------------------
CREATE TEMP TABLE before AS SELECT * FROM public.evidence_links;
:as_job
SELECT public.fold_photo_evidence(public.k(3)) AS said \gset
SELECT public.fold_photo_evidence(public.k(9)) AS nobody \gset
SELECT public.fold_photo_evidence(public.k(9)) AS nobody_again \gset
:as_me
SELECT public.t_ok('nothing changed, so nothing is written', :'said'::jsonb -> 'album_cars' @> '{"albums": 17, "rows_written": 0, "rows_ended": 0}' AND NOT :'said'::jsonb -> 'album_cars' ? 'run_id'
  AND NOT EXISTS (SELECT 1 FROM public.evidence_links l FULL JOIN before b ON b.id = l.id WHERE to_jsonb(l) IS DISTINCT FROM to_jsonb(b)));
SELECT public.t_ok('a first look that finds nothing still leaves its run, and the next look the same day does not', (SELECT count(*) = 1 FROM public.evidence_runs WHERE user_id = k(9))
  AND :'nobody'::jsonb -> 'album_cars' @> '{"albums": 0, "rows_written": 0}' AND NOT :'nobody_again'::jsonb -> 'album_cars' ? 'run_id');

-- A photo filed later, a car that leaves, a car merged, a car deleted ------------------------------------------------------------------------
INSERT INTO public.vehicle_images (id, user_id, vehicle_id, source, exif_data) VALUES (k(120), k(3), k(1), 'capture_relay_ios', '{"uuid": "q1"}');
UPDATE public.vehicle_images SET vehicle_id = k(1) WHERE id IN (md5('303/9')::uuid, md5('303/10')::uuid);
UPDATE public.vehicles SET status = 'merged', deleted_at = now(), merged_into_vehicle_id = k(1) WHERE id = k(3);  -- 304 and 309 rest on it
UPDATE public.vehicles SET deleted_at = now() WHERE id = k(7);                                                     -- 313 rests on it
:as_job
SELECT public.fold_photo_evidence(public.k(3)) AS said \gset
:as_me
SELECT public.t_ok('the rows follow', public.t_rows(3) = public.t_said(3) AND public.t_rows(3) ~ '303 settled 1\* 10/10\n304 settled 1\* 9/9\n305' AND public.t_rows(3) ~ '309 no_car_named 1\* 6/6'
  AND public.t_rows(3) ~ '313 too_few -\* 0/0 gone 5' AND public.t_rows(3) ~ '316 too_few 1\* 1/1');
SELECT public.t_ok('only the albums that changed were written', :'said'::jsonb -> 'album_cars' @> '{"rows_written": 5, "rows_ended": 7}'
  AND (SELECT count(*) = 12 FROM public.evidence_links l JOIN before b ON b.id = l.id WHERE to_jsonb(l) = to_jsonb(b)));
SELECT public.t_ok('an ended row points at what replaced it, and is otherwise as it was', (SELECT bool_and(s.superseded_by IS NULL AND s.source_key = l.source_key AND l.superseded_at IS NOT NULL
    AND to_jsonb(l) - 'superseded_by' - 'superseded_at' = to_jsonb(b) - 'superseded_by' - 'superseded_at') AND count(*) = 7
  FROM public.evidence_links l JOIN before b ON b.id = l.id LEFT JOIN public.evidence_links s ON s.id = l.superseded_by WHERE l.superseded_by IS NOT NULL));
SELECT public.t_ok('a car that left has its row ended by the album''s leading row', (SELECT s.vehicle_id = k(1) AND s.supersedes <> l.id FROM public.evidence_links l JOIN public.evidence_links s ON s.id = l.superseded_by
  WHERE l.source_row_id = k(303) AND l.vehicle_id = k(3)));
SELECT public.t_ok('a car that stays names its row before', (SELECT count(*) = 2 FROM public.evidence_links s JOIN before b ON b.id = s.supersedes AND b.vehicle_id IS NOT DISTINCT FROM s.vehicle_id AND b.source_key = s.source_key));

-- A changed number, a new list, an album gone ------------------------------------------------------------------------------------------------
UPDATE public.photo_adjacency_rules SET num_value = 4 WHERE rule_key = 'album_least_filings';
:as_job
SELECT public.fold_photo_evidence(public.k(3)) AS said \gset
:as_me
SELECT public.t_ok('a changed number rewrites every row under it', public.t_rows(3) ~ '302 settled 1\* 4/4' AND (SELECT bool_and(v.rule = 'album_car.v1/4/0.8/1') AND count(*) = 17 FROM public.v_photo_album_cars v WHERE v.user_id = k(3)));
SELECT public.t_album(320, 3, '1955 Chevrolet 3100', ARRAY['301/1', '301/2'], '2031-07-02 00:00:00+00');
UPDATE public.album_sync_map SET image_set_id = k(420) WHERE id = k(301);  -- the phone sent album 301 again, now with two photos
DELETE FROM public.album_sync_map WHERE id IN (k(320), k(305));
:as_job
SELECT public.fold_photo_evidence(public.k(3)) AS said \gset
SELECT public.fold_photo_evidence(public.k(3)) AS again \gset
:as_me
SELECT public.t_ok('the newest list counts, and an album that left the map ends its rows once', public.t_rows(3) ~ '301 too_few 1\* 2/2' AND (SELECT v.read_at = '2031-07-02 00:00:00+00' FROM public.v_photo_album_cars v WHERE v.album_id = k(301))
  AND (SELECT array_agg(v.verdict) = '{album_gone}' AND bool_and(v.vehicle_id IS NULL AND v.album_name IS NULL) FROM public.v_photo_album_cars v WHERE v.album_id = k(305))
  AND :'said'::jsonb -> 'album_cars' @> '{"rows_written": 2, "rows_ended": 2, "album_gone": 1}' AND :'again'::jsonb -> 'album_cars' @> '{"rows_written": 0}');
SELECT public.t_ok('there is one current row for an album and car', NOT EXISTS (SELECT 1 FROM public.evidence_links WHERE superseded_by IS NULL GROUP BY source_key, vehicle_id HAVING count(*) > 1)
  AND NOT EXISTS (SELECT 1 FROM public.evidence_links GROUP BY supersedes HAVING supersedes IS NOT NULL AND count(*) > 1));

-- Who may read -----------------------------------------------------------------------------------------------------------------------------
SET SESSION AUTHORIZATION authenticator;
SET ROLE authenticated;
SELECT set_config('request.jwt.claims', jsonb_build_object('sub', public.k(3), 'role', 'authenticated')::text, false) \g /dev/null
SELECT count(*) AS mine, count(album_name) AS named FROM public.v_photo_album_cars \gset
SELECT set_config('request.jwt.claims', jsonb_build_object('sub', public.k(1), 'role', 'authenticated')::text, false) \g /dev/null
SELECT count(*) AS theirs FROM public.v_photo_album_cars \gset
SET ROLE anon;
\set ON_ERROR_STOP off
SELECT count(*) FROM public.v_photo_album_cars;
\set anon_said :LAST_ERROR_MESSAGE
\set ON_ERROR_STOP on
:as_me
SELECT set_config('request.jwt.claims', '', false) \g /dev/null
SELECT public.t_ok('a person reads their own albums and nobody else''s', :mine = 17 AND :named = 16 AND :theirs = 0), public.t_ok('a visitor reads none', :'anon_said' LIKE 'permission denied%');
SELECT public.t_ok('the functions are the service''s alone', (SELECT bool_and(NOT has_function_privilege('anon', p.oid, 'EXECUTE') AND NOT has_function_privilege('authenticated', p.oid, 'EXECUTE')
    AND has_function_privilege('service_role', p.oid, 'EXECUTE') = (p.proname <> 'fold_photo_album_cars')) AND count(*) = 5
  FROM pg_proc p WHERE p.proname IN ('photo_library_items', 'photo_album_members', 'photo_album_cars', 'fold_photo_album_cars', 'fold_photo_evidence')));

-- A second apply, a moved-on guard, the rollback ---------------------------------------------------------------------------------------------
CREATE TEMP TABLE kept AS SELECT * FROM public.evidence_links;
SELECT public.t_ok('the writers'' list gained one name and lost none', (SELECT array_length(public.evidence_writer_names(), 1) = 18 AND 'fold_photo_evidence' = ANY (public.evidence_writer_names())
  AND NOT 'decide_evidence' = ANY (public.evidence_writer_names())));
\ir ../migrations/20261230193000_photo_album_cars.sql
SELECT public.t_ok('a second apply keeps a number somebody changed', (SELECT num_value = 4 FROM public.photo_adjacency_rules WHERE rule_key = 'album_least_filings'));
\ir ../rollbacks/20261230193000_photo_album_cars_down.sql
SELECT public.t_ok('the rollback takes the fold away and gives the list back', (SELECT md5(p.prosrc) = s.body AND p.proacl::text = s.acl FROM pg_proc p, start_state s WHERE p.oid = 'public.evidence_writer_names()'::regprocedure)
  AND to_regproc('public.fold_photo_evidence') IS NULL AND to_regproc('public.fold_photo_album_cars') IS NULL AND to_regproc('public.photo_album_cars') IS NULL
  AND to_regproc('public.photo_album_members') IS NULL AND to_regproc('public.photo_library_items') IS NULL AND to_regclass('public.v_photo_album_cars') IS NULL
  AND (SELECT array_agg(rule_key) = '{window_s}' FROM public.photo_adjacency_rules));
SELECT public.t_ok('and keeps what was written', NOT EXISTS (SELECT 1 FROM public.evidence_links l FULL JOIN kept k ON k.id = l.id WHERE to_jsonb(l) IS DISTINCT FROM to_jsonb(k)));
CREATE OR REPLACE FUNCTION public.evidence_caller_check(p_table text) RETURNS text LANGUAGE sql AS $$ SELECT 'service_role:anything' $$;
\set ON_ERROR_STOP off
\ir ../migrations/20261230193000_photo_album_cars.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT public.t_ok('it stops at a guard somebody else changed', to_regproc('public.fold_photo_evidence') IS NULL);

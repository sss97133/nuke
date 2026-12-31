-- Contract: the photographs of places and beaches, their one writer and their weekly check (20261230173500, 20261230184500). Run in a fresh database.
-- Every place, address and photographer here is invented.
\set ON_ERROR_STOP on
DO $$
DECLARE r text;
BEGIN
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated', 'service_role'] LOOP
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I', r); END IF;
  END LOOP;
END
$$;
CREATE SCHEMA island;
GRANT USAGE ON SCHEMA island TO service_role;
-- grants as on the server: these roles get everything on a new table or view in public, and may run a new function
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO anon, authenticated, service_role;
\ir ../migrations/20261014214500_view_write_guard.sql
CREATE TABLE public.organizations (id uuid PRIMARY KEY, business_name text, phone text, address text, city text, website text, source_url text,
  latitude numeric, longitude numeric, metadata jsonb NOT NULL DEFAULT '{}', created_at timestamptz NOT NULL DEFAULT '2026-07-04');
CREATE TABLE public.concierge_supply_stbarth (org_id uuid, name text, city text, subcategory text, website text, instagram text, lead_image text);
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigserial PRIMARY KEY, jobname text UNIQUE, schedule text, command text);
CREATE FUNCTION cron.schedule(n text, s text, c text) RETURNS bigint LANGUAGE sql AS
$$ INSERT INTO cron.job (jobname, schedule, command) VALUES (n, s, c) RETURNING jobid $$;
CREATE FUNCTION cron.unschedule(i bigint) RETURNS boolean LANGUAGE sql AS $$ DELETE FROM cron.job WHERE jobid = i RETURNING true $$;
CREATE TABLE public.registered (jobname text, runs_per_hour int, defined_in text);
CREATE FUNCTION public.job_registry_register(p_jobname text, p_owner text, p_purpose text, p_max_runtime_ms integer, p_max_runs_per_hour integer,
  p_max_failure_rate numeric, p_failure_window interval, p_max_daily_db_share numeric, p_budget_basis text, p_actor text, p_failure_is_signal boolean DEFAULT false,
  p_min_runs_for_rate integer DEFAULT 3, p_defined_in text DEFAULT NULL) RETURNS void LANGUAGE sql AS
$$ INSERT INTO public.registered VALUES (p_jobname, p_max_runs_per_hour, p_defined_in) $$;
CREATE TABLE public.done_checks (key text PRIMARY KEY, expectation text NOT NULL, count_sql text NOT NULL, said_done_in text NOT NULL, stall_days int NOT NULL DEFAULT 3);
CREATE TABLE public.job_assay_readings (jobname text PRIMARY KEY, reading jsonb, assayed_at timestamptz, elapsed_ms int, attempted_at timestamptz,
  attempt_error text, refresh_every interval NOT NULL, fresh_for interval NOT NULL, run_started_at timestamptz);
-- pg_net: a question gets a number, the answer lands later under it
CREATE SCHEMA net;
CREATE TABLE net.asked (id bigserial PRIMARY KEY, url text, headers jsonb, waits int);
CREATE TABLE net._http_response (id bigint, status_code int, content_type text, headers jsonb, content text, timed_out boolean, error_msg text, created timestamptz DEFAULT now());
CREATE FUNCTION net.http_get(url text, params jsonb DEFAULT '{}', headers jsonb DEFAULT '{}', timeout_milliseconds int DEFAULT 5000) RETURNS bigint LANGUAGE sql AS
$$ INSERT INTO net.asked (url, headers, waits) VALUES ($1, $3, $4) RETURNING id $$;

-- places the older migrations name, as test_island_place_contacts.sql has them
INSERT INTO public.organizations (id, business_name, phone, address, city, website, latitude, longitude, metadata) VALUES
  ('eaade889-c81f-4113-a83d-df79c867ed71', 'HOTEL', NULL, NULL, 'St Jean', NULL, 17.9, -62.83, '{}'),
  ('851e1948-3298-437c-b06d-de84b617ff86', 'BAR ONE', NULL, NULL, 'Gustavia', NULL, NULL, NULL, '{}'),
  ('89795e31-947c-4221-8345-539d34e29cf8', 'BAR TWO', NULL, NULL, 'Gustavia', NULL, NULL, NULL, '{}'),
  ('0358df78-bfd9-4f9e-9475-c795a484c89e', 'OLD NAME', NULL, NULL, 'Flamands', NULL, 17.9, -62.85, '{}'),
  ('c290d572-96bb-412a-8285-77f065e70367', 'HAS A LINE', NULL, NULL, 'Gustavia', 'https://first.test', 17.9, -62.85,
   '{"description": "The best!", "description_source": "https://first.test/about", "description_at": "2026-07-03T00:00:59+00:00"}');
INSERT INTO public.organizations (id, business_name, city, website, latitude, longitude)
SELECT ('00000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'PLACE ' || n, 'Gustavia', 'https://place' || n || '.test', 17.9, -62.85 FROM generate_series(1, 9) n;
INSERT INTO public.concierge_supply_stbarth (org_id, name, city, subcategory, website, lead_image)
SELECT id, business_name, city, 'restaurants', website, 'https://crawl.test/logo.png' FROM public.organizations WHERE business_name LIKE 'PLACE %' OR business_name = 'HAS A LINE';

\ir ../migrations/20261224235317_island_place_directory.sql
\ir ../migrations/20261225100100_island_place_contacts.sql
\ir ../migrations/20261225100200_island_beaches.sql
CREATE TABLE public.old_columns AS
SELECT attrelid::regclass::text AS v, attnum, attname::text, atttypid::regtype::text AS type FROM pg_attribute
 WHERE attrelid IN ('public.v_island_place'::regclass, 'public.v_island_beach'::regclass) AND attnum > 0;
CREATE TABLE public.old_places AS SELECT * FROM public.v_island_place;
\ir ../migrations/20261230173500_island_place_photo_kept.sql
\ir ../migrations/20261230184500_island_place_photo_lost.sql

CREATE FUNCTION pg_temp.id(n int) RETURNS text LANGUAGE sql AS $$ SELECT 'org:00000000-0000-4000-8000-' || lpad(n::text, 12, '0') $$;
-- a picture as the loader measured it: name, then what differs from a good one
CREATE FUNCTION pg_temp.pic(name text, other jsonb DEFAULT '{}') RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_build_object('url', 'https://pictures.test/' || name || '.jpg', 'thumb_url', 'https://pictures.test/' || name || '-small.jpg', 'width', 1200, 'height', 800,
                            'bytes', 200000, 'thumb_bytes', 30000, 'page_url', 'https://www.place.test/' || name) || other $$;
CREATE FUNCTION pg_temp.land(place text, photos jsonb, other jsonb DEFAULT '{}') RETURNS jsonb LANGUAGE sql AS $$
  SELECT public.island_land_place_photos(jsonb_build_object('places', jsonb_build_array(
    jsonb_build_object('place', place, 'read_at', now(), 'site', 'place.test', 'outcome', 'photos', 'photos', photos) || other))) $$;
CREATE FUNCTION pg_temp.shown(n int) RETURNS public.v_island_place LANGUAGE sql AS $$ SELECT * FROM public.v_island_place WHERE place_id = pg_temp.id(n) $$;
CREATE FUNCTION pg_temp.whys(r jsonb) RETURNS text[] LANGUAGE sql AS $$ SELECT array_agg(e ->> 'why' ORDER BY i) FROM jsonb_array_elements(r -> 'refused') WITH ORDINALITY x (e, i) $$;

-- the columns: what a phone already reads stays where it is
DO $$
BEGIN
  ASSERT NOT EXISTS (
    SELECT FROM public.old_columns o LEFT JOIN pg_attribute a ON a.attrelid = o.v::regclass AND a.attnum = o.attnum AND a.attname = o.attname AND a.atttypid::regtype::text = o.type
     WHERE a.attnum IS NULL), 'an existing column moved, changed type or lost its name';
  ASSERT (SELECT array_agg(attname::text || ' ' || atttypid::regtype ORDER BY attnum) FROM pg_attribute WHERE attrelid = 'public.v_island_place'::regclass AND attnum > 15)
         = ARRAY['photos text[]', 'photo_thumb text', 'photo_credit text'], 'the new columns of a place';
  ASSERT (SELECT array_agg(attname::text || ' ' || atttypid::regtype ORDER BY attnum) FROM pg_attribute WHERE attrelid = 'public.v_island_beach'::regclass AND attnum > 8)
         = ARRAY['photos text[]', 'photo_thumb text', 'photo_credit text', 'position_credit text'], 'the new columns of a beach';
  -- the crawl's first picture no longer stands for a place; nothing else about a place changed
  ASSERT (SELECT count(*) = 0 FROM public.v_island_place WHERE num_nonnulls(image, photos, photo_thumb, photo_credit) > 0), 'a picture nobody landed is shown';
  ASSERT NOT EXISTS (SELECT (to_jsonb(o) - 'image') FROM public.old_places o EXCEPT
                     SELECT (to_jsonb(n) - 'image' - 'photos' - 'photo_thumb' - 'photo_credit') FROM public.v_island_place n), 'another column of a place changed';
  ASSERT (SELECT count(*) FROM public.old_places) = (SELECT count(*) FROM public.v_island_place), 'the list grew or shrank';
END $$;

-- the writer: the order it is given, one that stands for the place, and a reason for every row it does not take
DO $$
DECLARE r jsonb; s public.v_island_place;
BEGIN
  r := pg_temp.land(pg_temp.id(1), jsonb_build_array(pg_temp.pic('terrace'), pg_temp.pic('room', '{"thumb_url": null, "thumb_bytes": null}'), pg_temp.pic('plate')),
                    '{"left_out": [{"url": "https://crawl.test/logo.png", "why": "a logo"}]}');
  ASSERT r = '{"places": 1, "shown": 3, "left_out": 1, "refused": []}', r::text;
  s := pg_temp.shown(1);
  ASSERT s.photos = '{https://pictures.test/terrace.jpg,https://pictures.test/room.jpg,https://pictures.test/plate.jpg}' AND s.image = s.photos[1]
         AND s.photo_thumb = 'https://pictures.test/terrace-small.jpg' AND s.photo_credit = 'place.test', s::text;
  ASSERT (SELECT left_out FROM island.place_photo WHERE url = 'https://crawl.test/logo.png') = 'a logo', 'why a picture is left out';
  ASSERT (SELECT outcome || ' ' || site FROM island.place_site_read WHERE 'org:' || org_id = pg_temp.id(1)) = 'photos place.test', 'what the site gave';

  -- every rule, one picture each; the good one at the end still lands
  r := pg_temp.land(pg_temp.id(2), jsonb_build_array(
    pg_temp.pic('plain', '{"url": "http://pictures.test/plain.jpg"}'), pg_temp.pic('accent', '{"url": "https://pictures.test/é.jpg"}'),
    pg_temp.pic('rental', '{"url": "https://a0.muscache.com/x.jpg"}'), pg_temp.pic('nowhere', '{"page_url": null}'),
    pg_temp.pic('heavy', '{"bytes": 600001}'), pg_temp.pic('unweighed', '{"bytes": null}'), pg_temp.pic('tiny', '{"height": 249}'), pg_temp.pic('unmeasured', '{"width": null}'),
    pg_temp.pic('heavy-small', '{"thumb_bytes": 120001}'), pg_temp.pic('terrace'), pg_temp.pic('good'), pg_temp.pic('good')));
  ASSERT pg_temp.whys(r) = ARRAY['not a plain https address', 'not a plain https address', 'a site we never show', 'no page it was seen on',
    'over 600 kB, or never weighed', 'over 600 kB, or never weighed', 'under 250 pixels, or never measured', 'under 250 pixels, or never measured',
    'small copy over 120 kB, never weighed or not https', 'stands for another place', 'twice in this list'], r::text;
  ASSERT (pg_temp.shown(2)).photos = '{https://pictures.test/good.jpg}', 'the good one';
  r := pg_temp.land(pg_temp.id(3), (SELECT jsonb_agg(pg_temp.pic('many' || n)) FROM generate_series(1, 9) n));
  ASSERT pg_temp.whys(r) = '{a ninth photo}' AND cardinality((pg_temp.shown(3)).photos) = 8, 'at most eight';
  r := pg_temp.land('org:11111111-0000-4000-8000-000000000001', jsonb_build_array(pg_temp.pic('stranger')));
  ASSERT pg_temp.whys(r) = '{"not in the list of places or beaches"}' AND r ->> 'places' = '0', r::text;
  ASSERT pg_temp.whys(pg_temp.land('org:nobody', '[]') ) = '{"not in the list of places or beaches"}' AND pg_temp.whys(pg_temp.land('beach:nowhere', '[]')) = '{"not in the list of places or beaches"}', 'a place by a wrong name';
  ASSERT pg_temp.whys(pg_temp.land(pg_temp.id(4), jsonb_build_array(pg_temp.pic('future')), '{"read_at": "2999-01-01"}')) = '{"no day it was read, or a day to come"}', 'a day to come';
  ASSERT pg_temp.whys(pg_temp.land(pg_temp.id(4), '[]', '{"left_out": [{"url": "https://x.test/1.jpg"}]}')) = '{"left out without a reason"}', 'a reason is asked';

  -- a new list replaces the old one, which stays with the day; an empty one leaves the photos alone
  r := pg_temp.land(pg_temp.id(1), jsonb_build_array(pg_temp.pic('plate'), pg_temp.pic('night')));
  ASSERT (pg_temp.shown(1)).photos = '{https://pictures.test/plate.jpg,https://pictures.test/night.jpg}', 'a new order';
  ASSERT (SELECT array_agg(left_out ORDER BY url) FROM island.place_photo WHERE place_id = pg_temp.id(1) AND url ~ 'terrace|room')
         = array_fill('replaced on ' || to_char(now(), 'YYYY-MM-DD'), ARRAY[2]), 'the ones before stay, with the reason';
  PERFORM pg_temp.land(pg_temp.id(1), '[]', '{"outcome": "no answer", "note": "down today"}');
  ASSERT cardinality((pg_temp.shown(1)).photos) = 2 AND (SELECT outcome FROM island.place_site_read WHERE 'org:' || org_id = pg_temp.id(1)) = 'no answer', 'a site that is down took its photos along';
  -- a wrong picture is taken out with its reason, and the next one stands for the place
  PERFORM pg_temp.land(pg_temp.id(1), '[]', '{"left_out": [{"url": "https://pictures.test/plate.jpg", "why": "another branch"}]}');
  s := pg_temp.shown(1);
  ASSERT s.photos = '{https://pictures.test/night.jpg}' AND s.image = 'https://pictures.test/night.jpg' AND s.photo_thumb = 'https://pictures.test/night-small.jpg', s::text;
  PERFORM pg_temp.land(pg_temp.id(1), '[]', '{"clear": true}');
  s := pg_temp.shown(1);
  ASSERT num_nonnulls(s.photos, s.image, s.photo_thumb, s.photo_credit) = 0 AND (SELECT count(*) = 5 FROM island.place_photo WHERE place_id = pg_temp.id(1)), 'cleared, nothing deleted';
END $$;

-- a beach's photo carries its author and a licence that allows reuse; the credit names each once, the first photo's first
DO $$
DECLARE r jsonb; b public.v_island_beach;
  free jsonb := '{"author": "A. Painter", "licence": "CC BY-SA 4.0", "licence_url": "https://creativecommons.org/licenses/by-sa/4.0"}';
BEGIN
  r := pg_temp.land('beach:colombier', jsonb_build_array(pg_temp.pic('bay', free), pg_temp.pic('sand', free),
    pg_temp.pic('path', free || '{"author": "B. Walker", "licence": "CC0"}'), pg_temp.pic('unsigned', free - 'author'),
    pg_temp.pic('closed', free || '{"licence": "CC BY-NC 4.0"}'), pg_temp.pic('no-link', free - 'licence_url')));
  ASSERT pg_temp.whys(r) = array_fill('no author, or no licence that allows reuse'::text, ARRAY[3]), r::text;
  SELECT * INTO b FROM public.v_island_beach WHERE place_id = 'beach:colombier';
  ASSERT cardinality(b.photos) = 3 AND b.photos[1] = 'https://pictures.test/bay.jpg' AND b.photo_thumb = 'https://pictures.test/bay-small.jpg'
         AND b.photo_credit = 'Photo: A. Painter, CC BY-SA 4.0; B. Walker, CC0', b::text;
  ASSERT b.lat BETWEEN 17.921 AND 17.925 AND b.lon BETWEEN -62.870 AND -62.868 AND b.position_credit = '© OpenStreetMap contributors', 'Colombier stands on its sand, with the credit';
  ASSERT (SELECT count(*) = 14 AND count(position_credit) = 0 AND count(photo_credit) = 0 AND count(lat) = 14 FROM public.v_island_beach WHERE place_id <> 'beach:colombier'), 'the other beaches';
  ASSERT NOT EXISTS (SELECT FROM island.place_site_read WHERE org_id IS NULL), 'a beach has no site of its own';
  BEGIN
    UPDATE island.beach SET position_url = 'https://maps.test/1' WHERE slug = 'colombier';
    RAISE EXCEPTION 'a point from anywhere';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
END $$;

-- the line about a place: one plain sentence of at most 90 characters, from a page, and never over one that is there
DO $$
DECLARE r jsonb; o text := '00000000-0000-4000-8000-00000000000'; h text := 'c290d572-96bb-412a-8285-77f065e70367'; before text;
BEGIN
  SELECT about INTO before FROM public.v_island_place WHERE org_id = h::uuid;
  r := public.island_land_place_about(jsonb_build_object('lines', jsonb_build_array(
    jsonb_build_object('org_id', o || '1', 'about', 'Grilled fish on the sand, at lunch only.', 'source_url', 'https://place1.test/menu', 'read_on', '2026-12-30'),
    jsonb_build_object('org_id', o || '2', 'about', repeat('A', 90) || '.', 'source_url', 'https://place2.test/', 'read_on', '2026-12-30'),
    jsonb_build_object('org_id', o || '3', 'about', 'the best table', 'source_url', 'https://place3.test/', 'read_on', '2026-12-30'),
    jsonb_build_object('org_id', o || '4', 'about', 'Lunch for 40 €.', 'source_url', 'https://place4.test/', 'read_on', '2026-12-30'),
    jsonb_build_object('org_id', o || '5', 'about', 'Fish by the harbour.', 'read_on', '2026-12-30'),
    jsonb_build_object('org_id', o || '6', 'about', 'Fish by the harbour.', 'source_url', 'https://place6.test/'),
    jsonb_build_object('org_id', h, 'about', 'Something else.', 'source_url', 'https://first.test/', 'read_on', '2026-12-30'),
    jsonb_build_object('org_id', '11111111-0000-4000-8000-000000000001', 'about', 'Fish by the harbour.', 'source_url', 'https://x.test/', 'read_on', '2026-12-30'))));
  ASSERT r ->> 'landed' = '1' AND pg_temp.whys(r) = ARRAY['over 90 characters', 'not one sentence', 'a price, an address or a slogan', 'no page it comes from',
    'no day it was read, or a day to come', 'it has a line already', 'not in the list of places'], r::text;
  ASSERT (pg_temp.shown(1)).about = 'Grilled fish on the sand, at lunch only.', 'the line shows';
  ASSERT (SELECT about FROM public.v_island_place WHERE org_id = h::uuid) = before, 'a line was written over';
  r := public.island_land_place_about(jsonb_build_object('lines', jsonb_build_array(
    jsonb_build_object('org_id', h, 'about', 'Something else.', 'source_url', 'https://first.test/', 'read_on', '2026-12-30', 'replace', true))));
  ASSERT r ->> 'landed' = '1' AND (SELECT about FROM public.v_island_place WHERE org_id = h::uuid) = 'Something else.', 'replaced when asked';
END $$;

-- what an answer says
DO $$
BEGIN
  ASSERT (SELECT array_agg(island.photo_answer(s, t, b, 600000) ORDER BY i) FROM (VALUES
    (1, 206, 'image/jpeg', 200000::bigint), (2, 200, 'image/webp', NULL), (3, 206, NULL, 600000), (4, 404, 'text/html', 10), (5, 410, NULL, NULL),
    (6, 200, 'text/html; charset=utf-8', 9000), (7, 200, 'application/json', 90), (8, 200, 'image/jpeg', 0), (9, 206, 'image/jpeg', 600001),
    (10, 403, 'text/html', 90), (11, 429, NULL, NULL), (12, 503, 'text/html', 90), (13, NULL, NULL, NULL)) v (i, s, t, b))
    = '{works,works,works,gone,gone,gone,gone,gone,"too heavy","no word","no word","no word","no word"}', 'what an answer says';
END $$;

-- the weekly check. web says how a server answers one address; an address it does not name loads.
CREATE TABLE public.web (url text PRIMARY KEY, status int, type text, size bigint);
CREATE FUNCTION pg_temp.answer() RETURNS void LANGUAGE sql AS $$
  INSERT INTO net._http_response (id, content, status_code, content_type, headers, timed_out)
  SELECT a.id, CASE WHEN w.url IS NULL OR w.status IS NOT NULL THEN 'a body' END, CASE WHEN w.url IS NULL THEN 206 ELSE w.status END, CASE WHEN w.url IS NULL THEN 'image/jpeg' ELSE w.type END,
         CASE WHEN w.url IS NULL OR w.status = 206 THEN jsonb_build_object('Content-Range', 'bytes 0-0/' || coalesce(w.size, 20000)) ELSE jsonb_build_object('content-length', w.size) END,
         w.url IS NOT NULL AND w.status IS NULL
    FROM net.asked a LEFT JOIN public.web w ON w.url = a.url WHERE NOT EXISTS (SELECT FROM net._http_response r WHERE r.id = a.id) $$;
CREATE FUNCTION pg_temp.week() RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE r jsonb; before bigint;
BEGIN
  UPDATE island.place_photo_check SET asked_at = asked_at - interval '4 days 20 hours';  -- from a run by hand on a Wednesday to Monday's
  FOR i IN 1..200 LOOP
    SELECT coalesce(max(id), 0) INTO before FROM net.asked;
    r := public.island_check_place_photos();
    ASSERT (SELECT coalesce(max(n), 0) <= 4 FROM (SELECT count(*) AS n FROM net.asked WHERE id > before GROUP BY split_part(url, '/', 3)) x), 'more than four at once at one site';
    EXIT WHEN r ? 'status' OR r ? 'due';
    PERFORM pg_temp.answer();
  END LOOP;
  RETURN r;
END $$;
DO $$
DECLARE r jsonb; n_shown int; s public.v_island_place;
BEGIN
  PERFORM pg_temp.land(pg_temp.id(n), (SELECT jsonb_agg(pg_temp.pic('p' || n || '-' || i)) FROM generate_series(1, 8) i)) FROM generate_series(4, 8) n;
  SELECT count(*) INTO n_shown FROM island.place_photo WHERE ord IS NOT NULL;
  ASSERT n_shown = 52, n_shown::text;  -- 1 + 8 + 5 x 8 places' photos and 3 of a beach

  INSERT INTO net._http_response (id, status_code, content) VALUES (-1, 500, 'the answer to another job');
  r := pg_temp.week();
  ASSERT NOT EXISTS (SELECT FROM net._http_response h JOIN net.asked a ON a.id = h.id WHERE h.content IS NOT NULL), 'picture bytes left where other jobs read';
  ASSERT (SELECT content = 'the answer to another job' FROM net._http_response WHERE id = -1), 'it cleared the answer to another job';
  ASSERT r ->> 'status' = 'passed' AND (r ->> 'photos')::int = 52 AND (r ->> 'works')::int = 52 AND r ->> 'dropped' = '0' AND NOT r ? 'why', r::text;
  ASSERT (SELECT count(*) FROM net.asked) = 52 + 8, 'each large copy once, and the small one of each place''s first photo';
  ASSERT (SELECT bool_and(headers ->> 'Range' = 'bytes=0-0' AND headers ->> 'User-Agent' = 'photo-check/1.0' AND waits = 15000) FROM net.asked), 'one byte, by our own plain name';
  ASSERT (SELECT reading ->> 'status' = 'passed' AND attempt_error IS NULL AND fresh_for > refresh_every FROM public.job_assay_readings WHERE jobname = 'island-check-place-photos'), 'the output check';
  ASSERT (SELECT bool_and(bytes = 20000 AND loaded_at > now()) FROM island.place_photo WHERE ord IS NOT NULL), 'the size and the day are kept up';
  -- the same day it asks nothing more
  UPDATE island.place_photo_check SET asked_at = asked_at - interval '20 hours';
  ASSERT public.island_check_place_photos() = '{"due": 0}' AND (SELECT count(*) FROM net.asked) = 60, 'asked twice in a day';

  -- a first photo dies, one becomes a page, one grows too heavy, a small copy dies; a refusal and a silence prove nothing
  INSERT INTO public.web VALUES ('https://pictures.test/p4-1.jpg', 404, 'text/html', 100), ('https://pictures.test/p4-3.jpg', 200, 'text/html', 100),
    ('https://pictures.test/p5-1.jpg', 206, 'image/jpeg', 5300000), ('https://pictures.test/p6-1-small.jpg', 410, NULL, NULL),
    ('https://pictures.test/p7-1.jpg', 403, 'text/html', 100), ('https://pictures.test/p7-2.jpg', NULL, NULL, NULL);
  r := pg_temp.week();
  ASSERT r ->> 'status' = 'passed' AND r ->> 'dropped' = '3' AND r ->> 'too_heavy' = '1' AND r ->> 'no_word' = '2' AND r -> 'sites_without_a_word' = '["pictures.test"]', r::text;
  s := pg_temp.shown(4);
  ASSERT s.image = 'https://pictures.test/p4-2.jpg' AND s.photo_thumb = 'https://pictures.test/p4-2-small.jpg' AND cardinality(s.photos) = 6 AND s.image = s.photos[1], s::text;
  ASSERT (pg_temp.shown(5)).image = 'https://pictures.test/p5-2.jpg', 'too heavy for a phone';
  s := pg_temp.shown(6);
  ASSERT s.image = 'https://pictures.test/p6-1.jpg' AND s.photo_thumb IS NULL AND cardinality(s.photos) = 8, 'only the small copy is gone';
  ASSERT cardinality((pg_temp.shown(7)).photos) = 8, 'a refusal took a photo out';
  ASSERT (SELECT array_agg(gone_why ORDER BY url) FROM island.place_photo WHERE gone_at IS NOT NULL)
         = '{"answered 404 without a picture","answered 200 without a picture","weighs 5300000 bytes"}', 'why each one is gone';
  ASSERT (SELECT loaded_at < (SELECT max(loaded_at) FROM island.place_photo) FROM island.place_photo WHERE url = 'https://pictures.test/p7-1.jpg'), 'silence counted as loading';

  -- they load again, and come back
  DELETE FROM public.web;
  r := pg_temp.week();
  ASSERT r ->> 'back' = '3' AND r ->> 'dropped' = '0' AND NOT EXISTS (SELECT FROM island.place_photo WHERE num_nonnulls(gone_at, gone_why, thumb_gone_at) > 0), r::text;
  ASSERT (pg_temp.shown(4)).image = 'https://pictures.test/p4-1.jpg' AND (pg_temp.shown(6)).photo_thumb = 'https://pictures.test/p6-1-small.jpg', 'back in their place';

  -- many at once: more likely our fault than theirs. Nothing is dropped, and the output check says so.
  INSERT INTO public.web SELECT 'https://pictures.test/p' || n || '-' || i || '.jpg', 404, 'text/html', 100 FROM generate_series(4, 5) n, generate_series(1, 4) i;
  r := pg_temp.week();
  ASSERT r ->> 'status' = 'failed' AND r ->> 'why' LIKE 'too many%' AND r ->> 'dropped' = '0' AND r ->> 'dead_or_heavy' = '8' AND NOT EXISTS (SELECT FROM island.place_photo WHERE gone_at IS NOT NULL), r::text;
  ASSERT (SELECT reading ->> 'status' FROM public.job_assay_readings) = 'failed', 'a failed check reads as failed';
  -- a third of them silent is a failure too
  DELETE FROM public.web;
  INSERT INTO public.web SELECT url, 503, 'text/html', 100 FROM (SELECT url FROM island.place_photo WHERE ord IS NOT NULL ORDER BY url LIMIT 18) x;
  r := pg_temp.week();
  ASSERT r ->> 'status' = 'failed' AND r ->> 'why' LIKE 'more than a third%' AND r ->> 'no_word' = '18', r::text;
  ASSERT (SELECT count(*) FROM island.place_photo WHERE ord IS NOT NULL AND gone_at IS NULL) = 52, 'silence took photos out';

  -- a question nobody answers is closed after ten minutes, not kept open for ever
  DELETE FROM public.web;
  UPDATE island.place_photo_check SET asked_at = asked_at - interval '7 days';
  r := public.island_check_place_photos();
  ASSERT (r ->> 'asked')::int = 4 AND (r ->> 'open')::int = 4, r::text;
  r := public.island_check_place_photos();
  ASSERT (r ->> 'asked')::int = 0 AND (r ->> 'open')::int = 4, 'it asks on while four are open: ' || r::text;
  UPDATE island.place_photo_check SET asked_at = asked_at - interval '11 minutes' WHERE heard_at IS NULL;
  r := public.island_check_place_photos();
  ASSERT (r ->> 'asked')::int = 4 AND (SELECT count(*) = 4 FROM island.place_photo_check WHERE applied_at IS NULL AND answer = 'no word' AND status IS NULL), r::text;
END $$;

-- one week without a word proves nothing. Two weeks do, for a photo this check had loaded before; one it never loaded stays.
CREATE FUNCTION pg_temp.a_week_passes() RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
  UPDATE island.place_photo SET read_at = read_at - interval '7 days', loaded_at = loaded_at - interval '7 days';
  UPDATE island.place_photo_check SET asked_at = asked_at - interval '7 days', heard_at = heard_at - interval '7 days';
  RETURN pg_temp.week();
END $$;
DO $$
DECLARE r jsonb; s public.v_island_place;
BEGIN
  DELETE FROM public.web;
  r := pg_temp.a_week_passes();
  ASSERT r ->> 'works' = '52' AND r ->> 'lost' = '0', r::text;
  -- place 7 is read again and its first photo refuses this server from then on; three of place 8 stop being served, each in another way
  PERFORM pg_temp.land(pg_temp.id(7), (SELECT jsonb_agg(pg_temp.pic('p7-' || i)) FROM generate_series(1, 8) i));
  INSERT INTO public.web VALUES ('https://pictures.test/p7-1.jpg', 403, 'text/html', 100), ('https://pictures.test/p8-1.jpg', NULL, NULL, NULL),
    ('https://pictures.test/p8-2.jpg', 400, 'text/plain', 84), ('https://pictures.test/p8-3.jpg', 401, 'text/html', 0);
  r := pg_temp.a_week_passes();
  ASSERT r ->> 'no_word' = '4' AND r ->> 'lost' = '0' AND r ->> 'dropped' = '0' AND cardinality((pg_temp.shown(8)).photos) = 8, 'one silent week took a photo out: ' || r::text;
  r := pg_temp.a_week_passes();
  ASSERT r ->> 'status' = 'passed' AND r ->> 'no_word' = '4' AND r ->> 'lost' = '3' AND r ->> 'dropped' = '3', r::text;
  s := pg_temp.shown(8);
  ASSERT s.image = 'https://pictures.test/p8-4.jpg' AND s.photo_thumb = 'https://pictures.test/p8-4-small.jpg' AND cardinality(s.photos) = 5, s::text;
  ASSERT (SELECT count(*) = 3 AND bool_and(gone_why = 'no word since ' || to_char(loaded_at AT TIME ZONE 'UTC', 'YYYY-MM-DD')) FROM island.place_photo WHERE gone_at IS NOT NULL), 'why they are gone';
  ASSERT (pg_temp.shown(7)).image = 'https://pictures.test/p7-1.jpg', 'a photo this check never loaded was taken out';
  r := pg_temp.a_week_passes();
  ASSERT r ->> 'dropped' = '0' AND (SELECT count(*) FROM island.place_photo WHERE gone_at IS NOT NULL) = 3, 'counted twice: ' || r::text;
  -- they are served again, and come back
  DELETE FROM public.web;
  r := pg_temp.a_week_passes();
  ASSERT r ->> 'back' = '3' AND (pg_temp.shown(8)).image = 'https://pictures.test/p8-1.jpg' AND NOT EXISTS (SELECT FROM island.place_photo WHERE num_nonnulls(gone_at, gone_why) > 0), r::text;
  -- when every site is silent for two weeks the fault is ours: nothing is dropped
  INSERT INTO public.web SELECT DISTINCT url, NULL::int, NULL, NULL::bigint FROM island.place_photo WHERE ord IS NOT NULL;
  PERFORM pg_temp.a_week_passes();
  r := pg_temp.a_week_passes();
  ASSERT r ->> 'status' = 'failed' AND r ->> 'why' LIKE 'too many%' AND r ->> 'lost' = '52' AND r ->> 'dropped' = '0' AND NOT EXISTS (SELECT FROM island.place_photo WHERE gone_at IS NOT NULL), r::text;
  DELETE FROM public.web;
  r := pg_temp.a_week_passes();
  ASSERT r ->> 'status' = 'passed' AND r ->> 'works' = '52', r::text;
END $$;

-- what is left undone is counted, and the job is registered
DO $$
DECLARE c record; l int; n int;
BEGIN
  ASSERT (SELECT schedule = '*/3 9-10 * * 1' AND command LIKE '%island_check_place_photos()' FROM cron.job WHERE jobname = 'island-check-place-photos'), 'the job';
  ASSERT (SELECT runs_per_hour = 20 AND defined_in LIKE '%20261230173500%' FROM public.registered WHERE jobname = 'island-check-place-photos'), 'its budget';
  UPDATE island.place_photo SET loaded_at = now() - interval '10 days' WHERE url LIKE '%/p8-%';
  FOR c IN SELECT * FROM public.done_checks LOOP
    EXECUTE c.count_sql INTO l, n;
    ASSERT (c.key = 'sbh-place-photos-load' AND l = 8 AND n = 52) OR (c.key = 'sbh-place-sites-read' AND l = 2 AND n = 10), c.key || ' ' || l || ' of ' || n;
  END LOOP;
END $$;

-- a phone reads the views and nothing else; only the service role lands
DO $$
DECLARE t text; o text;
BEGIN
  FOREACH t IN ARRAY ARRAY['anon', 'authenticated'] LOOP
    FOREACH o IN ARRAY ARRAY['public.v_island_place', 'public.v_island_beach'] LOOP
      ASSERT has_table_privilege(t, o, 'SELECT') AND NOT has_table_privilege(t, o, 'INSERT, UPDATE, DELETE'), t || ' ' || o;
    END LOOP;
    FOREACH o IN ARRAY ARRAY['island.place_photo', 'island.place_site_read', 'island.place_photo_check'] LOOP
      ASSERT NOT has_table_privilege(t, o, 'SELECT, INSERT, UPDATE, DELETE'), t || ' ' || o;
    END LOOP;
    FOREACH o IN ARRAY ARRAY['public.island_land_place_photos(jsonb)', 'public.island_land_place_about(jsonb)', 'public.island_check_place_photos()'] LOOP
      ASSERT NOT has_function_privilege(t, o, 'EXECUTE') AND has_function_privilege('service_role', o, 'EXECUTE'), t || ' ' || o;
    END LOOP;
  END LOOP;
  ASSERT NOT has_table_privilege('service_role', 'island.place_photo', 'INSERT, UPDATE, DELETE') AND has_table_privilege('service_role', 'island.place_photo', 'SELECT'), 'one writer';
  ASSERT (SELECT bool_and(relrowsecurity) FROM pg_class WHERE oid IN ('island.place_photo'::regclass, 'island.place_site_read'::regclass, 'island.place_photo_check'::regclass)), 'row security';
END $$;
BEGIN;
SET LOCAL ROLE anon;
DO $$ BEGIN
  ASSERT (SELECT count(photos) = 7 FROM public.v_island_place) AND (SELECT count(photos) = 1 FROM public.v_island_beach), 'a signed-out phone sees the photos';
END $$;
ROLLBACK;

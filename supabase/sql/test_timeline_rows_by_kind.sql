-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_timeline_rows -f this-file.sql
-- Proves 20261231062500_timeline_rows_by_kind.sql: a kind of timeline row labelled for the car's people is read by them, by the row's author and by the service role
-- and by nobody else; a kind labelled for its author is read by them and the service role alone; a kind labelled for everyone is read by everyone; a kind nobody labelled is open
-- only while neither the row nor its car belongs to a person;
-- on a person's car a visitor reads no row that names a picture in our own storage from the table, and gets the line without the picture from the page's reader; a car
-- without a person reads as before; whose car it is, is told by every way the tie test lets somebody in; the graph's reader, the phone's page, the mileage history, the work
-- days and a shop's pages count the lines that may be read, also those of photos, and a price or the proof of a sale comes from a line only to those who read it; what a form
-- noted about the person who added a line stays with the people of the car; one UPDATE of a
-- label changes it everywhere; the watch and the daily counts ring when any of it is taken away; no step of the file or of its undo shows more, or less, than the state before
-- or after; the file runs twice; the undo puts every text back and drops nothing.
-- Every name, address and id here is invented. The read rules, the readers and the watch are the live texts of 2026-12-30 and 31.
-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
\set ON_ERROR_STOP on
\ir helpers/get_vehicle_profile_data_fixture_20261125.sql
\ir helpers/timeline_rows_live_20261230.sql
\ir ../migrations/20261209233100_private_row_probe_sample_cap.sql

CREATE FUNCTION public.t_assert(p_ok boolean, p_what text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF NOT coalesce(p_ok, false) THEN RAISE EXCEPTION 'FAIL: %', p_what; END IF; END $$;
CREATE FUNCTION public.t_error(p_sql text) RETURNS text LANGUAGE plpgsql AS $$
BEGIN EXECUTE p_sql; RETURN NULL; EXCEPTION WHEN OTHERS THEN RETURN SQLERRM; END $$;
SELECT public.t_assert((SELECT recorded_hash FROM public.private_row_policy_copies) = '59207833e1b8f9ab3f0dfd6663388f71', 'fixture: the read rules are the live ones, by the hash the watch holds');

-- Who asks. The owner has seven cars, one of them private, each tied another way; the contributor works on the first and on one nobody else is tied to; the author wrote rows on
-- every car. Three cars are nobody's: an import, one a dealer without people here lists, and one a shop worked on.
CREATE TABLE public.t_people (who text PRIMARY KEY, id uuid, role text NOT NULL);
INSERT INTO public.t_people VALUES ('anon', NULL, 'anon'), ('stranger', 'cccccccc-cccc-4ccc-8ccc-cccccccccccc', 'authenticated'), ('owner', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', 'authenticated'),
  ('contributor', 'dddddddd-dddd-4ddd-8ddd-dddddddddddd', 'authenticated'), ('author', 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee', 'authenticated'),
  ('admin', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 'authenticated'), ('service', NULL, 'service_role');
INSERT INTO auth.users (id) SELECT id FROM public.t_people WHERE id IS NOT NULL;
INSERT INTO public.profiles (id) SELECT id FROM auth.users;
INSERT INTO public.admin_users (id, user_id, is_active) SELECT gen_random_uuid(), id, true FROM public.t_people WHERE who = 'admin';
CREATE TABLE public.t_cars (car text PRIMARY KEY, id uuid UNIQUE);
INSERT INTO public.t_cars VALUES ('owned', '10000000-0000-4000-8000-000000000001'), ('uploaded', '10000000-0000-4000-8000-000000000002'), ('owner_id', '10000000-0000-4000-8000-000000000003'),
  ('import', '10000000-0000-4000-8000-000000000004'), ('private', '10000000-0000-4000-8000-000000000005'), ('made', '10000000-0000-4000-8000-000000000006'),
  ('worked', '10000000-0000-4000-8000-000000000007'), ('proven', '10000000-0000-4000-8000-000000000008'), ('companys', '10000000-0000-4000-8000-000000000009'),
  ('dealers', '10000000-0000-4000-8000-00000000000a'), ('served', '10000000-0000-4000-8000-00000000000b');
INSERT INTO public.vehicles (id, is_public, user_id, uploaded_by, owner_id, created_by_user_id, make, model, year)
SELECT c.id, c.car <> 'private', CASE WHEN c.car IN ('owned', 'private') THEN o.id END, CASE WHEN c.car = 'uploaded' THEN o.id END, CASE WHEN c.car = 'owner_id' THEN o.id END,
       CASE WHEN c.car = 'made' THEN o.id END, 'Fixture', c.car, 1970
  FROM public.t_cars c, public.t_people o WHERE o.who = 'owner';
INSERT INTO public.vehicle_contributors (id, vehicle_id, user_id, status, role)
SELECT gen_random_uuid(), c.id, p.id, x.status, x.role FROM (VALUES ('owned', 'contributor', 'active', 'mechanic'), ('worked', 'contributor', NULL, 'mechanic'),
         ('import', 'stranger', 'removed', 'mechanic'), ('import', 'stranger', 'active', 'follower')) x (car, who, status, role) JOIN public.t_cars c USING (car) JOIN public.t_people p USING (who);
INSERT INTO public.ownership_verifications (id, vehicle_id, user_id, status)
SELECT gen_random_uuid(), c.id, p.id, x.status FROM (VALUES ('proven', 'owner', 'approved'), ('import', 'stranger', 'pending')) x (car, who, status) JOIN public.t_cars c USING (car) JOIN public.t_people p USING (who);
-- One company has people here, the other has none any more. The first owns nothing else than its own car: it worked on two, sold one, and a stranger linked it to one.
INSERT INTO public.organization_contributors (id, organization_id, user_id, status, role)
SELECT gen_random_uuid(), x.org::uuid, p.id, x.status, x.role FROM (VALUES ('c1000000-0000-4000-8000-000000000001', 'owner', 'active', 'manager'), ('c1000000-0000-4000-8000-000000000002', 'stranger', 'inactive', 'owner'),
         ('c1000000-0000-4000-8000-000000000002', 'stranger', 'active', 'follower'), ('c1000000-0000-4000-8000-000000000001', 'author', 'active', 'technician')) x (org, who, status, role) JOIN public.t_people p USING (who);
INSERT INTO public.organization_vehicles (id, organization_id, vehicle_id, relationship_type, status, linked_by_user_id)
SELECT gen_random_uuid(), x.org::uuid, c.id, x.rel, x.status, p.id FROM (VALUES ('companys', 'c1000000-0000-4000-8000-000000000001', 'consigner', 'active', NULL), ('dealers', 'c1000000-0000-4000-8000-000000000002', 'owner', 'active', NULL),
         ('served', 'c1000000-0000-4000-8000-000000000001', 'service_provider', 'active', NULL), ('owned', 'c1000000-0000-4000-8000-000000000001', 'service_provider', 'active', NULL),
         ('import', 'c1000000-0000-4000-8000-000000000001', 'owner', 'past', NULL), ('import', 'c1000000-0000-4000-8000-000000000001', 'consigner', 'active', 'stranger')) x (car, org, rel, status, who)
  JOIN public.t_cars c USING (car) LEFT JOIN public.t_people p USING (who);

-- The rows: every kind of label x every place a picture address can stand x with and without an author, on every car, and four a form noted its user in. 100 a car, where the
-- page's reader stops.
CREATE TABLE public.t_kinds (kind text PRIMARY KEY, source text, event_type text);
INSERT INTO public.t_kinds VALUES ('ad', 'bat', 'auction_sold'), ('photo', 'photo_upload', 'pending_analysis'), ('receipt', 'receipt_extraction', 'service'), ('typed', 'manual', 'service'),
  ('talk', 'work_session', 'communication'), ('paid', 'photo_upload', 'payment'), ('new', 'a source nobody labelled', 'service'), ('call', 'call_history', 'note');
CREATE TABLE public.t_pics (pic text PRIMARY KEY, urls text[], meta jsonb, analysis jsonb);
INSERT INTO public.t_pics VALUES
  ('none', NULL, '{"image_count": 3}', '{"total_photos": 2}'),
  ('ours', ARRAY['https://example.supabase.co/storage/v1/object/public/vehicle-images/a.jpg', 'https://nuke.example/storage/v1/object/sign/vehicle-photos/b.jpg'], '{"image_count": 2}', NULL),
  ('mixed', ARRAY['https://auction.example/one.jpg', 'https://example.supabase.co/storage/v1/render/image/public/vehicle-images/c.jpg', 'https://auction.example/two.jpg'], NULL, NULL),
  ('elsewhere', ARRAY['https://auction.example/three.jpg'], '{"lot": 7, "location": "Reno, NV", "image_url": "https://auction.example/three.jpg"}', NULL),
  ('meta', '{}', '{"image_count": 1, "image_url": "https://example.supabase.co/storage/v1/render/image/sign/vehicle-images/d.jpg?width=80"}', NULL),
  ('who', NULL, '{"stage": "discovery", "location": "a street", "location_coords": {"lat": 1}, "created_by": "wizard_upload", "creator_info": {"email": "someone@fixture.example"}, "contributors": [{"role": "photographer"}], "contextual_analysis": {"who": {"skill_level": "a skill"}}}', NULL),
  ('analysis', NULL, NULL, '{"best_photo_url": "https://example.supabase.co/storage/v1/object/public/vehicle-images/e.jpg"}');
CREATE TABLE public.t_rows AS
SELECT md5(concat_ws('|', c.car, k.kind, p.pic, a.author))::uuid AS id, concat_ws('|', c.car, k.kind, p.pic, coalesce(a.author, 'nobody')) AS title, c.car, k.kind, p.pic, a.author,
       row_number() OVER (ORDER BY c.car, k.kind, p.pic, a.author) AS n
  FROM public.t_cars c, public.t_kinds k, public.t_pics p, (VALUES (NULL::text), ('author')) a (author)
 WHERE p.pic <> 'who' OR k.kind IN ('ad', 'photo');
INSERT INTO public.timeline_events (id, vehicle_id, user_id, event_type, source, title, event_date, image_urls, metadata, photo_analysis, created_at, mileage_at_event, organization_id, duration_hours, labor_hours)
SELECT r.id, c.id, u.id, k.event_type, k.source, r.title, date '2020-01-01' + r.n::int, p.urls, p.meta, p.analysis, timestamptz '2020-01-01' + r.n * interval '1 hour',
       CASE WHEN r.pic IN ('none', 'ours', 'who') THEN r.n END, CASE WHEN r.car IN ('owned', 'served') AND r.pic <> 'elsewhere' THEN 'c1000000-0000-4000-8000-000000000001'::uuid END, 2, CASE WHEN r.pic IN ('none', 'ours') THEN 1.5 END
  FROM public.t_rows r JOIN public.t_cars c USING (car) JOIN public.t_kinds k USING (kind) JOIN public.t_pics p USING (pic) LEFT JOIN public.t_people u ON u.who = r.author;
CREATE TABLE public.t_lines AS
SELECT md5(concat_ws('/', c.car, s.source, s.event_type, a.author, 'line'))::uuid AS id, concat_ws('|', coalesce(c.car, 'no car'), coalesce(s.source, 'no source'), s.event_type, coalesce(a.author, 'nobody')) AS title, c.car, s.source, s.event_type, s.kind, s.urls, a.author
  FROM (SELECT car FROM public.t_cars UNION ALL SELECT NULL) c, (VALUES ('work_sessions', 'work', 'open', NULL::jsonb), ('work_orders', 'work', 'closed', NULL), ('work_order_payments', 'payment', 'closed', NULL), ('work_sessions', 'payment', 'closed', NULL),
         ('a source nobody labelled', 'work', 'new', NULL), (NULL, 'work', 'new', NULL), ('iphoto', 'photo', 'picture', '{"cover": "https://example.supabase.co/storage/v1/object/public/vehicle-images/f.jpg"}')) s (source, event_type, kind, urls),
       (VALUES (NULL::text), ('author')) a (author);
INSERT INTO public.vehicle_timeline (id, vehicle_id, event_type, source, title, creator_id, metadata)
SELECT l.id, c.id, l.event_type, l.source, l.title, u.id, l.urls FROM public.t_lines l LEFT JOIN public.t_cars c USING (car) LEFT JOIN public.t_people u ON u.who = l.author;
INSERT INTO public.work_order_labor (id, timeline_event_id, task_name, hours, rate_source)
SELECT md5('labor' || r.id)::uuid, r.id, r.title, 1, 'fixture rate' FROM public.t_rows r WHERE r.kind = 'typed' AND r.pic = 'none';
-- Three photos on each day that has a line with hours: what the reader of work days calls a session.
INSERT INTO public.vehicle_images (id, vehicle_id, image_url, taken_at, created_at)
SELECT md5(r.id || '/photo' || i)::uuid, c.id, 'https://photos.fixture.example/' || r.n || '-' || i, (date '2020-01-01' + r.n::int) + interval '9 hours', '2020-06-01'
  FROM public.t_rows r JOIN public.t_cars c USING (car), generate_series(1, 3) i WHERE r.pic IN ('none', 'ours') AND r.car IN ('owned', 'import');

-- What the rule says, written once more in plain terms and apart from the file's own text.
CREATE FUNCTION public.t_tied(p_who text, p_car text) RETURNS boolean LANGUAGE sql AS $$
  SELECT CASE WHEN p_who IN ('service', 'admin') THEN true WHEN p_car IS NULL THEN false
              WHEN p_who = 'owner' THEN p_car NOT IN ('import', 'dealers', 'served', 'worked', 'sold import') WHEN p_who = 'contributor' THEN p_car IN ('owned', 'worked') ELSE false END $$;
CREATE FUNCTION public.t_persons(p_car text) RETURNS boolean LANGUAGE sql AS $$ SELECT coalesce(p_car, 'import') NOT IN ('import', 'dealers', 'served', 'sold import') $$;  -- a line without a car is nobody's
CREATE FUNCTION public.t_line_open(p_who text, p_car text, p_kind text, p_author text) RETURNS boolean LANGUAGE sql AS $$  -- the line, whatever picture it names
  SELECT CASE WHEN p_kind = 'call' THEN p_who = 'service' OR coalesce(p_author = p_who, false)  -- a phone's calls are read by whoever wrote the row, also on their own car
              ELSE public.t_tied(p_who, p_car) OR coalesce(p_author = p_who, false) OR p_kind IN ('ad', 'photo', 'open') OR (p_kind IN ('new', 'picture') AND p_author IS NULL AND NOT public.t_persons(p_car)) END $$;
CREATE FUNCTION public.t_pics_open(p_who text, p_car text, p_author text) RETURNS boolean LANGUAGE sql AS $$  -- what a line holds back: our own pictures in it, who added it and where
  SELECT public.t_tied(p_who, p_car) OR coalesce(p_author = p_who, false) OR (p_author IS NULL AND NOT public.t_persons(p_car)) $$;

CREATE FUNCTION public.t_as(p_who text, p_sql text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE v text; p public.t_people;
BEGIN
  SELECT * INTO p FROM public.t_people x WHERE x.who = p_who;
  PERFORM set_config('request.jwt.claims', jsonb_strip_nulls(jsonb_build_object('role', p.role, 'sub', p.id))::text, true), set_config('role', p.role, true);
  BEGIN
    EXECUTE p_sql INTO v;
  EXCEPTION WHEN insufficient_privilege THEN v := 'refused: ' || SQLERRM;
  END;
  PERFORM set_config('role', 'none', true), set_config('request.jwt.claims', '', true);
  RETURN v;
END $$;
CREATE FUNCTION public.t_titles(p_who text, p_relation text) RETURNS text[] LANGUAGE sql AS $$
  SELECT coalesce(string_to_array(public.t_as(p_who, format('SELECT string_agg(title, E''\n'' ORDER BY title COLLATE "C") FROM public.%I', p_relation)), E'\n'), '{}') $$;
CREATE FUNCTION public.t_page(p_who text, p_car text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT public.t_as(p_who, format('SELECT public.get_vehicle_profile_data(%L)::jsonb', c.id))::jsonb FROM public.t_cars c WHERE c.car = p_car $$;
CREATE FUNCTION public.t_graph(p_who text, p_car text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT g.j || jsonb_build_object('events', (SELECT coalesce(jsonb_agg(e ORDER BY e ->> 'event_type'), '[]') FROM jsonb_array_elements(g.j -> 'events') e))  -- equal counts come in any order
    FROM public.t_cars c, LATERAL (SELECT public.t_as(p_who, format('SELECT public.vehicle_graph_edges(%L)', c.id))::jsonb) g (j) WHERE c.car = p_car $$;

CREATE FUNCTION public.t_ask(p_who text, p_function text, p_car text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT public.t_as(p_who, format('SELECT public.%I(%L)', p_function, c.id))::jsonb FROM public.t_cars c WHERE c.car = p_car $$;
CREATE FUNCTION public.t_shop(p_who text) RETURNS jsonb LANGUAGE sql AS $$  -- the page of the shop, by car
  SELECT public.t_as(p_who, $q$SELECT jsonb_object_agg(vehicle_info ->> 'model', jsonb_build_object('jobs', job_count, 'hours', total_labor_hours, 'lines', receipts)) FROM public.get_service_vehicles_for_org('c1000000-0000-4000-8000-000000000001')$q$)::jsonb $$;
CREATE FUNCTION public.t_org(p_who text) RETURNS jsonb LANGUAGE sql AS $$  -- the shop's own page: when it last had something to do with each car
  SELECT public.t_as(p_who, $q$SELECT jsonb_object_agg(v ->> 'model', v -> 'relation') || jsonb_build_object('you', p.j -> 'you') FROM (SELECT public.get_org_page('c1000000-0000-4000-8000-000000000001', '2024-01-01 00:00+00')) p (j), jsonb_array_elements(p.j -> 'vehicles') v GROUP BY p.j$q$)::jsonb $$;
CREATE FUNCTION public.t_relation(p_who text) RETURNS jsonb LANGUAGE sql AS $$  -- when the author last did something at the shop, asked by somebody
  SELECT CASE WHEN q.a LIKE 'refused%' THEN to_jsonb(q.a) ELSE q.a::jsonb END FROM (SELECT public.t_as(p_who, $q$SELECT public.user_org_relations('eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee', '2024-01-01 00:00+00') #> '{relations,0,relation}'$q$)) q (a) $$;
CREATE FUNCTION public.t_days(p_who text, p_car text) RETURNS jsonb LANGUAGE sql AS $$  -- the days of work on a car: photos and hours
  SELECT public.t_as(p_who, format('SELECT jsonb_object_agg(d.work_date, jsonb_build_array(d.image_count, d.labor_hours)) FROM public.get_vehicle_work_sessions(%L) d', c.id))::jsonb FROM public.t_cars c WHERE c.car = p_car $$;
CREATE FUNCTION public.t_rows_of(p_who text, p_car text) RETURNS jsonb LANGUAGE sql AS $$  -- the lines a screen asks for by themselves
  SELECT public.t_as(p_who, format('SELECT coalesce(jsonb_agg(to_jsonb(r) ORDER BY r.event_date DESC), ''[]'') FROM public.vehicle_timeline_rows(%L) r', c.id))::jsonb FROM public.t_cars c WHERE c.car = p_car $$;
CREATE TABLE public.t_was (what text, who text, car text, titles text[], j jsonb);
-- The sale lines of two more cars, a person's and nobody's, each marked sold on the shop's page: a line of an ad, a paper's a year later, a phone's another year later, each with and
-- without an author and with its own price. They are there only while they are looked at.
CREATE FUNCTION public.t_sales(p_what text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE v jsonb := '[]';
BEGIN
  BEGIN
    INSERT INTO public.vehicles (id, is_public, user_id, make, model, year) SELECT x.id::uuid, true, p.id, 'Fixture', x.car, 1970
      FROM (VALUES ('20000000-0000-4000-8000-000000000001', 'sold', 'owner'), ('20000000-0000-4000-8000-000000000002', 'sold import', NULL)) x (id, car, who) LEFT JOIN public.t_people p USING (who);
    INSERT INTO public.organization_vehicles (id, organization_id, vehicle_id, relationship_type, status, listing_status) SELECT gen_random_uuid(), 'c1000000-0000-4000-8000-000000000001', v.id, 'sold_by', 'active', 'sold' FROM public.vehicles v WHERE v.id::text LIKE '20000000%';
    INSERT INTO public.timeline_events (id, vehicle_id, user_id, event_type, source, title, event_date, metadata, cost_amount)
    SELECT gen_random_uuid(), v.id, u.id, 'sale', k.source, 'Sold ' || k.kind || ' ' || coalesce(a.who, 'nobody'), k.day::date + (a.who IS NULL)::int, jsonb_build_object('what', jsonb_build_object('sold_price', k.price + (a.who IS NULL)::int)), k.price + (a.who IS NULL)::int
      FROM public.vehicles v, (VALUES ('ad', 'bat', '2020-01-01', 100), ('typed', 'manual', '2021-01-01', 200), ('call', 'call_history', '2022-01-01', 300)) k (kind, source, day, price), (VALUES (NULL::text), ('author')) a (who) LEFT JOIN public.t_people u ON u.who = a.who
     WHERE v.id::text LIKE '20000000%';
    SELECT jsonb_agg(jsonb_build_object('who', p.who, 'car', v.model, 'proof', public.t_as(p.who, format('SELECT jsonb_agg(s.timeline_title ORDER BY s.timeline_title COLLATE "C") FROM public.sold_vehicle_proof s WHERE s.vehicle_id = %L', v.id))::jsonb,
                                        'price', public.t_as(p.who, format('SELECT primary_value::text FROM public.vehicle_price_signal(ARRAY[%L]::uuid[])', v.id))))
      INTO v FROM public.t_people p, public.vehicles v WHERE v.id::text LIKE '20000000%';
    RAISE no_data_found;
  EXCEPTION WHEN no_data_found THEN NULL; END;
  INSERT INTO public.t_was SELECT p_what || 'sale', e ->> 'who', e ->> 'car', NULL, e - 'who' - 'car' FROM jsonb_array_elements(v) e;
END $$;
CREATE FUNCTION public.t_look(p_what text) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.t_was SELECT p_what || r.relation, p.who, NULL, public.t_titles(p.who, r.relation) FROM public.t_people p, (VALUES ('timeline_events'), ('vehicle_timeline_events'), ('vehicle_timeline')) r (relation);
  INSERT INTO public.t_was SELECT p_what || 'page', p.who, c.car, NULL, public.t_page(p.who, c.car) FROM public.t_people p, public.t_cars c;
  INSERT INTO public.t_was SELECT p_what || 'graph', p.who, c.car, NULL, public.t_graph(p.who, c.car) FROM public.t_people p, public.t_cars c;
  INSERT INTO public.t_was SELECT p_what || 'phone', p.who, c.car, NULL, public.t_ask(p.who, 'vehicle_profile_read', c.car) FROM public.t_people p, public.t_cars c;
  INSERT INTO public.t_was SELECT p_what || 'miles', p.who, c.car, NULL, public.t_ask(p.who, 'get_vehicle_mileage_history', c.car) FROM public.t_people p, public.t_cars c;
  INSERT INTO public.t_was SELECT p_what || 'shop', p.who, NULL, NULL, public.t_shop(p.who) FROM public.t_people p;
  INSERT INTO public.t_was SELECT p_what || 'org', p.who, NULL, NULL, public.t_org(p.who) FROM public.t_people p;
  INSERT INTO public.t_was SELECT p_what || 'relation', p.who, NULL, NULL, public.t_relation(p.who) FROM public.t_people p;
  INSERT INTO public.t_was SELECT p_what || 'days', p.who, c.car, NULL, public.t_days(p.who, c.car) FROM public.t_people p, public.t_cars c WHERE c.car IN ('owned', 'import');
  SELECT public.t_sales(p_what);
  INSERT INTO public.t_was SELECT p_what || 'labor', p.who, NULL, string_to_array(public.t_as(p.who, 'SELECT string_agg(task_name, E''\n'' ORDER BY task_name COLLATE "C") FROM public.labor_rate_comparison'), E'\n') FROM public.t_people p;
$$;
CREATE FUNCTION public.t_same(p_a text, p_b text) RETURNS text LANGUAGE sql AS $$  -- the first answer that differs between two looks
  SELECT concat_ws(' ', a.what, a.who, a.car) FROM public.t_was a JOIN public.t_was b ON b.what = p_b || substr(a.what, length(p_a) + 1) AND b.who = a.who AND b.car IS NOT DISTINCT FROM a.car
   WHERE a.what LIKE p_a || '%' AND (a.titles, a.j) IS DISTINCT FROM (b.titles, b.j) LIMIT 1 $$;
SELECT public.t_look('before ');
CREATE TABLE public.t_texts AS SELECT p.oid::regprocedure::text AS f, pg_get_functiondef(p.oid) AS def, p.proacl::text AS acl FROM pg_proc p
 WHERE p.pronamespace = 'public'::regnamespace AND p.prokind = 'f' AND p.proname !~ '^t_';
CREATE TABLE public.t_view AS SELECT pg_get_viewdef(c.oid) AS def, c.reloptions FROM pg_class c WHERE c.oid = 'public.sold_vehicle_proof'::regclass;
CREATE TABLE public.t_rules AS SELECT tablename, policyname, permissive, roles, cmd, qual, with_check FROM pg_policies;
CREATE TABLE public.t_stored AS SELECT md5(string_agg(e::text, '|' ORDER BY e.id)) AS h FROM public.timeline_events e;
SELECT public.t_assert(titles @> ARRAY['owned|receipt|none|nobody', 'owned|typed|none|author', 'owned|photo|ours|nobody', 'uploaded|paid|none|nobody'], 'before: a visitor reads papers, payments and picture addresses in the table')
  FROM public.t_was WHERE what = 'before timeline_events' AND who = 'anon';
SELECT public.t_assert(j -> 'timeline_events' @> '[{"title": "owned|receipt|ours|nobody"}]' AND j::text LIKE '%/storage/v1/%' AND (j #>> '{stats,event_count}')::int = 88, 'before: and gets them from the page''s reader')
  FROM public.t_was WHERE what = 'before page' AND who = 'anon' AND car = 'owned';
SELECT public.t_assert(count(*) = 14 AND bool_and(j ->> 'price' = '301' AND jsonb_array_length(j -> 'proof') = 6), 'before: a price and the proof of a sale come to everyone from a paper''s line and from a phone''s') FROM public.t_was WHERE what = 'before sale';

-- Each statement of the file commits by itself. After every one of them, here and in the undo, a visitor reads the table and the page as before or as after, and
-- the page's reader answers.
CREATE TABLE public.t_steps (n integer GENERATED ALWAYS AS IDENTITY, tag text, rows_read integer, page_lines integer, page_papers integer, phone_lines integer);
CREATE FUNCTION public.t_step() RETURNS event_trigger LANGUAGE plpgsql AS $$
DECLARE v jsonb := public.t_page('anon', 'owned');
BEGIN
  INSERT INTO public.t_steps (tag, rows_read, page_lines, page_papers, phone_lines)
  SELECT tg_tag, cardinality(public.t_titles('anon', 'timeline_events')), jsonb_array_length(v -> 'timeline_events'),
         (SELECT count(*) FROM jsonb_array_elements(v -> 'timeline_events') e WHERE e ->> 'source' = 'receipt_extraction'),
         (public.t_ask('anon', 'vehicle_profile_read', 'owned') #>> '{timeline,total}')::int;
END $$;
CREATE EVENT TRIGGER t_every_step ON ddl_command_end EXECUTE FUNCTION public.t_step();
\ir ../migrations/20261231062500_timeline_rows_by_kind.sql
DROP EVENT TRIGGER t_every_step;
SELECT public.t_look('after ');
CREATE FUNCTION public.t_steps_fine(p_what text) RETURNS void LANGUAGE sql AS $$
  SELECT public.t_assert(count(*) > 15 AND bool_and(s.rows_read IN (b.n, a.n)) AND bool_and(s.page_lines IN (88, 28) AND s.page_papers IN (12, 0) AND (s.page_lines = 88) = (s.page_papers = 12))
    AND bool_and(s.phone_lines IN (88, 28)) AND count(DISTINCT s.rows_read) = 2 AND count(DISTINCT s.page_lines) = 2, p_what || ': every step shows the state before or after, never less and never more: ' || string_agg(DISTINCT concat_ws('/', s.rows_read, s.page_lines, s.page_papers, s.phone_lines), ' '))
  FROM public.t_steps s, (SELECT cardinality(titles) FROM public.t_was WHERE what = 'before timeline_events' AND who = 'anon') b (n), (SELECT cardinality(titles) FROM public.t_was WHERE what = 'after timeline_events' AND who = 'anon') a (n) $$;
SELECT public.t_steps_fine('the file');

-- 1. The table and the view over it: exactly the rows that were read before and that the rule leaves open, for everyone who asks.
CREATE FUNCTION public.t_table_as_ruled(p_what text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE r record;
BEGIN
  FOR r IN SELECT w.what, w.who, w.titles, (SELECT coalesce(array_agg(x.title ORDER BY x.title COLLATE "C"), '{}') FROM public.t_rows x
                                            WHERE x.title = ANY (b.titles) AND public.t_line_open(w.who, x.car, x.kind, x.author) AND (x.pic IN ('none', 'elsewhere') OR public.t_pics_open(w.who, x.car, x.author))) AS ruled
             FROM public.t_was w JOIN public.t_was b ON b.who = w.who AND b.what = 'before ' || substr(w.what, length(p_what) + 1)
            WHERE w.what IN (p_what || 'timeline_events', p_what || 'vehicle_timeline_events') LOOP
    PERFORM public.t_assert(r.titles = r.ruled, format('%s: %s reads %s rows, the rule says %s; first difference %s', r.what, r.who, cardinality(r.titles), cardinality(r.ruled),
      (SELECT min(d) FROM (SELECT unnest(r.titles) EXCEPT SELECT unnest(r.ruled) UNION (SELECT unnest(r.ruled) EXCEPT SELECT unnest(r.titles))) q (d))));
  END LOOP;
END $$;
SELECT public.t_table_as_ruled('after ');
SELECT public.t_assert(NOT EXISTS (SELECT 1 FROM public.t_was w, unnest(w.titles) t WHERE w.what = 'after timeline_events' AND w.who IN ('anon', 'stranger') AND (t ~ '\|(receipt|typed|talk|paid)\|' OR (public.t_persons(split_part(t, '|', 1)) AND t ~ '\|(ours|mixed|meta|analysis|who)\|'))),
  'a visitor reads no paper, no payment and, on a person''s car, no picture address and nothing about who added a line');
SELECT public.t_assert((SELECT titles FROM public.t_was WHERE what = 'after timeline_events' AND who = w) = (SELECT titles FROM public.t_was WHERE what = 'before timeline_events' AND who = w), w || ' reads what they read before') FROM unnest(ARRAY['service', 'admin']) w;
SELECT public.t_assert((SELECT array_agg(t ORDER BY t COLLATE "C") FROM public.t_was, unnest(titles) t WHERE what = 'after timeline_events' AND who = w AND public.t_tied(w, split_part(t, '|', 1))) =
  (SELECT array_agg(t ORDER BY t COLLATE "C") FROM public.t_was, unnest(titles) t WHERE what = 'before timeline_events' AND who = w AND public.t_tied(w, split_part(t, '|', 1))), w || ' reads everything on their cars as before, whatever ties them') FROM unnest(ARRAY['owner', 'contributor']) w;
SELECT public.t_assert(viewer_text.car_is_a_persons(c.id) = public.t_persons(c.car), 'whose car: ' || c.car) FROM public.t_cars c;
SELECT public.t_assert(viewer_text.car_is_a_persons(NULL) = false AND viewer_text.car_is_a_persons(gen_random_uuid()) = false, 'no car is nobody''s');

-- 2. The other table: the same labels; a row without a car or a source counts as nobody labelled it.
SELECT public.t_assert(w.titles = (SELECT coalesce(array_agg(l.title ORDER BY l.title COLLATE "C"), '{}') FROM public.t_lines l WHERE l.title = ANY (b.titles) AND public.t_line_open(w.who, l.car, l.kind, l.author)),
  'vehicle_timeline: ' || w.who || ' reads what the labels say: ' || array_to_string(w.titles, ' ')) FROM public.t_was w JOIN public.t_was b ON b.who = w.who AND b.what = 'before vehicle_timeline' WHERE w.what = 'after vehicle_timeline';

-- 3. The page's reader: the same lines, whatever picture they name; without the addresses of our own pictures for those who may not have them; the rest untouched.
DO $$
DECLARE r record; v_ruled jsonb;
BEGIN
  FOR r IN SELECT a.who, a.car, a.j AS now, b.j AS was FROM public.t_was a JOIN public.t_was b ON b.what = 'before page' AND b.who = a.who AND b.car = a.car WHERE a.what = 'after page' LOOP
    PERFORM public.t_assert((r.now IS NULL) = (r.was IS NULL) AND (r.now IS NULL) = (r.car = 'private' AND NOT public.t_tied(r.who, r.car)), format('page: %s on %s has an answer when there was one', r.who, r.car));
    CONTINUE WHEN r.now IS NULL;
    SELECT coalesce(jsonb_agg(jsonb_build_object('pictures', coalesce(cardinality(p.urls), 0)) || CASE WHEN public.t_pics_open(r.who, x.car, x.author) OR x.pic NOT IN ('ours', 'mixed', 'meta', 'who') THEN e WHEN x.pic = 'who' THEN e || '{"metadata": {"stage": "discovery"}}'
                                   WHEN x.pic = 'ours' THEN e || '{"image_urls": []}' WHEN x.pic = 'mixed' THEN e || '{"image_urls": ["https://auction.example/one.jpg", "https://auction.example/two.jpg"]}'
                                   ELSE e || '{"metadata": {"image_count": 1}}' END ORDER BY o), '[]') INTO v_ruled
      FROM jsonb_array_elements(r.was -> 'timeline_events') WITH ORDINALITY y (e, o) JOIN public.t_rows x ON x.id = (e ->> 'id')::uuid JOIN public.t_pics p USING (pic) WHERE public.t_line_open(r.who, x.car, x.kind, x.author);
    PERFORM public.t_assert(r.now -> 'timeline_events' = v_ruled, format('page: %s on %s gets the lines the rule leaves open, in their order: %s lines, ruled %s', r.who, r.car, jsonb_array_length(r.now -> 'timeline_events'), jsonb_array_length(v_ruled)));
    PERFORM public.t_assert((r.now #>> '{stats,event_count}')::int = jsonb_array_length(v_ruled)
      AND (r.now #>> '{stats,last_activity}')::timestamptz IS NOT DISTINCT FROM (SELECT max((e ->> 'created_at')::timestamptz) FROM jsonb_array_elements(v_ruled) e), format('page: %s on %s: the count and the last activity are those lines', r.who, r.car));
    PERFORM public.t_assert((r.now - 'timeline_events' - 'stats') = (r.was - 'timeline_events' - 'stats') AND (r.now -> 'stats') - 'event_count' - 'last_activity' = (r.was -> 'stats') - 'event_count' - 'last_activity',
      format('page: %s on %s: nothing else moved', r.who, r.car));
  END LOOP;
END $$;
SELECT public.t_assert(j -> 'timeline_events' @> '[{"title": "owned|photo|ours|nobody", "image_urls": [], "pictures": 2}]' AND j::text NOT LIKE '%a skill%' AND j::text NOT LIKE '%/storage/v1/%' AND j::text NOT LIKE '%owned|receipt|%'
  AND j::text NOT LIKE '%someone@fixture.example%' AND j::text NOT LIKE '%a street%' AND j::text LIKE '%Reno, NV%', 'page: a visitor keeps the line of a photo day without its pictures and without who added it, keeps a listing''s own place, and gets no paper')
  FROM public.t_was WHERE what = 'after page' AND who = 'anon' AND car = 'owned';

-- 4. The graph's reader counts, by type, what the asker may read as a line.
SELECT public.t_assert(coalesce((SELECT jsonb_object_agg(e ->> 'event_type', e -> 'n') FROM jsonb_array_elements(a.j -> 'events') e), '{}') =
    coalesce((SELECT jsonb_object_agg(q.event_type, q.n) FROM (SELECT k.event_type, count(*) AS n FROM public.t_rows x JOIN public.t_kinds k USING (kind)
                WHERE x.car = a.car AND a.j IS NOT NULL AND public.t_line_open(a.who, x.car, x.kind, x.author) GROUP BY 1) q), '{}')
    AND (a.j IS NULL) = (b.j IS NULL) AND (a.j - 'events') IS NOT DISTINCT FROM (b.j - 'events'), 'graph: ' || a.who || ' on ' || a.car || ' counts what they may read: ' || coalesce(a.j ->> 'events', 'no answer'))
  FROM public.t_was a JOIN public.t_was b ON b.what = 'before graph' AND b.who = a.who AND b.car = a.car WHERE a.what = 'after graph';

-- The phone's page, the mileage history and a shop's page run with the caller's rights: they count and give every line the caller may read, also a photo row's, and no more.
CREATE FUNCTION public.t_lines_open(p_who text, p_car text) RETURNS TABLE (title text, n bigint, pic text) LANGUAGE sql AS $$  -- open before by the table's own rules, and open by the label
  SELECT x.title, x.n, x.pic FROM public.t_rows x JOIN public.t_was b ON b.what = 'before timeline_events' AND b.who = p_who AND x.title = ANY (b.titles) WHERE x.car = p_car AND public.t_line_open(p_who, x.car, x.kind, x.author) $$;
SELECT public.t_assert((a.j #>> '{timeline,total}')::bigint = q.n AND (a.j #>> '{timeline,dated}')::bigint = q.n AND (a.j #>> '{timeline,as_of}')::timestamptz IS NOT DISTINCT FROM timestamptz '2020-01-01' + q.last * interval '1 hour'
    AND jsonb_array_length(a.j #> '{timeline,days}') = q.n, format('phone: %s on %s has %s lines, may read %s', a.who, a.car, a.j #>> '{timeline,total}', q.n))
  FROM public.t_was a, LATERAL (SELECT count(*) AS n, max(l.n) AS last FROM public.t_lines_open(a.who, a.car) l) q WHERE a.what = 'after phone';
SELECT public.t_assert(a.j = q.j, format('mileage: %s on %s has %s readings, may read %s', a.who, a.car, jsonb_array_length(a.j), jsonb_array_length(q.j)))
  FROM public.t_was a, LATERAL (SELECT coalesce(jsonb_agg(jsonb_build_object('date', date '2020-01-01' + l.n::int, 'type', k.event_type, 'title', l.title, 'mileage', l.n) ORDER BY l.n), '[]') AS j
                                  FROM public.t_lines_open(a.who, a.car) l JOIN public.t_kinds k ON k.kind = split_part(l.title, '|', 2) WHERE l.pic IN ('none', 'ours', 'who')) q WHERE a.what = 'after miles';
SELECT public.t_assert((a.j -> c.car ->> 'jobs')::bigint = jsonb_array_length(a.j -> c.car -> 'lines') AND a.j -> c.car -> 'lines' = (SELECT coalesce(jsonb_agg(e ORDER BY o), '[]') FROM jsonb_array_elements(b.j -> c.car -> 'lines') WITH ORDINALITY y (e, o)
                                                                                                                      WHERE e ->> 'title' IN (SELECT l.title FROM public.t_lines_open(a.who, c.car) l)),
    format('shop: %s on %s gets %s of %s jobs, each as before with its hours and the number of its pictures', a.who, c.car, a.j -> c.car ->> 'jobs', b.j -> c.car ->> 'jobs'))
  FROM public.t_was a JOIN public.t_was b ON b.what = 'before shop' AND b.who = a.who, (VALUES ('owned'), ('served')) c (car) WHERE a.what = 'after shop';
SELECT public.t_assert((SELECT j -> 'owned' ->> 'jobs' FROM public.t_was WHERE what = 'before shop' AND who = 'anon') = '74' AND (SELECT j -> 'owned' ->> 'jobs' FROM public.t_was WHERE what = 'after shop' AND who = 'anon') = '24'
  AND (SELECT j -> 'owned' -> 'lines' @> '[{"title": "owned|photo|ours|nobody", "image_count": 2}, {"title": "owned|photo|mixed|nobody", "image_count": 3}]' FROM public.t_was WHERE what = 'after shop' AND who = 'anon')
  AND (SELECT count(*) FROM public.t_was WHERE what = 'after phone' AND who = 'anon' AND car = 'private' AND j #>> '{timeline,total}' = '0') = 1, 'shop and phone: a visitor keeps the line of a photo day and the number of its pictures');
SELECT public.t_assert(NOT EXISTS (SELECT 1 FROM public.t_was WHERE what IN ('after phone', 'after miles', 'after shop', 'after org', 'after relation', 'after days', 'after sale') AND j::text ~ '/storage/v1/|someone@fixture'), 'none of these gives an address or a name');
-- A shop's own page, and what a person did there, say when that was: by the last line the asker may read, also a photo row's. The rest of the page is as before.
SELECT public.t_assert((a.j -> c.car ->> 'last_contribution_at')::timestamptz = (timestamp '2020-01-01 12:00' + q.n * interval '1 day') AT TIME ZONE 'UTC', format('shop page: %s on %s: last at %s, may read up to line %s', a.who, c.car, a.j -> c.car ->> 'last_contribution_at', q.n))
  FROM public.t_was a, (VALUES ('owned'), ('served')) c (car), LATERAL (SELECT max(l.n) AS n FROM public.t_lines_open(a.who, c.car) l WHERE l.pic <> 'elsewhere') q WHERE a.what = 'after org';
SELECT public.t_assert(a.j - 'owned' - 'served' = b.j - 'owned' - 'served' AND jsonb_typeof(a.j -> 'import') = 'object', 'shop page: ' || a.who || ': the other cars and the asker''s own part as before') FROM public.t_was a JOIN public.t_was b ON b.what = 'before org' AND b.who = a.who WHERE a.what = 'after org';
SELECT public.t_assert(count(DISTINCT j -> 'owned' ->> 'last_contribution_at') = CASE what WHEN 'before org' THEN 1 ELSE 3 END, what || ': before, one date for everyone; after, one for visitors, one for the people of the car, one for the row''s author') FROM public.t_was WHERE what IN ('before org', 'after org') GROUP BY what;
SELECT public.t_assert((a.j #>> '{last_by_source,timeline_event}')::timestamptz = (timestamp '2020-01-01 12:00' + q.n * interval '1 day') AT TIME ZONE 'UTC', format('a person''s record at a shop: %s reads %s, may read up to line %s', a.who, a.j #>> '{last_by_source,timeline_event}', q.n))
  FROM public.t_was a, LATERAL (SELECT max(l.n) AS n FROM (VALUES ('owned'), ('served')) c (car), LATERAL public.t_lines_open(a.who, c.car) l WHERE l.pic <> 'elsewhere' AND l.title LIKE '%|author') q WHERE a.what = 'after relation' AND a.who <> 'anon';
SELECT public.t_assert(count(DISTINCT j) FILTER (WHERE what = 'before relation' AND who <> 'anon') = 1 AND count(DISTINCT j) FILTER (WHERE what = 'after relation' AND who <> 'anon') = 2 AND bool_and(j::text LIKE '"refused%') FILTER (WHERE who = 'anon'), 'before, everybody signed in read the same record; after, it depends on who asks; without an account it is refused, as before') FROM public.t_was WHERE what IN ('before relation', 'after relation');
-- A line without a car stays with whoever wrote it, for a shop too.
BEGIN;
INSERT INTO public.timeline_events (id, user_id, organization_id, event_type, source, title, event_date) VALUES ('70000000-0000-4000-8000-000000000002', 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee', 'c1000000-0000-4000-8000-000000000001', 'service', 'work_session', 'no car', '2023-12-01');
SELECT public.t_assert((w = 'anon' OR (public.t_relation(w) #>> '{last_by_source,timeline_event}' LIKE '2023-12-01%') = (w = 'author')) AND public.t_as(w, $q$SELECT count(*)::text FROM public.timeline_events WHERE vehicle_id IS NULL$q$) = CASE w WHEN 'author' THEN '1' ELSE '0' END, 'a line without a car, asked by ' || w) FROM unnest(ARRAY['anon', 'stranger', 'owner', 'author']) w;
ROLLBACK;
-- What a car had done at another shop says nothing on this shop's page; and a day whose only line is a photo of ours still counts, for a visitor who may not read that row on the table.
BEGIN;
INSERT INTO public.timeline_events (id, vehicle_id, organization_id, source, event_type, title, event_date, image_urls)
SELECT x.id::uuid, c.id, x.shop::uuid, x.source, x.kind, x.title, x.day::date, x.urls
  FROM (VALUES ('70000000-0000-4000-8000-000000000003', 'owned', 'c1000000-0000-4000-8000-000000000002', 'bat', 'auction_sold', 'at the other shop', '2023-11-01', NULL::text[]),
               ('70000000-0000-4000-8000-000000000004', 'companys', 'c1000000-0000-4000-8000-000000000001', 'photo_upload', 'pending_analysis', 'only a photo', '2023-10-01', ARRAY['https://example.supabase.co/storage/v1/object/public/vehicle-images/z.jpg'])) x (id, car, shop, source, kind, title, day, urls)
  JOIN public.t_cars c USING (car);
SELECT public.t_assert(public.t_org(w.who) -> 'owned' = w.j -> 'owned', 'shop page: a later line at another shop changed ' || w.who || '''s date') FROM public.t_was w WHERE w.what = 'after org';
SELECT public.t_assert((public.t_org('anon') #>> '{companys,last_contribution_at}')::timestamptz = '2023-10-01 12:00+00' AND public.t_as('anon', $q$SELECT count(*)::text FROM public.timeline_events WHERE title = 'only a photo'$q$) = '0', 'shop page: a day with only a photo: ' || coalesce((public.t_org('anon') -> 'companys')::text, 'nothing'));
ROLLBACK;
-- The hours of a day of work: those of the lines the asker may read; the photos of the day as before.
SELECT public.t_assert(a.j = (SELECT jsonb_object_agg(date '2020-01-01' + x.n::int, jsonb_build_array(3, CASE WHEN EXISTS (SELECT 1 FROM public.t_lines_open(a.who, a.car) l WHERE l.title = x.title) THEN 1.5 ELSE 0 END)) FROM public.t_rows x WHERE x.car = a.car AND x.pic IN ('none', 'ours')),
  format('work days: %s on %s: %s', a.who, a.car, left(a.j::text, 200))) FROM public.t_was a WHERE a.what = 'after days';
SELECT public.t_assert((SELECT count(*) FROM jsonb_each(j) d WHERE d.value ->> 1 = '1.5') = CASE what WHEN 'before days' THEN 28 ELSE 8 END, what || ': a visitor''s hours on a person''s car: before all but a phone''s, after those of the open kinds') FROM public.t_was WHERE what IN ('before days', 'after days') AND who = 'anon' AND car = 'owned';
-- The proof of a sale and the price taken from it: the sale stays, its line's words and price come to those who read the line.
SELECT public.t_assert(a.j -> 'proof' = q.titles AND (a.j ->> 'price')::numeric = q.price, format('sale: %s on %s gets %s', a.who, a.car, a.j))
  FROM public.t_was a, LATERAL (SELECT coalesce(jsonb_agg('Sold ' || k.kind || ' ' || coalesce(w.who, 'nobody') ORDER BY 'Sold ' || k.kind || ' ' || coalesce(w.who, 'nobody') COLLATE "C"), '[null]') AS titles, max(k.price + (w.who IS NULL)::int) AS price
                                  FROM (VALUES ('ad', 100), ('typed', 200), ('call', 300)) k (kind, price), (VALUES (NULL::text), ('author')) w (who) WHERE public.t_line_open(a.who, a.car, k.kind, w.who)) q WHERE a.what = 'after sale';
SELECT public.t_assert((SELECT j ->> 'price' FROM public.t_was WHERE what = 'after sale' AND who = w AND car = 'sold') = p, 'sale: ' || w || ' gets ' || p) FROM (VALUES ('anon', '101'), ('owner', '201'), ('author', '300'), ('service', '301')) x (w, p);
BEGIN;
UPDATE public.timeline_row_labels SET read_by = 'car_people' WHERE field = 'source' AND value = 'bat';
SELECT public.t_sales('shut ');
SELECT public.t_assert(j -> 'proof' = '[null]' AND j ->> 'price' IS NULL, 'sale: with every line closed the sale still stands, without words or price: ' || j::text) FROM public.t_was WHERE what = 'shut sale' AND who = 'anon' AND car = 'sold';
ROLLBACK;
-- The lines a screen asks for by themselves: the rows of the table whole, less what stays with the people of the car.
DO $$
DECLARE r record; v_now jsonb; v_ruled jsonb;
BEGIN
  FOR r IN SELECT p.who, c.car FROM public.t_people p, public.t_cars c LOOP
    v_now := public.t_rows_of(r.who, r.car);
    SELECT coalesce(jsonb_agg(to_jsonb(t) || '{"search_vector": null}' || CASE WHEN public.t_pics_open(r.who, x.car, x.author) THEN '{}'::jsonb
        ELSE CASE x.pic WHEN 'ours' THEN '{"image_urls": []}' WHEN 'mixed' THEN '{"image_urls": ["https://auction.example/one.jpg", "https://auction.example/two.jpg"]}' WHEN 'meta' THEN '{"metadata": {"image_count": 1}}'
                        WHEN 'who' THEN '{"metadata": {"stage": "discovery"}}' WHEN 'analysis' THEN '{"photo_analysis": {}}' ELSE '{}' END::jsonb END ORDER BY t.event_date DESC), '[]') INTO v_ruled
      FROM public.t_lines_open(r.who, r.car) l JOIN public.t_rows x ON x.title = l.title JOIN public.timeline_events t ON t.id = x.id;
    PERFORM public.t_assert(v_now = v_ruled, format('rows: %s on %s gets %s rows, ruled %s', r.who, r.car, jsonb_array_length(v_now), jsonb_array_length(v_ruled)));
  END LOOP;
END $$;
SELECT public.t_assert(jsonb_array_length(public.t_rows_of('anon', 'owned')) = 28 AND jsonb_array_length(public.t_rows_of('owner', 'owned')) = 88 AND public.t_rows_of('anon', 'owned')::text !~ '/storage/v1/|someone@fixture|a street|a skill', 'rows: a visitor gets the 28 lines of a person''s car, its owner 88');
SELECT public.t_assert(public.t_as('anon', $q$SELECT string_agg(title, ' ') FROM (SELECT title FROM public.vehicle_timeline_rows('10000000-0000-4000-8000-000000000001') WHERE event_type = 'auction_sold' ORDER BY event_date DESC LIMIT 2) x$q$) = 'owned|ad|who|nobody owned|ad|who|author', 'rows: ordered, filtered and limited like a table');
-- What a visitor may ask the line reader for itself: a line as the page has it, no more.
SELECT public.t_assert(public.t_as(w, $q$SELECT string_agg(title, ' ' ORDER BY title COLLATE "C") FROM viewer_text.timeline_lines('10000000-0000-4000-8000-000000000001')$q$) = (SELECT string_agg(l.title, ' ' ORDER BY l.title COLLATE "C") FROM public.t_lines_open(w, 'owned') l)
  AND public.t_as(w, $q$SELECT count(*)::text FROM viewer_text.timeline_lines('10000000-0000-4000-8000-000000000005')$q$) = (SELECT count(*)::text FROM public.t_lines_open(w, 'private'))
  AND public.t_as(w, $q$SELECT coalesce(string_agg(l::text, ' '), '') FROM viewer_text.timeline_lines('10000000-0000-4000-8000-000000000001') l$q$) ~ '/storage/v1/|someone@fixture' = public.t_pics_open(w, 'owned', NULL), 'the line reader gives ' || w || ' what the page gives')
  FROM unnest(ARRAY['anon', 'stranger', 'owner', 'contributor', 'admin', 'service']) w;
-- A car that was deleted, or is not there, has no lines for a visitor; its people keep them.
BEGIN;
UPDATE public.vehicles SET deleted_at = now() WHERE id = '10000000-0000-4000-8000-000000000001';
SELECT public.t_assert((public.t_ask(w, 'vehicle_profile_read', 'owned') #>> '{timeline,total}')::int = n AND jsonb_array_length(public.t_ask(w, 'get_vehicle_mileage_history', 'owned')) = m, w || ' on a deleted car')
  FROM (VALUES ('anon', 0, 0), ('stranger', 0, 0), ('owner', 88, 32), ('contributor', 88, 32), ('service', 100, 36)) x (w, n, m);
SELECT public.t_assert(public.t_as('anon', $q$SELECT count(*)::text FROM viewer_text.timeline_lines(gen_random_uuid())$q$) = '0', 'a car that is not there');
-- One that was merged into another is still read, as on the table.
UPDATE public.vehicles SET merged_into_vehicle_id = '10000000-0000-4000-8000-000000000004' WHERE id = '10000000-0000-4000-8000-000000000001';
SELECT public.t_assert((public.t_ask(w, 'vehicle_profile_read', 'owned') #>> '{timeline,total}')::int = n AND jsonb_array_length(public.t_ask(w, 'get_vehicle_mileage_history', 'owned')) = m AND jsonb_array_length(public.t_rows_of(w, 'owned')) = n
    AND (public.t_shop(w) -> 'owned' ->> 'jobs')::int = (SELECT count(*) FROM public.t_lines_open(w, 'owned') l WHERE l.pic <> 'elsewhere'), w || ' on a merged car')
  FROM (VALUES ('anon', 28, 12), ('stranger', 28, 12), ('owner', 88, 32), ('service', 100, 36)) x (w, n, m);
ROLLBACK;

-- An admin is asked for once a query: only the active one is let in that way, and a visitor asks without being refused.
SELECT public.t_assert(public.t_as(w, 'SELECT viewer_text.asker_is_admin()::text') = CASE w WHEN 'admin' THEN 'true' ELSE 'false' END, w || ' asked whether an admin') FROM unnest(ARRAY['anon', 'stranger', 'owner', 'contributor', 'author', 'admin']) w;
BEGIN;
UPDATE public.admin_users SET is_active = false;
SELECT public.t_assert(cardinality(public.t_titles('admin', 'timeline_events')) = cardinality(public.t_titles('stranger', 'timeline_events')), 'a former admin reads what a stranger reads');
ROLLBACK;

-- 5. The hours view answers by the reader's own rights; the text search too, once somebody repairs it.
SELECT public.t_assert((SELECT cardinality(titles) FROM public.t_was WHERE what = 'before labor' AND who = 'anon') = 22 AND (SELECT titles FROM public.t_was WHERE what = 'after labor' AND who = 'anon') IS NULL
  AND (SELECT cardinality(titles) FROM public.t_was WHERE what = 'after labor' AND who = 'owner') = 14 AND (SELECT cardinality(titles) FROM public.t_was WHERE what = 'after labor' AND who = 'service') = 22, 'labor: only the people of the car, and jobs');
SELECT public.t_assert(NOT (SELECT prosecdef FROM pg_proc WHERE oid = 'public.search_timeline_events_fulltext(text,integer)'::regprocedure), 'search: runs with the reader''s own rights');

-- 6. A person's own writing: they add a row of any kind, get it back and change it; no stored row moved.
SELECT public.t_assert(public.t_as('stranger', $q$INSERT INTO public.timeline_events (id, vehicle_id, user_id, event_type, source, title) VALUES ('70000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000004',
  'cccccccc-cccc-4ccc-8ccc-cccccccccccc', 'service', 'receipt', 'mine') RETURNING title$q$) = 'mine' AND public.t_as('stranger', $q$UPDATE public.timeline_events SET title = 'still mine' WHERE id = '70000000-0000-4000-8000-000000000001' RETURNING title$q$) = 'still mine'
  AND public.t_as('anon', $q$SELECT count(*)::text FROM public.timeline_events WHERE id = '70000000-0000-4000-8000-000000000001'$q$) = '0', 'a person reads back the row they add, and nobody else does');
DELETE FROM public.timeline_events WHERE id = '70000000-0000-4000-8000-000000000001';
SELECT public.t_assert((SELECT h FROM public.t_stored) = (SELECT md5(string_agg(e::text, '|' ORDER BY e.id)) FROM public.timeline_events e), 'no stored row changed');

-- 7. The labels. Every one says why; one UPDATE shows or hides a kind on all three surfaces; an unlabelled kind closes on a person's car only.
SELECT public.t_assert(public.t_as(w, 'SELECT count(*)::text FROM public.timeline_row_labels') ~ '^refused' AND public.t_as(w, 'UPDATE public.timeline_row_labels SET read_by = ''everyone'' RETURNING value') ~ '^refused', w || ' neither reads nor sets a label') FROM unnest(ARRAY['anon', 'owner', 'admin']) w;
SELECT public.t_assert(public.t_error(q) IS NOT NULL, 'refused: ' || q) FROM unnest(ARRAY[$q$INSERT INTO public.timeline_row_labels (field, value, read_by, why) VALUES ('source', 'x', 'nobody', 'a label that does not exist')$q$,
  $q$INSERT INTO public.timeline_row_labels (field, value, read_by, why) VALUES ('source', ' x', 'everyone', 'a value with a space before it')$q$, $q$INSERT INTO public.timeline_row_labels (field, value, read_by, why) VALUES ('source', 'x', 'everyone', 'short')$q$,
  $q$INSERT INTO public.timeline_row_labels (field, value, read_by, why) VALUES ('title', 'x', 'car_people', 'a column that carries no label')$q$, $q$UPDATE public.timeline_row_labels SET read_by = 'everyone' WHERE field = 'event_type'$q$, $q$INSERT INTO public.timeline_row_labels (field, value, read_by, why) VALUES ('source', 'manual', 'everyone', 'a second label for one kind')$q$]) q;
CREATE FUNCTION public.t_kind_seen(p_kind text) RETURNS text LANGUAGE sql AS $$  -- rows of a kind a visitor reads: table on the owned car, page of the owned car, graph of the owned car, table on the import car
  SELECT concat_ws(' ', (SELECT count(*) FROM unnest(public.t_titles('anon', 'timeline_events')) t WHERE t LIKE 'owned|' || p_kind || '|%'),
    (SELECT count(*) FROM jsonb_array_elements(public.t_page('anon', 'owned') -> 'timeline_events') e WHERE e ->> 'title' LIKE 'owned|' || p_kind || '|%'),
    (SELECT sum((e ->> 'n')::int) FROM jsonb_array_elements(public.t_graph('anon', 'owned') -> 'events') e), (SELECT count(*) FROM unnest(public.t_titles('anon', 'timeline_events')) t WHERE t LIKE 'import|' || p_kind || '|%')) $$;
SELECT public.t_assert(public.t_kind_seen('receipt') = '0 0 28 0' AND public.t_kind_seen('photo') = '4 14 28 9' AND public.t_kind_seen('new') = '0 0 28 6', concat_ws(', ', 'the labels as shipped', public.t_kind_seen('receipt'), public.t_kind_seen('photo'), public.t_kind_seen('new')));
BEGIN;
UPDATE public.timeline_row_labels SET read_by = 'everyone' WHERE field = 'source' AND value = 'receipt_extraction';
SELECT public.t_assert(public.t_kind_seen('receipt') = '4 12 40 8', 'one label shows a kind to everyone, still without our pictures: ' || public.t_kind_seen('receipt'));
UPDATE public.timeline_row_labels SET read_by = 'car_people' WHERE field = 'source' AND value = 'photo_upload';
SELECT public.t_assert(public.t_kind_seen('photo') = '0 0 26 0', 'one label hides a kind: ' || public.t_kind_seen('photo'));
DELETE FROM public.timeline_row_labels WHERE value = 'photo_upload';
SELECT public.t_assert(public.t_kind_seen('photo') = '0 0 26 7', 'without a label it closes on a person''s car and stays open on an import: ' || public.t_kind_seen('photo'));
DELETE FROM public.timeline_row_labels WHERE field = 'event_type';
SELECT public.t_assert(public.t_kind_seen('talk') = '4 12 38 8', 'a type is closed by its own label: ' || public.t_kind_seen('talk'));
ROLLBACK;
SELECT public.t_assert(count(*) = 97 AND count(DISTINCT why) = 9 AND array_agg(value ORDER BY value COLLATE "C") FILTER (WHERE read_by = 'car_people')
  = '{document_upload,invoice,manual,owner_request_2026-11-02,receipt,receipt_extraction,receipt_upload,work_order,work_order_payments,work_orders}', 'the kinds counted on 2026-12-30 have a label, and these ten are closed: ' || count(*)) FROM public.timeline_row_labels WHERE field = 'source';
SELECT public.t_assert(viewer_text.timeline_kinds('source', 'author') = '{apple_health_export,call_history,call_history_lead_pattern,imessage_thread,whatsapp_ingest}', 'the five sources only their author reads on the table are labelled so');
-- The label author closes a kind to the people of the car too, in the readers that run as their owner, and an UPDATE opens it to them.
SELECT public.t_assert((SELECT count(*) FROM public.t_rows x WHERE x.car = 'owned' AND x.kind = 'call') = 12 AND public.t_as(w, $q$SELECT count(*)::text FROM viewer_text.timeline_lines('10000000-0000-4000-8000-000000000001') WHERE source = 'call_history'$q$) = n, 'calls on a person''s car, asked by ' || w)
  FROM (VALUES ('anon', '0'), ('owner', '0'), ('contributor', '0'), ('admin', '0'), ('author', '6'), ('service', '12')) x (w, n);
BEGIN;
UPDATE public.timeline_row_labels SET read_by = 'car_people' WHERE field = 'source' AND value = 'call_history';
SELECT public.t_assert(public.t_as(w, $q$SELECT count(*)::text FROM viewer_text.timeline_lines('10000000-0000-4000-8000-000000000001') WHERE source = 'call_history'$q$) = n, 'and with the label for the car''s people, asked by ' || w) FROM (VALUES ('anon', '0'), ('owner', '12'), ('author', '6')) x (w, n);
ROLLBACK;
SELECT public.t_assert(viewer_text.timeline_kinds('event_type', 'car_people') = '{communication,parts_received,payment}' AND viewer_text.timeline_kinds('event_type', 'everyone') = '{}' AND cardinality(viewer_text.timeline_kinds('source', 'car_people')) = 10
  AND (SELECT p.provolatile FROM pg_proc p WHERE p.oid = 'viewer_text.timeline_kinds(text,text)'::regprocedure) = 's', 'the read rule asks for one column''s labels at a time, once a query and never from an older plan');

-- 8. The helpers: a visitor may run what the read rule and the line reader need, and none that hands out content or says whose a car is.
SELECT public.t_assert(has_function_privilege('anon', f, 'EXECUTE') = (f !~ 'pictures|meta|persons') AND has_function_privilege('authenticated', f, 'EXECUTE') = (f !~ 'pictures|meta|persons') AND has_function_privilege('service_role', f, 'EXECUTE'), 'grants on ' || f)
  FROM (SELECT p.oid::regprocedure::text FROM pg_proc p WHERE p.pronamespace = 'viewer_text'::regnamespace) x (f);
SELECT public.t_assert(count(*) = 12, 'twelve helpers') FROM pg_proc WHERE pronamespace = 'viewer_text'::regnamespace;
SELECT public.t_assert(viewer_text.timeline_meta('10000000-0000-4000-8000-000000000001', NULL, '["https://example.supabase.co/storage/v1/object/public/x.jpg"]') = '{}'
  AND viewer_text.timeline_meta('10000000-0000-4000-8000-000000000001', NULL, '{"a": {"b": ["https://example.supabase.co/storage/v1/object/public/x.jpg"]}, "c": 1}') = '{"c": 1}'
  AND viewer_text.timeline_meta('10000000-0000-4000-8000-000000000001', NULL, '{"location": "Reno, NV", "lot": 3}') = '{"location": "Reno, NV", "lot": 3}'
  AND viewer_text.timeline_meta('10000000-0000-4000-8000-000000000001', NULL, '{"location": "a street", "who": "a name", "lot": 3}') = '{"lot": 3}'
  AND viewer_text.timeline_meta('10000000-0000-4000-8000-000000000001', NULL, '{"location": "Reno, NV", "image_url": "https://fixture.example/storage/v1/object/public/a/one.jpg"}') = '{"location": "Reno, NV"}'
  AND viewer_text.timeline_meta('10000000-0000-4000-8000-000000000001', NULL, '{"https://example.supabase.co/storage/v1/object/public/x.jpg": 1, "c": 1}') = '{"c": 1}'
  AND viewer_text.timeline_meta('10000000-0000-4000-8000-000000000001', NULL, NULL) IS NULL AND viewer_text.timeline_pictures('10000000-0000-4000-8000-000000000001', NULL, NULL) IS NULL, 'metadata of any shape loses the keys that hold an address, and nothing stays nothing');
-- A place noted as a point on the map goes, and one noted beside a person; a kind of note is known by its key.
SELECT public.t_assert(viewer_text.timeline_meta('10000000-0000-4000-8000-000000000001', NULL, m::jsonb) = '{"lot": 3}' AND viewer_text.timeline_meta('10000000-0000-4000-8000-000000000004', NULL, m::jsonb) = m::jsonb AND viewer_text.timeline_holds_back(NULL, m::jsonb), 'a note about who or where: ' || m)
  FROM unnest(ARRAY['{"location": {"latitude": 1, "longitude": 2}, "lot": 3}', '{"gps_lat": 1, "lot": 3}', '{"gps_lng": 1, "location": "Reno, NV", "lot": 3}', '{"where": {"coordinates": {"lat": 1}}, "lot": 3}', '{"who": "a name", "lot": 3}', '{"image_maker": "a name", "lot": 3}', '{"uploaded_by": "a name", "lot": 3}',
    '{"contextual_analysis": {"who": {"skill_level": "x"}}, "lot": 3}', '{"user_commitment_score": {"level": "x"}, "lot": 3}', '{"extracted_metadata": [{"location": {"latitude": 1}}], "lot": 3}', '{"location_gps": [1, 2], "lot": 3}', '{"coordinates": [1, 2], "location": "a street", "lot": 3}']) m;
SELECT public.t_assert(NOT p.prosecdef AND has_function_privilege('anon', p.oid, 'EXECUTE') AND has_function_privilege('authenticated', p.oid, 'EXECUTE') AND has_function_privilege('service_role', p.oid, 'EXECUTE') AND NOT EXISTS (SELECT 1 FROM aclexplode(p.proacl) a WHERE a.grantee = 0), 'the reader for a screen: a visitor may ask it, and it runs as them')
  FROM pg_proc p WHERE p.oid = 'public.vehicle_timeline_rows(uuid)'::regprocedure;

-- 9. The watch: quiet as shipped, and it rings for each thing that could be taken away.
CREATE FUNCTION public.t_watch() RETURNS text LANGUAGE sql AS $$ SELECT coalesce(string_agg(x, ' + ' ORDER BY x COLLATE "C"), 'quiet') FROM jsonb_array_elements_text(public.assay_private_row_exposure() -> 'exposed') x $$;
CREATE FUNCTION public.t_line(p_rank int) RETURNS text LANGUAGE plpgsql AS $$  -- what one line of the watch says by itself
DECLARE v text; BEGIN
  BEGIN
    DELETE FROM public.private_row_probes WHERE rank <> p_rank; DELETE FROM public.private_row_policy_copies; v := public.t_watch();
    RAISE no_data_found;
  EXCEPTION WHEN no_data_found THEN NULL; END;
  RETURN v; END $$;
SELECT public.t_assert(count(*) = 8, 'the watch has its eight lines') FROM public.private_row_probes WHERE owner_lane = 'timeline-rows';
SELECT public.t_assert(count(*) = 7, 'and each has rows to look at, but the one that looks for what is not there') FROM jsonb_array_elements(public.assay_private_row_exposure() -> 'relations') r WHERE (r ->> 'private_sampled')::int > 0;
SELECT public.t_assert(public.t_watch() = 'quiet', 'the watch is quiet: ' || public.t_watch());
BEGIN;
DROP POLICY timeline_events_kind_read ON public.timeline_events;
SELECT public.t_assert(public.t_watch() = 'get_vehicle_profile_data(uuid) policy copy of timeline_events + timeline_events + vehicle_profile_read(uuid) policy copy of timeline_events', 'it rings without the read rule: ' || public.t_watch());
SELECT public.t_assert(public.t_line(n) = 'timeline_events', 'without the rule, line ' || n || ' rings by itself: ' || public.t_line(n)) FROM unnest(ARRAY[69, 70, 77, 78]) n;
ROLLBACK;
BEGIN;
ALTER POLICY timeline_events_kind_read ON public.timeline_events USING (user_id = (SELECT auth.uid()) OR viewer_text.timeline_row_open(vehicle_id, user_id, source, event_type, false));
SELECT public.t_assert(public.t_watch() = 'get_vehicle_profile_data(uuid) policy copy of timeline_events + timeline_events + vehicle_profile_read(uuid) policy copy of timeline_events', 'it rings when the rule forgets the pictures: ' || public.t_watch());
SELECT public.t_assert(public.t_line(n) = CASE n WHEN 69 THEN 'quiet' ELSE 'timeline_events' END, 'without the pictures, line ' || n || ' by itself: ' || public.t_line(n)) FROM unnest(ARRAY[69, 70, 77, 78]) n;
ROLLBACK;
BEGIN;
DROP POLICY vehicle_timeline_kind_read ON public.vehicle_timeline;
SELECT public.t_assert(public.t_watch() = 'vehicle_timeline', 'it rings without the other table''s: ' || public.t_watch());
ROLLBACK;
BEGIN;
DO $$ BEGIN EXECUTE (SELECT def FROM public.t_texts WHERE f = 'get_vehicle_profile_data(uuid)'); END $$;
SELECT public.t_assert(public.t_watch() = 'get_vehicle_profile_data()', 'it rings when the page''s reader loses its patch: ' || public.t_watch());
ROLLBACK;
BEGIN;
DO $$ BEGIN EXECUTE replace(pg_get_functiondef('public.get_vehicle_profile_data(uuid)'::regprocedure), 'viewer_text.timeline_pictures(vehicle_id, user_id, image_urls) AS image_urls', 'image_urls'); END $$;
SELECT public.t_assert(public.t_watch() = 'get_vehicle_profile_data()', 'it rings when that reader gives the picture addresses again: ' || public.t_watch());
ROLLBACK;
BEGIN;
DO $$ BEGIN EXECUTE replace(pg_get_functiondef('public.get_vehicle_profile_data(uuid)'::regprocedure), 'viewer_text.timeline_meta(vehicle_id, user_id, metadata) AS metadata', 'metadata'); END $$;
SELECT public.t_assert(public.t_watch() = 'get_vehicle_profile_data()', 'or what was noted about whoever added a line: ' || public.t_watch());
ROLLBACK;
BEGIN;
DO $$ BEGIN EXECUTE replace(pg_get_functiondef('viewer_text.timeline_rows(uuid)'::regprocedure), 'r.image_urls := viewer_text.timeline_pictures(r.vehicle_id, r.user_id, r.image_urls);', ''); END $$;
SELECT public.t_assert(public.t_watch() = 'vehicle_timeline_rows()', 'it rings when the reader for a screen gives the picture addresses: ' || public.t_watch());
ROLLBACK;
BEGIN;
DO $$ BEGIN EXECUTE replace(pg_get_functiondef('viewer_text.timeline_rows(uuid)'::regprocedure), 'r.metadata := viewer_text.timeline_meta(r.vehicle_id, r.user_id, r.metadata);', ''); END $$;
SELECT public.t_assert(public.t_watch() = 'vehicle_timeline_rows()', 'or what was noted about whoever added a line: ' || public.t_watch());
ROLLBACK;
BEGIN;
UPDATE public.timeline_events SET receipt_data = '{"scan": "https://example.supabase.co/storage/v1/object/public/vehicle-images/g.jpg"}' WHERE title = 'owned|photo|none|nobody';
SELECT public.t_assert(public.t_watch() = 'timeline_events' AND public.t_line(81) = 'timeline_events', 'it rings when an open line names a picture of ours where the read rule does not look: ' || public.t_watch());
ROLLBACK;
BEGIN;
DELETE FROM public.timeline_row_labels WHERE field = 'event_type';
UPDATE public.timeline_row_labels SET read_by = 'everyone' WHERE read_by = 'car_people';
SELECT public.t_assert(public.t_watch() = 'get_vehicle_profile_data() + timeline_events + vehicle_timeline + vehicle_timeline_rows()', 'and when the labels are opened: ' || public.t_watch());
ROLLBACK;
-- The two lines for cars that are a person's another way ring by themselves when that way is forgotten.
BEGIN;
DELETE FROM public.private_row_probes WHERE rank NOT IN (77, 78);
CREATE OR REPLACE FUNCTION viewer_text.car_is_a_persons(p_vehicle_id uuid) RETURNS boolean LANGUAGE sql STABLE AS 'SELECT EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = $1 AND v.user_id IS NOT NULL)';
DELETE FROM public.private_row_probes WHERE rank = 78;
SELECT public.t_assert(public.t_watch() = 'timeline_events', 'it rings for a car whose person stands in owner_id: ' || public.t_watch());
ROLLBACK;
BEGIN;
CREATE OR REPLACE FUNCTION viewer_text.car_is_a_persons(p_vehicle_id uuid) RETURNS boolean LANGUAGE sql STABLE AS 'SELECT EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = $1 AND coalesce(v.user_id, v.owner_id, v.uploaded_by) IS NOT NULL)';
DELETE FROM public.private_row_probes WHERE rank <> 78;
SELECT public.t_assert(public.t_watch() = 'timeline_events', 'it rings for a car that is a person''s through who works on it: ' || public.t_watch());
ROLLBACK;
-- The daily counts: one kind without a label on a person's car, no patch lost; and each moves when it should.
CREATE FUNCTION public.t_count(p_key text) RETURNS text LANGUAGE plpgsql AS $$ DECLARE v text; BEGIN
  EXECUTE (SELECT 'SELECT left_n || '' of '' || of_n FROM (' || count_sql || ') q' FROM public.done_checks WHERE key = p_key AND stall_days = 0) INTO v; RETURN v; END $$;
SELECT public.t_assert(public.t_count('timeline-kinds-have-a-label') = '1 of 7' AND public.t_count('timeline-kinds-patches-in-place') = '0 of 11', concat_ws(' and ', 'the daily counts say', public.t_count('timeline-kinds-have-a-label'), public.t_count('timeline-kinds-patches-in-place')));
BEGIN;
INSERT INTO public.timeline_row_labels (field, value, read_by, why) VALUES ('source', 'a source nobody labelled', 'everyone', 'labelled by the fixture');
DO $$ BEGIN EXECUTE (SELECT def FROM public.t_texts WHERE f = 'vehicle_profile_read(uuid)'); END $$;
SELECT public.t_assert(public.t_count('timeline-kinds-have-a-label') = '0 of 7' AND public.t_count('timeline-kinds-patches-in-place') = '1 of 11', 'and move with a label and with a lost patch');
DO $$ BEGIN EXECUTE 'CREATE OR REPLACE VIEW public.sold_vehicle_proof WITH (security_barrier = true) AS ' || (SELECT def FROM public.t_view); END $$;
SELECT public.t_assert(public.t_count('timeline-kinds-patches-in-place') = '2 of 11', 'and with the view''s');
ROLLBACK;
-- A reader that lost only a part of its patches rings too, one that asks once more does not.
CREATE FUNCTION public.t_swap(p_function text, p_from text, p_to text) RETURNS void LANGUAGE plpgsql AS $$ DECLARE d text := pg_get_functiondef(p_function::regprocedure); BEGIN
  IF position(p_from IN d) = 0 THEN RAISE EXCEPTION 'FAIL: nothing to swap in %: %', p_function, p_from; END IF; EXECUTE replace(d, p_from, p_to); END $$;
BEGIN;
SELECT public.t_swap('public.get_vehicle_profile_data(uuid)', 'viewer_text.timeline_meta(vehicle_id, user_id, metadata) AS metadata', 'metadata');
SELECT public.t_assert(public.t_count('timeline-kinds-patches-in-place') = '1 of 11', 'a part of the page''s patches lost');
ROLLBACK;
BEGIN;
SELECT public.t_swap('public.get_vehicle_profile_data(uuid)', '''comment_count'', (', '''work_line_count'', (SELECT count(*) FROM viewer_text.timeline_lines(p_vehicle_id) l WHERE l.duration_hours > 0), ''comment_count'', (');
SELECT public.t_assert(public.t_count('timeline-kinds-patches-in-place') = '0 of 11' AND (public.t_page('anon', 'owned') #>> '{stats,work_line_count}')::int = 28, 'later work that asks once more');
ROLLBACK;
SELECT public.t_assert(count(*) = 3 AND bool_and(c.recorded_hash = (SELECT h.policy_hash FROM public.private_row_policy_hash(c.relation, c.policy_filter) h)) AND count(*) FILTER (WHERE c.reader = 'get_vehicle_profile_data(uuid)' AND c.note LIKE '%restated through viewer_text.timeline_row_open') = 1
  AND count(*) FILTER (WHERE c.reader = 'vehicle_profile_read(uuid)' AND c.relation IN ('timeline_events', 'vehicles')) = 2, 'the readers'' copies of the rule are recorded') FROM public.private_row_policy_copies c;

-- 10. Applied again, the file changes nothing: not a text, not a label somebody changed since, not the note.
CREATE TABLE public.t_once AS SELECT p.oid::regprocedure::text AS f, pg_get_functiondef(p.oid) AS def FROM pg_proc p WHERE p.pronamespace IN ('public'::regnamespace, 'viewer_text'::regnamespace) AND p.prokind = 'f' AND p.proname !~ '^t_';
UPDATE public.timeline_row_labels SET read_by = 'everyone' WHERE value = 'owner_request_2026-11-02';
CREATE TABLE public.t_note AS SELECT * FROM public.private_row_policy_copies;
\ir ../migrations/20261231062500_timeline_rows_by_kind.sql
SELECT public.t_assert(NOT EXISTS (SELECT 1 FROM public.t_once b WHERE pg_get_functiondef(b.f::regprocedure) <> b.def) AND (SELECT read_by FROM public.timeline_row_labels WHERE value = 'owner_request_2026-11-02') = 'everyone'
  AND NOT EXISTS (SELECT * FROM public.t_note EXCEPT SELECT * FROM public.private_row_policy_copies) AND (SELECT count(*) FROM public.private_row_policy_copies) = 3 AND (SELECT count(*) FROM public.private_row_probes) = 8 AND (SELECT count(*) FROM public.done_checks) = 2, 'applied again, the file changes nothing');
UPDATE public.timeline_row_labels SET read_by = 'car_people' WHERE value = 'owner_request_2026-11-02';
SELECT public.t_look('again ');
SELECT public.t_assert(public.t_same('after ', 'again ') IS NULL, 'and everyone reads what they read: ' || coalesce(public.t_same('after ', 'again '), ''));

-- 11. The undo: every text, rule and answer as before, in steps that show one state or the other; twice; and the file goes on again after it.
DELETE FROM public.t_steps;
CREATE EVENT TRIGGER t_every_step ON ddl_command_end EXECUTE FUNCTION public.t_step();
\ir ../rollbacks/20261231062500_timeline_rows_by_kind_down.sql
DROP EVENT TRIGGER t_every_step;
SELECT public.t_assert(count(*) > 3 AND bool_and((s.page_lines = 88) = (s.page_papers = 12)) AND bool_and(s.page_lines IN (88, 28) AND s.phone_lines IN (88, 28)), 'the undo: every step answers: ' || string_agg(DISTINCT concat_ws('/', s.rows_read, s.page_lines, s.page_papers, s.phone_lines), ' ')) FROM public.t_steps s;
\ir ../rollbacks/20261231062500_timeline_rows_by_kind_down.sql
SELECT public.t_look('undone ');
SELECT public.t_assert(public.t_same('before ', 'undone ') IS NULL, 'undone, everyone reads what they read before: ' || coalesce(public.t_same('before ', 'undone '), ''));
SELECT public.t_assert(NOT EXISTS (SELECT 1 FROM public.t_texts b WHERE b.f NOT LIKE 'search_timeline_events_fulltext%' AND (pg_get_functiondef(b.f::regprocedure) <> b.def OR (SELECT p.proacl::text FROM pg_proc p WHERE p.oid = b.f::regprocedure) IS DISTINCT FROM b.acl)),
  'undone, every function has its earlier text and grants');
SELECT public.t_assert((SELECT pg_get_viewdef(c.oid) = v.def AND c.reloptions = v.reloptions FROM pg_class c, public.t_view v WHERE c.oid = 'public.sold_vehicle_proof'::regclass), 'undone, the proof of a sale reads as before, with its options');
SELECT public.t_assert(jsonb_array_length(public.t_rows_of('anon', 'owned')) = 28 AND jsonb_array_length(public.t_rows_of('owner', 'owned')) = 88, 'undone, a screen that asks for the lines goes on getting the open ones');
SELECT public.t_assert(NOT (SELECT prosecdef FROM pg_proc WHERE oid = 'public.search_timeline_events_fulltext(text,integer)'::regprocedure), 'undone, the text search keeps the asker''s rights');
SELECT public.t_assert(NOT EXISTS (SELECT tablename, policyname, permissive, roles, cmd, qual, with_check FROM pg_policies EXCEPT SELECT * FROM public.t_rules) AND (SELECT count(*) FROM pg_policies) = (SELECT count(*) FROM public.t_rules)
  AND NOT EXISTS (SELECT 1 FROM public.private_row_probes) AND NOT EXISTS (SELECT 1 FROM public.done_checks) AND to_regclass('pg_temp.timeline_patches') IS NULL
  AND (SELECT count(*) = 1 AND bool_and(c.recorded_hash = '59207833e1b8f9ab3f0dfd6663388f71' AND c.note NOT LIKE '%timeline_events_kind_read%') FROM public.private_row_policy_copies c)
  AND (SELECT reloptions FROM pg_class WHERE oid = 'public.labor_rate_comparison'::regclass) IS NULL, 'undone, no rule, watch line or count of the file is left');
SELECT public.t_assert((SELECT count(*) FROM pg_proc WHERE pronamespace = 'viewer_text'::regnamespace) = 12 AND (SELECT count(*) FROM public.timeline_row_labels) = 100
  AND NOT EXISTS (SELECT 1 FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND proname !~ '^t_|^vehicle_timeline_rows$' AND prosrc ~ 'viewer_text\.(timeline_|car_is|names_our)'), 'undone, the labels and the functions stay, and no reader asks them');
-- The undo stops before its first change when a reader still asks the functions but lost the mark, and when a patch was changed; a caller of somebody else's it only names.
\ir ../migrations/20261231062500_timeline_rows_by_kind.sql
CREATE FUNCTION public.somebody_elses(p uuid) RETURNS bigint LANGUAGE sql AS 'SELECT count(*) FROM viewer_text.timeline_lines(p)';
-- A sequence keeps its count when a try is rolled back: it tells a refusal before the first change from one halfway.
CREATE SEQUENCE public.t_ddl;
CREATE FUNCTION public.t_count_ddl() RETURNS event_trigger LANGUAGE plpgsql AS $$ BEGIN PERFORM nextval('public.t_ddl'); END $$;
CREATE EVENT TRIGGER t_changes ON ddl_command_start WHEN TAG IN ('DROP POLICY', 'CREATE FUNCTION', 'ALTER FUNCTION', 'ALTER VIEW') EXECUTE FUNCTION public.t_count_ddl();
\set VERBOSITY terse
BEGIN;
DO $$ BEGIN EXECUTE replace(pg_get_functiondef('public.vehicle_profile_read(uuid)'::regprocedure), ' /* timeline_kinds_v1 */', ''); END $$;
DO $$ BEGIN PERFORM setval('public.t_ddl', 1, false); END $$;
SAVEPOINT s;
\set ON_ERROR_STOP off
\ir ../rollbacks/20261231062500_timeline_rows_by_kind_down.sql
\set ON_ERROR_STOP on
ROLLBACK TO s;
SELECT public.t_assert(NOT (SELECT is_called FROM public.t_ddl), 'the undo stops at a reader without the mark, before its first change');
ROLLBACK;
BEGIN;
DO $$ BEGIN EXECUTE replace(pg_get_functiondef('public.get_vehicle_mileage_history(uuid)'::regprocedure), 'timeline_lines(p_vehicle_id) te', 'timeline_lines(p_vehicle_id) AS te'); END $$;
DO $$ BEGIN PERFORM setval('public.t_ddl', 1, false); END $$;
SAVEPOINT s;
\set ON_ERROR_STOP off
\ir ../rollbacks/20261231062500_timeline_rows_by_kind_down.sql
\set ON_ERROR_STOP on
ROLLBACK TO s;
SELECT public.t_assert(NOT (SELECT is_called FROM public.t_ddl), 'and at a patch somebody changed');
ROLLBACK;
BEGIN;
SELECT public.t_swap('public.get_vehicle_profile_data(uuid)', '''comment_count'', (', '''work_line_count'', (SELECT count(*) FROM viewer_text.timeline_lines(p_vehicle_id) l WHERE l.duration_hours > 0), ''comment_count'', (');
DO $$ BEGIN PERFORM setval('public.t_ddl', 1, false); END $$;
SAVEPOINT s;
\set ON_ERROR_STOP off
\ir ../rollbacks/20261231062500_timeline_rows_by_kind_down.sql
\set ON_ERROR_STOP on
ROLLBACK TO s;
SELECT public.t_assert(NOT (SELECT is_called FROM public.t_ddl), 'and at later work in a patched reader that asks these functions too');
ROLLBACK;
-- A text it would put back is tried first: here later work reads a column only the line reader has. What was tried is counted too, so this one counts the policies it takes away.
CREATE SEQUENCE public.t_drops;
CREATE FUNCTION public.t_count_drops() RETURNS event_trigger LANGUAGE plpgsql AS $$ BEGIN PERFORM nextval('public.t_drops'); END $$;
CREATE EVENT TRIGGER t_policy_drops ON ddl_command_start WHEN TAG IN ('DROP POLICY') EXECUTE FUNCTION public.t_count_drops();
BEGIN;
SELECT public.t_swap('public.get_vehicle_mileage_history(uuid)', '''title'', coalesce(te.title, '''')', '''title'', coalesce(te.title, ''''), ''pictures'', te.pictures');
SELECT public.t_assert(public.t_ask('anon', 'get_vehicle_mileage_history', 'owned') -> 0 ? 'pictures', 'the later work reads');
SAVEPOINT s;
\set ON_ERROR_STOP off
\ir ../rollbacks/20261231062500_timeline_rows_by_kind_down.sql
\set ON_ERROR_STOP on
ROLLBACK TO s;
SELECT public.t_assert(NOT (SELECT is_called FROM public.t_drops), 'and at a text that would no longer answer, with the read rules still in place');
ROLLBACK;
BEGIN;
SELECT public.t_swap('public.get_vehicle_profile_data(uuid)', '''comment_count'', (', '''work_line_count'', (SELECT sum(l.pictures) FROM (SELECT e.pictures FROM (SELECT coalesce(cardinality(image_urls), 0) AS pictures, viewer_text.timeline_row_open(vehicle_id, user_id, source, event_type, false) AS o FROM public.timeline_events WHERE vehicle_id = p_vehicle_id) e WHERE e.o) l), ''comment_count'', (');
SAVEPOINT s;
\set ON_ERROR_STOP off
\ir ../rollbacks/20261231062500_timeline_rows_by_kind_down.sql
\set ON_ERROR_STOP on
ROLLBACK TO s;
SELECT public.t_assert(NOT (SELECT is_called FROM public.t_drops), 'and at a page whose later work asks for the kind');
ROLLBACK;
DROP EVENT TRIGGER t_policy_drops;
\set VERBOSITY default
DROP EVENT TRIGGER t_changes;
\ir ../rollbacks/20261231062500_timeline_rows_by_kind_down.sql
SELECT public.t_assert(public.t_as('anon', $q$SELECT public.somebody_elses('10000000-0000-4000-8000-000000000001')::text$q$) ~ '^(28|refused)', 'somebody else''s caller goes on answering');
DROP FUNCTION public.somebody_elses(uuid);
-- A read rule taken away by hand: the file puts it back, and so the undo leaves every recorded copy in step.
\ir ../migrations/20261231062500_timeline_rows_by_kind.sql
DROP POLICY timeline_events_kind_read ON public.timeline_events;
\ir ../migrations/20261231062500_timeline_rows_by_kind.sql
SELECT public.t_assert(public.t_watch() = 'quiet' AND cardinality(public.t_titles('anon', 'timeline_events')) = (SELECT cardinality(titles) FROM public.t_was WHERE what = 'after timeline_events' AND who = 'anon'), 'the file again after the rule was dropped by hand: ' || public.t_watch());
DROP POLICY timeline_events_kind_read ON public.timeline_events;
\ir ../rollbacks/20261231062500_timeline_rows_by_kind_down.sql
SELECT public.t_assert(public.t_watch() = 'quiet' AND (SELECT count(*) = 1 AND bool_and(c.recorded_hash = '59207833e1b8f9ab3f0dfd6663388f71' AND c.note NOT LIKE '%timeline_events_kind_read%') FROM public.private_row_policy_copies c), 'the undo after the rule was dropped by hand leaves the copy in step: ' || public.t_watch());
\ir ../migrations/20261231062500_timeline_rows_by_kind.sql
SELECT public.t_look('back ');
SELECT public.t_assert(public.t_same('after ', 'back ') IS NULL, 'and the file goes on again: ' || coalesce(public.t_same('after ', 'back '), ''));
\ir ../rollbacks/20261231062500_timeline_rows_by_kind_down.sql
-- As if it had never been there.
DO $$ DECLARE f text; BEGIN FOR f IN SELECT p.oid::regprocedure::text FROM pg_proc p WHERE p.pronamespace = 'viewer_text'::regnamespace LOOP EXECUTE 'DROP FUNCTION ' || f; END LOOP; END $$;
DROP FUNCTION public.vehicle_timeline_rows(uuid);
DROP TABLE public.timeline_row_labels;

-- 12. What the file does not know it refuses, before its first change (counted the same way).
CREATE TABLE public.t_refused (what text, said text);
CREATE FUNCTION public.t_nothing(p_what text) RETURNS void LANGUAGE sql AS $$ SELECT public.t_assert(NOT EXISTS (SELECT 1 FROM pg_policies WHERE policyname ~ '_kind_read$') AND to_regclass('public.timeline_row_labels') IS NULL
  AND NOT EXISTS (SELECT 1 FROM pg_proc WHERE pronamespace = 'viewer_text'::regnamespace) AND to_regprocedure('public.vehicle_timeline_rows(uuid)') IS NULL AND NOT EXISTS (SELECT 1 FROM public.private_row_probes) AND NOT (SELECT is_called FROM public.t_ddl), 'refused before its first change: ' || p_what) $$;
CREATE EVENT TRIGGER t_any_ddl ON ddl_command_start EXECUTE FUNCTION public.t_count_ddl();
\set VERBOSITY terse
BEGIN;
DO $$ BEGIN EXECUTE replace((SELECT def FROM public.t_texts WHERE f = 'get_vehicle_profile_data(uuid)'), E'ORDER BY event_date DESC\n        LIMIT 100', E'ORDER BY event_date DESC\n        LIMIT 60'); PERFORM setval('public.t_ddl', 1, false); END $$;
\set ON_ERROR_STOP off
\ir ../migrations/20261231062500_timeline_rows_by_kind.sql
COMMIT;
\set ON_ERROR_STOP on
SELECT public.t_nothing('the page''s reader changed');
BEGIN;
DO $$ BEGIN EXECUTE replace((SELECT def FROM public.t_texts WHERE f = 'vehicle_graph_edges(uuid)'), 'GROUP BY 1', 'GROUP BY e.event_type'); PERFORM setval('public.t_ddl', 1, false); EXCEPTION WHEN syntax_error OR undefined_table OR grouping_error THEN
  EXECUTE replace((SELECT def FROM public.t_texts WHERE f = 'vehicle_graph_edges(uuid)'), 'ON e.vehicle_id = v.id', 'ON e.vehicle_id = v.id AND e.title IS NOT NULL'); PERFORM setval('public.t_ddl', 1, false); END $$;
\set ON_ERROR_STOP off
\ir ../migrations/20261231062500_timeline_rows_by_kind.sql
COMMIT;
\set ON_ERROR_STOP on
SELECT public.t_nothing('the graph''s reader changed');
BEGIN;
DO $$ BEGIN EXECUTE replace((SELECT def FROM public.t_texts WHERE f = 'vehicle_profile_read(uuid)'), 'FROM public.timeline_events WHERE', 'FROM public.timeline_events AS x WHERE'); PERFORM setval('public.t_ddl', 1, false); END $$;
\set ON_ERROR_STOP off
\ir ../migrations/20261231062500_timeline_rows_by_kind.sql
COMMIT;
\set ON_ERROR_STOP on
SELECT public.t_nothing('the phone''s reader changed');
BEGIN;
CREATE POLICY someone_elses ON public.timeline_events FOR SELECT USING (true);
DO $$ BEGIN PERFORM setval('public.t_ddl', 1, false); END $$;
\set ON_ERROR_STOP off
\ir ../migrations/20261231062500_timeline_rows_by_kind.sql
COMMIT;
\set ON_ERROR_STOP on
SELECT public.t_nothing('a read rule nobody recorded');
BEGIN;
ALTER FUNCTION public.vehicle_viewer_tied(uuid) RENAME TO vehicle_viewer_tied_moved;
DO $$ BEGIN PERFORM setval('public.t_ddl', 1, false); END $$;
\set ON_ERROR_STOP off
\ir ../migrations/20261231062500_timeline_rows_by_kind.sql
COMMIT;
\set ON_ERROR_STOP on
SELECT public.t_nothing('the tie test is gone');
BEGIN;
SELECT public.t_swap('public.get_org_page(uuid,timestamptz,integer)', 'WHERE te.organization_id = p_org_id AND te.vehicle_id IS NOT NULL', 'WHERE te.vehicle_id IS NOT NULL AND te.organization_id = p_org_id');
DO $$ BEGIN PERFORM setval('public.t_ddl', 1, false); END $$;
\set ON_ERROR_STOP off
\ir ../migrations/20261231062500_timeline_rows_by_kind.sql
COMMIT;
\set ON_ERROR_STOP on
SELECT public.t_nothing('the shop page''s reader changed');
BEGIN;
SELECT public.t_swap('public.vehicle_price_signal(uuid[])', 'AND (event_type IN (', 'AND ( event_type IN (');
DO $$ BEGIN PERFORM setval('public.t_ddl', 1, false); END $$;
\set ON_ERROR_STOP off
\ir ../migrations/20261231062500_timeline_rows_by_kind.sql
COMMIT;
\set ON_ERROR_STOP on
SELECT public.t_nothing('the price reader changed');
BEGIN;
SELECT public.t_swap('public.vehicle_graph_edges(uuid)', E'ON e.vehicle_id = v.id\n', E'ON e.vehicle_id = v.id -- timeline_kinds_v1\n');
DO $$ BEGIN PERFORM setval('public.t_ddl', 1, false); END $$;
\set ON_ERROR_STOP off
\ir ../migrations/20261231062500_timeline_rows_by_kind.sql
COMMIT;
\set ON_ERROR_STOP on
SELECT public.t_nothing('a reader with the mark and without the patch');
BEGIN;
DO $$ BEGIN EXECUTE 'CREATE OR REPLACE VIEW public.sold_vehicle_proof WITH (security_barrier = true) AS ' || replace((SELECT def FROM public.t_view), 'te.event_type = ''sale''::text))))', 'te.event_type = ''sale''::text) AND (te.title IS NOT NULL))))'); END $$;
DO $$ BEGIN PERFORM setval('public.t_ddl', 1, false); END $$;
\set ON_ERROR_STOP off
\ir ../migrations/20261231062500_timeline_rows_by_kind.sql
COMMIT;
\set ON_ERROR_STOP on
SELECT public.t_nothing('the proof of a sale changed');
BEGIN;
ALTER VIEW public.sold_vehicle_proof RESET (security_barrier);
DO $$ BEGIN PERFORM setval('public.t_ddl', 1, false); END $$;
\set ON_ERROR_STOP off
\ir ../migrations/20261231062500_timeline_rows_by_kind.sql
COMMIT;
\set ON_ERROR_STOP on
SELECT public.t_nothing('the options of that view changed');
BEGIN;
CREATE POLICY someone_elses ON public.vehicles FOR SELECT USING (false);
DO $$ BEGIN PERFORM setval('public.t_ddl', 1, false); END $$;
\set ON_ERROR_STOP off
\ir ../migrations/20261231062500_timeline_rows_by_kind.sql
COMMIT;
\set ON_ERROR_STOP on
SELECT public.t_nothing('the read rules of the cars changed');
BEGIN;
ALTER POLICY timeline_events_private_source_read ON public.timeline_events USING (source IS NULL OR source <> ALL (ARRAY['whatsapp_ingest', 'call_history', 'voice_memo']) OR user_id = (SELECT auth.uid()));
UPDATE public.private_row_policy_copies c SET recorded_hash = (SELECT h.policy_hash FROM public.private_row_policy_hash(c.relation, c.policy_filter) h);
DO $$ BEGIN PERFORM setval('public.t_ddl', 1, false); END $$;
\set ON_ERROR_STOP off
\ir ../migrations/20261231062500_timeline_rows_by_kind.sql
COMMIT;
\set ON_ERROR_STOP on
SELECT public.t_nothing('the read rules of the table changed, and somebody recorded it');
BEGIN;
CREATE POLICY someone_elses ON public.timeline_events FOR SELECT USING (true);
UPDATE public.private_row_policy_copies c SET recorded_hash = (SELECT h.policy_hash FROM public.private_row_policy_hash(c.relation, c.policy_filter) h);
DROP POLICY someone_elses ON public.timeline_events;
DO $$ BEGIN PERFORM setval('public.t_ddl', 1, false); END $$;
\set ON_ERROR_STOP off
\ir ../migrations/20261231062500_timeline_rows_by_kind.sql
COMMIT;
\set ON_ERROR_STOP on
SELECT public.t_nothing('the rules are the known ones, the copy a reader is recorded with is not');
DROP EVENT TRIGGER t_any_ddl;
-- And when the page's reader alone stops answering once it is patched (it answers NULL instead of failing), the file stops there and takes its patch back.
CREATE FUNCTION public.t_spoil() RETURNS event_trigger LANGUAGE plpgsql AS $$ BEGIN
  IF current_setting('t.spoilt', true) IS DISTINCT FROM 'yes' AND to_regprocedure('viewer_text.timeline_meta(uuid,uuid,jsonb)') IS NOT NULL THEN
    PERFORM set_config('t.spoilt', 'yes', false);
    CREATE OR REPLACE FUNCTION viewer_text.timeline_meta(p_vehicle_id uuid, p_author uuid, p_meta jsonb) RETURNS jsonb LANGUAGE plpgsql AS
      'DECLARE c text; BEGIN GET DIAGNOSTICS c = PG_CONTEXT; IF c LIKE ''%get_vehicle_profile_data%'' THEN RAISE EXCEPTION ''spoilt''; END IF; RETURN p_meta; END';
  END IF; END $$;
CREATE EVENT TRIGGER t_spoils ON ddl_command_end WHEN TAG IN ('GRANT') EXECUTE FUNCTION public.t_spoil();
BEGIN;
\set ON_ERROR_STOP off
\ir ../migrations/20261231062500_timeline_rows_by_kind.sql
COMMIT;
\set ON_ERROR_STOP on
DROP EVENT TRIGGER t_spoils;
SELECT public.t_assert(NOT EXISTS (SELECT 1 FROM pg_policies WHERE policyname ~ '_kind_read$') AND pg_get_functiondef('public.get_vehicle_profile_data(uuid)'::regprocedure) = (SELECT def FROM public.t_texts WHERE f = 'get_vehicle_profile_data(uuid)'),
  'a patch that empties the page is taken back');
\set VERBOSITY default
\ir ../migrations/20261231062500_timeline_rows_by_kind.sql
SELECT public.t_look('last ');
SELECT public.t_assert(public.t_same('after ', 'last ') IS NULL, 'and it applies again');
SELECT 'PASS timeline_rows_by_kind' AS result;

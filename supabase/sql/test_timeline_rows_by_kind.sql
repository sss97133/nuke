-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_timeline_rows -f this-file.sql
-- Proves 20261231062500_timeline_rows_by_kind.sql: a kind of timeline row labelled for the car's people is read by them, by the row's author and by the service role
-- and by nobody else; a kind labelled for everyone is read by everyone; a kind nobody labelled is open only while neither the row nor its car belongs to a person;
-- on a person's car a visitor reads no row that names a picture in our own storage from the table, and gets the line without the picture from the page's reader; a car
-- without a person reads as before; the graph's reader counts what may be read; one UPDATE of a label changes it everywhere; the watch rings when any of it is
-- taken away; no step of the file or of its undo shows more, or less, than the state before or after; the file runs twice; the undo puts every text back.
-- Every name, address and id here is invented. The read rules, the readers and the watch are the live texts of 2026-12-30.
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

-- Who asks. The owner has three cars and a private one, each tied by another column; the contributor works on the first; the author wrote rows on every car.
CREATE TABLE public.t_people (who text PRIMARY KEY, id uuid, role text NOT NULL);
INSERT INTO public.t_people VALUES ('anon', NULL, 'anon'), ('stranger', 'cccccccc-cccc-4ccc-8ccc-cccccccccccc', 'authenticated'), ('owner', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', 'authenticated'),
  ('contributor', 'dddddddd-dddd-4ddd-8ddd-dddddddddddd', 'authenticated'), ('author', 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee', 'authenticated'),
  ('admin', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', 'authenticated'), ('service', NULL, 'service_role');
INSERT INTO auth.users (id) SELECT id FROM public.t_people WHERE id IS NOT NULL;
INSERT INTO public.profiles (id) SELECT id FROM auth.users;
INSERT INTO public.admin_users (id, user_id, is_active) SELECT gen_random_uuid(), id, true FROM public.t_people WHERE who = 'admin';
CREATE TABLE public.t_cars (car text PRIMARY KEY, id uuid UNIQUE);
INSERT INTO public.t_cars VALUES ('owned', '10000000-0000-4000-8000-000000000001'), ('uploaded', '10000000-0000-4000-8000-000000000002'), ('owner_id', '10000000-0000-4000-8000-000000000003'),
  ('import', '10000000-0000-4000-8000-000000000004'), ('private', '10000000-0000-4000-8000-000000000005');
INSERT INTO public.vehicles (id, is_public, user_id, uploaded_by, owner_id, make, model, year)
SELECT c.id, c.car <> 'private', CASE WHEN c.car IN ('owned', 'private') THEN o.id END, CASE WHEN c.car = 'uploaded' THEN o.id END, CASE WHEN c.car = 'owner_id' THEN o.id END, 'Fixture', c.car, 1970
  FROM public.t_cars c, public.t_people o WHERE o.who = 'owner';
INSERT INTO public.vehicle_contributors (id, vehicle_id, user_id, status, role)
SELECT gen_random_uuid(), c.id, p.id, 'active', 'mechanic' FROM public.t_cars c, public.t_people p WHERE c.car = 'owned' AND p.who = 'contributor';

-- The rows: every kind of label x every place a picture address can stand x with and without an author, on every car. 96 a car: the page's reader stops at 100.
CREATE TABLE public.t_kinds (kind text PRIMARY KEY, source text, event_type text);
INSERT INTO public.t_kinds VALUES ('ad', 'bat', 'auction_sold'), ('photo', 'photo_upload', 'pending_analysis'), ('receipt', 'receipt_extraction', 'service'), ('typed', 'manual', 'service'),
  ('talk', 'work_session', 'communication'), ('paid', 'photo_upload', 'payment'), ('new', 'a source nobody labelled', 'service'), ('call', 'call_history', 'note');
CREATE TABLE public.t_pics (pic text PRIMARY KEY, urls text[], meta jsonb, analysis jsonb);
INSERT INTO public.t_pics VALUES
  ('none', NULL, '{"image_count": 3}', '{"total_photos": 2}'),
  ('ours', ARRAY['https://example.supabase.co/storage/v1/object/public/vehicle-images/a.jpg', 'https://nuke.example/storage/v1/object/sign/vehicle-photos/b.jpg'], '{"image_count": 2}', NULL),
  ('mixed', ARRAY['https://auction.example/one.jpg', 'https://example.supabase.co/storage/v1/render/image/public/vehicle-images/c.jpg', 'https://auction.example/two.jpg'], NULL, NULL),
  ('elsewhere', ARRAY['https://auction.example/three.jpg'], '{"lot": 7, "image_url": "https://auction.example/three.jpg"}', NULL),
  ('meta', '{}', '{"image_count": 1, "image_url": "https://example.supabase.co/storage/v1/object/public/vehicle-images/d.jpg"}', NULL),
  ('analysis', NULL, NULL, '{"best_photo_url": "https://example.supabase.co/storage/v1/object/public/vehicle-images/e.jpg"}');
CREATE TABLE public.t_rows AS
SELECT md5(concat_ws('|', c.car, k.kind, p.pic, a.author))::uuid AS id, concat_ws('|', c.car, k.kind, p.pic, coalesce(a.author, 'nobody')) AS title, c.car, k.kind, p.pic, a.author,
       row_number() OVER (ORDER BY c.car, k.kind, p.pic, a.author) AS n
  FROM public.t_cars c, public.t_kinds k, public.t_pics p, (VALUES (NULL::text), ('author')) a (author);
INSERT INTO public.timeline_events (id, vehicle_id, user_id, event_type, source, title, event_date, image_urls, metadata, photo_analysis, created_at)
SELECT r.id, c.id, u.id, k.event_type, k.source, r.title, date '2020-01-01' + r.n::int, p.urls, p.meta, p.analysis, timestamptz '2020-01-01' + r.n * interval '1 hour'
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

-- What the rule says, written once more in plain terms and apart from the file's own text.
CREATE FUNCTION public.t_tied(p_who text, p_car text) RETURNS boolean LANGUAGE sql AS $$
  SELECT CASE WHEN p_who = 'service' THEN true WHEN p_car IS NULL THEN false WHEN p_who = 'admin' THEN true WHEN p_who = 'owner' THEN p_car <> 'import' WHEN p_who = 'contributor' THEN p_car = 'owned' ELSE false END $$;
CREATE FUNCTION public.t_line_open(p_who text, p_car text, p_kind text, p_author text) RETURNS boolean LANGUAGE sql AS $$  -- the line, whatever picture it names
  SELECT public.t_tied(p_who, p_car) OR coalesce(p_author = p_who, false) OR p_kind IN ('ad', 'photo', 'open') OR (p_kind IN ('new', 'call', 'picture') AND p_author IS NULL AND coalesce(p_car, 'import') = 'import') $$;
CREATE FUNCTION public.t_pics_open(p_who text, p_car text, p_author text) RETURNS boolean LANGUAGE sql AS $$  -- the addresses of our own pictures in it
  SELECT public.t_tied(p_who, p_car) OR coalesce(p_author = p_who, false) OR (p_author IS NULL AND p_car = 'import') $$;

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

CREATE TABLE public.t_was (what text, who text, car text, titles text[], j jsonb);
CREATE FUNCTION public.t_look(p_what text) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.t_was SELECT p_what || r.relation, p.who, NULL, public.t_titles(p.who, r.relation) FROM public.t_people p, (VALUES ('timeline_events'), ('vehicle_timeline_events'), ('vehicle_timeline')) r (relation);
  INSERT INTO public.t_was SELECT p_what || 'page', p.who, c.car, NULL, public.t_page(p.who, c.car) FROM public.t_people p, public.t_cars c;
  INSERT INTO public.t_was SELECT p_what || 'graph', p.who, c.car, NULL, public.t_graph(p.who, c.car) FROM public.t_people p, public.t_cars c;
  INSERT INTO public.t_was SELECT p_what || 'labor', p.who, NULL, string_to_array(public.t_as(p.who, 'SELECT string_agg(task_name, E''\n'' ORDER BY task_name COLLATE "C") FROM public.labor_rate_comparison'), E'\n') FROM public.t_people p;
$$;
CREATE FUNCTION public.t_same(p_a text, p_b text) RETURNS text LANGUAGE sql AS $$  -- the first answer that differs between two looks
  SELECT concat_ws(' ', a.what, a.who, a.car) FROM public.t_was a JOIN public.t_was b ON b.what = p_b || substr(a.what, length(p_a) + 1) AND b.who = a.who AND b.car IS NOT DISTINCT FROM a.car
   WHERE a.what LIKE p_a || '%' AND (a.titles, a.j) IS DISTINCT FROM (b.titles, b.j) LIMIT 1 $$;
SELECT public.t_look('before ');
CREATE TABLE public.t_texts AS SELECT p.oid::regprocedure::text AS f, pg_get_functiondef(p.oid) AS def, p.proacl::text AS acl FROM pg_proc p
 WHERE p.pronamespace = 'public'::regnamespace AND p.prokind = 'f' AND p.proname !~ '^t_';
CREATE TABLE public.t_rules AS SELECT tablename, policyname, permissive, roles, cmd, qual, with_check FROM pg_policies;
CREATE TABLE public.t_stored AS SELECT md5(string_agg(e::text, '|' ORDER BY e.id)) AS h FROM public.timeline_events e;
SELECT public.t_assert(titles @> ARRAY['owned|receipt|none|nobody', 'owned|typed|none|author', 'owned|photo|ours|nobody', 'uploaded|paid|none|nobody'], 'before: a visitor reads papers, payments and picture addresses in the table')
  FROM public.t_was WHERE what = 'before timeline_events' AND who = 'anon';
SELECT public.t_assert(j -> 'timeline_events' @> '[{"title": "owned|receipt|ours|nobody"}]' AND j::text LIKE '%/storage/v1/%' AND (j #>> '{stats,event_count}')::int = 84, 'before: and gets them from the page''s reader')
  FROM public.t_was WHERE what = 'before page' AND who = 'anon' AND car = 'owned';

-- Each statement of the file commits by itself. After every one of them, here and in the undo, a visitor reads the table and the page as before or as after, and
-- the page's reader answers.
CREATE TABLE public.t_steps (n integer GENERATED ALWAYS AS IDENTITY, tag text, rows_read integer, page_lines integer, page_papers integer);
CREATE FUNCTION public.t_step() RETURNS event_trigger LANGUAGE plpgsql AS $$
DECLARE v jsonb := public.t_page('anon', 'owned');
BEGIN
  INSERT INTO public.t_steps (tag, rows_read, page_lines, page_papers)
  SELECT tg_tag, cardinality(public.t_titles('anon', 'timeline_events')), jsonb_array_length(v -> 'timeline_events'),
         (SELECT count(*) FROM jsonb_array_elements(v -> 'timeline_events') e WHERE e ->> 'source' = 'receipt_extraction');
END $$;
CREATE EVENT TRIGGER t_every_step ON ddl_command_end EXECUTE FUNCTION public.t_step();
\ir ../migrations/20261231062500_timeline_rows_by_kind.sql
DROP EVENT TRIGGER t_every_step;
SELECT public.t_look('after ');
CREATE FUNCTION public.t_steps_fine(p_what text) RETURNS void LANGUAGE sql AS $$
  SELECT public.t_assert(count(*) > 15 AND bool_and(s.rows_read IN (b.n, a.n)) AND bool_and(s.page_lines IN (84, 24) AND s.page_papers IN (12, 0) AND (s.page_lines = 84) = (s.page_papers = 12))
    AND count(DISTINCT s.rows_read) = 2 AND count(DISTINCT s.page_lines) = 2, p_what || ': every step shows the state before or after, never less and never more: ' || string_agg(DISTINCT concat_ws('/', s.rows_read, s.page_lines, s.page_papers), ' '))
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
SELECT public.t_assert(NOT EXISTS (SELECT 1 FROM public.t_was w, unnest(w.titles) t WHERE w.what = 'after timeline_events' AND w.who IN ('anon', 'stranger') AND (t ~ '\|(receipt|typed|talk|paid)\|' OR (t !~ '^import' AND t ~ '\|(ours|mixed|meta|analysis)\|'))),
  'a visitor reads no paper, no payment and, on a person''s car, no picture address');
SELECT public.t_assert((SELECT titles FROM public.t_was WHERE what = 'after timeline_events' AND who = w) = (SELECT titles FROM public.t_was WHERE what = 'before timeline_events' AND who = w), w || ' reads what they read before') FROM unnest(ARRAY['service', 'admin']) w;
SELECT public.t_assert((SELECT array_agg(t ORDER BY t COLLATE "C") FROM public.t_was, unnest(titles) t WHERE what = 'after timeline_events' AND who = 'owner' AND t !~ '^import') =
  (SELECT array_agg(t ORDER BY t COLLATE "C") FROM public.t_was, unnest(titles) t WHERE what = 'before timeline_events' AND who = 'owner' AND t !~ '^import'), 'the owner reads everything on the four cars as before, whichever column ties them');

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
    SELECT coalesce(jsonb_agg(CASE WHEN public.t_pics_open(r.who, x.car, x.author) OR x.pic NOT IN ('ours', 'mixed', 'meta') THEN e
                                   WHEN x.pic = 'ours' THEN e || '{"image_urls": []}' WHEN x.pic = 'mixed' THEN e || '{"image_urls": ["https://auction.example/one.jpg", "https://auction.example/two.jpg"]}'
                                   ELSE e || '{"metadata": {"image_count": 1}}' END ORDER BY o), '[]') INTO v_ruled
      FROM jsonb_array_elements(r.was -> 'timeline_events') WITH ORDINALITY y (e, o) JOIN public.t_rows x ON x.id = (e ->> 'id')::uuid WHERE public.t_line_open(r.who, x.car, x.kind, x.author);
    PERFORM public.t_assert(r.now -> 'timeline_events' = v_ruled, format('page: %s on %s gets the lines the rule leaves open, in their order: %s lines, ruled %s', r.who, r.car, jsonb_array_length(r.now -> 'timeline_events'), jsonb_array_length(v_ruled)));
    PERFORM public.t_assert((r.now #>> '{stats,event_count}')::int = jsonb_array_length(v_ruled)
      AND (r.now #>> '{stats,last_activity}')::timestamptz IS NOT DISTINCT FROM (SELECT max((e ->> 'created_at')::timestamptz) FROM jsonb_array_elements(v_ruled) e), format('page: %s on %s: the count and the last activity are those lines', r.who, r.car));
    PERFORM public.t_assert((r.now - 'timeline_events' - 'stats') = (r.was - 'timeline_events' - 'stats') AND (r.now -> 'stats') - 'event_count' - 'last_activity' = (r.was -> 'stats') - 'event_count' - 'last_activity',
      format('page: %s on %s: nothing else moved', r.who, r.car));
  END LOOP;
END $$;
SELECT public.t_assert(j -> 'timeline_events' @> '[{"title": "owned|photo|ours|nobody", "image_urls": []}]' AND j::text NOT LIKE '%/storage/v1/%' AND j::text NOT LIKE '%owned|receipt|%', 'page: a visitor keeps the line of a photo day without its pictures, and gets no paper')
  FROM public.t_was WHERE what = 'after page' AND who = 'anon' AND car = 'owned';

-- 4. The graph's reader counts, by type, what the asker may read as a line.
SELECT public.t_assert(coalesce((SELECT jsonb_object_agg(e ->> 'event_type', e -> 'n') FROM jsonb_array_elements(a.j -> 'events') e), '{}') =
    coalesce((SELECT jsonb_object_agg(q.event_type, q.n) FROM (SELECT k.event_type, count(*) AS n FROM public.t_rows x JOIN public.t_kinds k USING (kind)
                WHERE x.car = a.car AND a.j IS NOT NULL AND public.t_line_open(a.who, x.car, x.kind, NULL) AND (x.author IS NULL OR public.t_tied(a.who, x.car) OR x.kind IN ('ad', 'photo')) GROUP BY 1) q), '{}')
    AND (a.j IS NULL) = (b.j IS NULL) AND (a.j - 'events') IS NOT DISTINCT FROM (b.j - 'events'), 'graph: ' || a.who || ' on ' || a.car || ' counts what they may read: ' || coalesce(a.j ->> 'events', 'no answer'))
  FROM public.t_was a JOIN public.t_was b ON b.what = 'before graph' AND b.who = a.who AND b.car = a.car WHERE a.what = 'after graph';

-- 5. The hours view answers by the reader's own rights; the text search too, once somebody repairs it.
SELECT public.t_assert((SELECT cardinality(titles) FROM public.t_was WHERE what = 'before labor' AND who = 'anon') = 10 AND (SELECT titles FROM public.t_was WHERE what = 'after labor' AND who = 'anon') IS NULL
  AND (SELECT cardinality(titles) FROM public.t_was WHERE what = 'after labor' AND who = 'owner') = 8 AND (SELECT cardinality(titles) FROM public.t_was WHERE what = 'after labor' AND who = 'service') = 10, 'labor: only the people of the car, and jobs');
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
  $q$INSERT INTO public.timeline_row_labels (field, value, read_by, why) VALUES ('title', 'x', 'everyone', 'a column that carries no label')$q$, $q$INSERT INTO public.timeline_row_labels (field, value, read_by, why) VALUES ('source', 'manual', 'everyone', 'a second label for one kind')$q$]) q;
CREATE FUNCTION public.t_kind_seen(p_kind text) RETURNS text LANGUAGE sql AS $$  -- rows of a kind a visitor reads: table on the owned car, page of the owned car, graph of the owned car, table on the import car
  SELECT concat_ws(' ', (SELECT count(*) FROM unnest(public.t_titles('anon', 'timeline_events')) t WHERE t LIKE 'owned|' || p_kind || '|%'),
    (SELECT count(*) FROM jsonb_array_elements(public.t_page('anon', 'owned') -> 'timeline_events') e WHERE e ->> 'title' LIKE 'owned|' || p_kind || '|%'),
    (SELECT sum((e ->> 'n')::int) FROM jsonb_array_elements(public.t_graph('anon', 'owned') -> 'events') e), (SELECT count(*) FROM unnest(public.t_titles('anon', 'timeline_events')) t WHERE t LIKE 'import|' || p_kind || '|%')) $$;
SELECT public.t_assert(public.t_kind_seen('receipt') = '0 0 24 0' AND public.t_kind_seen('photo') = '4 12 24 8' AND public.t_kind_seen('new') = '0 0 24 6', concat_ws(', ', 'the labels as shipped', public.t_kind_seen('receipt'), public.t_kind_seen('photo'), public.t_kind_seen('new')));
BEGIN;
UPDATE public.timeline_row_labels SET read_by = 'everyone' WHERE field = 'source' AND value = 'receipt_extraction';
SELECT public.t_assert(public.t_kind_seen('receipt') = '4 12 36 8', 'one label shows a kind to everyone, still without our pictures: ' || public.t_kind_seen('receipt'));
UPDATE public.timeline_row_labels SET read_by = 'car_people' WHERE field = 'source' AND value = 'photo_upload';
SELECT public.t_assert(public.t_kind_seen('photo') = '0 0 24 0', 'one label hides a kind: ' || public.t_kind_seen('photo'));
DELETE FROM public.timeline_row_labels WHERE value = 'photo_upload';
SELECT public.t_assert(public.t_kind_seen('photo') = '0 0 24 6', 'without a label it closes on a person''s car and stays open on an import: ' || public.t_kind_seen('photo'));
DELETE FROM public.timeline_row_labels WHERE field = 'event_type';
SELECT public.t_assert(public.t_kind_seen('talk') = '4 12 36 8', 'a type is closed by its own label: ' || public.t_kind_seen('talk'));
ROLLBACK;
SELECT public.t_assert(count(*) = 83 AND count(*) FILTER (WHERE read_by = 'car_people') = 10 AND count(DISTINCT why) = 7, 'the kinds counted on 2026-12-30 have a label: ' || count(*)) FROM public.timeline_row_labels WHERE field = 'source';
SELECT public.t_assert(NOT EXISTS (SELECT 1 FROM public.timeline_row_labels l, unnest(ARRAY['whatsapp_ingest', 'call_history', 'call_history_lead_pattern', 'imessage_thread', 'apple_health_export']) s WHERE l.value = s AND l.read_by = 'everyone'), 'the five sources only their author reads carry no open label');
SELECT public.t_assert(viewer_text.timeline_kinds('event_type', 'car_people') = '{communication,payment}' AND viewer_text.timeline_kinds('event_type', 'everyone') = '{}' AND cardinality(viewer_text.timeline_kinds('source', 'car_people')) = 10, 'the read rule asks for one column''s labels at a time');

-- 8. The helpers: a visitor may run the three the read rule needs, and none of the two that hand out content; the page's reader has no way around the label.
SELECT public.t_assert(has_function_privilege('anon', f, 'EXECUTE') = (f !~ 'pictures|meta') AND has_function_privilege('authenticated', f, 'EXECUTE') = (f !~ 'pictures|meta') AND has_function_privilege('service_role', f, 'EXECUTE'), 'grants on ' || f)
  FROM unnest(ARRAY['viewer_text.timeline_kinds(text,text)', 'viewer_text.names_our_picture(text[],jsonb,jsonb)', 'viewer_text.timeline_row_open(uuid,uuid,text,text,boolean)', 'viewer_text.timeline_pictures(uuid,uuid,text[])', 'viewer_text.timeline_meta(uuid,uuid,jsonb)']) f;
SELECT public.t_assert(viewer_text.timeline_meta('10000000-0000-4000-8000-000000000001', NULL, '["https://example.supabase.co/storage/v1/object/public/x.jpg"]') = '{}'
  AND viewer_text.timeline_meta('10000000-0000-4000-8000-000000000001', NULL, '{"a": {"b": ["https://example.supabase.co/storage/v1/object/public/x.jpg"]}, "c": 1}') = '{"c": 1}'
  AND viewer_text.timeline_meta('10000000-0000-4000-8000-000000000001', NULL, NULL) IS NULL AND viewer_text.timeline_pictures('10000000-0000-4000-8000-000000000001', NULL, NULL) IS NULL, 'metadata of any shape loses the keys that hold an address, and nothing stays nothing');

-- 9. The watch: quiet as shipped, and it rings for each thing that could be taken away.
CREATE FUNCTION public.t_watch() RETURNS text LANGUAGE sql AS $$ SELECT coalesce(string_agg(x, ' + ' ORDER BY x COLLATE "C"), 'quiet') FROM jsonb_array_elements_text(public.assay_private_row_exposure() -> 'exposed') x $$;
SELECT public.t_assert(count(*) = 4, 'the watch has its four lines') FROM public.private_row_probes WHERE owner_lane = 'timeline-rows';
SELECT public.t_assert(count(*) = 4, 'and each has rows to look at') FROM jsonb_array_elements(public.assay_private_row_exposure() -> 'relations') r WHERE (r ->> 'private_sampled')::int > 0;
SELECT public.t_assert(public.t_watch() = 'quiet', 'the watch is quiet: ' || public.t_watch());
BEGIN;
DROP POLICY timeline_events_kind_read ON public.timeline_events;
SELECT public.t_assert(public.t_watch() = 'get_vehicle_profile_data(uuid) policy copy of timeline_events + timeline_events', 'it rings without the read rule: ' || public.t_watch());
ROLLBACK;
BEGIN;
ALTER POLICY timeline_events_kind_read ON public.timeline_events USING (user_id = (SELECT auth.uid()) OR viewer_text.timeline_row_open(vehicle_id, user_id, source, event_type, false));
SELECT public.t_assert(public.t_watch() = 'get_vehicle_profile_data(uuid) policy copy of timeline_events + timeline_events', 'it rings when the rule forgets the pictures: ' || public.t_watch());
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
UPDATE public.timeline_row_labels SET read_by = 'everyone' WHERE read_by = 'car_people';
SELECT public.t_assert(public.t_watch() = 'get_vehicle_profile_data() + timeline_events + vehicle_timeline', 'and when the labels are opened: ' || public.t_watch());
ROLLBACK;
SELECT public.t_assert((SELECT c.recorded_hash FROM public.private_row_policy_copies c) = (SELECT h.policy_hash FROM public.private_row_policy_hash('timeline_events', $q$p.cmd IN ('SELECT', 'ALL')$q$) h)
  AND (SELECT c.note FROM public.private_row_policy_copies c) LIKE '%restated through viewer_text.timeline_row_open', 'the reader''s copy of the rule is recorded anew');

-- 10. Applied again, the file changes nothing: not a text, not a label somebody changed since, not the note.
CREATE TABLE public.t_once AS SELECT p.oid::regprocedure::text AS f, pg_get_functiondef(p.oid) AS def FROM pg_proc p WHERE p.pronamespace IN ('public'::regnamespace, 'viewer_text'::regnamespace) AND p.prokind = 'f' AND p.proname !~ '^t_';
UPDATE public.timeline_row_labels SET read_by = 'everyone' WHERE value = 'owner_request_2026-11-02';
CREATE TABLE public.t_note AS SELECT note, recorded_hash, recorded_at FROM public.private_row_policy_copies;
\ir ../migrations/20261231062500_timeline_rows_by_kind.sql
SELECT public.t_assert(NOT EXISTS (SELECT 1 FROM public.t_once b WHERE pg_get_functiondef(b.f::regprocedure) <> b.def) AND (SELECT read_by FROM public.timeline_row_labels WHERE value = 'owner_request_2026-11-02') = 'everyone'
  AND (SELECT row(note, recorded_hash, recorded_at) FROM public.private_row_policy_copies) = (SELECT row(note, recorded_hash, recorded_at) FROM public.t_note) AND (SELECT count(*) FROM public.private_row_probes) = 4, 'applied again, the file changes nothing');
UPDATE public.timeline_row_labels SET read_by = 'car_people' WHERE value = 'owner_request_2026-11-02';
SELECT public.t_look('again ');
SELECT public.t_assert(public.t_same('after ', 'again ') IS NULL, 'and everyone reads what they read: ' || coalesce(public.t_same('after ', 'again '), ''));

-- 11. The undo: every text, rule and answer as before, in steps that show one state or the other; twice; and the file goes on again after it.
DELETE FROM public.t_steps;
CREATE EVENT TRIGGER t_every_step ON ddl_command_end EXECUTE FUNCTION public.t_step();
\ir ../rollbacks/20261231062500_timeline_rows_by_kind_down.sql
DROP EVENT TRIGGER t_every_step;
SELECT public.t_assert(count(*) > 3 AND bool_and((s.page_lines = 84) = (s.page_papers = 12)) AND bool_and(s.page_lines IN (84, 24)), 'the undo: every step answers: ' || string_agg(DISTINCT concat_ws('/', s.rows_read, s.page_lines, s.page_papers), ' ')) FROM public.t_steps s;
\ir ../rollbacks/20261231062500_timeline_rows_by_kind_down.sql
SELECT public.t_look('undone ');
SELECT public.t_assert(public.t_same('before ', 'undone ') IS NULL, 'undone, everyone reads what they read before: ' || coalesce(public.t_same('before ', 'undone '), ''));
SELECT public.t_assert(NOT EXISTS (SELECT 1 FROM public.t_texts b WHERE pg_get_functiondef(b.f::regprocedure) <> b.def OR (SELECT p.proacl::text FROM pg_proc p WHERE p.oid = b.f::regprocedure) IS DISTINCT FROM b.acl), 'undone, every function has its earlier text and grants');
SELECT public.t_assert(NOT EXISTS (SELECT tablename, policyname, permissive, roles, cmd, qual, with_check FROM pg_policies EXCEPT SELECT * FROM public.t_rules) AND (SELECT count(*) FROM pg_policies) = (SELECT count(*) FROM public.t_rules)
  AND NOT EXISTS (SELECT 1 FROM pg_proc WHERE pronamespace = 'viewer_text'::regnamespace) AND to_regclass('public.timeline_row_labels') IS NULL AND NOT EXISTS (SELECT 1 FROM public.private_row_probes)
  AND (SELECT c.recorded_hash = '59207833e1b8f9ab3f0dfd6663388f71' AND c.note NOT LIKE '%timeline_events_kind_read%' FROM public.private_row_policy_copies c)
  AND (SELECT reloptions FROM pg_class WHERE oid = 'public.labor_rate_comparison'::regclass) IS NULL, 'undone, nothing of the file is left');
\ir ../migrations/20261231062500_timeline_rows_by_kind.sql
SELECT public.t_look('back ');
SELECT public.t_assert(public.t_same('after ', 'back ') IS NULL, 'and the file goes on again: ' || coalesce(public.t_same('after ', 'back '), ''));
\ir ../rollbacks/20261231062500_timeline_rows_by_kind_down.sql

-- 12. What the file does not know it refuses, before its first change (a sequence keeps its count when a try is rolled back).
CREATE SEQUENCE public.t_ddl;
CREATE FUNCTION public.t_count_ddl() RETURNS event_trigger LANGUAGE plpgsql AS $$ BEGIN PERFORM nextval('public.t_ddl'); END $$;
CREATE TABLE public.t_refused (what text, said text);
CREATE FUNCTION public.t_nothing(p_what text) RETURNS void LANGUAGE sql AS $$ SELECT public.t_assert(NOT EXISTS (SELECT 1 FROM pg_policies WHERE policyname ~ '_kind_read$') AND to_regclass('public.timeline_row_labels') IS NULL
  AND NOT EXISTS (SELECT 1 FROM pg_proc WHERE pronamespace = 'viewer_text'::regnamespace) AND NOT EXISTS (SELECT 1 FROM public.private_row_probes) AND NOT (SELECT is_called FROM public.t_ddl), 'refused before its first change: ' || p_what) $$;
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
DROP EVENT TRIGGER t_any_ddl;
-- And when the page's reader stops answering once it is patched (it answers NULL instead of failing), the file stops there and takes its patch back.
CREATE FUNCTION public.t_spoil() RETURNS event_trigger LANGUAGE plpgsql AS $$ BEGIN
  IF current_setting('t.spoilt', true) IS DISTINCT FROM 'yes' AND to_regprocedure('viewer_text.timeline_meta(uuid,uuid,jsonb)') IS NOT NULL THEN
    PERFORM set_config('t.spoilt', 'yes', false);
    CREATE OR REPLACE FUNCTION viewer_text.timeline_meta(p_vehicle_id uuid, p_author uuid, p_meta jsonb) RETURNS jsonb LANGUAGE plpgsql AS 'BEGIN RAISE EXCEPTION ''spoilt''; END';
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

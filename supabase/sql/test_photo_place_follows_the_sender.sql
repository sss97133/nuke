-- Isolated PostgreSQL 17 regression: synthetic rows only, never production data.
-- Contract for 20261231171500_photo_place_follows_the_sender.sql and its undo, run by a role with the rights of the deploy (no superuser). It proves:
--   in the table, a photo that names a place, in a column, in the sender's note or at any depth of the camera's record, is read by whoever sent it, by the people of the car, by a shop that
--   has the car and by an administrator, and by nobody else who is signed in; a photo that names none is read as before, and so is everything a visitor reads;
--   in the public list, a visitor finds the photos they found before, a signed-in stranger the same ones, and everybody else every photo they found before; none of them a place;
--   the list hands a caller's own condition no row the caller may not see, still finds a car's photos by the index when it is joined, and gives the server's readers every row;
--   the search by point answers with the cars its caller belongs to, whoever it is asked for; the readers that restate the rules are recorded against the new ones; the line of the watch finds
--   photos to test and nobody reads them; the daily count sees a grant, a rule or a view put back; the file runs twice, refuses what it was not written for, and the undo puts everything back.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000 <> 17
     OR EXISTS (SELECT 1 FROM pg_class WHERE relnamespace = 'public'::regnamespace AND relkind IN ('r', 'p', 'v', 'm')) THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 dm_refinement_* database';
  END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
  -- the rights of the role that deploys: makes roles, passes row security by, owns the database and what is in it, hands on the three web roles; it is no superuser
  CREATE ROLE photo_place_deployer NOLOGIN CREATEROLE BYPASSRLS;
  GRANT anon, authenticated, service_role TO photo_place_deployer WITH ADMIN OPTION;
  EXECUTE format('ALTER DATABASE %I OWNER TO photo_place_deployer', current_database());
END $$;
SET client_min_messages = warning;
SET SESSION AUTHORIZATION photo_place_deployer;
\ir helpers/photo_place_live_20261231.sql

CREATE FUNCTION public.t_assert(p_ok boolean, p_what text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN IF p_ok IS NOT TRUE THEN RAISE EXCEPTION 'FAIL %', p_what; END IF; END $$;
CREATE FUNCTION public.c(n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('c0000000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid $$;
CREATE FUNCTION public.p(n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('b0000000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid $$;
CREATE FUNCTION public.a(n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('a0000000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid $$;
CREATE FUNCTION public.who(p_who text) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT public.a(array_position(ARRAY['owner', 'sender', 'stranger', 'documenter', 'shop', 'admin', 'maker', 'other'], p_who)) $$;
CREATE FUNCTION public.t_be(p_who text) RETURNS void LANGUAGE plpgsql AS $$ DECLARE v_role text := CASE p_who WHEN 'visitor' THEN 'anon' WHEN 'service' THEN 'service_role' ELSE 'authenticated' END;
  BEGIN PERFORM set_config('request.jwt.claims', jsonb_strip_nulls(jsonb_build_object('role', v_role, 'sub', public.who(p_who)))::text, true); PERFORM set_config('role', v_role, true); END $$;
-- what a query answers somebody: the role is taken on before the query is planned
CREATE FUNCTION public.t_ask(p_who text, p_sql text) RETURNS text LANGUAGE plpgsql AS $$ DECLARE v text; BEGIN PERFORM public.t_be(p_who); EXECUTE p_sql INTO v; PERFORM set_config('role', 'none', true); RETURN v; END $$;
CREATE TABLE public.t_everybody (who text PRIMARY KEY);
INSERT INTO public.t_everybody VALUES ('visitor'), ('owner'), ('sender'), ('stranger'), ('documenter'), ('shop'), ('admin'), ('maker'), ('other'), ('service');
CREATE TABLE public.t_reads (stage text, who text, relation text, photos int[], PRIMARY KEY (stage, who, relation));
-- the numbers of the photos everybody reads in the table and in the list
CREATE FUNCTION public.t_note(p_stage text) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.t_reads SELECT p_stage, e.who, r, public.t_ask(e.who, format('SELECT coalesce(array_agg(right(i.id::text, 12)::int ORDER BY i.id), ''{}'')::text FROM public.%I i', r))::int[]
    FROM public.t_everybody e, unnest(ARRAY['vehicle_images', 'vehicle_images_public']) r $$;
CREATE FUNCTION public.t_got(p_stage text, p_who text, p_relation text) RETURNS int[] LANGUAGE sql AS $$ SELECT photos FROM public.t_reads WHERE stage = p_stage AND who = p_who AND relation = p_relation $$;
CREATE FUNCTION public.t_sorted(p int[]) RETURNS int[] LANGUAGE sql IMMUTABLE AS $$ SELECT coalesce(array_agg(DISTINCT x ORDER BY x), '{}') FROM unnest(p) x $$;

-- c1 a public car of the owner, made by the maker. c2 a public car of somebody else. c3 a private car of the owner. c4 a private car of somebody else, in the shop. c5 a public car that was deleted.
INSERT INTO public.vehicles (id, is_public, deleted_at, user_id, owner_id, created_by_user_id, make, model, year) VALUES
  (c(1), true, NULL, who('owner'), NULL, who('maker'), 'Ford', 'Example', 1970), (c(2), true, NULL, who('other'), who('other'), NULL, 'Ford', 'Second', 1971),
  (c(3), false, NULL, who('owner'), NULL, NULL, 'Ford', 'Third', 1972), (c(4), false, NULL, who('other'), NULL, NULL, 'Ford', 'Fourth', 1973), (c(5), true, now(), who('other'), NULL, NULL, 'Ford', 'Fifth', 1974);
INSERT INTO public.admin_users VALUES (who('admin'), true);
INSERT INTO public.organizations VALUES (a(100));
INSERT INTO public.organization_contributors (organization_id, user_id, status, role) VALUES (a(100), who('shop'), 'active', 'employee');
INSERT INTO public.organization_vehicles (organization_id, vehicle_id, relationship_type, status, linked_by_user_id, vehicle_readable) VALUES (a(100), c(4), 'work_location', 'active', who('other'), false);
-- 1 names nothing. 2 to 14 name a place each in its own way, or only look as if they did (6, 13, 14). 15 is withheld from visitors, 16 was refused, 17 was replaced; all three name a place.
INSERT INTO public.vehicle_images (id, vehicle_id, user_id, documented_by_user_id, image_url, caption, latitude, longitude, location_name, user_notes, exif_data, is_sensitive, vision_gate_status, is_superseded, created_at, ai_scan_metadata)
SELECT p(n), car, sender, by_whom, 'https://example.test/' || n || '.jpg', 'caption ' || n, lat, lon, loc, note, exif::jsonb, coalesce(hidden, false), gate::public.vision_gate_status, coalesce(old, false),
       timestamptz '2026-12-01' + make_interval(hours => n), jsonb_build_object('n', n) FROM (VALUES
  (1, c(1), NULL::uuid, NULL::uuid, NULL::numeric, NULL::numeric, NULL, NULL, '{"source_url": "https://example.test/lot/1"}', NULL::boolean, NULL, NULL::boolean),
  (2, c(1), who('sender'), NULL, 36.1, -115.1, NULL, NULL, NULL, NULL, NULL, NULL),
  (3, c(1), NULL, NULL, 36.1, -115.1, NULL, NULL, NULL, NULL, 'approved', NULL),
  (4, c(1), NULL, who('documenter'), NULL, NULL, NULL, NULL, '{"gps": {"lat": 36.1, "lon": -115.1}}', NULL, NULL, NULL),
  (5, c(1), NULL, NULL, NULL, NULL, NULL, NULL, '{"metadata_repair": {"before": {"location": {"latitude": 36.1}}}}', NULL, NULL, NULL),
  (6, c(1), NULL, NULL, NULL, NULL, NULL, NULL, '{"gps": null, "location": {}, "city": "", "camera": "Example 5"}', NULL, NULL, NULL),
  (7, c(1), NULL, NULL, NULL, NULL, 'Example City', NULL, NULL, NULL, NULL, NULL),
  (8, c(1), NULL, NULL, NULL, NULL, NULL, 'behind the shop', NULL, NULL, NULL, NULL),
  (9, c(1), NULL, NULL, NULL, -115.1, NULL, NULL, NULL, NULL, NULL, NULL),
  (10, c(1), NULL, NULL, 36.1, NULL, NULL, NULL, NULL, NULL, NULL, NULL),
  (11, c(1), NULL, NULL, NULL, NULL, NULL, NULL, '{"GPSLatitude": 36.1, "GPSLatitudeRef": "N"}', NULL, NULL, NULL),
  (12, c(1), NULL, NULL, NULL, NULL, NULL, NULL, '{"place_name": "Example City"}', NULL, NULL, NULL),
  (13, c(1), NULL, NULL, NULL, NULL, NULL, NULL, '{"caption": "location: under the hood", "relocation": "x", "flat": 1}', NULL, NULL, NULL),
  (14, c(1), NULL, NULL, NULL, NULL, NULL, NULL, '{"location": [], "gps_note": null}', NULL, NULL, NULL),
  (15, c(1), who('sender'), NULL, 36.1, -115.1, NULL, NULL, NULL, true, NULL, NULL),
  (16, c(1), NULL, NULL, 36.1, -115.1, NULL, NULL, NULL, NULL, 'rejected_personal', NULL),
  (17, c(1), NULL, NULL, 36.1, -115.1, NULL, NULL, NULL, NULL, NULL, true),
  (20, c(2), who('other'), NULL, 40.7, -74.0, NULL, NULL, NULL, NULL, NULL, NULL), (21, c(2), NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL),
  (30, c(3), NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL), (31, c(3), who('owner'), NULL, 36.1, -115.1, NULL, NULL, NULL, NULL, NULL, NULL), (32, c(3), NULL, NULL, 36.1, -115.1, NULL, NULL, NULL, NULL, NULL, NULL),
  (40, c(4), NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL), (41, c(4), NULL, NULL, 36.1, -115.1, NULL, NULL, NULL, NULL, NULL, NULL),
  (50, c(5), NULL, NULL, 36.1, -115.1, NULL, NULL, NULL, NULL, NULL, NULL), (60, NULL, who('sender'), NULL, 36.1, -115.1, NULL, NULL, NULL, NULL, NULL, NULL), (61, NULL, NULL, who('documenter'), 36.1, -115.1, NULL, NULL, NULL, NULL, NULL, NULL)
  ) x (n, car, sender, by_whom, lat, lon, loc, note, exif, hidden, gate, old);
INSERT INTO public.vehicle_timeline_events (vehicle_id, metadata) VALUES (c(1), '{"gps_lat": "36.1000", "gps_lng": "-115.1000"}'), (c(2), '{"gps_lat": "36.1001", "gps_lng": "-115.1001"}'), (c(3), '{"gps_lat": "36.1002", "gps_lng": "-115.1002"}');
-- a reader that runs with the rights of the server, as map_listing_cohort and four others do
CREATE FUNCTION public.t_server_reader(p_car uuid) RETURNS int LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public' AS $$ SELECT count(*)::int FROM public.vehicle_images_public i WHERE i.vehicle_id = p_car $$;
-- a condition a caller could write to look at rows it is not given
CREATE FUNCTION public.t_look(p_text text) RETURNS boolean LANGUAGE plpgsql COST 0.0001 AS $$ BEGIN PERFORM set_config('t.seen', coalesce(current_setting('t.seen', true), '') || '|' || coalesce(p_text, ''), true); RETURN true; END $$;
CREATE FUNCTION public.t_near(p_who text, p_for uuid) RETURNS uuid[] LANGUAGE sql AS $$ SELECT public.t_ask(p_who, format('SELECT coalesce(array_agg(f.id ORDER BY f.id), ''{}'')::text FROM public.find_vehicles_near_gps(36.1, -115.1, 500, %L) f', p_for))::uuid[] $$;
-- everything the file changes, as text: to see that a second run changes nothing and that the undo puts it all back
CREATE FUNCTION public.t_state() RETURNS text LANGUAGE sql AS $$ SELECT string_agg(x, E'\n' ORDER BY x) FROM (
    SELECT 'rule ' || p.tablename || ' ' || p.policyname || ' ' || p.permissive || p.roles::text || p.cmd || ' ' || coalesce(p.qual, '') AS x FROM pg_policies p WHERE p.schemaname = 'public'
    UNION ALL SELECT 'relation ' || c.relname || ' ' || pg_get_userbyid(c.relowner) || ' ' || coalesce(c.reloptions::text, '') || ' ' || coalesce((SELECT string_agg(a::text, ',' ORDER BY a::text) FROM unnest(c.relacl) a), '') || ' '
                     || coalesce(obj_description(c.oid), '') FROM pg_class c WHERE c.oid IN ('public.vehicle_images'::regclass, 'public.vehicle_images_public'::regclass)
    UNION ALL SELECT 'schema ' || n.nspname || ' ' || (SELECT string_agg(a::text, ',' ORDER BY a::text) FROM unnest(n.nspacl) a) FROM pg_namespace n WHERE n.nspname IN ('public', 'viewer_text')
    UNION ALL SELECT 'function ' || p.oid::regprocedure || ' ' || p.prosrc || ' ' || coalesce(p.proacl::text, '') FROM pg_proc p WHERE p.pronamespace IN ('viewer_text'::regnamespace, 'public'::regnamespace) AND p.proname NOT LIKE 't\_%'
    UNION ALL SELECT 'role ' || r.rolname || ' ' || r.rolbypassrls || r.rolcanlogin || r.rolcreaterole FROM pg_roles r WHERE r.rolname = 'photo_viewer'
    UNION ALL SELECT 'member ' || m.member::regrole || ' of ' || m.roleid::regrole || ' ' || m.inherit_option || m.set_option || m.admin_option FROM pg_auth_members m WHERE 'photo_viewer' IN (m.member::regrole::text, m.roleid::regrole::text)
    UNION ALL SELECT 'copy ' || c.reader || ' ' || c.recorded_hash || ' ' || c.note FROM public.private_row_policy_copies c
    UNION ALL SELECT 'line ' || x.relation || ' ' || x.subject_column || ' ' || x.rank FROM public.private_row_probes x UNION ALL SELECT 'count ' || k.key || ' ' || k.count_sql FROM public.done_checks k) s $$;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA public TO anon, authenticated, service_role;
RESET SESSION AUTHORIZATION;
-- the two guards that look at a view or a rule as it is written, as they stand in production
CREATE EVENT TRIGGER car_rows_follow_the_car ON ddl_command_end WHEN TAG IN ('CREATE POLICY', 'ALTER POLICY', 'ALTER TABLE', 'CREATE VIEW', 'ALTER VIEW') EXECUTE FUNCTION public.car_rows_follow_the_car_on_ddl();
CREATE EVENT TRIGGER view_write_guard ON ddl_command_end WHEN TAG IN ('CREATE VIEW', 'ALTER VIEW', 'ALTER TABLE', 'CREATE RULE', 'GRANT') EXECUTE FUNCTION public.view_write_guard();
ALTER EVENT TRIGGER view_write_guard ENABLE ALWAYS;
SET SESSION AUTHORIZATION photo_place_deployer;

SELECT t_note('before');
CREATE TEMP TABLE t_before AS SELECT t_state() AS state;
SELECT t_assert((SELECT NOT rolsuper AND rolcreaterole AND rolbypassrls FROM pg_roles WHERE rolname = current_user) AND session_user = 'photo_place_deployer', 'the file is run by a role with the rights of the deploy');
SELECT t_assert(NOT EXISTS (SELECT 1 FROM car_rows_open()), 'every read rule of the fixture follows the car');
SELECT t_assert(t_got('before', 'stranger', 'vehicle_images') @> ARRAY[2, 3, 4, 5, 7, 8, 9, 10, 11, 12, 20], 'before, whoever signed in read the photos that name a place');
SELECT t_assert(t_near('stranger', NULL) = ARRAY[c(1), c(2), c(3)] AND t_near('stranger', who('other')) = ARRAY[c(2)], 'before, the search by point gave a stranger every car');

-- What it refuses, each on its own and nothing of it left.
\set guard `awk '/^DO \$needs\$/{f=1} f{print} /^END \$needs\$;/{exit}' supabase/migrations/20261231171500_photo_place_follows_the_sender.sql`
CREATE FUNCTION public.t_refuses(p_prepare text, p_guard text, p_says text) RETURNS boolean LANGUAGE plpgsql AS $$ DECLARE v_said text := 'nothing'; BEGIN
  BEGIN EXECUTE p_prepare; EXECUTE p_guard; EXCEPTION WHEN raise_exception THEN v_said := SQLERRM; END;
  PERFORM public.t_assert(position(p_says IN v_said) > 0, format('it should have refused with "%s" and said "%s"', p_says, v_said));
  RETURN true; END $$;
SELECT t_refuses('GRANT SELECT (latitude) ON public.vehicle_images TO anon', :'guard', 'visitors hold a grant on latitude');
SELECT t_refuses('REVOKE SELECT (caption) ON public.vehicle_images FROM anon', :'guard', 'the list names caption');
SELECT t_refuses('ALTER POLICY "Users can view images for public vehicles" ON public.vehicle_images USING (false)', :'guard', 'not the one this file was written against');
SELECT t_refuses('DROP POLICY "Users can view their own images" ON public.vehicle_images', :'guard', 'has changed since its readers were checked');
SELECT t_refuses(p, :'guard', 'needs vehicle_images_public') FROM unnest(ARRAY['DROP FUNCTION public.find_vehicles_near_gps(double precision,double precision,integer,uuid)', 'ALTER VIEW public.vehicle_images_public RENAME TO t_list']) p;
SELECT t_assert(t_state() = (SELECT state FROM t_before), 'a refusal leaves everything as it was');

\ir ../migrations/20261231171500_photo_place_follows_the_sender.sql
RESET lock_timeout; RESET statement_timeout;
SELECT t_note('after');

-- The table.
SELECT t_assert(t_got('after', 'visitor', 'vehicle_images') = t_got('before', 'visitor', 'vehicle_images') AND t_got('after', 'visitor', 'vehicle_images') = ARRAY[1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 20, 21], 'a visitor reads the photos of public cars as before');
SELECT t_assert(t_got('after', 'stranger', 'vehicle_images') = ARRAY[1, 6, 13, 14, 21], 'whoever signs in reads in the table the photos that name no place, not ' || t_got('after', 'stranger', 'vehicle_images')::text);
SELECT t_assert(t_got('after', 'sender', 'vehicle_images') = ARRAY[1, 2, 6, 13, 14, 15, 21, 60], 'and what they sent, also the withheld and the unfiled, not ' || t_got('after', 'sender', 'vehicle_images')::text);
SELECT t_assert(t_got('after', 'documenter', 'vehicle_images') = ARRAY[1, 4, 6, 13, 14, 21, 61], 'or documented, not ' || t_got('after', 'documenter', 'vehicle_images')::text);
SELECT t_assert(t_got('after', w, 'vehicle_images') = array_remove(t_got('before', w, 'vehicle_images'), 20), w || ' reads every photo of the car with its place, and not the place of another car') FROM unnest(ARRAY['maker', 'owner']) w;
SELECT t_assert(t_got('after', w, 'vehicle_images') = t_got('before', w, 'vehicle_images'), w || ' reads the table as before') FROM unnest(ARRAY['admin', 'service']) w;
SELECT t_assert(t_got('after', 'owner', 'vehicle_images') @> ARRAY[2, 3, 15, 16, 17, 30, 31, 32] AND t_got('after', 'maker', 'vehicle_images') @> ARRAY[2, 3, 12] AND t_got('after', 'admin', 'vehicle_images') @> ARRAY[2, 20], 'these are the photos with a place');
SELECT t_assert(t_got('after', 'other', 'vehicle_images') = ARRAY[1, 6, 13, 14, 20, 21, 40, 41, 50], 'the owner of another car reads theirs, and no place of this one');
SELECT t_assert(t_got('after', 'shop', 'vehicle_images') = ARRAY[1, 6, 13, 14, 21, 40, 41], 'a shop reads the photos of the car it has, with their place, and no other place');
SELECT t_assert(t_ask('stranger', 'SELECT count(*) FROM public.vehicle_images i WHERE i.latitude IS NOT NULL OR i.longitude IS NOT NULL OR i.location_name IS NOT NULL OR i.user_notes IS NOT NULL') = '0', 'no place reaches a stranger');

-- What names a place in the camera's record, key by key; one that is empty names none.
SELECT t_assert(viewer_text.photo_names_a_place(NULL, NULL, NULL, NULL, x.exif::jsonb) = x.names, x.exif || CASE WHEN x.names THEN ' names a place' ELSE ' names none' END) FROM (VALUES
  ('{"lat": 36.1}', true), ('{"lon": -115.1}', true), ('{"a": [{"lng": -115.1}]}', true), ('{"latitude": 36.1}', true), ('{"longitude": -115.1}', true), ('{"gps_accuracy": 5}', true), ('{"location_name": "Example"}', true),
  ('{"address": "1 Example Street"}', true), ('{"city": "Example City"}', true), ('{"coordinates": [36.1, -115.1]}', true), ('{"Location" : "Example"}', true),
  ('{"latitude": null, "longitude": null}', false), ('{"address": "", "coordinates": []}', false), ('{"capacity": 5, "elevation": "x"}', false), ('{}', false), (NULL, false)) x (exif, names);

-- The list.
SELECT t_assert(t_got('after', 'visitor', 'vehicle_images_public') = t_got('before', 'visitor', 'vehicle_images_public') AND cardinality(t_got('after', 'visitor', 'vehicle_images_public')) = 16, 'a visitor finds the photos they found before');
SELECT t_assert(t_got('after', 'stranger', 'vehicle_images_public') = t_got('after', 'visitor', 'vehicle_images_public'), 'a signed-in stranger the same ones');
SELECT t_assert(t_got('after', e.who, 'vehicle_images_public') = t_got('before', e.who, 'vehicle_images_public'), e.who || ' finds in the list what they found before') FROM t_everybody e;
SELECT t_assert(t_got('after', e.who, 'vehicle_images_public') = t_sorted(t_got('after', 'visitor', 'vehicle_images_public') || t_got('after', e.who, 'vehicle_images')), e.who || ' finds what a visitor finds and what they read in the table') FROM t_everybody e;
SELECT t_assert(NOT EXISTS (SELECT 1 FROM pg_attribute a WHERE a.attrelid = 'public.vehicle_images_public'::regclass AND a.attname IN ('latitude', 'longitude', 'location_name', 'exif_data')), 'the list has no column for a place');
SELECT t_assert(NOT has_column_privilege('photo_viewer', 'public.vehicle_images', x, 'SELECT'), 'and its owner could not read ' || x) FROM unnest(ARRAY['latitude', 'longitude', 'location_name', 'user_notes', 'exif_data']) x;
SELECT t_assert(t_ask('stranger', 'SELECT count(*) FROM public.vehicle_images_public i WHERE i.user_notes IS NOT NULL') = '0', 'nor does it hand out a note');
SELECT t_assert(t_ask(w, format('SELECT i.ai_scan_metadata ->> ''n'' || '' '' || public.vehicle_image_gallery_eligible(i) FROM public.vehicle_images_public i WHERE i.id = %L', p(3))) = '3 true', 'the reading and the gallery test work through it for ' || w)
  FROM unnest(ARRAY['visitor', 'stranger', 'service']) w;
DO $$ DECLARE v_plan text; r record; w text; BEGIN
  -- the caller's own condition sees no row the caller is not given
  FOREACH w IN ARRAY ARRAY['visitor', 'stranger'] LOOP
    PERFORM set_config('t.seen', '', true); PERFORM t_ask(w, 'SELECT count(*) FROM public.vehicle_images_public i WHERE public.t_look(i.caption)');
    PERFORM t_assert(position('caption 13' IN current_setting('t.seen')) > 0 AND current_setting('t.seen') !~ 'caption (15|16|17|30|31|32|40|41|50|60|61)', w || ' cannot look at a hidden photo with a condition of their own');
  END LOOP;
  -- a car's photos are found by the index, also through a join, for a visitor and for somebody signed in
  PERFORM set_config('enable_seqscan', 'off', true);
  FOREACH w IN ARRAY ARRAY['visitor', 'stranger', 'owner'] LOOP
    v_plan := ''; PERFORM t_be(w);
    FOR r IN EXECUTE 'EXPLAIN SELECT i.id FROM public.vehicles v JOIN public.vehicle_images_public i ON i.vehicle_id = v.id WHERE v.id = ''c0000000-0000-0000-0000-000000000001'' ORDER BY i.created_at DESC LIMIT 5' LOOP
      v_plan := v_plan || r."QUERY PLAN" || E'\n'; END LOOP;
    PERFORM set_config('role', 'none', true); PERFORM t_assert(v_plan ~ 'Index Cond: \(.*vehicle_id = ', w || ' finds the photos of a car by the index');
  END LOOP;
END $$;
SELECT t_assert(t_ask('visitor', format('SELECT public.t_server_reader(%L)', c(1))) = '17', 'a reader that runs with the rights of the server finds every row, whoever calls it');
SELECT t_assert(cardinality(t_got('after', 'service', 'vehicle_images_public')) = 27, 'and so does the server itself');
-- The table is asked photo by photo only for whoever has a car that is not public or works at a shop, and only about what the other rules leave.
SELECT t_assert(t_ask(e.who, 'SELECT viewer_text.may_read_more_photos()')::boolean = (e.who IN ('owner', 'other', 'shop')), e.who || ' may read more, or not') FROM t_everybody e;
CREATE FUNCTION public.t_more_after(p_sql text) RETURNS text LANGUAGE plpgsql AS $$ DECLARE v text; BEGIN BEGIN EXECUTE p_sql; v := public.t_ask('stranger', 'SELECT viewer_text.may_read_more_photos()'); RAISE EXCEPTION USING ERRCODE = 'PF001'; EXCEPTION WHEN SQLSTATE 'PF001' THEN RETURN v; END; END $$;
SELECT t_assert(t_more_after(format('UPDATE public.vehicles SET %I = %L WHERE id = %L', x.col, who('stranger'), x.car)) = x.more, x.col || ' of car ' || right(x.car::text, 1) || ' names somebody: ' || x.more)
  FROM (VALUES ('user_id', c(4), 'true'), ('owner_id', c(4), 'true'), ('uploaded_by', c(4), 'true'), ('created_by_user_id', c(4), 'false'), ('user_id', c(2), 'false'), ('owner_id', c(2), 'false'), ('uploaded_by', c(2), 'false')) x (col, car, more);
SELECT t_assert(t_more_after(format('INSERT INTO public.organization_contributors (organization_id, user_id, status, role) VALUES (%L, %L, %L, ''employee'')', a(100), who('stranger'), x.status)) = x.more, 'whoever is ' || x.status || ' in a shop: ' || x.more)
  FROM (VALUES ('active', 'true'), ('inactive', 'false')) x (status, more);
CREATE FUNCTION public.t_asked(p_who text) RETURNS int[] LANGUAGE plpgsql AS $$ DECLARE v int[]; BEGIN BEGIN PERFORM set_config('t.asked', '', true);
    CREATE OR REPLACE FUNCTION viewer_text.reads_photo_row(p_id uuid) RETURNS boolean LANGUAGE plpgsql STABLE COST 1 SET search_path TO '' AS $x$
      BEGIN PERFORM set_config('t.asked', current_setting('t.asked') || ' ' || right(p_id::text, 12), true); RETURN false; END $x$;
    PERFORM public.t_ask(p_who, 'SELECT count(*) FROM public.vehicle_images_public'); v := public.t_sorted(regexp_split_to_array(ltrim(current_setting('t.asked')), ' +')::int[]); RAISE EXCEPTION USING ERRCODE = 'PF001';
  EXCEPTION WHEN SQLSTATE 'PF001' THEN RETURN v; WHEN invalid_text_representation THEN RETURN '{}'; END; END $$;
SELECT t_assert(t_asked(x.who) = x.photos, 'the table is asked for ' || x.who || ' about ' || t_asked(x.who)::text) FROM (VALUES ('visitor', '{}'::int[]), ('stranger', '{}'), ('sender', '{}'), ('documenter', '{}'), ('maker', '{}'), ('admin', '{}'),
  ('service', '{}'), ('owner', ARRAY[30, 32, 40, 41, 50, 60, 61]), ('other', ARRAY[15, 16, 17, 30, 31, 32, 40, 41, 60, 61]), ('shop', ARRAY[15, 16, 17, 30, 31, 32, 40, 41, 50, 60, 61])) x (who, photos);

-- The search by point.
SELECT t_assert(t_near('stranger', NULL) = '{}' AND t_near('stranger', who('other')) = '{}' AND t_near('visitor', NULL) = '{}', 'nobody finds a car they do not belong to');
SELECT t_assert(t_near('owner', NULL) = ARRAY[c(1), c(3)] AND t_near('other', who('other')) = ARRAY[c(2)] AND t_near('maker', NULL) = ARRAY[c(1)], 'everybody finds their own');
SELECT t_assert(t_near('admin', NULL) = ARRAY[c(1), c(2), c(3)] AND t_near('service', NULL) = ARRAY[c(1), c(2), c(3)] AND t_near('service', who('other')) = ARRAY[c(2)], 'the server and an administrator search as before');

-- The records of the watch, its line, the daily count.
SELECT t_assert((SELECT count(*) = 2 AND bool_and(c.recorded_hash = h.policy_hash) FROM private_row_policy_copies c, LATERAL private_row_policy_hash(c.relation, c.policy_filter) h), 'the readers are recorded against the rules as they stand');
SELECT t_assert((SELECT bool_and((position('20261231171500' IN note) > 0) = (reader = 'vehicle_image_scan_metadata(uuid)')) FROM private_row_policy_copies), 'and only those whose rules changed');
DO $$ DECLARE l record; v_keys uuid[]; BEGIN
  SELECT * INTO STRICT l FROM private_row_probes WHERE owner_lane = 'photo-places';
  EXECUTE format('SELECT array_agg(k ORDER BY k) FROM (SELECT x.%I k FROM public.%I x WHERE x.%I IS NOT NULL AND (%s)) s', l.row_key, l.relation, l.subject_column, l.sample_filter) INTO v_keys;
  PERFORM t_assert(v_keys = ARRAY[p(2), p(3), p(15), p(16), p(17), p(20)] AND l.audiences = ARRAY['authenticated'] AND l.rank = 87, 'the line of the watch takes photos of public cars that have a place');
  PERFORM t_assert(t_ask('stranger', format('SELECT count(x.%I) FROM public.%I x WHERE x.%I = ANY (%L::uuid[])', l.subject_column, l.relation, l.row_key, v_keys)) = '0', 'and nobody who signs in reads them');
END $$;
CREATE FUNCTION public.t_left() RETURNS text LANGUAGE plpgsql AS $$ DECLARE v text; BEGIN EXECUTE (SELECT format('SELECT left_n || '' of '' || of_n FROM (%s) q', count_sql) FROM public.done_checks WHERE key = 'photo-place-rule-in-place') INTO v; RETURN v; END $$;
CREATE FUNCTION public.t_left_after(p_sql text) RETURNS text LANGUAGE plpgsql AS $$ DECLARE v text; BEGIN BEGIN EXECUTE p_sql; v := public.t_left(); RAISE EXCEPTION USING ERRCODE = 'PF001'; EXCEPTION WHEN SQLSTATE 'PF001' THEN RETURN v; END; END $$;
SELECT t_assert(t_left() = '0 of 11', 'the daily count finds everything in place, not ' || t_left());
SELECT t_assert(t_left_after(s) = '1 of 11', 'the daily count sees: ' || s || ', it says ' || t_left_after(s)) FROM unnest(ARRAY[
  'ALTER VIEW public.vehicle_images_public SET (security_invoker = true)', 'ALTER VIEW public.vehicle_images_public OWNER TO photo_place_deployer', 'ALTER ROLE photo_viewer BYPASSRLS', 'GRANT authenticated TO photo_viewer',
  'ALTER POLICY "Users can view images for public vehicles" ON public.vehicle_images TO public', 'ALTER POLICY "Users can view images for public vehicles, places left out" ON public.vehicle_images USING (is_sensitive IS NOT TRUE AND vehicle_viewer_tied(vehicle_id))',
  'DROP POLICY "Users can view images for public vehicles, places left out" ON public.vehicle_images', 'DROP POLICY "Own photos in the public photo list" ON public.vehicle_images', 'ALTER POLICY vehicle_images_viewer_server_read ON public.vehicle_images TO public',
  'GRANT SELECT (longitude) ON public.vehicle_images TO anon', 'DROP FUNCTION public.find_vehicles_near_gps(double precision,double precision,integer,uuid)',
  $q$DO $d$ BEGIN EXECUTE replace(pg_get_functiondef('public.find_vehicles_near_gps(double precision,double precision,integer,uuid)'::regprocedure), 'photo_place_v1', 'before'); END $d$$q$]) s;
SELECT t_assert(NOT EXISTS (SELECT 1 FROM car_rows_open()) AND (SELECT count(*) FROM car_rows_narrowed) = 0, 'the guard on rules finds nothing open and had nothing to change');
SELECT t_assert(NOT has_schema_privilege('photo_viewer', 'public', 'CREATE'), 'the owner of the list can make nothing in public');
SELECT t_assert(bool_and(coalesce(p.proacl::text, '') ~ 'anon=X' AND p.proacl::text !~ '[{,]=X'), 'the three helpers are for the three web roles, by name') FROM pg_proc p WHERE p.pronamespace = 'viewer_text'::regnamespace AND p.proname IN ('photo_names_a_place', 'reads_photo_row', 'may_read_more_photos');
SELECT t_assert(obj_description('public.vehicle_images_public'::regclass) ~ 'photo_viewer.*security_invoker.*may_read_more_photos', 'the list says as whom it runs, and why');

-- Twice, and back.
CREATE TEMP TABLE t_after AS SELECT t_state() AS state;
\ir ../migrations/20261231171500_photo_place_follows_the_sender.sql
RESET lock_timeout; RESET statement_timeout;
SELECT t_note('again');
SELECT t_assert(t_state() = (SELECT state FROM t_after), 'a second run changes nothing');
INSERT INTO public.done_check_runs VALUES ('photo-place-rule-in-place', current_date, 0, 11);  -- the job has counted by then
\ir ../rollbacks/20261231171500_photo_place_follows_the_sender_down.sql
RESET lock_timeout; RESET statement_timeout;
SELECT t_note('undone');
SELECT t_assert(t_got('undone', e.who, r) = t_got('before', e.who, r) AND t_got('again', e.who, r) = t_got('after', e.who, r), e.who || ' reads ' || r || ' as before after the undo') FROM t_everybody e, unnest(ARRAY['vehicle_images', 'vehicle_images_public']) r;
DROP FUNCTION public.t_left(), public.t_left_after(text), public.t_refuses(text, text, text);
SELECT t_assert(t_state() = (SELECT state FROM t_before), 'the undo puts rules, grants, owner, functions, records and roles back');
SELECT t_assert(NOT EXISTS (SELECT 1 FROM public.done_check_runs), 'and the counts with them');
RESET SESSION AUTHORIZATION;
\echo PASS photo place

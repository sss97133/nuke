-- Where a photo was taken is read by whoever sent it and by the people of its car.
--
-- WHY. A place comes with a photo from the camera of the person who took it, so it is what a user gave: "the data coming from a user is user source data so it can be rls
--   protected immediately right there" (the owner, 2026-12-30). A place somebody published, such as the town in an ad, stands in the ad and is not touched here.
-- THE ROWS
--   vehicle_images               the read rule for photos of public cars splits in two. A visitor's keeps its words: visitors have no grant on the columns that name a place.
--                                Whoever is signed in has that grant, so their rule leaves out a photo that names one, unless they sent it or belong to the car
--                                (vehicle_viewer_tied). The rules for one's own photos, one's own cars and a shop's cars stay as they are.
--   vehicle_images_public        the list of photos without those columns. It ran with the rights of its caller; now it runs with a visitor's, through its owner, the role
--                                photo_viewer, and adds the rows its caller may read in the table. So everybody finds in it every photo they found before, and nobody a place:
--                                its owner cannot read one. The table is asked photo by photo, and only for whoever has a car that is not public or works at a shop.
-- THE FUNCTION
--   find_vehicles_near_gps       looks for a point among the cars its caller belongs to. Without a person named it looked among all of them.
-- WHO THE CAR'S PEOPLE ARE. vehicle_viewer_tied: whoever the car's row names, who they let in, an approved owner, an administrator.
-- FOR A PAGE OR A PHONE. Photos of somebody else's car are read from vehicle_images_public, signed in or not. One's own are read from the table, with their place.
-- WHY A ROLE. An owner that passes row security by (postgres) would make every condition a caller writes run on every row of the table before the rule; a restrictive rule on
--   the table alone would show a signed-in stranger fewer photos than a visitor; and taking the columns from the signed-in role would take one's own places from one's phone.
-- WHAT IS CHECKED WHILE IT RUNS. The list gives a visitor the same photos before and after, and a signed-in stranger the same as a visitor, for a dozen cars, in no more
--   than a few times the time. Otherwise nothing of it stays.
-- UNDO: supabase/rollbacks/20261231171500_photo_place_follows_the_sender_down.sql
SET lock_timeout = '3s';
SET statement_timeout = '60s';

DO $needs$
DECLARE
  v_open text;
BEGIN
  IF to_regclass('public.vehicle_images_public') IS NULL OR to_regnamespace('viewer_text') IS NULL OR to_regprocedure('public.vehicle_viewer_tied(uuid)') IS NULL
     OR to_regprocedure('public.find_vehicles_near_gps(double precision,double precision,integer,uuid)') IS NULL
     OR to_regprocedure('public.private_row_policy_hash(text,text)') IS NULL OR to_regclass('public.private_row_policy_copies') IS NULL
     OR to_regclass('public.private_row_probes') IS NULL OR to_regclass('public.done_checks') IS NULL THEN
    RAISE EXCEPTION 'photo_place: needs vehicle_images_public, the viewer_text schema, vehicle_viewer_tied, find_vehicles_near_gps, private_row_policy_hash and the tables of the watch';
  END IF;
  -- the list will read with a visitor's grants: they must not reach a place
  SELECT string_agg(c, ', ') INTO v_open FROM unnest(ARRAY['latitude', 'longitude', 'location_name', 'user_notes', 'exif_data']) c
   WHERE has_column_privilege('anon', 'public.vehicle_images', c, 'SELECT');
  IF v_open IS NOT NULL THEN
    RAISE EXCEPTION 'photo_place: visitors hold a grant on %', v_open;
  END IF;
  -- and they must reach every column the list is made of, or it would answer nobody
  SELECT string_agg(DISTINCT a.attname::text, ', ') INTO v_open
    FROM pg_rewrite w JOIN pg_depend d ON d.classid = 'pg_rewrite'::regclass AND d.objid = w.oid AND d.refclassid = 'pg_class'::regclass
     AND d.refobjid = 'public.vehicle_images'::regclass AND d.refobjsubid > 0
    JOIN pg_attribute a ON a.attrelid = d.refobjid AND a.attnum = d.refobjsubid
   WHERE w.ev_class = 'public.vehicle_images_public'::regclass AND NOT has_column_privilege('anon', d.refobjid, d.refobjsubid::smallint, 'SELECT');
  IF v_open IS NOT NULL THEN
    RAISE EXCEPTION 'photo_place: the list names % and visitors hold no grant on it', v_open;
  END IF;
  -- the read rule this file splits, in the words it was written against (md5 of pg_get_expr)
  IF NOT EXISTS (SELECT 1 FROM pg_policy p WHERE p.polrelid = 'public.vehicle_images'::regclass AND p.polname = 'Users can view images for public vehicles' AND p.polpermissive
                    AND p.polcmd = 'r' AND md5(pg_get_expr(p.polqual, p.polrelid)) = '16a28879da185556415286bbc85517fe') THEN
    RAISE EXCEPTION 'photo_place: the read rule for photos of public cars is not the one this file was written against';
  END IF;
  -- six readers restate the rules of this table and the watch keeps the version each was checked against
  IF EXISTS (SELECT 1 FROM public.private_row_policy_copies c, LATERAL public.private_row_policy_hash(c.relation, c.policy_filter) h
              WHERE c.relation = 'vehicle_images' AND c.active AND c.recorded_hash <> h.policy_hash) THEN
    RAISE EXCEPTION 'photo_place: a read rule of vehicle_images has changed since its readers were checked against it; look at them first';
  END IF;
END $needs$;

-- What names a place: the columns, the sender's own note, and the camera's record in any depth (an importer keeps it nested). A record that only says where a file came from does not.
CREATE OR REPLACE FUNCTION viewer_text.photo_names_a_place(p_latitude numeric, p_longitude numeric, p_location_name text, p_user_notes text, p_exif jsonb)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
AS $function$
  SELECT p_latitude IS NOT NULL OR p_longitude IS NOT NULL OR p_location_name IS NOT NULL OR p_user_notes IS NOT NULL
      OR coalesce(p_exif::text ~* '"(gps[a-z_]*|latitude|longitude|lat|lon|lng|location[a-z_]*|place[a-z_]*|address|city|coordinates)":(?! *(null|""|\{\}|\[\]))', false)
$function$;

-- Whether the caller may read a photo in the table itself, by the rules of the table: it runs with the caller's rights. For the list, which runs with a visitor's.
CREATE OR REPLACE FUNCTION viewer_text.reads_photo_row(p_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY INVOKER COST 1
 SET search_path TO ''
AS $function$
BEGIN
  RETURN EXISTS (SELECT 1 FROM public.vehicle_images i WHERE i.id = p_id);
END $function$;

-- Whether the rules of the table give the caller a photo that they do not give the list: one of a car of theirs that is not public, which the list's owner cannot see, or of a car in a shop
-- they work at, a rule that is not for the list's owner. It answers about the caller and nobody else, once a query.
CREATE OR REPLACE FUNCTION viewer_text.may_read_more_photos()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT EXISTS (SELECT 1 FROM public.vehicles v WHERE v.user_id = (SELECT auth.uid()) AND NOT public.vehicle_publicly_readable(v.is_public, v.deleted_at, v.merged_into_vehicle_id))
      OR EXISTS (SELECT 1 FROM public.vehicles v WHERE v.owner_id = (SELECT auth.uid()) AND NOT public.vehicle_publicly_readable(v.is_public, v.deleted_at, v.merged_into_vehicle_id))
      OR EXISTS (SELECT 1 FROM public.vehicles v WHERE v.uploaded_by = (SELECT auth.uid()) AND NOT public.vehicle_publicly_readable(v.is_public, v.deleted_at, v.merged_into_vehicle_id))
      OR EXISTS (SELECT 1 FROM public.organization_contributors c WHERE c.user_id = (SELECT auth.uid()) AND c.status = 'active')
$function$;

REVOKE ALL ON FUNCTION viewer_text.photo_names_a_place(numeric, numeric, text, text, jsonb), viewer_text.reads_photo_row(uuid), viewer_text.may_read_more_photos() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION viewer_text.photo_names_a_place(numeric, numeric, text, text, jsonb), viewer_text.reads_photo_row(uuid), viewer_text.may_read_more_photos() TO anon, authenticated, service_role;

COMMENT ON FUNCTION viewer_text.may_read_more_photos() IS
  'Whether the read rules of vehicle_images give the caller a photo that they do not give the owner of the public photo list: one of a car of theirs that is not public, or of a car in a shop they work at. The list asks the table photo by photo only then. A rule added to the table for signed-in people alone goes in here too, or they find those photos in the table and not in the list.';

-- The role: a visitor's grants and rules, by membership. Nobody can log in as it or take it on but the server.
DO $role$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'photo_viewer') THEN
    CREATE ROLE photo_viewer NOLOGIN NOCREATEDB NOCREATEROLE NOBYPASSRLS;
  END IF;
  GRANT anon TO photo_viewer WITH INHERIT TRUE, SET FALSE;
  EXECUTE format('GRANT photo_viewer TO %I WITH INHERIT TRUE, SET TRUE', current_user);  -- a later migration changes the list as before
END $role$;

DO $rules$
DECLARE
  c_public constant text := 'Users can view images for public vehicles';
  c_stranger constant text := gen_random_uuid()::text;
  v_rule text;
  v_cars uuid[];
  v_try int := 0;
  v_was_n bigint; v_was text; v_was_ms numeric;
  v_now_n bigint; v_now text; v_now_ms numeric;
  v_t0 timestamptz;
  v_role text;
BEGIN
  SELECT pg_get_expr(p.polqual, p.polrelid) INTO STRICT v_rule FROM pg_policy p WHERE p.polrelid = 'public.vehicle_images'::regclass AND p.polname = c_public;

  -- A dozen public cars to compare: eight with photos that name a place (no more than 300, the locks below are held meanwhile), four others. Read before anything is locked.
  v_cars := ARRAY(SELECT x.vehicle_id FROM (SELECT i.vehicle_id FROM public.vehicle_images i WHERE i.latitude IS NOT NULL AND i.longitude IS NOT NULL AND nullif(btrim(i.image_url), '') IS NOT NULL
                                             GROUP BY i.vehicle_id HAVING count(*) <= 300) x
                    JOIN public.vehicles v ON v.id = x.vehicle_id AND v.is_public AND v.deleted_at IS NULL ORDER BY md5(x.vehicle_id::text) LIMIT 8)
         || ARRAY(SELECT v.id FROM (SELECT c.id FROM public.vehicles c WHERE c.is_public AND c.deleted_at IS NULL ORDER BY c.id LIMIT 200) v
                   WHERE EXISTS (SELECT 1 FROM public.vehicle_images i WHERE i.vehicle_id = v.id) LIMIT 4);
  PERFORM set_config('request.jwt.claims', '{"role":"anon"}', true);
  SET LOCAL ROLE anon;
  PERFORM count(*) FROM public.vehicle_images_public i WHERE i.vehicle_id = ANY (v_cars);  -- the pages are read in, so that the two times compare
  v_t0 := clock_timestamp();
  SELECT count(*), md5(string_agg(i.id::text, ',' ORDER BY i.id)) INTO v_was_n, v_was FROM public.vehicle_images_public i WHERE i.vehicle_id = ANY (v_cars);
  v_was_ms := extract(epoch FROM clock_timestamp() - v_t0) * 1000;
  RESET ROLE;

  LOOP
    BEGIN
      v_try := v_try + 1;
      -- the table
      EXECUTE format('ALTER POLICY %I ON public.vehicle_images TO anon', c_public);
      DROP POLICY IF EXISTS "Users can view images for public vehicles, places left out" ON public.vehicle_images;
      EXECUTE format($p$CREATE POLICY "Users can view images for public vehicles, places left out" ON public.vehicle_images FOR SELECT TO authenticated USING (%s
        AND CASE WHEN NOT viewer_text.photo_names_a_place(latitude, longitude, location_name, user_notes, exif_data) THEN true
                 WHEN user_id = (SELECT auth.uid()) OR documented_by_user_id = (SELECT auth.uid()) THEN true
                 ELSE coalesce(public.vehicle_viewer_tied(vehicle_id), false) END)$p$, v_rule);
      -- the list: the server's own readers get every row, as they do in the table. PostgreSQL asks the rules of a table in the reverse order of their names: this one first, once a query
      DROP POLICY IF EXISTS vehicle_images_viewer_server_read ON public.vehicle_images;
      CREATE POLICY vehicle_images_viewer_server_read ON public.vehicle_images FOR SELECT TO photo_viewer USING ((SELECT NOT row_security_active('public.vehicle_images'::regclass)));
      -- and whoever is signed in also the rows they read in the table: asked last, because it costs a look at the table, for what the other rules leave, and only for whom the answer can be yes
      DROP POLICY IF EXISTS "Own photos in the public photo list" ON public.vehicle_images;
      CREATE POLICY "Own photos in the public photo list" ON public.vehicle_images FOR SELECT TO photo_viewer USING ((SELECT auth.uid()) IS NOT NULL
        AND (SELECT viewer_text.may_read_more_photos()) AND viewer_text.reads_photo_row(id));
      GRANT CREATE ON SCHEMA public TO photo_viewer;  -- a new owner needs it for the next lines only
      ALTER VIEW public.vehicle_images_public OWNER TO photo_viewer;
      ALTER VIEW public.vehicle_images_public SET (security_invoker = false);
      REVOKE CREATE ON SCHEMA public FROM photo_viewer;

      FOREACH v_role IN ARRAY ARRAY['anon', 'authenticated'] LOOP
        PERFORM set_config('request.jwt.claims', CASE v_role WHEN 'anon' THEN '{"role":"anon"}' ELSE format('{"role":"authenticated","sub":"%s"}', c_stranger) END, true);
        PERFORM set_config('role', v_role, true);
        v_t0 := clock_timestamp();
        SELECT count(*), md5(string_agg(i.id::text, ',' ORDER BY i.id)) INTO v_now_n, v_now FROM public.vehicle_images_public i WHERE i.vehicle_id = ANY (v_cars);
        v_now_ms := extract(epoch FROM clock_timestamp() - v_t0) * 1000;
        IF v_now IS DISTINCT FROM v_was THEN
          RAISE EXCEPTION 'photo_place: % gets % photos of % cars from the list, a visitor got %', v_role, v_now_n, cardinality(v_cars), v_was_n USING ERRCODE = 'PF001';
        END IF;
        IF v_now_ms > 5 * v_was_ms + 1000 THEN
          RAISE EXCEPTION 'photo_place: the list takes % ms for %, it took %', round(v_now_ms), v_role, round(v_was_ms) USING ERRCODE = 'PF001';
        END IF;
      END LOOP;
      IF EXISTS (SELECT 1 FROM public.vehicle_images i WHERE i.vehicle_id = ANY (v_cars) AND viewer_text.photo_names_a_place(i.latitude, i.longitude, i.location_name, i.user_notes, i.exif_data)) THEN
        RAISE EXCEPTION 'photo_place: somebody who belongs to none of the cars still reads a place in the table' USING ERRCODE = 'PF001';
      END IF;
      PERFORM set_config('role', 'none', true);
      -- The six readers that restate the rules of vehicle_images: each gives a photo's readings, not its place, for the photos the list gives. Checked against the rules above; in the same step as they change, so that a run that stops here leaves nothing half done.
      UPDATE public.private_row_policy_copies c
         SET recorded_hash = (SELECT h.policy_hash FROM public.private_row_policy_hash(c.relation, c.policy_filter) h), recorded_at = now(),
             note = c.note || ' Checked again for 20261231171500: the rule for whoever is signed in leaves out photos that name a place; this reader names none and follows vehicle_images_public.'
       WHERE c.relation = 'vehicle_images' AND c.active AND c.recorded_hash <> (SELECT h.policy_hash FROM public.private_row_policy_hash(c.relation, c.policy_filter) h);
      EXIT;
    EXCEPTION WHEN lock_not_available THEN
      IF v_try >= 10 THEN
        RAISE;
      END IF;
      PERFORM pg_sleep(1);
    END;
  END LOOP;
  PERFORM set_config('request.jwt.claims', '', true);
  RAISE NOTICE 'photo_place: % photos of % cars, the same for a visitor and a signed-in stranger; % ms before, % ms after', v_was_n, cardinality(v_cars), round(v_was_ms), round(v_now_ms);
END $rules$;

COMMENT ON VIEW public.vehicle_images_public IS
  'vehicle_images without the columns that name a place, a device or a note, for everybody: every photo a visitor may see, and with them the rows the caller may read in the table. Read it for photos of any car; read the table for one''s own photos with their place. It runs as its owner on purpose: photo_viewer has a visitor''s grants and rules and no others, so do not set security_invoker. A new column needs a grant to anon on vehicle_images; a new read rule on it, a look at viewer_text.may_read_more_photos. Carries vehicle_image_gallery_eligible.';

-- The function keeps its live text but for one line.
DO $near$
DECLARE
  c_fn constant regprocedure := 'public.find_vehicles_near_gps(double precision,double precision,integer,uuid)'::regprocedure;
  c_was constant text := $o$    AND (p_user_id IS NULL OR v.owner_id = p_user_id)
$o$;
  c_new constant text := $n$    AND (p_user_id IS NULL OR v.owner_id = p_user_id)
    AND public.vehicle_viewer_tied(v.id)  -- photo_place_v1: a place is for the people of the car
$n$;
  v_def text := pg_get_functiondef(c_fn);
BEGIN
  IF position('photo_place_v1' IN v_def) = 0 THEN
    IF (length(v_def) - length(replace(v_def, c_was, ''))) / length(c_was) <> 1 THEN
      RAISE EXCEPTION 'photo_place: % does not hold the line this file changes exactly once', c_fn;
    END IF;
    EXECUTE replace(v_def, c_was, c_new);
  END IF;
END $near$;

INSERT INTO public.private_row_probes (relation, subject_kind, subject_column, reader, row_key, sample_filter, sample_size, audiences, rank, owner_lane, note, active) VALUES
  ('vehicle_images', 'private_column', 'latitude', '', 'id',
   $q$x.longitude IS NOT NULL AND EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = x.vehicle_id AND v.is_public AND v.deleted_at IS NULL)$q$, 10, ARRAY['authenticated'], 87, 'photo-places',
   'where a photo was taken is read by whoever sent it and by the people of its car, not by whoever signs in', true)
ON CONFLICT (relation, subject_kind, subject_column, reader) DO UPDATE
  SET row_key = EXCLUDED.row_key, sample_filter = EXCLUDED.sample_filter, sample_size = EXCLUDED.sample_size, audiences = EXCLUDED.audiences, rank = EXCLUDED.rank, owner_lane = EXCLUDED.owner_lane,
      note = EXCLUDED.note, active = EXCLUDED.active;

-- A later version of the view written with security_invoker, or a rule or a grant put back, would change who finds which photo without a sound.
INSERT INTO public.done_checks (key, expectation, count_sql, stall_days, said_done_in) VALUES
  ('photo-place-rule-in-place', 'Where a photo was taken follows its sender and its car in the photo table, the public photo list and the search by point.',
   $q$SELECT count(*) FILTER (WHERE NOT coalesce(x.ok, false)) AS left_n, count(*) AS of_n FROM (
        SELECT (SELECT pg_get_userbyid(c.relowner) = 'photo_viewer' AND coalesce(c.reloptions::text, '') !~* 'security_invoker=(true|on|yes|1)' FROM pg_catalog.pg_class c WHERE c.oid = to_regclass('public.vehicle_images_public')) AS ok
        UNION ALL SELECT (SELECT NOT (r.rolbypassrls OR r.rolsuper OR r.rolcanlogin) AND pg_has_role(r.oid, 'anon', 'USAGE') AND NOT pg_has_role(r.oid, 'authenticated', 'MEMBER') FROM pg_catalog.pg_roles r WHERE r.rolname = 'photo_viewer')
        UNION ALL SELECT (SELECT p.polroles = ARRAY['anon'::regrole::oid] FROM pg_catalog.pg_policy p WHERE p.polrelid = to_regclass('public.vehicle_images') AND p.polname = 'Users can view images for public vehicles')
        UNION ALL SELECT (SELECT p.polroles = ARRAY['authenticated'::regrole::oid] AND pg_get_expr(p.polqual, p.polrelid) ~ 'photo_names_a_place' FROM pg_catalog.pg_policy p
                           WHERE p.polrelid = to_regclass('public.vehicle_images') AND p.polname = 'Users can view images for public vehicles, places left out')
        UNION ALL SELECT (SELECT count(*) = 2 FROM pg_catalog.pg_policy p WHERE p.polrelid = to_regclass('public.vehicle_images') AND p.polname IN ('vehicle_images_viewer_server_read', 'Own photos in the public photo list')
                             AND p.polroles = ARRAY[to_regrole('photo_viewer')::oid])
        UNION ALL SELECT NOT has_column_privilege('anon', 'public.vehicle_images', c, 'SELECT') FROM unnest(ARRAY['latitude', 'longitude', 'location_name', 'user_notes', 'exif_data']) c
        UNION ALL SELECT (SELECT position('photo_place_v1' IN p.prosrc) > 0 FROM pg_catalog.pg_proc p WHERE p.oid = to_regprocedure('public.find_vehicles_near_gps(double precision,double precision,integer,uuid)'))) x$q$,
   0, 'supabase/migrations/20261231171500_photo_place_follows_the_sender.sql')
ON CONFLICT (key) DO UPDATE SET expectation = EXCLUDED.expectation, count_sql = EXCLUDED.count_sql, stall_days = EXCLUDED.stall_days, said_done_in = EXCLUDED.said_done_in;

-- Contract: the photos a guest sees for a villa are chosen, ordered and kept by the fold (20261230104700). Run in a fresh database.
\set ON_ERROR_STOP on
DO $$
DECLARE r text;
BEGIN
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated', 'service_role'] LOOP
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I', r); END IF;
  END LOOP;
END
$$;
-- grants as on the server: new tables in public open to the app's roles, the island schema open to service_role only
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO anon, authenticated;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO service_role;
CREATE SCHEMA island;
GRANT USAGE ON SCHEMA island TO service_role;
CREATE TABLE island.villa (id uuid PRIMARY KEY, villa_key text UNIQUE, canonical_name text, area text, bedrooms int2, legacy_property_id uuid, superseded_by uuid);
CREATE TABLE island.host (code text PRIMARY KEY, name text, domain text, organization_id uuid);
CREATE TABLE public.properties (id uuid PRIMARY KEY, listing_host text, specs jsonb);
CREATE TABLE island.listing_villa (property_id uuid REFERENCES public.properties, villa_id uuid REFERENCES island.villa, superseded_by uuid);
CREATE TABLE public.property_images (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), property_id uuid REFERENCES public.properties, url text NOT NULL,
  category text, sort_order int, is_primary boolean, width int, height int);
ALTER TABLE public.properties ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.property_images ENABLE ROW LEVEL SECURITY;
CREATE VIEW public.v_villa WITH (security_invoker = true) AS SELECT p.id::text AS villa_key, NULL::text AS lead_image, NULL::int AS sleeps FROM public.properties p;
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

-- a gallery: each item is 'label|file|width|primary', in the agency's order
CREATE FUNCTION pg_temp.gallery(villa text, host text, items text[], called text DEFAULT NULL, superseded boolean DEFAULT false) RETURNS void LANGUAGE sql AS $$
  INSERT INTO island.villa VALUES (md5(villa)::uuid, villa, coalesce(called, 'Villa ' || villa), 'lurin', 3, NULL, NULL) ON CONFLICT DO NOTHING;
  INSERT INTO public.properties VALUES (md5(villa || host)::uuid, host, '{"sleeps": 6}') ON CONFLICT DO NOTHING;
  INSERT INTO island.listing_villa SELECT md5(villa || host)::uuid, md5(villa)::uuid, CASE WHEN superseded THEN gen_random_uuid() END
   WHERE NOT EXISTS (SELECT 1 FROM island.listing_villa WHERE property_id = md5(villa || host)::uuid);
  DELETE FROM public.property_images WHERE property_id = md5(villa || host)::uuid;
  INSERT INTO public.property_images (property_id, url, category, sort_order, is_primary, width, height)
  SELECT md5(villa || host)::uuid,
         CASE host WHEN 'edenrock' THEN 'https://www.edenrockvillarental.com/media/x1/' WHEN 'lebarth' THEN 'https://backend.lebarthvillas.com/uploads/'
                   WHEN 'sibarth' THEN 'https://cms.sibarth.com/api/villa_images/file/' WHEN 'wimco' THEN 'https://www.wimco.com/website/assets/'
                   ELSE 'https://a0.muscache.com/im/pictures/' END || split_part(t, '|', 2),
         nullif(split_part(t, '|', 1), ''), n, split_part(t, '|', 4) = 'p', nullif(split_part(t, '|', 3), '')::int, nullif(split_part(t, '|', 3), '')::int * 2 / 3
    FROM unnest(items) WITH ORDINALITY u(t, n);
$$;
INSERT INTO island.host VALUES ('edenrock', 'Eden Rock Villa Rental', 'edenrockvillarental.com', NULL), ('lebarth', 'Le Barth Villas', 'lebarthvillas.com', NULL),
  ('sibarth', 'Sibarth', 'sibarth.com', NULL), ('wimco', 'WIMCO', 'wimco.com', NULL), ('airbnb', 'Airbnb', 'airbnb.fr', NULL);
-- cover: one marked cover whose name says nothing, then a bathroom and a pool; 14 in all
SELECT pg_temp.gallery('cover', 'edenrock', ARRAY['|dsc_00000001.jpg||p', '|cover-bathroom-1.jpg||', '|cover-pool-by-night.jpg||', '|heated-pool-removebg-preview.png||', '|cover-floor-plan.jpg||',
  '|pet-policy-sheet.jpg||'] || ARRAY(SELECT '|cover-kitchen-' || n || '.jpg||' FROM generate_series(1, 12) n));
-- labels: many marked, so the first is no cover: the first one said to be outside leads, and the bathroom stays in its place
SELECT pg_temp.gallery('labels', 'lebarth', ARRAY['|aaaaaaaaaa_0123456789.jpg|1600|p', 'Bedroom 1|bbbbbbbbbb_0123456789.jpg|1600|p', 'Bathroom 2|cccccccccc_0123456789.jpg|1600|', 'Outdoor|dddddddddd_0123456789.jpg|1600|']);
-- twice: one picture stored twice under two suffixes
SELECT pg_temp.gallery('twice', 'lebarth', ARRAY['Outdoor|eeeeeeeeee_0123456789.jpg|1600|p', 'Outdoor|eeeeeeeeee_9876543210.jpg|1600|p', 'Kitchen|ffffffffff_0123456789.jpg|1600|p']);
-- wet: the agency opens on a bathroom that its label calls a bedroom, and nothing is said to be outside
SELECT pg_temp.gallery('wet', 'lebarth', ARRAY['Bedroom 1|suite_shower_1.jpg|1600|p', 'Kitchen|gggggggggg_1.jpg|900|p', 'Living Room|hhhhhhhhhh_1.jpg|700|p']);
SELECT pg_temp.gallery('onlywet', 'lebarth', ARRAY['Bathroom|iiiiiiiiii_1.jpg|1600|p']);
-- named: the villa's own name is not what a picture shows
SELECT pg_temp.gallery('named', 'edenrock', ARRAY['|hidden-garden-kitchen-1.jpg||p', '|hidden-garden-lounge-1.jpg||', '|hidden-garden-terrace-1.jpg||'], 'Hidden Garden');
-- advert: one picture on three villas' pages
SELECT pg_temp.gallery('advert' || n, 'edenrock', ARRAY['|breakfast-service.jpg||', '|advert' || n || '-garden-path.jpg||p']) FROM generate_series(1, 3) n;
SELECT pg_temp.gallery('sized', 'sibarth', ARRAY['|only_one_picture_1.JPG||p']), pg_temp.gallery('unsized', 'sibarth', ARRAY['|another_picture_1.jpg||p']),
       pg_temp.gallery('halfsized', 'sibarth', ARRAY['|a_third_picture_1.jpg|1600|p']);
UPDATE public.property_images SET height = NULL WHERE url LIKE '%/a_third_picture_1.jpg';
SELECT pg_temp.gallery('refused', 'wimco', ARRAY['|pool.webp|1600|p']), pg_temp.gallery('refused', 'airbnb', ARRAY['|pool.jpg|1600|p']);
SELECT pg_temp.gallery('gone', 'lebarth', ARRAY['Outdoor|jjjjjjjjjj_1.jpg|1600|p', 'Outdoor|kkkkkkkkkk_1.jpg|1600|']);
SELECT pg_temp.gallery('moved', 'lebarth', ARRAY['Outdoor|llllllllll_1.jpg|1600|p'], NULL, true);
SELECT pg_temp.gallery('both', 'edenrock', ARRAY(SELECT '|both-pool-' || n || 'a.jpg||' || CASE n WHEN 1 THEN 'p' ELSE '' END FROM generate_series(1, 14) n)),
       pg_temp.gallery('both', 'lebarth', ARRAY(SELECT 'Outdoor|both_picture_' || n || '.jpg|1600|' FROM generate_series(1, 12) n));

\ir ../migrations/20261211004000_island_unit_listing_current_villas.sql
REVOKE ALL ON public.v_unit_listing FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.v_unit_listing TO anon, authenticated;
\ir ../migrations/20261230023700_island_villa_photos_for_guests.sql
CREATE TABLE public.before_columns AS
  SELECT attname, atttypid, attnum FROM pg_attribute WHERE attrelid = 'public.v_unit_listing'::regclass AND attnum > 0;

\ir ../migrations/20261230104700_island_villa_photo_kept.sql

-- what the migration cannot know of invented pictures: one original's size, one address that no longer loads
INSERT INTO island.photo_address (address_md5, width, height, basis)
  VALUES (md5('https://cms.sibarth.com/api/villa_images/file/only_one_picture_1.JPG'), 5779, 3853, 'an invented original');
INSERT INTO island.photo_address (address_md5, left_out_at, basis) VALUES (md5('https://backend.lebarthvillas.com/uploads/jjjjjjjjjj_1.jpg'), now(), 'an invented address');
SELECT public.island_fold_villa_photos();

SET ROLE anon;
CREATE FUNCTION pg_temp.files(villa text) RETURNS text LANGUAGE sql AS
$$ SELECT string_agg(regexp_replace(regexp_replace(u, '^.*/', ''), '\?.*$', ''), ' ' ORDER BY n) FROM public.v_unit_listing l, unnest(l.photos) WITH ORDINALITY p(u, n) WHERE l.unit_id = villa $$;
DO $$
DECLARE r record;
BEGIN
  SELECT * INTO r FROM public.v_unit_listing WHERE unit_id = 'cover';
  ASSERT cardinality(r.photos) = 12 AND pg_temp.files('cover') LIKE 'dsc_00000001.jpg cover-bathroom-1.jpg cover-pool-by-night.jpg cover-kitchen-1.jpg %',
    'its one marked cover leads, the rest in the agency''s order, no icon, plan or policy: ' || pg_temp.files('cover');
  ASSERT (r.lead_image, r.photo_thumb, r.lead_image_source, r.guests) = ('https://www.edenrockvillarental.com/media/x1/dsc_00000001.jpg?width=1200&quality=75',
    'https://www.edenrockvillarental.com/media/x1/dsc_00000001.jpg?width=400&quality=70', 'edenrockvillarental.com', 6), 'the lead, its small copy, the site: ' || r::text;

  ASSERT pg_temp.files('labels') = 'large_dddddddddd_0123456789.jpg large_aaaaaaaaaa_0123456789.jpg large_bbbbbbbbbb_0123456789.jpg large_cccccccccc_0123456789.jpg',
    'the first picture said to be outside leads: ' || pg_temp.files('labels');
  ASSERT (SELECT photo_thumb = 'https://backend.lebarthvillas.com/uploads/small_dddddddddd_0123456789.jpg' AND lead_image_source = 'lebarthvillas.com'
            FROM public.v_unit_listing WHERE unit_id = 'labels'), 'the list row shows the same picture';
  ASSERT pg_temp.files('twice') = 'large_eeeeeeeeee_0123456789.jpg large_ffffffffff_0123456789.jpg', 'one picture once: ' || pg_temp.files('twice');
  ASSERT pg_temp.files('wet') = 'gggggggggg_1.jpg large_suite_shower_1.jpg', 'no bathroom first, a 900 px picture as it is, none under 750: ' || pg_temp.files('wet');
  ASSERT pg_temp.files('onlywet') = 'large_iiiiiiiiii_1.jpg', 'a bathroom when there is nothing else';
  ASSERT pg_temp.files('named') LIKE 'hidden-garden-terrace-1.jpg %', 'the villa''s own name says nothing: ' || pg_temp.files('named');
  ASSERT pg_temp.files('advert2') = 'advert2-garden-path.jpg', 'an advert on three villas'' pages is no photo of any: ' || pg_temp.files('advert2');

  SELECT * INTO r FROM public.v_unit_listing WHERE unit_id = 'sized';
  ASSERT (r.lead_image, r.photo_thumb, r.lead_image_source) = ('https://sibarth.com/assets/villa_images/only_one_picture_1-1600x1067.avif',
    'https://sibarth.com/assets/villa_images/only_one_picture_1-800x533.avif', 'sibarth.com'), 'the copy Sibarth shows its own visitors: ' || r::text;
  ASSERT (SELECT bool_and(photos IS NULL AND photo_thumb IS NULL AND lead_image IS NULL AND lead_image_source IS NULL) FROM public.v_unit_listing
           WHERE unit_id IN ('unsized', 'halfsized', 'refused', 'moved')), 'an unknown size, a refusing site, Airbnb and a superseded listing give nothing';
  ASSERT pg_temp.files('gone') = 'large_kkkkkkkkkk_1.jpg', 'an address that no longer loads is left out';
  ASSERT (SELECT lead_image_source = 'edenrockvillarental.com' AND cardinality(photos) = 12 FROM public.v_unit_listing WHERE unit_id = 'both'), 'the fuller of two full galleries at the start';
END $$;
RESET ROLE;

-- a second run finds nothing to write; a full gallery stays with its agency when another grows, and moves when it is no longer full
DO $$
DECLARE at timestamptz := (SELECT max(changed_at) FROM island.villa_photo); r jsonb;
BEGIN
  r := public.island_fold_villa_photos();
  ASSERT r ->> 'changed' = '0' AND r ->> 'removed' = '0' AND (SELECT max(changed_at) FROM island.villa_photo) = at, 'a second run writes nothing: ' || r::text;
  PERFORM pg_temp.gallery('both', 'lebarth', ARRAY(SELECT 'Outdoor|both_picture_' || n || '.jpg|1600|' FROM generate_series(1, 30) n));
  r := public.island_fold_villa_photos();
  ASSERT r ->> 'changed' = '0', 'a fuller gallery elsewhere does not move a villa that has a full one: ' || r::text;
  PERFORM pg_temp.gallery('both', 'edenrock', ARRAY['|both-pool-1a.jpg||p']);
  r := public.island_fold_villa_photos();
  ASSERT r ->> 'changed' = '1' AND (SELECT site = 'lebarthvillas.com' AND cardinality(photos) = 12 FROM island.villa_photo WHERE villa_id = md5('both')::uuid), 'now it moves: ' || r::text;
END $$;
-- a half-loaded photo table does not empty the app
DO $$
DECLARE n int := (SELECT count(*) FROM island.villa_photo); r jsonb;
BEGIN
  DELETE FROM public.property_images i USING public.properties p WHERE p.id = i.property_id AND p.listing_host = 'lebarth';
  BEGIN
    PERFORM public.island_fold_villa_photos();
    RAISE EXCEPTION 'it accepted the loss';
  EXCEPTION WHEN raise_exception THEN
    ASSERT SQLERRM LIKE '%nothing was changed%', SQLERRM;
  END;
  ASSERT (SELECT count(*) FROM island.villa_photo) = n, 'the kept photos stand';
  r := public.island_fold_villa_photos('{"accept_fewer": true}');
  ASSERT (r ->> 'removed')::int > 0 AND NOT EXISTS (SELECT 1 FROM island.villa_photo WHERE site = 'lebarthvillas.com'), 'told to, it follows: ' || r::text;
END $$;
-- constraints: Airbnb has no way in, and no gallery with a hole in it
DO $$ BEGIN
  INSERT INTO island.photo_size VALUES ('airbnb', '.', 0, 1200, '\&', 400, '\&'); RAISE EXCEPTION 'Airbnb got in';
EXCEPTION WHEN check_violation THEN NULL; END $$;
DO $$ BEGIN
  UPDATE island.villa_photo SET photos = photos || NULL::text; RAISE EXCEPTION 'an empty address got in';
EXCEPTION WHEN check_violation THEN NULL; END $$;

DO $$ BEGIN
  ASSERT NOT EXISTS ((SELECT attname, atttypid, attnum FROM public.before_columns)
                     EXCEPT (SELECT attname, atttypid, attnum FROM pg_attribute WHERE attrelid = 'public.v_unit_listing'::regclass)), 'a column installed apps read has moved';
  ASSERT NOT EXISTS (SELECT FROM pg_rewrite w JOIN pg_depend d ON d.classid = 'pg_rewrite'::regclass AND d.objid = w.oid AND d.refclassid = 'pg_class'::regclass
                      WHERE w.ev_class = 'public.v_unit_listing'::regclass AND (d.refobjid = 'public.property_images'::regclass
                         OR EXISTS (SELECT 1 FROM pg_class i WHERE i.oid = d.refobjid AND i.relkind = 'v' AND i.reloptions::text ~ 'security_invoker=(true|on|1)'))),
    'the view sorts photos itself again, or reads through a security_invoker view';
  ASSERT NOT EXISTS (SELECT FROM unnest('{anon,authenticated}'::text[]) r
                      WHERE has_table_privilege(r, 'public.v_unit_listing', 'INSERT, UPDATE, DELETE, TRUNCATE') OR NOT has_table_privilege(r, 'public.v_unit_listing', 'SELECT')
                         OR has_function_privilege(r, 'public.island_fold_villa_photos(jsonb)', 'EXECUTE')), 'guests read the view and run nothing';
  ASSERT NOT EXISTS (SELECT FROM unnest('{anon,authenticated,service_role}'::text[]) r, unnest('{photo_size,photo_word,photo_address,villa_photo}'::text[]) t
                      WHERE has_table_privilege(r, 'island.' || t, 'INSERT, UPDATE, DELETE, TRUNCATE') OR has_table_privilege(r, 'island.' || t, 'SELECT') <> (r = 'service_role')), 'the kept tables';
  ASSERT (SELECT count(*) FROM pg_class WHERE relnamespace = 'island'::regnamespace AND relname IN ('photo_size', 'photo_word', 'photo_address', 'villa_photo') AND relrowsecurity) = 4, 'row security';
  ASSERT (SELECT count(*) = 1 FROM cron.job j JOIN public.registered g USING (jobname) WHERE j.command LIKE '%island_fold_villa_photos()'
             AND to_regclass('public.v_unit_listing') IS NOT NULL AND g.defined_in LIKE 'supabase/migrations/%'), 'one job, registered';
END $$;
DO $$
DECLARE l bigint; o bigint;
BEGIN
  EXECUTE (SELECT count_sql FROM public.done_checks WHERE key = 'sbh-villas-show-a-photo') INTO l, o;
  ASSERT l > 0 AND o > l, format('what is left can be counted: %s of %s', l, o);
END $$;

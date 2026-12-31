-- Contract: photos read from an agency's stored page land once, in the page's order, and reach the guest (20261230114100). Run in a fresh database.
\set ON_ERROR_STOP on
DO $$
DECLARE r text;
BEGIN
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated', 'service_role'] LOOP
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I', r); END IF;
  END LOOP;
END
$$;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO anon, authenticated;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO service_role;
CREATE SCHEMA island;
GRANT USAGE ON SCHEMA island TO service_role;
CREATE TABLE island.villa (id uuid PRIMARY KEY, villa_key text UNIQUE, canonical_name text, area text, bedrooms int2, legacy_property_id uuid, superseded_by uuid);
CREATE TABLE island.host (code text PRIMARY KEY, name text, domain text, organization_id uuid);
CREATE TABLE public.properties (id uuid PRIMARY KEY, listing_host text, specs jsonb, source_url text);
CREATE TABLE island.listing_villa (property_id uuid REFERENCES public.properties, villa_id uuid REFERENCES island.villa, superseded_by uuid, confidence text);
CREATE TABLE public.property_images (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), property_id uuid REFERENCES public.properties, url text NOT NULL,
  category text, sort_order int, is_primary boolean, width int, height int);
CREATE VIEW public.v_villa WITH (security_invoker = true) AS SELECT p.id::text AS villa_key, NULL::text AS lead_image, NULL::int AS sleeps FROM public.properties p;
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigserial PRIMARY KEY, jobname text UNIQUE, schedule text, command text);
CREATE FUNCTION cron.schedule(n text, s text, c text) RETURNS bigint LANGUAGE sql AS $$ INSERT INTO cron.job (jobname, schedule, command) VALUES (n, s, c) RETURNING jobid $$;
CREATE FUNCTION cron.unschedule(i bigint) RETURNS boolean LANGUAGE sql AS $$ DELETE FROM cron.job WHERE jobid = i RETURNING true $$;
CREATE FUNCTION public.job_registry_register(p_jobname text, p_owner text, p_purpose text, p_max_runtime_ms integer, p_max_runs_per_hour integer,
  p_max_failure_rate numeric, p_failure_window interval, p_max_daily_db_share numeric, p_budget_basis text, p_actor text, p_failure_is_signal boolean DEFAULT false,
  p_min_runs_for_rate integer DEFAULT 3, p_defined_in text DEFAULT NULL) RETURNS void LANGUAGE sql AS 'SELECT';
CREATE TABLE public.done_checks (key text PRIMARY KEY, expectation text NOT NULL, count_sql text NOT NULL, said_done_in text NOT NULL, stall_days int NOT NULL DEFAULT 3);
CREATE TABLE island.calendar_read (property_id uuid, fetched_at timestamptz);

INSERT INTO island.host SELECT c, initcap(c), c || '.com', NULL FROM unnest('{edenrock,lebarth,sibarth,myvilla,marlavillas,elan,corcoran,bucketlistvilla,terredestbarth,wimco,airbnb}'::text[]) c;
UPDATE island.host SET domain = 'fr.marlavillas.com' WHERE code = 'marlavillas';
CREATE FUNCTION pg_temp.listing(villa text, host text, confidence text DEFAULT 'high') RETURNS void LANGUAGE sql AS $$
  INSERT INTO island.villa VALUES (md5(villa)::uuid, villa, 'Villa ' || villa, 'lurin', 3, NULL, NULL) ON CONFLICT DO NOTHING;
  INSERT INTO public.properties VALUES (md5(villa || host)::uuid, host, '{}', 'https://' || host || '.example/' || villa);
  INSERT INTO island.listing_villa VALUES (md5(villa || host)::uuid, md5(villa)::uuid, NULL, confidence);
$$;
-- full: a gallery of twelve from Eden Rock. bare: three agencies, one of them not surely this villa. old: one Sibarth picture, and one gone from its page.
-- rooms: twelve from Eden Rock, rooms only. harbor: two agencies with eleven and twelve. zen: one WordPress picture
SELECT pg_temp.listing('full', 'edenrock'), pg_temp.listing('full', 'myvilla'), pg_temp.listing('bare', 'myvilla'), pg_temp.listing('bare', 'bucketlistvilla'),
       pg_temp.listing('bare', 'elan', 'medium'), pg_temp.listing('old', 'sibarth'), pg_temp.listing('refused', 'wimco'), pg_temp.listing('refused', 'airbnb'),
       pg_temp.listing('rooms', 'edenrock'), pg_temp.listing('rooms', 'myvilla'), pg_temp.listing('harbor', 'lebarth'), pg_temp.listing('harbor', 'elan'), pg_temp.listing('zen', 'terredestbarth');
INSERT INTO public.property_images (property_id, url, sort_order, is_primary)
  SELECT md5('fulledenrock')::uuid, 'https://www.edenrockvillarental.com/media/x1/full-pool-' || n || 'a.jpg', n, n = 1 FROM generate_series(1, 12) n;
INSERT INTO public.property_images (property_id, url, sort_order, is_primary)
  SELECT md5('roomsedenrock')::uuid, 'https://www.edenrockvillarental.com/media/x2/' || CASE n WHEN 1 THEN 'living-room' ELSE 'bedroom' END || '-' || n || 'b.jpg', n, n = 1 FROM generate_series(1, 12) n;
INSERT INTO public.property_images (property_id, url, sort_order, is_primary, width, height) VALUES
  (md5('oldsibarth')::uuid, 'https://cms.sibarth.com/api/villa_images/file/old_picture_1.jpg', 0, true, NULL, NULL),
  (md5('oldsibarth')::uuid, 'https://cms.sibarth.com/api/villa_images/file/gone_picture_1.jpg', 1, false, 3000, 2000);

\ir ../migrations/20261211004000_island_unit_listing_current_villas.sql
REVOKE ALL ON public.v_unit_listing FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.v_unit_listing TO anon, authenticated;
\ir ../migrations/20261230023700_island_villa_photos_for_guests.sql
\ir ../migrations/20261230104700_island_villa_photo_kept.sql
\ir ../migrations/20261230114100_island_listing_photos_from_pages.sql

SET ROLE service_role;
DO $$
DECLARE r jsonb; w text;
BEGIN
  SELECT string_agg(x ->> 'host' || ' ' || split_part(x ->> 'url', '/', 4), ', ' ORDER BY x ->> 'host', x ->> 'url') INTO w
    FROM jsonb_array_elements(public.island_land_listing_photos() -> 'wanted') x;
  ASSERT w = 'bucketlistvilla bare, edenrock full, edenrock rooms, elan harbor, lebarth harbor, myvilla bare, sibarth old, terredestbarth zen',
    'wanted: the listing a villa shows, and sure listings of a villa that is not full; no refusing site, no Airbnb: ' || w;

  r := public.island_land_listing_photos(jsonb_build_object('listings', jsonb_build_array(
    jsonb_build_object('property_id', md5('baremyvilla')::uuid, 'photos', (SELECT jsonb_agg(jsonb_build_object('url',
      'https://cdn2.myvillainstbarth.com/77/villa-BARE-' || CASE n WHEN 1 THEN 'LIVING-AREA' WHEN 5 THEN 'POOL-&-TERRACE' ELSE 'BEDROOM' END || '_' || n || '.jpg') ORDER BY n) FROM generate_series(1, 12) n)),
    jsonb_build_object('property_id', md5('barebucketlistvilla')::uuid, 'photos', (SELECT jsonb_agg(jsonb_build_object('url',
      'https://www.booking.bucketlistvilla.com/vacation/fotos/2/ab/1' || n || '.jpg', 'width', 1920, 'height', 1080) ORDER BY n) FROM generate_series(1, 20) n)),
    jsonb_build_object('property_id', md5('oldsibarth')::uuid, 'photos', jsonb_build_array(
      jsonb_build_object('url', 'https://elsewhere.example/advert.jpg', 'label', 'Terrace'),
      jsonb_build_object('url', 'https://cms.sibarth.com/api/villa_images/file/new_picture_1.jpg', 'label', ' Terrace ', 'width', 3000, 'height', 2000),
      jsonb_build_object('url', 'https://cms.sibarth.com/api/villa_images/file/old_picture_1.jpg', 'label', 'Bedroom 1', 'width', 1200, 'height', 800),
      jsonb_build_object('url', 'https://cms.sibarth.com/api/villa_images/file/narrow_picture_1.jpg', 'label', 'Pool', 'width', 750, 'height', 500))),
    jsonb_build_object('property_id', md5('roomsmyvilla')::uuid, 'photos', (SELECT jsonb_agg(jsonb_build_object('url',
      'https://cdn2.myvillainstbarth.com/78/villa-ROOMS-' || CASE n WHEN 9 THEN 'POOL' ELSE 'BEDROOM' END || '_' || n || '.jpg') ORDER BY n) FROM generate_series(1, 10) n)),
    -- Le Barth marks two covers; its fourth picture is filed under Outdoor
    jsonb_build_object('property_id', md5('harborlebarth')::uuid, 'photos', (SELECT jsonb_agg(jsonb_build_object('url',
      'https://backend.lebarthvillas.com/uploads/h' || n || '_0a1b2c3d4' || (n % 10) || '.jpg', 'label', CASE n WHEN 1 THEN NULL WHEN 4 THEN 'Outdoor' ELSE 'Living Room' END,
      'width', 3000, 'height', 2000, 'cover', n <= 2) ORDER BY n) FROM generate_series(1, 11) n)),
    jsonb_build_object('property_id', md5('harborelan')::uuid, 'photos', (SELECT jsonb_agg(jsonb_build_object('url',
      'https://media.elanvillarental.com/static/villas/h/' || n || '/conversions/' || n || '-gallery_preview.webp') ORDER BY n) FROM generate_series(1, 12) n)),
    jsonb_build_object('property_id', md5('zenterredestbarth')::uuid, 'photos', jsonb_build_array(
      jsonb_build_object('url', 'https://terredestbarth.com/wp-content/uploads/2023/10/IMG_1-scaled.jpg', 'width', 2560, 'height', 1920))))));
  ASSERT r = '{"listings": 7, "photos_new": 68, "photos_placed": 1, "photos_left_page": 1, "photos_without_size": 1, "refused": []}', 'landed: ' || r::text;
END $$;
RESET ROLE;

DO $$
DECLARE before_ids text; p jsonb; r jsonb;
BEGIN
  ASSERT (SELECT (category, sort_order, is_primary, width, height) = ('Bedroom 1', 2, false, 1200, 800) FROM public.property_images WHERE url LIKE '%/old_picture_1.jpg'), 'a picture we held takes its place, label and size from the page';
  ASSERT (SELECT (category, sort_order, is_primary) = ('Terrace', 1, true) FROM public.property_images WHERE url LIKE '%/new_picture_1.jpg'), 'the page''s first picture is the cover';
  ASSERT (SELECT sort_order IS NULL AND NOT is_primary FROM public.property_images WHERE url LIKE '%/gone_picture_1.jpg'), 'a picture that left the page keeps its row without a place';
  ASSERT (SELECT string_agg(sort_order::text, ',' ORDER BY sort_order) = '1,2' FROM public.property_images WHERE property_id = md5('harborlebarth')::uuid AND is_primary), 'the agency''s own cover marks stay';
  -- landing the same page again changes nothing
  SELECT string_agg(id::text, ' ' ORDER BY id) INTO before_ids FROM public.property_images;
  SELECT jsonb_build_object('listings', jsonb_build_array(jsonb_build_object('property_id', property_id, 'photos', jsonb_agg(jsonb_build_object('url', url, 'width', width, 'height', height) ORDER BY sort_order)))) INTO p
    FROM public.property_images WHERE property_id = md5('barebucketlistvilla')::uuid GROUP BY property_id;
  r := public.island_land_listing_photos(p);
  ASSERT r = '{"listings": 1, "photos_new": 0, "photos_placed": 0, "photos_left_page": 0, "photos_without_size": 0, "refused": []}', 'the same page again: ' || r::text;
  ASSERT (SELECT string_agg(id::text, ' ' ORDER BY id) FROM public.property_images) = before_ids, 'no row was replaced';
  PERFORM public.island_fold_villa_photos();
END $$;

SET ROLE anon;
DO $$
DECLARE r record;
BEGIN
  SELECT * INTO r FROM public.v_unit_listing WHERE unit_id = 'bare';
  ASSERT r.lead_image = 'https://cdn2.myvillainstbarth.com/77/villa-BARE-POOL-&-TERRACE_5.jpg?class=hd' AND r.photo_thumb = 'https://cdn2.myvillainstbarth.com/77/villa-BARE-POOL-&-TERRACE_5.jpg?class=rentals'
     AND r.lead_image_source = 'myvilla.com' AND cardinality(r.photos) = 12, 'of two full galleries the agency that names its rooms, its terrace first: ' || r::text;
  SELECT * INTO r FROM public.v_unit_listing WHERE unit_id = 'old';
  ASSERT r.photos = ARRAY['https://sibarth.com/assets/villa_images/new_picture_1-1600x1067.avif', 'https://sibarth.com/assets/villa_images/old_picture_1-1600x1067.avif']
     AND r.photo_thumb = 'https://sibarth.com/assets/villa_images/new_picture_1-800x533.avif', 'the sizes come from the page, and one too narrow for its small copy is not shown: ' || r.photos::text;
  ASSERT (SELECT lead_image_source = 'edenrock.com' AND cardinality(photos) = 12 FROM public.v_unit_listing WHERE unit_id = 'full'), 'a full gallery stays';
  SELECT * INTO r FROM public.v_unit_listing WHERE unit_id = 'rooms';
  ASSERT r.lead_image_source = 'myvilla.com' AND r.lead_image LIKE '%villa-ROOMS-POOL_9.jpg?class=hd' AND cardinality(r.photos) = 10, 'a gallery that opens outside goes before the rooms shown now: ' || r::text;
  SELECT * INTO r FROM public.v_unit_listing WHERE unit_id = 'harbor';
  ASSERT r.lead_image_source = 'lebarth.com' AND r.lead_image LIKE '%/large_h4_0a1b2c3d44.jpg' AND cardinality(r.photos) = 11, 'twelve do not beat eleven; two covers are no single cover, so the picture filed outside opens: ' || r::text;
  SELECT * INTO r FROM public.v_unit_listing WHERE unit_id = 'zen';
  ASSERT r.photos = ARRAY['https://terredestbarth.com/wp-content/uploads/2023/10/IMG_1-1024x768.jpg'] AND r.photo_thumb = 'https://terredestbarth.com/wp-content/uploads/2023/10/IMG_1-300x225.jpg', 'WordPress names its copies without -scaled: ' || r::text;
  ASSERT (SELECT photos IS NULL FROM public.v_unit_listing WHERE unit_id = 'refused'), 'nothing from a site that refuses, nothing from Airbnb';
END $$;
RESET ROLE;

-- the page puts another outdoor picture first: harbor still opens on the one it shows, until that one leaves the page
DO $$
DECLARE p text := '{"listings": [{"property_id": "%s", "photos": [%s{"url": "https://backend.lebarthvillas.com/uploads/new_0a1b2c3d4f.jpg", "label": "Outdoor", "width": 3000, "height": 2000, "cover": true}, %s]}]}'; rest text; r jsonb;
BEGIN
  SELECT string_agg(jsonb_build_object('url', url, 'label', category, 'width', width, 'height', height, 'cover', false)::text, ', ' ORDER BY sort_order) INTO rest
    FROM public.property_images WHERE property_id = md5('harborlebarth')::uuid AND url NOT LIKE '%/h4\_%';
  r := public.island_land_listing_photos(format(p, md5('harborlebarth')::uuid, '', rest || ', {"url": "https://backend.lebarthvillas.com/uploads/h4_0a1b2c3d44.jpg", "label": "Outdoor", "width": 3000, "height": 2000, "cover": true}')::jsonb);
  PERFORM public.island_fold_villa_photos();
  ASSERT (SELECT photos[1] LIKE '%/large_h4_%' AND photo_thumb LIKE '%/small_h4_%' AND cardinality(photos) = 12 FROM island.villa_photo WHERE villa_id = md5('harbor')::uuid), 'a shuffled page changed the first photo';
  r := public.island_land_listing_photos(format(p, md5('harborlebarth')::uuid, '', rest)::jsonb);
  PERFORM public.island_fold_villa_photos();
  ASSERT (SELECT photos[1] LIKE '%/large_new_%' FROM island.villa_photo WHERE villa_id = md5('harbor')::uuid), 'a photo that left the page still opens the gallery';
END $$;

-- what may not land: each is named, and the good one beside them lands
DO $$
DECLARE r jsonb; one text := '{"property_id": "%s", "photos": [{"url": "%s"}]}';
BEGIN
  r := public.island_land_listing_photos(jsonb_build_object('listings', jsonb_build_array(
    format(one, md5('baremyvilla')::uuid, 'https://elsewhere.example/77/pool.jpg')::jsonb,
    format(one, md5('refusedairbnb')::uuid, 'https://a0.muscache.com/im/pictures/1.jpg')::jsonb,
    format(one, md5('nobody')::uuid, 'https://cdn2.myvillainstbarth.com/77/pool.jpg')::jsonb,
    jsonb_build_object('property_id', md5('barebucketlistvilla')::uuid, 'photos', '[]'::jsonb),
    format(one, md5('fullmyvilla')::uuid, 'https://cdn2.myvillainstbarth.com/78/villa-FULL-POOL_1.jpg')::jsonb)));
  ASSERT r ->> 'listings' = '1' AND r ->> 'photos_new' = '1' AND r ->> 'photos_left_page' = '0', 'only the good listing landed: ' || r::text;
  ASSERT (SELECT string_agg(e.o ->> 'why', ' | ' ORDER BY e.n) FROM jsonb_array_elements(r -> 'refused') WITH ORDINALITY e(o, n)) =
    'no size rule of myvilla covers https://elsewhere.example/77/pool.jpg | no size rule of airbnb covers https://a0.muscache.com/im/pictures/1.jpg | no listing '
    || md5('nobody')::uuid || ' | 0 photos, expected 1 to 60', 'another site''s picture, Airbnb, a listing we do not hold, an empty page: ' || (r ->> 'refused');
  ASSERT (SELECT count(*) = 12 FROM public.property_images WHERE property_id = md5('baremyvilla')::uuid AND sort_order IS NOT NULL), 'a refusal changes nothing';
END $$;
-- a listing that is not surely this villa never shows
INSERT INTO public.property_images (property_id, url, sort_order, is_primary)
  SELECT md5('bareelan')::uuid, 'https://media.elanvillarental.com/static/villas/x/' || n || '/conversions/a-gallery_preview.webp', n, n = 1 FROM generate_series(1, 24) n;
DELETE FROM public.property_images WHERE property_id IN (md5('baremyvilla')::uuid, md5('barebucketlistvilla')::uuid);
DO $$ BEGIN
  PERFORM public.island_fold_villa_photos('{"accept_fewer": true}');
  ASSERT NOT EXISTS (SELECT 1 FROM island.villa_photo WHERE villa_id = md5('bare')::uuid), 'a medium link showed a photo';
END $$;
DO $$
DECLARE l bigint; o bigint;
BEGIN
  ASSERT NOT EXISTS (SELECT FROM unnest('{anon,authenticated}'::text[]) r WHERE has_function_privilege(r, 'public.island_land_listing_photos(jsonb)', 'EXECUTE')
                        OR has_function_privilege(r, 'public.island_fold_villa_photos(jsonb)', 'EXECUTE')), 'guests run nothing';
  -- read this week: full (shown), bare (its photos were taken away above), refused (no rule for its sites), and bare's doubtful listing.
  -- old was last read a month ago: its listing is off the site and is not counted
  INSERT INTO island.calendar_read SELECT md5(k)::uuid, now() - interval '1 day' FROM unnest('{fulledenrock,baremyvilla,bareelan,refusedwimco}'::text[]) k;
  INSERT INTO island.calendar_read VALUES (md5('oldsibarth')::uuid, now() - interval '30 days');
  EXECUTE (SELECT count_sql FROM public.done_checks WHERE key = 'sbh-villas-show-a-photo') INTO l, o;
  ASSERT l = 1 AND o = 2, format('what is left: %s of %s', l, o);
  -- zen's only picture left out: nothing a job could mend, so it is not counted
  INSERT INTO island.calendar_read VALUES (md5('zenterredestbarth')::uuid, now());
  INSERT INTO island.photo_address (address_md5, left_out_at, basis) SELECT md5(url), now(), 'its copies weigh more than a phone should load' FROM public.property_images WHERE property_id = md5('zenterredestbarth')::uuid;
  PERFORM public.island_fold_villa_photos('{"accept_fewer": true}');
  EXECUTE (SELECT count_sql FROM public.done_checks WHERE key = 'sbh-villas-show-a-photo') INTO l, o;
  ASSERT NOT EXISTS (SELECT 1 FROM island.villa_photo WHERE villa_id = md5('zen')::uuid) AND l = 1 AND o = 2, format('what is left, one left out: %s of %s', l, o);
END $$;

-- 20261230213700: Bucket List's own 1,300 px copy replaces its originals, and the photos left out for the weight of those come back
SELECT pg_temp.listing('gate', 'bucketlistvilla');
INSERT INTO public.property_images (property_id, url, sort_order, is_primary, width, height)
  SELECT md5('gatebucketlistvilla')::uuid, 'https://www.booking.bucketlistvilla.com/vacation/fotos/2/cd/2' || n || '.jpg', n, n = 1, 1920, 1280 FROM generate_series(1, 10) n;
INSERT INTO island.photo_address (address_md5, left_out_at, basis)
  SELECT md5('https://www.booking.bucketlistvilla.com/vacation/fotos/2/cd/2' || n || '.jpg'), now(),
         CASE WHEN n = 4 THEN 'it no longer loads' ELSE 'its copies weigh more than a phone should load (600 kB large, 120 kB small), 2026-12-30' END FROM generate_series(1, 7) n;
SELECT public.island_fold_villa_photos('{"accept_fewer": true}');
DO $$ BEGIN
  ASSERT (SELECT photos = ARRAY(SELECT 'https://www.booking.bucketlistvilla.com/vacation/fotos/2/cd/2' || n || '.jpg' FROM generate_series(8, 10) n)
            FROM island.villa_photo WHERE villa_id = md5('gate')::uuid), 'before: the last three, as originals';
END $$;
\ir ../migrations/20261230213700_island_bucket_list_photo_copy.sql
SET ROLE anon;
DO $$
DECLARE r record;
BEGIN
  SELECT * INTO r FROM public.v_unit_listing WHERE unit_id = 'gate';
  ASSERT r.photos = ARRAY(SELECT 'https://www.booking.bucketlistvilla.com/vacation/fotos/2/cd/huge2' || n || '.jpg' FROM unnest('{1,2,3,5,6,7,8,9,10}'::int[]) n),
    'its cover opens the gallery, all in the 1,300 px copy, without the one that no longer loads: ' || r.photos::text;
  ASSERT r.lead_image = r.photos[1] AND r.photo_thumb = 'https://www.booking.bucketlistvilla.com/vacation/fotos/2/cd/big21.jpg', 'its small copy stays the 650 px one: ' || r.photo_thumb;
END $$;
RESET ROLE;
DO $$ BEGIN
  ASSERT (SELECT count(*) = 6 AND bool_and(width = 1920 AND height = 1280 AND basis LIKE 'shown again%') FROM island.photo_address
           WHERE left_out_at IS NULL AND address_md5 IN (SELECT md5(url) FROM public.property_images WHERE property_id = md5('gatebucketlistvilla')::uuid)), 'their rows stay and say what happened';
  ASSERT NOT EXISTS (SELECT 1 FROM island.villa_photo WHERE villa_id = md5('zen')::uuid), 'another agency''s photo that is too heavy came back';
END $$;

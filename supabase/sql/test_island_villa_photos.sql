-- Contract: a signed-out reader gets a villa's photos and how many it sleeps (20261230023700). Run in a fresh database.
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
CREATE TABLE island.villa (id uuid PRIMARY KEY, villa_key text, canonical_name text, area text, bedrooms int2, legacy_property_id uuid, superseded_by uuid);
CREATE TABLE island.listing_villa (property_id uuid, villa_id uuid, superseded_by uuid);
CREATE TABLE island.host (code text, name text, organization_id uuid);
CREATE TABLE public.properties (id uuid PRIMARY KEY, listing_host text, specs jsonb);
CREATE TABLE public.property_images (id uuid DEFAULT gen_random_uuid(), property_id uuid, url text, sort_order int, is_primary boolean, width int);
-- as on the server: nobody outside may read a villa's property row
ALTER TABLE public.properties ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON public.properties, public.property_images TO anon, authenticated;
CREATE VIEW public.v_villa WITH (security_invoker = true) AS
  SELECT p.id::text AS villa_key, (SELECT min(i.url) FROM public.property_images i WHERE i.property_id = p.id) AS lead_image,
         (p.specs ->> 'capacity')::int AS sleeps FROM public.properties p;
GRANT SELECT ON public.v_villa TO anon, authenticated;
\ir ../migrations/20261211004000_island_unit_listing_current_villas.sql
REVOKE ALL ON public.v_unit_listing FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.v_unit_listing TO anon, authenticated;

CREATE FUNCTION pg_temp.listing(villa text, host text, specs jsonb, photos int, width int DEFAULT 1600, superseded boolean DEFAULT false) RETURNS void LANGUAGE sql AS $$
  INSERT INTO island.villa VALUES (md5(villa)::uuid, villa, 'Villa ' || villa, 'grand-cul-de-sac', 4, md5(villa || host)::uuid, NULL) ON CONFLICT DO NOTHING;
  INSERT INTO public.properties VALUES (md5(villa || host)::uuid, host, specs);
  INSERT INTO island.listing_villa VALUES (md5(villa || host)::uuid, md5(villa)::uuid, CASE WHEN superseded THEN gen_random_uuid() END);
  INSERT INTO public.property_images (property_id, url, sort_order, is_primary, width)
  SELECT md5(villa || host)::uuid,
         CASE host WHEN 'edenrock' THEN 'https://www.edenrockvillarental.com/media/' || n || '/pool ' || n || '.jpg'
                   WHEN 'lebarth' THEN 'https://backend.lebarthvillas.com/uploads/pool_' || n || '_ab.jpg'
                   WHEN 'sibarth' THEN 'https://cms.sibarth.com/api/villa_images/file/' || n || '.jpg'
                   WHEN 'wimco' THEN 'https://www.wimco.com/website/assets/' || n || '.webp'
                   ELSE 'https://a0.muscache.com/im/pictures/' || n || '.jpg' END,
         n, n = 3, width FROM generate_series(1, photos) n;
$$;
INSERT INTO island.host VALUES ('edenrock', 'Eden Rock Villa Rental', md5('er')::uuid), ('lebarth', 'Le Barth Villas', NULL);
SELECT pg_temp.listing('a', 'edenrock', '{"sleeps": 8}', 14), pg_temp.listing('a', 'lebarth', '{"capacity": 10}', 5), pg_temp.listing('a', 'airbnb', '{"max_guests": 16}', 20);
SELECT pg_temp.listing('b', 'lebarth', '{"capacity": "8 guests"}', 4), pg_temp.listing('b', 'edenrock', '{}', 9, 1600, true);
SELECT pg_temp.listing('c', 'lebarth', '{"capacity": 6}', 4, 900), pg_temp.listing('c', 'sibarth', NULL, 9), pg_temp.listing('c', 'wimco', '{"capacity": 4}', 9);
SELECT pg_temp.listing('d', 'airbnb', '{"max_guests": 4}', 9);
INSERT INTO island.villa VALUES (md5('e')::uuid, 'e', 'No listing', NULL, NULL, NULL, NULL),
                                (md5('f')::uuid, 'f', 'A duplicate', 'lurin', 2, md5('alebarth')::uuid, md5('a')::uuid);

-- the fault: the owner sees a photo, a guest sees none
DO $$ BEGIN ASSERT (SELECT count(lead_image) FROM public.v_unit_listing) > 0, 'the owner saw no photo either'; END $$;
SET ROLE anon;
DO $$ BEGIN ASSERT (SELECT count(*) = 5 AND count(lead_image) = 0 AND count(guests) = 0 FROM public.v_unit_listing), 'the fault this repairs is gone from the fixture'; END $$;
RESET ROLE;
CREATE TABLE public.before_columns AS
  SELECT attname, atttypid, attnum FROM pg_attribute WHERE attrelid = 'public.v_unit_listing'::regclass AND attnum > 0;

\ir ../migrations/20261230023700_island_villa_photos_for_guests.sql

SET ROLE anon;
DO $$
DECLARE r record;
BEGIN
  ASSERT (SELECT string_agg(unit_id, '' ORDER BY unit_id) FROM public.v_unit_listing) = 'abcde', 'a villa per row, no duplicates';

  SELECT * INTO r FROM public.v_unit_listing WHERE unit_id = 'a';
  ASSERT cardinality(r.photos) = 12 AND r.photos[1] = 'https://www.edenrockvillarental.com/media/3/pool 3.jpg?width=1200&quality=75'
     AND r.photos[2] LIKE '%/media/1/%' AND r.photos[12] LIKE '%/media/12/%', 'twelve from the fullest listing, the agency''s first picture first: ' || r.photos::text;
  ASSERT NOT EXISTS (SELECT FROM unnest(r.photos) u WHERE u NOT LIKE 'https://www.edenrockvillarental.com/%'), 'one credit covers them all';
  ASSERT (r.lead_image, r.photo_thumb, r.lead_image_source, r.guests) =
         (r.photos[1], 'https://www.edenrockvillarental.com/media/3/pool 3.jpg?width=400&quality=70', 'edenrockvillarental.com', 10), 'the lead, its small copy, the site, and who it sleeps';
  ASSERT r.listed_by = '{airbnb,"Eden Rock Villa Rental","Le Barth Villas"}' AND r.listed_by_hosts = '{airbnb,edenrock,lebarth}'
     AND r.listed_by_org_ids = ARRAY[md5('er')::uuid], 'the agencies: ' || r.listed_by::text;

  SELECT * INTO r FROM public.v_unit_listing WHERE unit_id = 'b';
  ASSERT r.photos[1] = 'https://backend.lebarthvillas.com/uploads/large_pool_3_ab.jpg' AND cardinality(r.photos) = 4
     AND r.photo_thumb = 'https://backend.lebarthvillas.com/uploads/small_pool_3_ab.jpg' AND r.lead_image_source = 'lebarthvillas.com', 'a superseded listing gives nothing';
  ASSERT r.guests IS NULL, 'words are not a number';

  ASSERT (SELECT photos IS NULL AND lead_image IS NULL AND photo_thumb IS NULL AND lead_image_source IS NULL AND guests = 6
            FROM public.v_unit_listing WHERE unit_id = 'c'), 'no phone-sized copy, no picture';
  ASSERT (SELECT photos IS NULL AND guests IS NULL AND listed_by = '{airbnb}' FROM public.v_unit_listing WHERE unit_id = 'd'), 'nothing from Airbnb but its name';
  ASSERT (SELECT photos IS NULL AND listed_by IS NULL FROM public.v_unit_listing WHERE unit_id = 'e'), 'a villa without a listing';
END $$;
RESET ROLE;
DO $$ BEGIN
  ASSERT NOT EXISTS (SELECT attname, atttypid, attnum FROM public.before_columns
                     EXCEPT SELECT attname, atttypid, attnum FROM pg_attribute WHERE attrelid = 'public.v_unit_listing'::regclass), 'a column installed apps read has moved';
  ASSERT NOT EXISTS (SELECT FROM unnest('{anon,authenticated}'::text[]) r
                      WHERE has_table_privilege(r, 'public.v_unit_listing', 'INSERT, UPDATE, DELETE, TRUNCATE')
                         OR NOT has_table_privilege(r, 'public.v_unit_listing', 'SELECT')), 'grants';
END $$;
-- the rule behind it: a view that runs as its owner reads nothing through a security_invoker view
DO $$ BEGIN
  ASSERT NOT EXISTS (
    SELECT FROM pg_rewrite w JOIN pg_depend d ON d.classid = 'pg_rewrite'::regclass AND d.objid = w.oid AND d.refclassid = 'pg_class'::regclass
      JOIN pg_class i ON i.oid = d.refobjid AND i.relkind = 'v' AND i.reloptions::text ~ 'security_invoker=(true|on|1)'
     WHERE w.ev_class = 'public.v_unit_listing'::regclass), 'it reads through a security_invoker view again';
END $$;

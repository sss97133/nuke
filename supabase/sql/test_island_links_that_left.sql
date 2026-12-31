-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_island_links_that_left -f this-file.sql
-- Contract for 20270101003000_island_links_that_left.sql and 20270101003500_island_hotel_name_follows.sql: a link that left its place is emptied or follows it, the row keeps what it
-- was, why and when; a renamed place has its name in both columns; a row somebody changed since stays as it is; the undo gives every row
-- back what it held.
\set ON_ERROR_STOP on
SET client_min_messages = notice;
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.organizations') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
END $$;
CREATE TABLE public.organizations(id uuid PRIMARY KEY, name text, business_name text, website text, metadata jsonb, updated_at timestamptz DEFAULT '2026-07-04');
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF condition IS NOT TRUE THEN RAISE EXCEPTION 'not ok: %', label; END IF; RAISE NOTICE 'ok: %', label; END $$;
INSERT INTO public.organizations(id, business_name, website, metadata) VALUES
  ('ad796691-fbc8-478a-b25a-b7177acd5803', 'TAKEN OVER', 'https://lisolettastbarth.com', '{"instagram": "kept"}'),
  ('bfd4e989-4598-4d75-a593-14dd21d617cd', 'CHANGED SINCE', 'https://its-new-page.test', '{}'),
  ('f32d272d-7887-4eb8-b0f8-f4ee33e02450', 'MOVED', 'http://www.tropicalhotel-stbarth.com/', NULL),
  ('f8bcccc7-d452-40f4-b4aa-dc5b5c210704', 'HAD NONE', NULL, '{}'),
  ('9177d233-cd26-4e89-a416-f4ee88306aac', 'ROSEWOOD LE GUANAHANI ST. BARTH', 'https://www.rosewoodhotels.com', '{}'),
  ('566b9be3-f707-43ab-a85c-224e851a1061', 'ITS RESTAURANT', 'http://www.hotelbaiedesanges.fr', NULL),
  ('00000000-0000-4000-8000-000000000001', 'NOT NAMED', 'https://www.rosewoodhotels.com', '{}');
UPDATE public.organizations SET name = business_name;
CREATE TABLE public.before AS TABLE public.organizations;
CREATE FUNCTION pg_temp.o(n text) RETURNS public.organizations LANGUAGE sql AS $$ SELECT o FROM public.organizations o WHERE business_name = n $$;

\ir ../migrations/20270101003000_island_links_that_left.sql

SELECT pg_temp.ok('a taken-over address is emptied and the row keeps it', (o).website IS NULL AND (o).metadata -> 'website_gone' ->> 'was' = 'https://lisolettastbarth.com'
  AND (o).metadata -> 'website_gone' ->> 'why' ~ 'gambling' AND (o).metadata -> 'website_gone' ->> 'seen' = '2026-12-31' AND (o).metadata ->> 'instagram' = 'kept') FROM pg_temp.o('TAKEN OVER') o;
SELECT pg_temp.ok('a moved place is followed, also on a row without metadata', (o).website = 'https://www.tropical-saintbarth.com/'
  AND (o).metadata -> 'website_moved' ->> 'was' = 'http://www.tropicalhotel-stbarth.com/' AND NOT (o).metadata ? 'website_gone') FROM pg_temp.o('MOVED') o;
SELECT pg_temp.ok('a missing link is added', (o).website = 'https://lebarthelemyhotel.com/en' AND NOT (o).metadata -> 'website_moved' ? 'was') FROM pg_temp.o('HAD NONE') o;
SELECT pg_temp.ok('the hotel has its name and its page', (o).website = 'https://airelles.com/en/destination/saint-barthelemy'
  AND (o).metadata -> 'name_changed' ->> 'was' = 'ROSEWOOD LE GUANAHANI ST. BARTH') FROM pg_temp.o('AIRELLES LE GUANAHANI ST. BARTH') o;
SELECT pg_temp.ok('a row changed since and a row not named stay as they were', count(*) = 2)
  FROM public.organizations o JOIN public.before b USING (id) WHERE o IS NOT DISTINCT FROM b AND o.business_name IN ('CHANGED SINCE', 'NOT NAMED');

\ir ../migrations/20270101003000_island_links_that_left.sql
SELECT pg_temp.ok('a second run changes nothing', (o).metadata -> 'website_gone' ->> 'was' = 'https://lisolettastbarth.com') FROM pg_temp.o('TAKEN OVER') o;

\ir ../migrations/20270101003500_island_hotel_name_follows.sql
\ir ../migrations/20270101003500_island_hotel_name_follows.sql
SELECT pg_temp.ok('the name the guide prints follows', (o).name = 'AIRELLES LE GUANAHANI ST. BARTH') FROM pg_temp.o('AIRELLES LE GUANAHANI ST. BARTH') o;
SELECT pg_temp.ok('no other name moves', count(*) = 6) FROM public.organizations o JOIN public.before b USING (id) WHERE o.name = b.name AND o.business_name = b.business_name;
SELECT pg_temp.ok('the restaurant has the hotel''s address', (o).website = 'https://www.hotel-baie-des-anges.com/'
  AND (o).metadata -> 'website_moved' ->> 'was' = 'http://www.hotelbaiedesanges.fr') FROM pg_temp.o('ITS RESTAURANT') o;

\ir ../rollbacks/20270101003500_island_hotel_name_follows_down.sql
\ir ../rollbacks/20270101003000_island_links_that_left_down.sql
SELECT pg_temp.ok('the undo gives every row back what it held', count(*) = 7) FROM public.organizations o JOIN public.before b USING (id)
 WHERE (o.name, o.business_name, o.website, coalesce(o.metadata, '{}')) IS NOT DISTINCT FROM (b.name, b.business_name, b.website, coalesce(b.metadata, '{}'));
\echo PASS island_links_that_left

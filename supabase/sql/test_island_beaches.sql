-- Contract: beaches as rows of v_island_place (20261225100200). Run in a fresh database.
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
-- columns public.v_island_place reads, and the four places its first migration names
CREATE TABLE public.organizations (id uuid PRIMARY KEY, business_name text, phone text, address text, city text, website text,
  latitude numeric, longitude numeric, metadata jsonb NOT NULL DEFAULT '{}', created_at timestamptz NOT NULL DEFAULT '2026-07-04');
CREATE TABLE public.concierge_supply_stbarth (org_id uuid, name text, city text, subcategory text, website text, instagram text, lead_image text);
INSERT INTO public.organizations (id, business_name, phone, address, city, latitude, longitude) VALUES
  ('eaade889-c81f-4113-a83d-df79c867ed71', 'HOTEL', '05 90 27 01 01', 'Baie de St Jean', 'St Jean', 17.9, -62.83),
  ('851e1948-3298-437c-b06d-de84b617ff86', 'BAR ONE', NULL, NULL, 'Gustavia', NULL, NULL),
  ('89795e31-947c-4221-8345-539d34e29cf8', 'BAR TWO', NULL, NULL, 'Gustavia', NULL, NULL),
  ('0358df78-bfd9-4f9e-9475-c795a484c89e', 'OLD NAME', NULL, 'Flamands', 'Flamands', 17.9, -62.85);

\ir ../migrations/20261224235317_island_place_directory.sql
\ir ../migrations/20261225100100_island_place_contacts.sql
-- the view as text, without the spacing and the alias numbers (r_1) Postgres prints differently inside a union
CREATE FUNCTION public.view_text() RETURNS text LANGUAGE sql AS
  $$ SELECT regexp_replace(regexp_replace(pg_get_viewdef('public.v_island_place'::regclass), '_1\M', '', 'g'), '[\s;]+', ' ', 'g') $$;
CREATE TABLE public.before_view AS SELECT *, public.view_text() AS def FROM public.v_island_place;
\ir ../migrations/20261225100200_island_beaches.sql

BEGIN;
DO $$
BEGIN
  ASSERT (SELECT array_agg(attname::text || ' ' || atttypid::regtype ORDER BY attnum) FROM pg_attribute
           WHERE attrelid = 'public.v_island_place'::regclass AND attnum > 0)
         = (SELECT array_agg(attname::text || ' ' || atttypid::regtype ORDER BY attnum) FROM pg_attribute
             WHERE attrelid = 'public.before_view'::regclass AND attnum > 0 AND attname <> 'def'), 'a column moved, changed type or lost its name';
  -- every other place is read exactly as before: the old view, then one more branch
  ASSERT (SELECT bool_and(starts_with(public.view_text(), def || 'UNION ALL ')) FROM public.before_view), 'another place changed';

  ASSERT (SELECT count(*) FROM public.v_island_place WHERE kind = 'beach') = 15, 'beaches';
  -- the app keys a page by place_id and takes a venue's events by org_id: a beach has its own key and no organisation
  ASSERT NOT EXISTS (SELECT FROM public.v_island_place WHERE kind = 'beach'
     AND (label <> 'Beach' OR place_id !~ '^beach:[a-z-]+$' OR name = '' OR area = ''
          OR num_nonnulls(org_id, website, instagram, image, phone, address, contact_read_on) > 0)), 'a beach carries something it has not';
  ASSERT (SELECT count(DISTINCT place_id) = count(*) AND count(DISTINCT name) = count(*) FROM public.v_island_place), 'two rows share a key or a name';

  -- on the island, each somewhere else; Colombier alone has no free position
  ASSERT (SELECT array_agg(name) FROM public.v_island_place WHERE kind = 'beach' AND (lat IS NULL OR lon IS NULL)) = '{Colombier Beach}', 'a beach lost its position';
  ASSERT (SELECT bool_and(lat BETWEEN 17.87 AND 17.93 AND lon BETWEEN -62.88 AND -62.78) AND count(DISTINCT (lat, lon)) = 14
            FROM public.v_island_place WHERE kind = 'beach' AND lat IS NOT NULL), 'a position off the island or used twice';
  -- where the sea is dangerous the line says so
  ASSERT (SELECT about FROM public.v_island_place WHERE place_id = 'beach:toiny') ~ 'against swimming', 'Toiny without its warning';

  -- a point needs its item, and only from a source that asks for no credit on screen
  BEGIN
    INSERT INTO island.beach VALUES ('a', 'A', 'Lorient', 17.9, -62.8, 'https://www.openstreetmap.org/node/1', NULL, 'https://beach.test', '2026-12-25');
    RAISE EXCEPTION 'a point that needs a credit landed';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
  BEGIN
    INSERT INTO island.beach VALUES ('b', 'B', 'Lorient', 17.9, -62.8, NULL, NULL, 'https://beach.test', '2026-12-25');
    RAISE EXCEPTION 'a point without a source landed';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
  ASSERT NOT has_table_privilege('anon', 'island.beach', 'SELECT') AND NOT has_table_privilege('anon', 'public.v_island_place', 'INSERT, UPDATE, DELETE'), 'anon';
END $$;
SET LOCAL ROLE anon;
DO $$ BEGIN ASSERT (SELECT count(*) FROM public.v_island_place WHERE kind = 'beach') = 15, 'anon reads no beach'; END $$;
ROLLBACK;

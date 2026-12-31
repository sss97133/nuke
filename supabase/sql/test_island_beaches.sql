-- Contract: the island's public beaches in v_island_beach (20261225100200). Run in a fresh database, as a superuser.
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
-- as on Supabase: these roles get everything on a new view, and a view they could write through is refused
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated, service_role;
\ir ../migrations/20261014214500_view_write_guard.sql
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
CREATE TABLE public.before_view AS SELECT pg_get_viewdef('public.v_island_place'::regclass) AS def, (SELECT count(*) FROM public.v_island_place) AS n;
\ir ../migrations/20261225100200_island_beaches.sql

BEGIN;
DO $$
BEGIN
  -- the build on phones today lists every row of v_island_place, with a Request button and without the line: no beach there
  ASSERT (SELECT pg_get_viewdef('public.v_island_place'::regclass) = def FROM public.before_view), 'v_island_place changed';
  ASSERT (SELECT count(*) = max(b.n) AND NOT bool_or(kind = 'beach') FROM public.v_island_place, public.before_view b), 'a beach among the places';

  -- the file lands whole or not at all: stopped before its last line, a phone may not read the view
  ASSERT (SELECT count(DISTINCT xmin::text) = 1 FROM pg_class WHERE oid IN ('island.beach'::regclass, 'public.v_island_beach'::regclass)), 'the migration is not one transaction';

  -- one decoder reads both views; about comes to v_island_place with 20261225100100, which this file doesn't need
  ASSERT (SELECT array_agg(attname::text ORDER BY attnum) FROM pg_attribute WHERE attrelid = 'public.v_island_beach'::regclass AND attnum > 0)
         = '{place_id,kind,label,name,area,lat,lon,about}', 'columns';
  ASSERT NOT EXISTS (SELECT attname, atttypid FROM pg_attribute WHERE attrelid = 'public.v_island_beach'::regclass AND attnum > 0
                     EXCEPT (SELECT attname, atttypid FROM pg_attribute WHERE attrelid = 'public.v_island_place'::regclass
                             UNION SELECT 'about', 'text'::regtype)), 'a column v_island_place reads otherwise';

  ASSERT (SELECT count(*) = 15 AND count(DISTINCT place_id) = 15 AND count(DISTINCT name) = 15 FROM public.v_island_beach), 'beaches';
  ASSERT NOT EXISTS (SELECT FROM public.v_island_beach
     WHERE kind <> 'beach' OR label <> 'Beach' OR place_id !~ '^beach:[a-z-]+$' OR name = '' OR area = ''), 'a beach without its key, kind, name or area';

  -- on the island, each somewhere else; Colombier alone has no free position
  ASSERT (SELECT array_agg(name) FROM public.v_island_beach WHERE lat IS NULL OR lon IS NULL) = '{Colombier Beach}', 'a beach lost its position';
  ASSERT (SELECT bool_and(lat BETWEEN 17.87 AND 17.93 AND lon BETWEEN -62.88 AND -62.78) AND count(DISTINCT (lat, lon)) = 14
            FROM public.v_island_beach WHERE lat IS NOT NULL), 'a position off the island or used twice';
  -- where the sea is dangerous the line says so
  ASSERT (SELECT about FROM public.v_island_beach WHERE place_id = 'beach:toiny') ~ 'against swimming', 'Toiny without its warning';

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

  ASSERT NOT EXISTS (SELECT FROM unnest('{anon,authenticated,service_role}'::text[]) r
                      WHERE has_table_privilege(r, 'public.v_island_beach', 'INSERT, UPDATE, DELETE, TRUNCATE')), 'the view can be written';
  ASSERT NOT has_table_privilege('anon', 'island.beach', 'SELECT') AND NOT has_table_privilege('authenticated', 'island.beach', 'SELECT'), 'the table is open';
END $$;
SET LOCAL ROLE anon;
DO $$ BEGIN ASSERT (SELECT count(*) FROM public.v_island_beach) = 15, 'anon reads no beach'; END $$;
ROLLBACK;

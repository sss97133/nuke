-- Empty disposable PG17 only: scripts/ci/run-db-contracts.sh test_island_shops_on_map.sql
-- Proves 20261230172500_island_shops_on_map.sql: four shops stand on the map where their own page puts them, and no other place moves; a shop
-- known only by its road is not shown; a shelf goes to the place that already lists its shop, which keeps its one pin and any shelf of its
-- own; a shelf without a shop on the island stays off the map; every finding has its page, its day and its words; a phone reads none of it.
-- And 20261230214210_island_shelf_sold.sql: the list says whether a shelf is a shop there, is sold inside a house, or is sold elsewhere.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.concierge_products') IS NOT NULL THEN RAISE EXCEPTION 'Requires an empty disposable PG17 database'; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
-- Production's own defaults: a new table, view or function is open to everyone until its migration closes it.
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated, service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO anon, authenticated, service_role;
CREATE FUNCTION public.ok(what text, passed boolean) RETURNS text LANGUAGE plpgsql AS
$$ BEGIN IF passed IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %', what; END IF; RETURN 'ok: ' || what; END $$;

-- The tables as they are live, and stand-ins for pg_cron and the job registry.
CREATE SCHEMA island;
GRANT USAGE ON SCHEMA island TO service_role;
CREATE TABLE public.organizations (id uuid PRIMARY KEY, business_name text NOT NULL, phone text, address text, city text, website text, source_url text,
  latitude numeric, longitude numeric, metadata jsonb NOT NULL DEFAULT '{}', created_at timestamptz NOT NULL DEFAULT '2026-07-04');
CREATE TABLE public.concierge_supply_stbarth (org_id uuid, name text, city text, subcategory text, website text, instagram text, lead_image text);
CREATE TABLE public.concierge_products (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), org_id uuid NOT NULL REFERENCES public.organizations, name text NOT NULL, description text,
  kind text NOT NULL DEFAULT 'retail_item', price numeric, currency text NOT NULL DEFAULT 'EUR', source text NOT NULL DEFAULT 'hand',
  method text NOT NULL DEFAULT 'web_scrape', observed_at timestamptz NOT NULL DEFAULT '2026-07-21', provenance jsonb NOT NULL DEFAULT '{}',
  media jsonb NOT NULL DEFAULT '[]', structured_data jsonb NOT NULL DEFAULT '{}', access_tier text NOT NULL DEFAULT 'public', status text NOT NULL DEFAULT 'live',
  is_superseded boolean NOT NULL DEFAULT false, created_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE public.concierge_partner_connections (id uuid PRIMARY KEY, read_whole_at timestamptz);
CREATE TABLE public.job_assay_readings (
  jobname text PRIMARY KEY, reading jsonb, assayed_at timestamptz, elapsed_ms integer, attempted_at timestamptz, attempt_error text,
  refresh_every interval NOT NULL, fresh_for interval NOT NULL);
CREATE TABLE public.done_checks (
  key text PRIMARY KEY CHECK (key ~ '^[a-z0-9]+(-[a-z0-9]+){1,8}$'), expectation text NOT NULL CHECK (length(btrim(expectation)) BETWEEN 12 AND 200),
  count_sql text NOT NULL CHECK (count_sql ~* '^\s*(select|with)\s' AND position(';' in count_sql) = 0),
  said_done_in text NOT NULL, stall_days integer NOT NULL DEFAULT 3 CHECK (stall_days BETWEEN 0 AND 30));
ALTER TABLE public.organizations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.concierge_products ENABLE ROW LEVEL SECURITY;
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigserial PRIMARY KEY, jobname text UNIQUE, schedule text, command text);
CREATE FUNCTION cron.schedule(n text, s text, c text) RETURNS bigint LANGUAGE sql AS
$$ INSERT INTO cron.job (jobname, schedule, command) VALUES (n, s, c) RETURNING jobid $$;
CREATE FUNCTION cron.unschedule(i bigint) RETURNS boolean LANGUAGE sql AS $$ DELETE FROM cron.job WHERE jobid = i RETURNING true $$;
CREATE FUNCTION public.job_registry_register(p_jobname text, p_owner text, p_purpose text, p_max_runtime_ms integer,
  p_max_runs_per_hour integer, p_max_failure_rate numeric, p_failure_window interval, p_max_daily_db_share numeric,
  p_budget_basis text, p_actor text, p_failure_is_signal boolean DEFAULT false, p_min_runs_for_rate integer DEFAULT 3,
  p_defined_in text DEFAULT NULL) RETURNS void LANGUAGE sql AS $$ SELECT $$;

-- The records as they are live, by their own ids, with a wrong point where the page's or the house's own must win.
INSERT INTO public.organizations (id, business_name, address, city, website, latitude, longitude, metadata) VALUES
  ('eaade889-c81f-4113-a83d-df79c867ed71', 'EDEN ROCK - ST BARTHS', 'Baie de St Jean, St Jean', 'St. Jean', 'https://www.edenrockhotel.com', 17.9032914, -62.8360517, '{}'),
  ('851e1948-3298-437c-b06d-de84b617ff86', 'Sand Bar', NULL, 'St Jean', NULL, NULL, NULL, '{}'),
  ('89795e31-947c-4221-8345-539d34e29cf8', 'Remy Bar', NULL, 'St Jean', NULL, NULL, NULL, '{}'),
  ('0358df78-bfd9-4f9e-9475-c795a484c89e', 'CHEVAL BLANC SAINT BARTHELEMY', NULL, 'Flamands', NULL, NULL, NULL, '{}'),
  ('76a39484-4fec-4640-90be-ace6719a6f8b', 'Cour Vendôme', NULL, 'Gustavia', NULL, 17.898874, -62.850147, '{"trust": "T1"}'),
  ('f39d6996-a6b0-4c9d-80b8-e74b641fcc1c', 'James Perse St Barth', '11 Rue Samuel Fahlberg, Gustavia', 'Gustavia', 'https://www.jamesperse.com', 17.5, -62.5, '{}'),
  ('bbbc799e-557c-4171-8820-f7f5682bc0d8', 'Orlebar Brown', NULL, 'Gustavia', NULL, 17.5, -62.5, '{}'),
  ('3e5f3e3d-08b8-4e0d-9f56-ab026886a085', 'Jacques Zolty St Barth', NULL, 'Gustavia', 'https://jacqueszoltystbarth.com', 17.5, -62.5, '{}'),
  ('385e4f63-a729-40cd-b7f2-8823186d64ce', 'Eden Being', NULL, NULL, NULL, NULL, NULL, '{}'),
  ('8e57c2ec-28d8-479a-b770-1e71a9ffe99b', 'Fergus McCaffrey St Barth', NULL, NULL, NULL, NULL, NULL, '{}'),
  ('6e3a09fb-7a79-4cb8-a253-72af439ae2d4', 'CREED', '12, rue de la République, Gustavia', 'Gustavia', NULL, 17.8977364, -62.849682, '{}'),
  ('afc4e9c1-9627-4cf1-b834-ebf5828072a8', 'The House of Creed', NULL, NULL, 'https://www.creedboutique.com', NULL, NULL, '{}'),
  ('ffe8a308-e573-4d08-b710-497d1643d833', 'L''ISOLA', '33, rue Roi Oscar II, Gustavia', 'Gustavia', 'https://lisolastbarth.com', 17.8963693, -62.8477496, '{}'),
  ('96c78b4d-babc-4716-a5bf-d8ab43dfb410', 'LISOLA', '33, rue Roi Oscar II, Gustavia', 'Gustavia', 'https://lisolastbarth.com', 17.8963693, -62.8477496, '{}'),
  ('72580e44-116b-47f8-8702-c10add4633f9', 'Fisch', NULL, NULL, 'https://fischswim.com', NULL, NULL, '{}'),
  ('f3e0d3db-ddb8-4784-9f99-7397dd782b78', 'Monday Swimwear', NULL, NULL, 'https://mondayswimwear.com', NULL, NULL, '{}'),
  ('20ca80f7-6d18-493d-895f-838fd1b2cb2f', 'Dr. Barbara Sturm', NULL, NULL, NULL, NULL, NULL, '{}'),
  ('5a35c630-7583-40a7-ac04-b87cf5e03905', 'Eric Bompard', NULL, NULL, NULL, NULL, NULL, '{}'),
  ('1bdde72a-d67a-4078-8ae9-c90fafcff546', 'Agnona', NULL, NULL, NULL, NULL, NULL, '{}'),
  ('f2870fd1-add6-4ccb-a4ae-f31a12aa91b5', 'Fleur du Mal', NULL, NULL, NULL, NULL, NULL, '{}'),
  ('945fd070-eca6-48f1-878e-84029e1fe8d3', 'Assouline', NULL, NULL, NULL, NULL, NULL, '{}'),
  ('0f94aa73-8cb7-46c2-8f5b-16dc62031175', 'Pierre Cardin', NULL, NULL, NULL, NULL, NULL, '{}'),
  ('5e7949a7-b439-47a1-bf51-aa57a103b785', 'AGUA BENDITA SAINT BARTH', 'Le Carré d&#039;Or, Gustavia', 'Gustavia', NULL, 17.8957043, -62.8508372, '{"geocode": {"precision": "city_fallback"}}'),
  -- the older rule: a shelf finds its place by website and name, but not where two places share the website
  ('00000000-0000-4000-8000-000000000001', 'GUERITE', NULL, 'Gustavia', 'https://guerite.test', 17.9, -62.85, '{}'),
  ('00000000-0000-4000-8000-000000000002', 'GUERITE BEACH', NULL, 'Gustavia', 'https://www.guerite.test/beach', NULL, NULL, '{}'),
  ('00000000-0000-4000-8000-000000000003', 'TWIN BAR', NULL, 'Gustavia', 'https://twin.test', 17.9, -62.85, '{}'),
  ('00000000-0000-4000-8000-000000000004', 'TWIN TABLE', NULL, 'Gustavia', 'https://twin.test', 17.9, -62.85, '{}'),
  ('00000000-0000-4000-8000-000000000005', 'TWIN BAR BY THE SEA', NULL, 'Gustavia', 'https://twin.test', NULL, NULL, '{}');
INSERT INTO public.concierge_supply_stbarth (org_id, name, city, subcategory, website)
SELECT o.id, o.business_name, o.city, v.sort, o.website
  FROM (VALUES ('CREED', 'parfumeries-et-cosmetiques'), ('L''ISOLA', 'restaurants'), ('LISOLA', 'restaurants'), ('AGUA BENDITA SAINT BARTH', 'maillots-de-bain-vetements-de-plage'),
    ('GUERITE', 'restaurants'), ('TWIN BAR', 'bars-lounges'), ('TWIN TABLE', 'restaurants'), ('CHEVAL BLANC SAINT BARTHELEMY', 'hotels')) v(called, sort) JOIN public.organizations o ON o.business_name = v.called;
INSERT INTO public.concierge_products (org_id, name, kind)
SELECT o.id, 'Piece ' || n, CASE WHEN o.business_name ~ '(ISOLA|GUERITE|TWIN)' THEN 'dish' ELSE 'retail_item' END
  FROM public.organizations o, generate_series(1, 3) n
 WHERE o.business_name NOT IN ('CREED', 'GUERITE', 'TWIN BAR', 'TWIN TABLE', 'Cour Vendôme', 'Sand Bar', 'Remy Bar', 'CHEVAL BLANC SAINT BARTHELEMY');

-- The map and the shelf list as they are live, from the migrations that last wrote them.
\ir ../migrations/20261014214500_view_write_guard.sql
\ir ../migrations/20261224235317_island_place_directory.sql
\ir ../migrations/20261225100100_island_place_contacts.sql
\ir ../migrations/20261230053000_island_shelf.sql
\set piece `sed -n '/^CREATE OR REPLACE VIEW public.concierge_shelf_piece/,/;$/p' supabase/migrations/20261230093700_concierge_partner_feed_land.sql`
:piece
REVOKE ALL ON public.concierge_shelf_piece FROM PUBLIC, anon, authenticated;
\set counted `sed -n '/^CREATE OR REPLACE VIEW public.v_island_shelf/,/;$/p' supabase/migrations/20261230063000_concierge_one_reading_per_menu.sql`
:counted
\set shops `grep -oE "^  \\('[0-9a-f-]{36}'" supabase/migrations/20261230151800_island_shelf_kept.sql | tr -d " ('" | sort -u | paste -sd, -`
INSERT INTO public.organizations (id, business_name) SELECT s::uuid, 'chosen' FROM unnest(string_to_array(:'shops', ',')) s ON CONFLICT DO NOTHING;
\ir ../migrations/20261230151800_island_shelf_kept.sql
CREATE TABLE public.pins_before AS SELECT * FROM public.v_island_place;
CREATE TABLE public.shelves_before AS SELECT * FROM public.v_island_shelf;
\ir ../migrations/20261230172500_island_shops_on_map.sql
RESET lock_timeout; RESET statement_timeout;

-- What a phone gets of a place, by the name on its pin; and where it finds a shelf.
CREATE TABLE public.shelf_name AS SELECT id, business_name FROM public.organizations;
CREATE FUNCTION public.pin(called text) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(concat_ws(' | ', p.kind, p.label, p.area, p.lat, p.lon, coalesce(p.address, '-')), ' AND ') FROM public.v_island_place p WHERE p.name = called $$;
CREATE FUNCTION public.shelf_at(called text) RETURNS text LANGUAGE sql AS $$
  SELECT coalesce((SELECT p.name FROM public.v_island_place p WHERE p.org_id = s.org_id), s.org_id::text, '-') FROM public.v_island_shelf s
   WHERE s.shelf_org_id = (SELECT o.id FROM public.shelf_name o WHERE o.business_name = called) $$;
SET ROLE anon;
SELECT ok('James Perse stands at the point of its own store list', pin('James Perse') = 'shop | Fashion | Gustavia | 17.89592998 | -62.84803698 | 11 Rue Samuel Fahlberg, Gustavia');
SELECT ok('a shop in the court stands at the court, with the court''s address', pin('Orlebar Brown') = 'shop | Fashion | Gustavia | 17.898874 | -62.850147 | Cour Vendôme, rue de la République, Gustavia'
          AND pin('Jacques Zolty') = pin('Orlebar Brown'));
SELECT ok('the hotel''s shop stands at the hotel', pin('Eden Rock Boutique') = 'shop | Fashion | Saint Jean | 17.9032914 | -62.8360517 | Baie de St Jean, St Jean');
SELECT ok('a shop known only by its road is not shown', pin('Fergus McCaffrey') IS NULL AND shelf_at('Fergus McCaffrey St Barth') = '-');
SELECT ok('each of the four is where its shelf is found', (SELECT bool_and(shelf_at(v.shelf) = v.place) FROM (VALUES ('James Perse St Barth', 'James Perse'), ('Orlebar Brown', 'Orlebar Brown'),
          ('Jacques Zolty St Barth', 'Jacques Zolty'), ('Eden Being', 'Eden Rock Boutique')) v(shelf, place)));
SELECT ok('Creed keeps one pin, and its house''s shelf is found there', pin('CREED') = 'shop | Perfume & beauty | Gustavia | 17.8977364 | -62.849682 | 12, rue de la République, Gustavia' AND shelf_at('The House of Creed') = 'CREED');
SELECT ok('L''Isola keeps one pin and its own menu', pin('L''ISOLA') NOT LIKE '% AND %' AND pin('LISOLA') IS NULL AND shelf_at('L''ISOLA') = 'L''ISOLA' AND shelf_at('LISOLA') = '-');
RESET ROLE;
SELECT ok('no place moved, changed or left, and four came', NOT EXISTS (SELECT * FROM public.pins_before EXCEPT SELECT * FROM public.v_island_place)
          AND (SELECT array_agg(n.name ORDER BY n.name) = '{Eden Rock Boutique,Jacques Zolty,James Perse,Orlebar Brown}' FROM (SELECT * FROM public.v_island_place EXCEPT SELECT * FROM public.pins_before) n));
SELECT ok('five shelves found their place, and nothing else in the list changed', (SELECT count(*) FROM public.shelves_before) > 15 AND shelf_at('GUERITE BEACH') = 'GUERITE' AND shelf_at('TWIN BAR BY THE SEA') = '-'
          AND (SELECT count(*) = 5 AND bool_and(b.org_id IS NULL AND (to_jsonb(b) - 'org_id') = (to_jsonb(a) - 'org_id')) FROM public.v_island_shelf a JOIN public.shelves_before b USING (shelf_org_id) WHERE a IS DISTINCT FROM b)
          AND (SELECT count(*) FROM public.v_island_shelf) = (SELECT count(*) FROM public.shelves_before));
SELECT ok('a shelf whose shop is not on the island, or not known to be, has no pin and no place', NOT EXISTS (SELECT 1 FROM island.shelf_place k JOIN public.v_island_place p ON p.org_id = k.shelf_org_id)
          AND NOT EXISTS (SELECT 1 FROM island.shelf_place k JOIN public.v_island_shelf s USING (shelf_org_id) WHERE k.found <> 'listed' AND s.org_id IS NOT NULL));
SELECT ok('every shop asked about has a place or a finding, each with its page, its day and its words',
          (SELECT count(*) = 5 AND bool_and(m.source_url ~ '^https://' AND m.read_on = '2026-12-30' AND length(m.basis) > 30) FROM island.place_member m WHERE m.read_on IS NOT NULL)
          AND (SELECT count(*) = 11 AND bool_and(k.source_url ~ '^https://' AND k.read_on = '2026-12-30' AND length(k.basis) > 30) FROM island.shelf_place k)
          AND NOT EXISTS (SELECT 1 FROM public.v_island_shelf s WHERE s.offers = 'shop' AND s.org_id IS NULL AND s.shelf_org_id <> '8e57c2ec-28d8-479a-b770-1e71a9ffe99b'
                             AND NOT EXISTS (SELECT 1 FROM island.shelf_place k WHERE k.shelf_org_id = s.shelf_org_id)));
SELECT count_sql AS counts FROM public.done_checks WHERE key = 'island-shops-on-the-map-or-explained' \gset
SELECT ok('the shops left are counted: one without a point, one where the pages disagree', left_n = 2 AND of_n = 16) FROM (:counts) q;
SELECT ok('the job''s check passes on the new list', reading ->> 'status' = 'passed') FROM public.job_assay_readings WHERE jobname = 'island-shelf-board';

-- A place that has a shelf of its own shows that one; when its own menu goes, the other reading of it stands in. Goods that are only sold
-- inside a house are never its shelf, even when it has none.
INSERT INTO public.concierge_products (org_id, name) VALUES ('6e3a09fb-7a79-4cb8-a253-72af439ae2d4', 'Read in the shop');
UPDATE public.concierge_products p SET media = (SELECT jsonb_agg(jsonb_build_object('url', s.on_piece)) FROM island.shelf_photo s WHERE s.org_id = p.org_id) WHERE p.org_id = '385e4f63-a729-40cd-b7f2-8823186d64ce';
UPDATE public.concierge_products SET status = 'retired' WHERE org_id IN ('ffe8a308-e573-4d08-b710-497d1643d833', 'eaade889-c81f-4113-a83d-df79c867ed71');
SELECT public.island_shelf_board_keep() ->> 'status' AS status \gset
SELECT ok('a shelf of the place''s own comes first, and the other one stands in when it goes', :'status' = 'passed' AND shelf_at('CREED') = 'CREED' AND shelf_at('The House of Creed') = '-'
          AND shelf_at('L''ISOLA') IS NULL AND shelf_at('LISOLA') = 'L''ISOLA');
SELECT ok('the hotel shop''s window keeps to pieces made for the hotel or the island', cardinality(photos) = 4 AND photos[1] LIKE '%/DSC_7469.jpg?%' AND photos::text !~ 'CYPRIUM')
  FROM public.v_island_shelf WHERE shelf_org_id = '385e4f63-a729-40cd-b7f2-8823186d64ce';
SELECT ok('goods sold inside a house are not its shelf', shelf_at('EDEN ROCK - ST BARTHS') IS NULL AND shelf_at('Dr. Barbara Sturm') = '-');

-- Where a shelf is sold, as a phone reads it. The hotel has no shelf of its own here, and Sturm's is still not passed off as one: it says inside.
CREATE TABLE public.shelves_mapped AS SELECT * FROM public.v_island_shelf;
\ir ../migrations/20261230214210_island_shelf_sold.sql
RESET lock_timeout; RESET statement_timeout;
CREATE FUNCTION public.sold_at(VARIADIC called text[]) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(DISTINCT coalesce(s.sold, 'not known') || ' ' || shelf_at(o.business_name), ', ') FROM public.shelf_name o JOIN public.v_island_shelf s ON s.shelf_org_id = o.id WHERE o.business_name = ANY (called) $$;
SET ROLE anon;
SELECT ok('a shelf with a place of its own is a shop, by whatever way it was found there, and so is a restaurant''s', sold_at('James Perse St Barth') = 'shop James Perse' AND sold_at('Eden Being') = 'shop Eden Rock Boutique'
          AND sold_at('LISOLA') = 'shop L''ISOLA' AND sold_at('GUERITE BEACH') = 'shop GUERITE' AND sold_at('CREED') = 'shop CREED');
SELECT ok('what is sold inside a house says so and names the house', sold_at('Fisch', 'Monday Swimwear') = 'inside Eden Rock Boutique'
          AND sold_at('Dr. Barbara Sturm') = 'inside ' || (SELECT p.name FROM public.v_island_place p WHERE p.org_id = 'eaade889-c81f-4113-a83d-df79c867ed71'));
SELECT ok('a brand whose own page names no shop on the island is sold elsewhere, and keeps its row', sold_at('Eric Bompard', 'Agnona', 'Fleur du Mal', 'Assouline', 'Pierre Cardin') = 'elsewhere -'
          AND (SELECT count(*) = 5 FROM public.v_island_shelf WHERE sold = 'elsewhere'));
SELECT ok('what nobody knows yet is not called anything', sold_at('AGUA BENDITA SAINT BARTH', 'Fergus McCaffrey St Barth', 'TWIN BAR BY THE SEA') = 'not known -');
RESET ROLE;
SELECT ok('no row came, left or changed otherwise, and sold is the last column', (SELECT count(*) FROM public.v_island_shelf) = (SELECT count(*) FROM public.shelves_mapped)
          AND NOT EXISTS (SELECT 1 FROM public.v_island_shelf a FULL JOIN public.shelves_mapped b USING (shelf_org_id) WHERE to_jsonb(a) - 'sold' - CASE a.sold WHEN 'inside' THEN 'org_id' ELSE '' END
              IS DISTINCT FROM to_jsonb(b) - CASE a.sold WHEN 'inside' THEN 'org_id' ELSE '' END)
          AND (SELECT column_name = 'sold' FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'v_island_shelf' ORDER BY ordinal_position DESC LIMIT 1)
          AND (SELECT reading ->> 'status' = 'passed' FROM public.job_assay_readings WHERE jobname = 'island-shelf-board'));
-- Fisch opens a shop in the court. Then the hotel's shop closes.
INSERT INTO island.place_member (org_id, subcategory, display_name, at_org_id, source_url, read_on, basis)
VALUES ('72580e44-116b-47f8-8702-c10add4633f9', 'vetements-et-accessoires', 'Fisch', '76a39484-4fec-4640-90be-ace6719a6f8b', 'https://page.test', '2026-12-31', 'A shop of its own.');
SELECT public.island_shelf_board_keep() ->> 'status' AS status \gset
SELECT ok('a place of its own comes before what was found', :'status' = 'passed' AND sold_at('Fisch') = 'shop Fisch' AND sold_at('Monday Swimwear') = 'inside Eden Rock Boutique');
DELETE FROM island.place_member WHERE org_id = '385e4f63-a729-40cd-b7f2-8823186d64ce';
SELECT public.island_shelf_board_keep() ->> 'status' AS status \gset
SELECT ok('a house that is no longer listed is no place to send a guest', :'status' = 'passed' AND sold_at('Monday Swimwear', 'Eden Being') = 'not known -');

-- What the tables refuse.
CREATE FUNCTION public.refused(stmt text, why text) RETURNS boolean LANGUAGE plpgsql AS
$$ BEGIN EXECUTE stmt; RETURN false; EXCEPTION WHEN OTHERS THEN RETURN SQLSTATE = why; END $$;
CREATE FUNCTION public.finding(found text, place text, page text DEFAULT 'https://page.test', basis text DEFAULT 'What the page says.') RETURNS text LANGUAGE sql AS $$
  SELECT format('INSERT INTO island.shelf_place VALUES (%L, %L, %L, %L, %L, %L)', '00000000-0000-4000-8000-000000000005', found, place, page, '2026-12-30', basis) $$;
SELECT ok('a finding names a house when there is one and none when there is none, never itself, and one record per place',
          refused(finding('listed', NULL), '23514') AND refused(finding('inside', NULL), '23514') AND refused(finding('none', '00000000-0000-4000-8000-000000000003'), '23514')
          AND refused(finding('inside', '00000000-0000-4000-8000-000000000005'), '23514') AND refused(finding('closed', NULL), '23514')
          AND refused(finding('listed', '6e3a09fb-7a79-4cb8-a253-72af439ae2d4'), '23505'));
SELECT ok('nothing lands without its page, its day or its words', refused(finding('none', NULL, 'a friend said'), '23514') AND refused(finding('none', NULL, 'https://page.test', ' '), '23514')
          AND refused('UPDATE public.island_shelf_board SET sold = ''somewhere''', '23514') AND refused('UPDATE island.shelf_place SET read_on = NULL', '23502') AND refused('UPDATE island.place_member SET basis = NULL WHERE read_on IS NOT NULL', '23514'));
SET ROLE anon;
SELECT ok('a phone reads the map, and neither the findings nor the count behind it', (SELECT count(*) FROM public.v_island_place) > 8 AND refused('SELECT count(*) FROM island.shelf_place', '42501')
          AND refused('SELECT count(*) FROM island.place_member', '42501') AND refused('SELECT count(*) FROM public.island_shelf_count', '42501'));
RESET ROLE;
SELECT ok('each is closed by its own grants, not by what lies behind it', NOT has_table_privilege('anon', 'island.shelf_place', 'SELECT') AND NOT has_table_privilege('authenticated', 'island.shelf_place', 'SELECT')
          AND NOT has_table_privilege('service_role', 'island.shelf_place', 'INSERT') AND (SELECT relrowsecurity FROM pg_class WHERE oid = 'island.shelf_place'::regclass)
          AND NOT has_table_privilege('anon', 'public.island_shelf_count', 'SELECT') AND NOT has_table_privilege('authenticated', 'public.island_shelf_count', 'SELECT')
          AND (SELECT coalesce(reloptions, '{}') @> '{security_invoker=true}' FROM pg_class WHERE oid = 'public.island_shelf_count'::regclass));
SELECT ok('the court keeps what its record held, with the source of its address', metadata ->> 'trust' = 'T1' AND metadata #>> '{address_provenance,evidence}' ~ '^https://' AND metadata #>> '{address_provenance,value}' = address)
  FROM public.organizations WHERE id = '76a39484-4fec-4640-90be-ace6719a6f8b';

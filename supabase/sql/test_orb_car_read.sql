-- What the orb says over a car. Run on an empty database: psql -v ON_ERROR_STOP=1 -f this. The readers it stands on are stood in for.
-- ALLOW_RAW_TESTIMONY_WRITE: the tables below are stand-ins this file makes itself in an empty local database; CREATE TABLE fails on a real one.
DO $$ BEGIN
  IF to_regrole('anon') IS NULL THEN CREATE ROLE anon; END IF; IF to_regrole('authenticated') IS NULL THEN CREATE ROLE authenticated; END IF; IF to_regrole('service_role') IS NULL THEN CREATE ROLE service_role; END IF;
END $$;
CREATE SCHEMA auth; GRANT USAGE ON SCHEMA auth TO anon, authenticated;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('request.me', true), '')::uuid $$;
CREATE TABLE vehicles (id uuid PRIMARY KEY, year int, make text, model text, is_public boolean, deleted_at timestamptz, merged_into_vehicle_id uuid REFERENCES vehicles (id), owner uuid);
CREATE FUNCTION vehicle_user_has_access(a uuid, b uuid) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT EXISTS (SELECT 1 FROM vehicles WHERE id = a AND owner = b) $$;
CREATE TABLE vehicle_events (vehicle_id uuid REFERENCES vehicles (id), event_type text, event_status text, current_price numeric, final_price numeric, sold_at timestamptz, ended_at timestamptz, duplicate_of_event_id uuid, source_url text, source_platform text);
CREATE TABLE classified_asks_live (vehicle_id uuid PRIMARY KEY REFERENCES vehicles (id), current_price numeric, card jsonb, source_platform text, live_until timestamptz);
CREATE TABLE marketplace_listings (id uuid, vehicle_id uuid REFERENCES vehicles (id), removed_at timestamptz, last_seen_at timestamptz);
CREATE FUNCTION live_finish_estimates(a uuid[]) RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT jsonb_build_object('rows', jsonb_build_array(jsonb_build_array(a[1], 20000, 15000, 25000))) $$;
CREATE FUNCTION listing_read(a uuid, b integer) RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT '{"facts":[{"key":"doc.title","says":"The ad says a clean title.","quote":"clean title"}],"not_said":["rust","whether it runs"]}'::jsonb $$;
INSERT INTO vehicles SELECT ('00000000-0000-4000-8000-00000000000' || n)::uuid, 1969, 'Porsche', '911', n <> 4, NULL, NULL, CASE WHEN n = 4 THEN '99999999-9999-4999-8999-999999999999'::uuid END FROM generate_series(1, 6) n;
INSERT INTO classified_asks_live VALUES
  ('00000000-0000-4000-8000-000000000001', 1500, '{"url":"https://x.test/1","position":{"asked":{"n":69,"p50":2000,"at_or_below":21},"sold":{"n":18,"p25":6394,"p75":38138,"year_from":2007,"year_to":2011}}}', 'craigslist', now() + interval '1 day'),
  ('00000000-0000-4000-8000-000000000002', 900, '{"url":"javascript:alert(1)","position":null}', 'craigslist', now() + interval '1 day'),
  ('00000000-0000-4000-8000-000000000004', 900, '{"url":"https://x.test/4"}', 'craigslist', now() + interval '1 day');
INSERT INTO marketplace_listings VALUES (gen_random_uuid(), '00000000-0000-4000-8000-000000000001', NULL, now()), (gen_random_uuid(), '00000000-0000-4000-8000-000000000005', NULL, now());
INSERT INTO vehicle_events VALUES ('00000000-0000-4000-8000-000000000003', 'auction', 'active', 2500, NULL, NULL, now() + interval '1 day', NULL, 'https://x.test/3', 'bat'),
  ('00000000-0000-4000-8000-000000000003', 'auction', 'sold', NULL, 9000, '2020-01-02', '2020-01-02', NULL, 'https://x.test/old', 'bat'), ('00000000-0000-4000-8000-000000000005', 'auction', 'sold', NULL, 9000, '2020-01-02', '2020-01-02', NULL, 'https://x.test/5', 'bat');
\ir ../migrations/20270101220138_orb_car_read.sql
\ir ../migrations/20270101223246_orb_car_read_words.sql
DO $$
DECLARE r jsonb; car text := '00000000-0000-4000-8000-00000000000';
BEGIN
  SET LOCAL ROLE anon;
  r := orb_car_read((car || 1)::uuid);
  ASSERT r #>> '{says,0,says}' = 'Asking $1,500. 21 of 69 like it ask this much or less; the middle ask is $2,000.', r::text;
  ASSERT r #>> '{says,1,says}' = '18 sold, model years 2007 to 2011: half went between $6,394 and $38,138.', r::text;
  ASSERT r #>> '{says,2,says}' = 'The ad says a clean title.' AND r #>> '{says,3,says}' = 'The ad doesn''t mention rust or whether it runs.', r::text;
  ASSERT r ->> 'ask_seller' LIKE 'Hi, is the 1969 Porsche 911 still available? Your ad doesn''t mention rust or whether it runs.%VIN plate%' AND r ->> 'url' = 'https://x.test/1';
  RESET ROLE; UPDATE classified_asks_live SET card = jsonb_set(card, '{position,sold,year_from}', '2011') WHERE vehicle_id = (car || 1)::uuid; SET LOCAL ROLE anon;
  ASSERT orb_car_read((car || 1)::uuid) #>> '{says,1,says}' = '18 sold, model year 2011: half went between $6,394 and $38,138.';
  r := orb_car_read((car || 2)::uuid); ASSERT r #>> '{says,0,says}' = 'Asking $900.' AND jsonb_array_length(r -> 'says') = 1 AND r -> 'url' = 'null', 'no place is no claim, and only a web address is an address: ' || r::text;
  r := orb_car_read((car || 3)::uuid); ASSERT r #>> '{says,0,says}' = 'Bid is at $2,500. Estimated to end between $15,000 and $25,000.' AND r ->> 'url' = 'https://x.test/3' AND r ->> 'ask_seller' LIKE 'Hi, a question about the 1969 Porsche 911. %', r::text;
  ASSERT orb_car_read((car || 4)::uuid) IS NULL, 'a private car is not there';
  r := orb_car_read((car || 5)::uuid); ASSERT r #>> '{says,0,says}' = 'Sold for $9,000 on January 2, 2020.' AND jsonb_array_length(r -> 'says') = 1 AND r -> 'ask_seller' = 'null', 'a sold car has no seller to ask: ' || r::text;
  r := orb_car_read((car || 6)::uuid); ASSERT r ->> 'name' = '1969 Porsche 911' AND r -> 'says' = '[]' AND r -> 'ask_seller' = 'null', r::text;
  PERFORM set_config('request.me', '99999999-9999-4999-8999-999999999999', true); SET LOCAL ROLE authenticated;
  ASSERT orb_car_read((car || 4)::uuid) ->> 'name' IS NOT NULL, 'its own person sees it';
  RAISE NOTICE 'orb car read: all held';
END $$;

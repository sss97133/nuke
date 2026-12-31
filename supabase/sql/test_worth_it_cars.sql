-- Contract for worth_it_cars (20261220204500). Synthetic values on a disposable database only.
\set ON_ERROR_STOP on
DO $$ BEGIN
 IF current_database() NOT LIKE 'dm_refinement_%' THEN RAISE EXCEPTION 'disposable database required'; END IF;
END $$;
CREATE ROLE anon;
CREATE ROLE authenticated;
CREATE ROLE service_role;
CREATE FUNCTION fixture_id(i int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT md5(i::text)::uuid $$;

CREATE TABLE vehicles (id uuid PRIMARY KEY, year integer, make text, model text, is_public boolean, deleted_at timestamptz);
CREATE TABLE vehicle_events (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES vehicles (id), final_price numeric, sold_at timestamptz,
  ended_at timestamptz, source_url text, duplicate_of_event_id uuid);
CREATE TABLE reported_spend_statements (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES vehicles (id), since_event_id uuid, sell_event_id uuid,
  quote text, low_usd numeric, statement_kind text, witness_class text, read_at timestamptz, superseded_by uuid);

-- 1: made money. 2: broke even. 3: lost. 4: private car. 5: deleted car. 6: superseded statement.
-- 7 and 8: same year, make and model (slug suffix). 9: sell event belongs to another car.
INSERT INTO vehicles VALUES
 (fixture_id(1), 1993, 'Ferrari', '512 TR', true, null),
 (fixture_id(2), 2005, 'Lexus', 'LX470', true, null),
 (fixture_id(3), 2010, 'Bentley', 'Continental GT Speed', true, null),
 (fixture_id(4), 2008, 'Saturn', 'Sky', false, null),
 (fixture_id(5), 2006, 'BMW', 'M5', true, now()),
 (fixture_id(6), 2002, 'Porsche', '911 Turbo', true, null),
 (fixture_id(7), 1990, 'Jeep', 'Grand Wagoneer', true, null),
 (fixture_id(8), 1990, 'Jeep', 'Grand Wagoneer', true, null),
 (fixture_id(9), 2006, 'Mercedes-Benz', 'G55 AMG', true, null);
INSERT INTO vehicle_events
 SELECT fixture_id(100 + v), fixture_id(v), buy, '2022-01-10'::timestamptz, null, 'https://example.org/lot/' || v || '-a', null
   FROM (VALUES (1,190000),(2,18750),(3,56000),(4,15250),(5,35500),(6,51000),(7,16500),(8,17000),(9,56000)) x(v, buy);
INSERT INTO vehicle_events
 SELECT fixture_id(200 + v), fixture_id(CASE WHEN v = 9 THEN 1 ELSE v END), sell, null, '2024-06-20'::timestamptz,
        'https://example.org/lot/' || v || '-b', null
   FROM (VALUES (1,302500),(2,27500),(3,39000),(4,10500),(5,33000),(6,53500),(7,25000),(8,24000),(9,43500)) x(v, sell);
INSERT INTO reported_spend_statements
 SELECT fixture_id(300 + v), fixture_id(v), fixture_id(100 + v), fixture_id(200 + v), 'A sentence the seller wrote.',
        spend, 'at_least', 'seller_statement', now(), CASE WHEN v = 6 THEN fixture_id(399) END
   FROM (VALUES (1,61000),(2,8600),(3,37000),(4,5000),(5,26000),(6,20000),(7,5600),(8,5000),(9,20000)) x(v, spend);

\ir ../migrations/20261220204500_worth_it_cars_reader.sql

SET ROLE anon;
DO $$
DECLARE n int; made int; even int; lost int;
BEGIN
 SELECT count(*), count(*) FILTER (WHERE result_usd >= 1000), count(*) FILTER (WHERE abs(result_usd) < 1000),
        count(*) FILTER (WHERE result_usd <= -1000)
   INTO n, made, even, lost FROM worth_it_cars();
 IF n <> 5 THEN RAISE EXCEPTION 'expected 5 visible live rows, got %', n; END IF;
 IF (made, even, lost) <> (3, 1, 1) THEN RAISE EXCEPTION 'split %/%/%', made, even, lost; END IF;
 IF EXISTS (SELECT FROM worth_it_cars() WHERE make IN ('Saturn', 'BMW', 'Porsche', 'Mercedes-Benz'))
 THEN RAISE EXCEPTION 'private, deleted, superseded or cross-vehicle rows leaked'; END IF;
 IF NOT EXISTS (SELECT FROM worth_it_cars() WHERE slug = '1993-ferrari-512-tr' AND result_usd = 51500
                AND bought_on = '2022-01-10' AND sold_on = '2024-06-20')
 THEN RAISE EXCEPTION 'result or dates wrong for the Ferrari'; END IF;
 IF (SELECT array_agg(slug ORDER BY slug) FROM worth_it_cars() WHERE make = 'Jeep')
    <> ARRAY['1990-jeep-grand-wagoneer-1', '1990-jeep-grand-wagoneer-2']
 THEN RAISE EXCEPTION 'duplicate slugs not separated'; END IF;
END $$;
RESET ROLE;

DO $$ BEGIN
 IF has_table_privilege('anon', 'reported_spend_statements', 'SELECT') THEN RAISE EXCEPTION 'anon reads the table'; END IF;
 IF has_function_privilege('public', 'worth_it_cars()', 'EXECUTE') THEN RAISE EXCEPTION 'PUBLIC can execute'; END IF;
END $$;

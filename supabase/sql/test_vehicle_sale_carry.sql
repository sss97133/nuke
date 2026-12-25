-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_vehicle_sale_carry -f this-file.sql
-- Contract for 20261225020000_carry_latest_sale_to_vehicle.sql and 20261225031500_sale_carry_older_corrections.sql, through the live sale writer and guard:
-- the newest sold lot reaches the car from any house, any listing and a merge; an ambiguous one is held with its reason;
-- a car for sale or relisted keeps its status; a refused car never stops the others; a second run changes nothing.
\set ON_ERROR_STOP on
DO $$ BEGIN
 IF current_database() NOT LIKE 'dm_refinement_%'
   OR current_setting('server_version_num')::int / 10000 <> 17
   OR EXISTS(SELECT 1 FROM pg_class WHERE relnamespace='public'::regnamespace AND relkind IN ('r','p','v','m')) THEN
 RAISE EXCEPTION 'Requires an empty disposable PG17 dm_refinement_* database'; END IF;
END $$;
SET statement_timeout='30s';
SET lock_timeout='3s';
SET TimeZone='UTC';
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
-- guardrail-allow(center-key-fk): vehicles.merged_into_vehicle_id: disposable test fixture
-- guardrail-allow(center-key-fk): vehicle_observations.vehicle_id: disposable test fixture
-- guardrail-allow(center-key-fk): auction_events.vehicle_id: disposable test fixture
CREATE TABLE public.vehicles(
  id uuid PRIMARY KEY,
  sale_price integer, sale_status text, auction_outcome text, reserve_status text,
  high_bid integer, winning_bid integer, bat_sold_price numeric, sold_price integer,
  sale_date date, bat_sale_date date, auction_end_date text,
  bat_buyer text, bat_seller text, seller_name text,
  canonical_platform text, platform_source text, msrp numeric, msrp_source text, listing_kind text,
  year integer, make text, model text, bat_auction_url text, asking_price numeric,
  interior_color text, color text, provenance_metadata jsonb,
  discovery_url text, auction_source text, normalized_model text, normalized_series text,
  listing_url text, deleted_at timestamptz, merged_into_vehicle_id uuid, status text DEFAULT 'active',
  is_for_sale boolean, sale_price_currency text, user_id uuid, owner_id uuid, vin text,
  sale_price_usd numeric, sale_price_fx_rate numeric, sale_price_fx_date date, sale_price_fx_source text, sale_price_fx_provider text, updated_at timestamptz);
CREATE TABLE public.listing_page_snapshots(id serial PRIMARY KEY, listing_url text, markdown text);
CREATE TABLE public.vehicle_observations(id uuid PRIMARY KEY, vehicle_id uuid, is_superseded boolean);
CREATE TABLE public.auction_events(
  id uuid PRIMARY KEY, vehicle_id uuid, source text, source_url text, outcome text, high_bid numeric, winning_bid numeric,
  hammer_price numeric, gross_price numeric, currency_code text, lot_category text, price_basis_conflict boolean,
  duplicate_of uuid, auction_start_date timestamptz, auction_end_date timestamptz, created_at timestamptz DEFAULT now(), raw_data jsonb);
CREATE FUNCTION public.auto_normalize_vehicle_model() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RETURN NEW; END $$;
\ir helpers/sale_writers_live_20261224.sql
\ir ../migrations/20261225020000_carry_latest_sale_to_vehicle.sql

CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %', label; END IF; RAISE NOTICE 'ok %', label; END $$;
CREATE FUNCTION pg_temp.u(n integer) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('10000000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid $$;
CREATE FUNCTION pg_temp.car(n integer) RETURNS text LANGUAGE sql STABLE AS $$
  SELECT concat_ws('|', coalesce(sale_price::text, '-'), coalesce(sale_date::text, '-'), coalesce(sale_status, '-')) FROM vehicles WHERE id = pg_temp.u(n) $$;
CREATE FUNCTION pg_temp.held(n integer) RETURNS text LANGUAGE sql STABLE AS $$ SELECT verdict FROM vehicle_sale_carry_held WHERE vehicle_id = pg_temp.u(n) $$;
CREATE FUNCTION pg_temp.sold(n integer, p_car integer, p_day text, p_price numeric, p_source text DEFAULT 'mecum', p_url text DEFAULT NULL) RETURNS void LANGUAGE sql AS $$
  INSERT INTO auction_events (id, vehicle_id, source, source_url, outcome, winning_bid, hammer_price, gross_price, currency_code, auction_end_date)
  VALUES (('20000000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid, pg_temp.u(p_car), p_source,
          coalesce(p_url, 'https://house.example/lot/' || n), 'sold', p_price, p_price, p_price, 'USD', p_day::timestamptz) $$;

INSERT INTO vehicles (id, year, sale_price, sale_date, sale_status, is_for_sale, listing_url) VALUES
  (pg_temp.u(1), 1967, NULL, NULL, 'not_sold', false, 'https://other.example/1'),          -- never had the sale
  (pg_temp.u(2), 1994, 80000, '2024-05-01', 'sold', false, 'https://other.example/2'),      -- holds the older sale
  (pg_temp.u(3), 1970, 60000, '2026-06-01', 'sold', false, NULL),                           -- holds a newer one
  (pg_temp.u(4), 1971, 50000, NULL, 'sold', false, NULL),                                   -- undated, another price
  (pg_temp.u(5), 1958, NULL, NULL, 'available', true, NULL),                                -- for sale now
  (pg_temp.u(6), 2005, NULL, NULL, NULL, false, NULL),                                      -- the price is the year
  (pg_temp.u(7), 1970, NULL, NULL, NULL, false, NULL),                                      -- page names another year
  (pg_temp.u(8), 1969, NULL, NULL, NULL, false, NULL),                                      -- merge target
  (pg_temp.u(9), 1969, NULL, NULL, NULL, false, NULL),                                      -- merged away
  (pg_temp.u(10), 1980, NULL, NULL, NULL, false, NULL),                                     -- two prices, one sale
  (pg_temp.u(11), 1981, NULL, NULL, NULL, false, NULL),                                     -- newest has no price
  (pg_temp.u(12), 1982, NULL, NULL, NULL, false, NULL),                                     -- refused by a guard
  (pg_temp.u(13), 1983, 90000, '2024-01-01', 'sold', false, NULL),                          -- newer sale is lower
  (pg_temp.u(14), 1984, NULL, NULL, 'available', false, NULL),
  (pg_temp.u(15), 1972, NULL, NULL, NULL, false, 'https://other.example/15'),               -- the lot is a 1970
  (pg_temp.u(16), 1985, NULL, NULL, NULL, false, 'https://other.example/16'),               -- the lot has another VIN
  (pg_temp.u(17), 1986, 12000, '2025-02-02', 'sold', false, NULL),                          -- price corrected away
  (pg_temp.u(18), 1987, NULL, NULL, NULL, false, NULL),
  (pg_temp.u(19), 1988, NULL, NULL, 'not_sold', false, 'https://www.house.example/lot/20/');                               -- relisted, not sold since
UPDATE vehicles SET merged_into_vehicle_id = pg_temp.u(8), status = 'merged' WHERE id = pg_temp.u(9);

SELECT pg_temp.sold(1, 1, '2025-05-17', 209000);
SELECT pg_temp.sold(2, 2, '2024-05-01', 80000, 'bat'), pg_temp.sold(3, 2, '2026-11-02', 95000, 'bat');
SELECT pg_temp.sold(4, 3, '2025-01-01', 40000);
SELECT pg_temp.sold(5, 4, '2025-01-01', 41000);
SELECT pg_temp.sold(6, 5, '2016-10-13', 41800, 'barrett-jackson');
SELECT pg_temp.sold(7, 6, '2020-01-01', 2005);
SELECT pg_temp.sold(8, 7, '2026-02-17', 30000, 'barrett-jackson', 'https://bj.example/northeast-2018/docket/vehicle/x-1');
SELECT pg_temp.sold(9, 9, '2025-02-02', 70000);
SELECT pg_temp.sold(10, 10, '2025-02-02', 10000), pg_temp.sold(11, 10, '2025-02-03', 12000);
SELECT pg_temp.sold(12, 11, '2024-02-02', 10000), pg_temp.sold(13, 11, '2025-02-03', NULL);
SELECT pg_temp.sold(14, 12, '2025-02-02', 10000), pg_temp.sold(15, 13, '2025-02-02', 55000), pg_temp.sold(16, 14, '2024-02-02', 20000);
INSERT INTO auction_events (id, vehicle_id, source, source_url, outcome, auction_end_date)
VALUES ('30000000-0000-0000-0000-000000000001', pg_temp.u(14), 'bat', 'https://bat.example/relist', 'reserve_not_met', '2026-03-03');
SELECT pg_temp.sold(17, 15, '2025-02-02', 30000, 'bat', 'https://bat.example/listing/1970-datsun-240z-116');
SELECT pg_temp.sold(18, 16, '2025-02-02', 30000), pg_temp.sold(19, 17, '2025-06-02', 99000);
UPDATE vehicles SET vin = 'AAA111' WHERE id = pg_temp.u(16);
UPDATE auction_events SET raw_data = '{"listing_details":{"vin":"BBB222"}}' WHERE vehicle_id = pg_temp.u(16);
UPDATE vehicles SET provenance_metadata = '{"sale_provenance_corrections":[{"field":"sale_price","original":"99000","corrected":"12000","asserted_by":"someone"}]}' WHERE id = pg_temp.u(17);
INSERT INTO auction_events (id, vehicle_id, source, source_url, outcome, winning_bid, gross_price, auction_end_date, created_at)
VALUES ('30000000-0000-0000-0000-000000000002', pg_temp.u(18), 'barrett-jackson', 'https://bj.example/x', 'sold', 5000, 5000, '2025-03-03', '2025-03-03 12:00Z');
SELECT pg_temp.sold(20, 19, '2025-02-02', 44000);
UPDATE vehicles SET provenance_metadata = '{"sale_provenance_corrections":[{"field":"sale_status","original":"sold","corrected":"not_sold","asserted_by":"someone"}]}' WHERE id = pg_temp.u(19);
-- an importer writes as service_role, which cannot touch the queue itself
GRANT INSERT, SELECT, UPDATE ON public.auction_events TO service_role;
SET ROLE service_role;
INSERT INTO auction_events (id, vehicle_id, source, source_url, outcome, winning_bid, auction_end_date)
VALUES ('30000000-0000-0000-0000-000000000003', '10000000-0000-0000-0000-000000000003', 'mecum', 'https://m.example/9', 'sold', 1, '2020-01-01');
UPDATE auction_events SET winning_bid = 2 WHERE id = '30000000-0000-0000-0000-000000000003';
RESET ROLE;
CREATE FUNCTION pg_temp.refuse() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'refused'; END $$;
CREATE TRIGGER zz_refuse BEFORE UPDATE ON public.vehicles FOR EACH ROW WHEN (OLD.year = 1982) EXECUTE FUNCTION pg_temp.refuse();

SELECT pg_temp.ok('every sold lot queued its car, the unsold one did not', (SELECT count(*) = 23 FROM vehicle_sale_carry_queue));
SELECT pg_temp.ok('tick runs', (public.vehicle_sale_carry_tick(100, 0) ->> 'status') = 'ok');
SELECT pg_temp.ok('sale on another listing', pg_temp.car(1) = '209000|2025-05-17|sold');
SELECT pg_temp.ok('newer sale replaces the older', pg_temp.car(2) = '95000|2026-11-02|sold');
SELECT pg_temp.ok('a newer date on the car stands', pg_temp.car(3) = '60000|2026-06-01|sold' AND pg_temp.held(3) IS NULL);
SELECT pg_temp.ok('undated other price held', pg_temp.car(4) = '50000|-|sold' AND pg_temp.held(4) = 'held_undated_sale_other_price');
SELECT pg_temp.ok('for sale keeps its status', pg_temp.car(5) = '41800|2016-10-13|available');
SELECT pg_temp.ok('year as price held', pg_temp.car(6) = '-|-|-' AND pg_temp.held(6) = 'held_price_is_model_year');
SELECT pg_temp.ok('page of another year held', pg_temp.car(7) = '-|-|-' AND pg_temp.held(7) = 'held_sale_day_disagrees_with_page');
SELECT pg_temp.ok('a merged car is not written', pg_temp.car(9) = '-|-|-');
SELECT pg_temp.ok('two prices held', pg_temp.car(10) = '-|-|-' AND pg_temp.held(10) = 'held_two_prices_one_sale');
SELECT pg_temp.ok('unpriced newest sale held', pg_temp.car(11) = '-|-|-' AND pg_temp.held(11) = 'held_newest_sale_has_no_price');
SELECT pg_temp.ok('a refused car is held and the rest went on', pg_temp.car(12) = '-|-|-' AND pg_temp.held(12) = 'held_writer_refused');
SELECT pg_temp.ok('a lower newer sale is written', pg_temp.car(13) = '55000|2025-02-02|sold');
SELECT pg_temp.ok('relisted keeps its status', pg_temp.car(14) = '20000|2024-02-02|available');
SELECT pg_temp.ok('lot of another year held', pg_temp.car(15) = '-|-|-' AND pg_temp.held(15) = 'held_lot_names_another_year');
SELECT pg_temp.ok('lot of another VIN held', pg_temp.car(16) = '-|-|-' AND pg_temp.held(16) = 'held_lot_names_another_vin');
SELECT pg_temp.ok('a corrected-away price stays away', pg_temp.car(17) = '12000|2025-02-02|sold' AND pg_temp.held(17) = 'held_sale_was_corrected_away');
SELECT pg_temp.ok('a lot corrected to not sold stays not sold', pg_temp.car(19) = '-|-|not_sold' AND pg_temp.held(19) = 'held_sale_was_corrected_away');
SELECT pg_temp.ok('a load day is not a sale day', pg_temp.car(18) = '-|-|-' AND pg_temp.held(18) = 'held_sale_day_is_load_day');
SELECT pg_temp.ok('the correction cites the lot', (SELECT provenance_metadata::text LIKE '%auction_events/20000000-0000-0000-0000-000000000001%' FROM vehicles WHERE id = pg_temp.u(1)));

UPDATE auction_events SET vehicle_id = pg_temp.u(8) WHERE vehicle_id = pg_temp.u(9);
SELECT pg_temp.ok('a merge queues the car that keeps the lot', (SELECT count(*) = 1 AND min(reason) = 'moved' FROM vehicle_sale_carry_queue));
UPDATE auction_events SET hammer_price = 1 WHERE vehicle_id = pg_temp.u(1);
SELECT pg_temp.ok('an unrelated change queues nothing', (SELECT count(*) = 1 FROM vehicle_sale_carry_queue));
SELECT public.vehicle_sale_carry_tick(100, 0);
SELECT pg_temp.ok('the merged-in sale reached the car', pg_temp.car(8) = '70000|2025-02-02|sold');

UPDATE vehicles SET sale_price = 1000, sale_date = '2020-01-01' WHERE id = pg_temp.u(1);
SELECT public.vehicle_sale_carry_tick(100, 1000);
SELECT pg_temp.ok('the walk finds a car no trigger named', pg_temp.car(1) = '209000|2025-05-17|sold');
SELECT pg_temp.ok('the walk leaves held cars out', (SELECT count(*) = 0 FROM vehicle_sale_carry_queue));
SELECT public.vehicle_sale_carry_tick(100, 1000);
SELECT pg_temp.ok('the walk starts over', (SELECT laps = 1 FROM vehicle_sale_carry_cursor));
SELECT pg_temp.ok('nothing left to write', NOT EXISTS (SELECT 1 FROM vehicle_sale_carry_plan(ARRAY(SELECT id FROM vehicles WHERE year <> 1982)) WHERE verdict = 'write'));
SELECT pg_temp.ok('counts kept', (SELECT n FROM vehicle_sale_carry_daily WHERE verdict = 'written') = 7);
SELECT pg_temp.ok('closed to the public', NOT has_function_privilege('anon', 'public.vehicle_sale_carry_tick(integer,integer)', 'EXECUTE')
  AND NOT has_function_privilege('authenticated', 'public.vehicle_sale_carry_plan(uuid[])', 'EXECUTE')
  AND NOT has_table_privilege('anon', 'public.vehicle_sale_carry_held', 'SELECT'));
\ir ../migrations/20261225020000_carry_latest_sale_to_vehicle.sql
SELECT pg_temp.ok('applies twice', (SELECT count(*) = 1 FROM vehicle_sale_carry_cursor));

-- 20261225031500: a correction dated before the sale does not block it; January 1 from the one importer is not a day
INSERT INTO vehicles (id, year, sale_price, sale_date, sale_status, is_for_sale) VALUES
  (pg_temp.u(21), 1991, 31250, '2018-08-10', 'sold', false),   -- another house's 2018 page replaced the 2024 price
  (pg_temp.u(22), 1970, NULL, '2020-01-09', 'not_sold', false), -- same, by run date
  (pg_temp.u(23), 1993, NULL, NULL, NULL, false),               -- the correction read this sale's own page
  (pg_temp.u(24), 1935, NULL, NULL, 'available', false);       -- January 1
SELECT pg_temp.sold(21, 21, '2024-01-15', 71500), pg_temp.sold(22, 22, '2025-04-24', 72600), pg_temp.sold(23, 23, '2023-04-24', 55000),
       pg_temp.sold(24, 24, '1999-01-01', 14256, 'barrett-jackson');
UPDATE vehicles SET provenance_metadata = '{"sale_provenance_corrections":[{"field":"sale_price","original":"71500","corrected":"31250","asserted_by":"a","source":{"latest_auction_end_at":"2018-08-10T17:38:03Z"}}]}' WHERE id = pg_temp.u(21);
UPDATE vehicles SET provenance_metadata = '{"sale_provenance_corrections":[{"field":"sale_price","original":"72600","corrected":null,"asserted_by":"a","source":{"latest_run_on":"2020-01-12"}}]}' WHERE id = pg_temp.u(22);
UPDATE vehicles SET provenance_metadata = '{"sale_provenance_corrections":[{"field":"sale_price","original":"55000","corrected":null,"asserted_by":"a","source":{"latest_auction_end_at":"2023-04-24T17:13:37Z"}}]}' WHERE id = pg_temp.u(23);
DELETE FROM vehicle_sale_carry_queue WHERE vehicle_id = pg_temp.u(24);
SELECT public.vehicle_sale_carry_tick(100, 0);
SELECT pg_temp.ok('before the fix the older correction blocks', pg_temp.held(21) = 'held_sale_was_corrected_away' AND pg_temp.held(22) = 'held_sale_was_corrected_away');
\ir ../migrations/20261225031500_sale_carry_older_corrections.sql
SELECT pg_temp.ok('the blocked cars are queued again', (SELECT count(*) >= 3 FROM vehicle_sale_carry_queue WHERE reason = 'rule_changed'));
INSERT INTO vehicle_sale_carry_queue (vehicle_id, reason) VALUES (pg_temp.u(24), 'test');
INSERT INTO vehicles (id, year, model, sale_price, sale_status, is_for_sale, listing_url) VALUES
  (pg_temp.u(25), 1967, 'CAMARO SS 2 DOOR COUPE', NULL, 'available', false, NULL),
  (pg_temp.u(26), 1935, 'Custom Roadster', 29700, 'sold', false, 'https://bj.example/las-vegas-2017/docket/vehicle/1935-chevrolet-master-1'),
  (pg_temp.u(27), 1985, 'C10 Custom Pickup', NULL, 'available', false, NULL),
  (pg_temp.u(28), 1956, 'F-100', NULL, 'available', false, 'https://bj.example/2020-scottsdale/docket/vehicle/1956-ford-f-100-2');
INSERT INTO vehicles (id, year, model, vin, sale_status, is_for_sale) VALUES
  (pg_temp.u(29), 1962, 'Corvette', '20867S100928', 'available', false),
  (pg_temp.u(30), 1962, 'Corvette', '20867S-111935', 'available', false);
INSERT INTO listing_page_snapshots (listing_url, markdown) VALUES
  ('https://www.house.example/lots/5/1962-chevrolet-corvette', E'BLACK\n\nInterior Color\n\n20867S111935\n\nVin'),
  ('https://house.example/lots/6/1962-chevrolet-corvette', E'BLACK\n\nInterior Color\n\n20867S111935\n\nVin');
SELECT pg_temp.sold(29, 29, '2011-01-22', 51700, 'mecum', 'https://house.example/lots/5/1962-chevrolet-corvette'),
       pg_temp.sold(30, 30, '2011-01-22', 51700, 'mecum', 'https://house.example/lots/6/1962-chevrolet-corvette');
SELECT pg_temp.sold(25, 25, '2016-01-30', 110000, 'mecum', 'https://house.example/lots/1/1967-chevrolet-corvette-coupe'),
       pg_temp.sold(26, 26, '1999-02-03', 14256, 'mecum', 'https://house.example/lots/2/1935-chevrolet-master-roadster'),
       pg_temp.sold(27, 27, '2022-01-22', 47300, 'mecum', 'https://house.example/lots/3/1985-chevrolet-c10-pickup'),
       pg_temp.sold(28, 28, '2021-01-22', 41000, 'mecum', 'https://house.example/lots/4/1956-ford-f100-pickup');
SELECT public.vehicle_sale_carry_tick(100, 0);
SELECT pg_temp.ok('a later sale at another house is written', pg_temp.car(21) = '71500|2024-01-15|sold' AND pg_temp.car(22) = '72600|2025-04-24|sold');
SELECT pg_temp.ok('a correction that read this sale stands', pg_temp.car(23) = '-|-|-' AND pg_temp.held(23) = 'held_sale_was_corrected_away');
SELECT pg_temp.ok('an undated correction stands', pg_temp.car(17) = '12000|2025-02-02|sold');
SELECT pg_temp.ok('January 1 is not a sale day', pg_temp.car(24) = '-|-|available' AND pg_temp.held(24) = 'held_sale_day_is_placeholder');
SELECT pg_temp.ok('a lot of another model is held', pg_temp.car(25) = '-|-|available' AND pg_temp.held(25) = 'held_lot_names_another_model');
SELECT pg_temp.ok('a lot page that states another VIN is held', pg_temp.car(29) = '-|-|available' AND pg_temp.held(29) = 'held_lot_names_another_vin');
SELECT pg_temp.ok('a lot page that states the same VIN is written', pg_temp.car(30) = '51700|2011-01-22|sold');
SELECT pg_temp.ok('an older sale does not replace the price of the car''s own later lot', pg_temp.car(26) = '29700|-|sold');
SELECT pg_temp.ok('the car''s own model is written', pg_temp.car(27) = '47300|2022-01-22|sold' AND pg_temp.car(28) = '41000|2021-01-22|sold');
\ir ../migrations/20261225073000_sale_carry_vin_forms.sql
INSERT INTO vehicles (id, year, model, vin, sale_status, is_for_sale) VALUES
  (pg_temp.u(31), 1956, 'Bel Air', 'VC56K074015', 'available', false),
  (pg_temp.u(32), 1956, 'Bel Air', 'A56F165036', 'available', false),
  (pg_temp.u(33), 2023, 'X5', '5UX83DP03P9N75284', 'available', false),
  (pg_temp.u(34), 2023, 'X5', '5UX83DP03P9N75285', 'available', false);
INSERT INTO listing_page_snapshots (listing_url, markdown) VALUES
  ('https://www.house.example/lots/7/1956-chevrolet-bel-air', E'odometer\n\nVIN / Serial\n\nA56F165036\n\n [ Auction details ]'),
  ('https://www.house.example/lots/8/1956-chevrolet-bel-air', E'odometer\n\nVIN / Serial\n\nA56F165036\n\n [ Auction details ]'),
  ('https://house.example/lots/9/2023-bmw-x5', E'** 5,300\n**VIN:** 5UX83DP03P9N75284\n**Title'),
  ('https://house.example/lots/10/2023-bmw-x5', E'** 5,300\n**VIN:** 5UX83DP03P9N75284\n**Title');
SELECT pg_temp.sold(31, 31, '2024-05-18', 69300, 'mecum', 'https://house.example/lots/7/1956-chevrolet-bel-air'),
       pg_temp.sold(32, 32, '2024-05-18', 69300, 'mecum', 'https://house.example/lots/8/1956-chevrolet-bel-air'),
       pg_temp.sold(33, 33, '2024-05-18', 51000, 'mecum', 'https://house.example/lots/9/2023-bmw-x5'),
       pg_temp.sold(34, 34, '2024-05-18', 51000, 'mecum', 'https://house.example/lots/10/2023-bmw-x5');
SELECT public.vehicle_sale_carry_tick(100, 0);
SELECT pg_temp.ok('"VIN / Serial" and "VIN:" pages of another car are held', pg_temp.car(31) = '-|-|available' AND pg_temp.car(34) = '-|-|available'
  AND pg_temp.held(31) = 'held_lot_names_another_vin' AND pg_temp.held(34) = 'held_lot_names_another_vin');
SELECT pg_temp.ok('the same pages of the car itself are written', pg_temp.car(32) = '69300|2024-05-18|sold' AND pg_temp.car(33) = '51000|2024-05-18|sold');
\ir ../migrations/20261225083000_sale_carry_undated_listing.sql
INSERT INTO vehicles (id, year, model, sale_status, is_for_sale) VALUES
  (pg_temp.u(35), 1968, 'Mustang', 'not_sold', false), (pg_temp.u(36), 1968, 'Mustang', 'not_sold', false);
SELECT pg_temp.sold(35, 35, '2025-10-15', 126500, 'mecum', 'https://house.example/lots/11/1968-ford-mustang'),
       pg_temp.sold(36, 36, '2025-10-15', 126500, 'mecum', 'https://house.example/lots/12/1968-ford-mustang');
INSERT INTO auction_events (id, vehicle_id, source, source_url, outcome, created_at) VALUES
  (pg_temp.u(135), pg_temp.u(35), 'mecum', 'https://house.example/lots/13/1968-ford-mustang', 'live', now() - interval '60 days'),
  (pg_temp.u(136), pg_temp.u(36), 'mecum', 'https://house.example/lots/14/1968-ford-mustang', 'live', now() - interval '2 days');
SELECT public.vehicle_sale_carry_tick(100, 0);
SELECT pg_temp.ok('an old lot with no date does not keep a sold car unsold', pg_temp.car(35) = '126500|2025-10-15|sold');
SELECT pg_temp.ok('a lot loaded this month does', pg_temp.car(36) = '126500|2025-10-15|not_sold');
SELECT pg_temp.ok('still closed to the public', NOT has_function_privilege('anon', 'public.vehicle_sale_carry_plan(uuid[])', 'EXECUTE'));
\echo PASS

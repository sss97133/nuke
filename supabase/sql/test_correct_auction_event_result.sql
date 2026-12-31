-- Isolated PostgreSQL 17 contract for 20261231003900_correct_auction_event_result.sql. Synthetic rows only; never production.
--   createdb dm_refinement_auction_result_ci
--   psql -X -v ON_ERROR_STOP=1 -d dm_refinement_auction_result_ci -f supabase/sql/test_correct_auction_event_result.sql
-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable database (the guard below refuses any other).
-- Production's own triggers run: the projection, the carry queue and its job, the price stamp, the transfer seed, the live-row
-- guard and both vehicle clocks. Bodies that were captured from production on 2026-12-30 are checked by fingerprint.
-- Proves: a car with a later sale does not change; a car showing an older sale moves to this one, price and day together; a car
-- already right stays byte for byte the same; no vehicle row is written unless its own sale facts change; every hold reason is
-- refused by rule; the undo restores lots and cars, leaves what changed since, and the batch can land again.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000 <> 17
     OR EXISTS (SELECT 1 FROM pg_class WHERE relnamespace = 'public'::regnamespace AND relkind IN ('r', 'p', 'v', 'm')) THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 dm_refinement_* database';
  END IF;
END $$;
SET statement_timeout = '30s';
SET lock_timeout = '3s';
SET TimeZone = 'UTC';
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
-- guardrail-allow(center-key-fk): vehicles.merged_into_vehicle_id: disposable test fixture
-- guardrail-allow(center-key-fk): vehicle_observations.vehicle_id: disposable test fixture
-- guardrail-allow(center-key-fk): auction_events.vehicle_id: disposable test fixture
-- guardrail-allow(center-key-fk): vehicle_status_metadata.vehicle_id: disposable test fixture
CREATE TYPE public.price_basis_t AS ENUM ('hammer','gross_incl_premium','net_to_owner','unknown');
CREATE TABLE public.platform_fee_schedule (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  platform text NOT NULL,
  role text NOT NULL,
  published_price_basis public.price_basis_t
);
INSERT INTO public.platform_fee_schedule (platform, role, published_price_basis)
VALUES ('bat','buyer','hammer'), ('mecum','buyer','hammer');
CREATE TABLE public.vehicles(
  id uuid PRIMARY KEY,
  sale_price integer, sale_status text, auction_outcome text, reserve_status text,
  high_bid integer, winning_bid integer, bat_sold_price numeric, sold_price integer, auction_status text,
  sale_date date, bat_sale_date date, auction_end_date text,
  bat_buyer text, bat_seller text, seller_name text,
  canonical_platform text, platform_source text, msrp numeric, msrp_source text, listing_kind text,
  year integer, make text, model text, bat_auction_url text, asking_price numeric,
  interior_color text, color text, provenance_metadata jsonb,
  discovery_url text, auction_source text, normalized_model text, normalized_series text,
  listing_url text, deleted_at timestamptz, merged_into_vehicle_id uuid, status text DEFAULT 'active',
  is_for_sale boolean, sale_price_currency text, user_id uuid, owner_id uuid, vin text,
  sale_price_usd numeric, sale_price_fx_rate numeric, sale_price_fx_date date, sale_price_fx_source text, sale_price_fx_provider text,
  mileage int, fuel_type text, transmission text, engine_size text, horsepower int, torque int, drivetrain text, body_style text,
  doors int, seats int, weight_lbs int, mpg_city int, mpg_highway int, current_value numeric, updated_at timestamptz);
CREATE TABLE public.vehicle_status_metadata(vehicle_id uuid PRIMARY KEY, last_activity_at timestamptz, updated_at timestamptz,
  data_completeness_score int, total_fields_filled int);
CREATE TABLE public.listing_page_snapshots(id serial PRIMARY KEY, listing_url text, markdown text);
CREATE TABLE public.vehicle_observations(id uuid PRIMARY KEY, vehicle_id uuid, is_superseded boolean, extraction_method text);
CREATE TABLE public.auction_events(
  id uuid PRIMARY KEY, vehicle_id uuid, source text, source_url text,
  outcome text NOT NULL CHECK (outcome = ANY (ARRAY['sold','reserve_not_met','no_sale','bid_to','cancelled','relisted','pending','live'])),
  high_bid numeric, winning_bid numeric, winning_bidder text, currency_code text, lot_category text, price_basis_conflict boolean,
  duplicate_of uuid, auction_start_date timestamptz, auction_end_date timestamptz, created_at timestamptz DEFAULT now(), raw_data jsonb,
  price_kind text CHECK (price_kind IN ('sale','high_bid_unsold','estimate','unknown')), price_kind_source text,
  price_basis public.price_basis_t, hammer_price numeric, hammer_price_source text, hammer_price_confidence text,
  buyer_premium_amount numeric, buyer_premium_rate numeric, buyer_premium_source text, buyer_premium_confidence text,
  gross_price numeric, gross_price_source text, gross_price_confidence text,
  seller_fee_amount numeric, seller_fee_source text, seller_fee_confidence text,
  net_to_owner numeric, net_to_owner_source text, net_to_owner_confidence text, price_basis_run_id text);
CREATE FUNCTION public.derive_price_components(p_platform text, p_price numeric, p_at timestamptz)
RETURNS TABLE (price_basis public.price_basis_t, hammer_price numeric, hammer_price_source text, hammer_price_confidence text,
  buyer_premium_amount numeric, buyer_premium_rate numeric, buyer_premium_source text, buyer_premium_confidence text,
  gross_price numeric, gross_price_source text, gross_price_confidence text,
  seller_fee_amount numeric, seller_fee_source text, seller_fee_confidence text,
  net_to_owner numeric, net_to_owner_source text, net_to_owner_confidence text)
LANGUAGE plpgsql STABLE SET search_path TO 'public', 'pg_temp' AS $$
BEGIN
  IF p_price IS NULL OR p_price <= 0 THEN RETURN; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.platform_fee_schedule s WHERE s.platform = p_platform AND s.role = 'buyer') THEN
    price_basis := 'unknown'; hammer_price := NULL; RETURN NEXT; RETURN;
  END IF;
  price_basis := 'hammer';
  hammer_price := p_price;
  hammer_price_source := 'stub';
  hammer_price_confidence := 'reported';
  buyer_premium_amount := round(p_price * 0.05);
  buyer_premium_rate := 0.05;
  gross_price := p_price + buyer_premium_amount;
  RETURN NEXT;
END;
$$;
CREATE FUNCTION public.auto_normalize_vehicle_model() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RETURN NEW; END $$;
CREATE FUNCTION public.get_service_role_key_for_cron() RETURNS text LANGUAGE sql AS $$ SELECT 'none'::text $$;
CREATE SCHEMA net;
CREATE TABLE net.calls(id bigint GENERATED ALWAYS AS IDENTITY, body jsonb);
CREATE FUNCTION net.http_post(url text, headers jsonb, body jsonb, timeout_milliseconds integer) RETURNS bigint
  LANGUAGE sql AS $$ INSERT INTO net.calls (body) VALUES (body) RETURNING id $$;
\ir helpers/sale_writers_live_20261224.sql
\ir helpers/sale_write_triggers_live_20261230.sql
\ir ../migrations/20261018041000_project_bat_result_to_vehicle.sql
\ir ../migrations/20261018042000_project_bat_result_latest_lot_only.sql
\ir ../migrations/20261018043000_project_bat_result_other_source_stands.sql
\ir ../migrations/20261201200000_price_basis_stamp.sql
\ir ../migrations/20261016170000_transfer_seed_recent_sales_only.sql
\ir ../migrations/20261225020000_carry_latest_sale_to_vehicle.sql
\ir ../migrations/20261225031500_sale_carry_older_corrections.sql
\ir ../migrations/20261225073000_sale_carry_vin_forms.sql
\ir ../migrations/20261225083000_sale_carry_undated_listing.sql
\ir ../migrations/20261230235400_settled_lot_not_active.sql
\ir ../migrations/20261231001500_auction_status_correctable.sql
SET statement_timeout = '30s';
SET lock_timeout = '3s';
CREATE TRIGGER preserve_bat_live_projection BEFORE UPDATE ON public.auction_events
  FOR EACH ROW EXECUTE FUNCTION public.preserve_bat_live_projection();
CREATE TRIGGER trg_auto_create_transfer_on_auction_close AFTER INSERT OR UPDATE OF outcome ON public.auction_events
  FOR EACH ROW EXECUTE FUNCTION public.auto_create_transfer_on_auction_close();

CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF; RAISE NOTICE 'PASS %', label; END $$;
SELECT pg_temp.ok('the bodies are production''s of 2026-12-30: ' || f, (SELECT md5(prosrc) = m FROM pg_proc WHERE oid = f::regproc))
FROM (VALUES ('public.project_bat_result_to_vehicle', '129c0a3cee4a13bd21ed7e4286f10c6d'),          -- gitleaks:allow (fingerprints, not secrets)
             ('public.trg_project_bat_result_to_vehicle', 'b08e6e02d9a140d0a5e0896e2cfda5e3'),      -- gitleaks:allow
             ('public.queue_vehicle_sale_carry', '4c8359841edb1859aa80ec02f691f538'),               -- gitleaks:allow
             ('public.vehicle_sale_carry_plan', 'f3be32673a6208c9579ed1b50616c481'),                -- gitleaks:allow
             ('public.price_basis_stamp_row_v1', 'e8b0eba47c5cb0c268f55db9e846ad7f'),               -- gitleaks:allow
             ('public.correct_vehicle_sale_provenance_batch', '74feacebac1a09520b07e320b610444c')) x(f, m);  -- gitleaks:allow

CREATE FUNCTION pg_temp.v(n integer) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('10000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
CREATE FUNCTION pg_temp.e(n integer) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('20000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
CREATE FUNCTION pg_temp.u(n integer) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT 'https://bringatrailer.com/listing/1990-ferrari-testarossa-' || n $$;
CREATE FUNCTION pg_temp.car(n integer) RETURNS text LANGUAGE sql STABLE AS $$
  SELECT concat_ws('|', coalesce(sale_price::text, '-'), coalesce(sale_date::text, '-'), coalesce(sale_status, '-')) FROM vehicles WHERE id = pg_temp.v(n) $$;
CREATE FUNCTION pg_temp.lot(n integer) RETURNS text LANGUAGE sql STABLE AS $$
  SELECT concat_ws('|', outcome, coalesce(winning_bid::text, '-'), coalesce(high_bid::text, '-'), coalesce(price_basis::text, '-')) FROM auction_events WHERE id = pg_temp.e(n) $$;
-- one call row: the lot as it stands, the price the two records state, and any change to that
CREATE FUNCTION pg_temp.r(n integer, p_price numeric, p_change jsonb DEFAULT '{}') RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT jsonb_build_object('event_id', a.id, 'expected_vehicle_id', a.vehicle_id, 'reason', 'the lot sold on the day',
    'corrections', jsonb_build_object('outcome', jsonb_build_object('value', 'sold', 'expected', a.outcome),
      'winning_bid', jsonb_build_object('value', p_price, 'expected', a.winning_bid), 'high_bid', jsonb_build_object('value', p_price, 'expected', a.high_bid)),
    'source', jsonb_build_object('type', 'bat_archive', 'ref', 'v_catalog_results/' || n, 'url', a.source_url || '/',
      'catalog', jsonb_build_object('amount', p_price, 'currency', 'USD', 'sold_text', 'Sold for USD $' || p_price, 'close_at', a.auction_end_date) || coalesce(p_change -> 'catalog', '{}'),
      'page', jsonb_build_object('amount', p_price, 'comment_id', n, 'vin', NULL) || coalesce(p_change -> 'page', '{}')) || coalesce(p_change -> 'source', '{}'))
    || coalesce(p_change -> 'row', '{}')
  FROM auction_events a WHERE a.id = pg_temp.e(n) $$;
CREATE FUNCTION pg_temp.why(res jsonb, n integer) RETURNS text LANGUAGE sql AS $$
  SELECT x ->> 'why' FROM jsonb_array_elements(res -> 'refused') x WHERE x ->> 'event_id' = pg_temp.e(n)::text $$;

-- The cars. Every lot closed 2024-06-10 unless said, stored bid_to with the sale price as its high bid.
INSERT INTO vehicles (id, year, make, model, sale_price, sale_date, sale_status, auction_outcome, is_for_sale, listing_url, vin) VALUES
  (pg_temp.v(1), 1990, 'Ferrari', 'Testarossa', 53500, '2024-06-10', 'sold', 'sold', false, pg_temp.u(1), 'ZFFSG17A5L0079029'),  -- already right; high_bid empty
  (pg_temp.v(2), 1990, 'Ferrari', 'Testarossa', 41000, '2022-03-01', 'sold', 'sold', false, pg_temp.u(2), NULL),   -- shows an older sale, lower
  (pg_temp.v(3), 1990, 'Ferrari', 'Testarossa', 90000, '2022-03-01', 'sold', 'sold', false, pg_temp.u(3), NULL),   -- shows an older sale, higher
  (pg_temp.v(4), 1990, 'Ferrari', 'Testarossa', 60000, '2025-08-01', 'sold', 'sold', false, pg_temp.u(4), NULL),   -- later sale, and its lot is on record
  (pg_temp.v(5), 1990, 'Ferrari', 'Testarossa', 40000, '2025-08-01', 'sold', 'sold', false, pg_temp.u(5), NULL),   -- later sale on the car only, lower
  (pg_temp.v(6), 1990, 'Ferrari', 'Testarossa', NULL, NULL, 'sold', NULL, false, pg_temp.u(6), NULL),              -- sold, no price
  (pg_temp.v(7), 1990, 'Ferrari', 'Testarossa', NULL, NULL, 'not_sold', 'bid_to', false, pg_temp.u(7), NULL),      -- no sale shown; closed 10 days ago
  (pg_temp.v(8), 1990, 'Ferrari', 'Testarossa', 41000, '2022-03-01', 'sold', 'sold', false, pg_temp.u(8), NULL),   -- a person's car
  (pg_temp.v(9), 1990, 'Ferrari', 'Testarossa', 53500, '2024-06-10', 'sold', 'sold', false, pg_temp.u(9), NULL),   -- already right, the page read a stale bid
  (pg_temp.v(10), 1990, 'Ferrari', 'Testarossa', NULL, NULL, NULL, NULL, false, pg_temp.u(10), NULL),              -- the lot also sits on car 30, sold
  (pg_temp.v(11), 1990, 'Ferrari', 'Testarossa', NULL, NULL, NULL, NULL, false, pg_temp.u(11), NULL),              -- merged away
  (pg_temp.v(12), 1990, 'Ferrari', 'Testarossa', NULL, NULL, NULL, NULL, false, pg_temp.u(12), NULL),              -- deleted
  (pg_temp.v(13), 1990, 'Ferrari', 'Testarossa', 50000, '2024-06-11', 'sold', 'sold', false, pg_temp.u(13), NULL), -- another price that day
  (pg_temp.v(14), 1990, 'Ferrari', 'Testarossa', NULL, NULL, NULL, NULL, false, pg_temp.u(14), NULL),              -- pounds
  (pg_temp.v(15), 1990, 'Ferrari', 'Testarossa', NULL, NULL, NULL, NULL, false, pg_temp.u(15), NULL),              -- the two records disagree
  (pg_temp.v(16), 1990, 'Ferrari', 'Testarossa', NULL, NULL, NULL, NULL, false, pg_temp.u(16), 'ZFFSG17A5L0079029'), -- the page prints another VIN
  (pg_temp.v(17), 1990, 'Ferrari', 'Testarossa', NULL, NULL, NULL, NULL, false, pg_temp.u(17), NULL),              -- reserve_not_met
  (pg_temp.v(18), 1990, 'Ferrari', 'Testarossa', NULL, NULL, NULL, NULL, false, pg_temp.u(18), NULL),              -- not closed
  (pg_temp.v(19), 1990, 'Ferrari', 'Testarossa', NULL, NULL, NULL, NULL, false, pg_temp.u(19), NULL),              -- the live stream holds the row
  (pg_temp.v(20), 1990, 'Ferrari', 'Testarossa', NULL, NULL, NULL, NULL, false, pg_temp.u(20), NULL),              -- citation names another lot
  (pg_temp.v(21), 1990, 'Ferrari', 'Testarossa', NULL, NULL, NULL, NULL, false, pg_temp.u(21), NULL),              -- the closes disagree
  (pg_temp.v(22), 1990, 'Ferrari', 'Testarossa', NULL, NULL, 'not_for_sale', NULL, false, pg_temp.u(22), NULL),    -- the owner said it did not sell
  (pg_temp.v(23), 1990, 'Ferrari', 'Testarossa', NULL, NULL, NULL, NULL, false, pg_temp.u(23), NULL),              -- the live row moved since the plan
  (pg_temp.v(24), 1990, 'Ferrari', 'Testarossa', NULL, NULL, NULL, NULL, false, pg_temp.u(24), NULL),              -- a duplicate row
  (pg_temp.v(25), 1990, 'Ferrari', 'Testarossa', NULL, NULL, 'sold', NULL, false, pg_temp.u(25), NULL),            -- a cited correction took this price off
  (pg_temp.v(26), 1990, 'Ferrari', 'Testarossa', 53500, '2024-06-10', 'sold', 'sold', false, pg_temp.u(26), NULL), -- a cited correction said not sold
  (pg_temp.v(27), 1990, 'Ferrari', 'Testarossa', 53500, '2024-06-10', 'sold', 'sold', false, pg_temp.u(27), NULL), -- the same, with no correction behind it
  (pg_temp.v(30), 1990, 'Ferrari', 'Testarossa', NULL, NULL, NULL, NULL, false, NULL, NULL),
  (pg_temp.v(31), 1990, 'Ferrari', 'Testarossa', NULL, NULL, NULL, NULL, false, pg_temp.u(31), NULL);              -- a lot stored sold from the start
UPDATE vehicles SET user_id = pg_temp.v(99) WHERE id = pg_temp.v(8);
UPDATE vehicles SET merged_into_vehicle_id = pg_temp.v(1), status = 'merged' WHERE id = pg_temp.v(11);
UPDATE vehicles SET deleted_at = now() WHERE id = pg_temp.v(12);
UPDATE vehicles SET sale_status = 'not_sold', auction_outcome = 'reserve_not_met' WHERE id IN (pg_temp.v(26), pg_temp.v(27));  -- a price beside not_sold: the guard keeps such rows, it only refuses new ones
UPDATE vehicles SET provenance_metadata = '{"sale_provenance_corrections":[{"field":"sale_price","original":"53500","corrected":null,"asserted_by":"a","source":{"ref":"x"}}]}' WHERE id = pg_temp.v(25);
UPDATE vehicles SET provenance_metadata = '{"sale_provenance_corrections":[{"field":"sale_status","original":"sold","corrected":"not_sold","asserted_by":"a","source":{"ref":"x"}}]}' WHERE id = pg_temp.v(26);
INSERT INTO auction_events (id, vehicle_id, source, source_url, outcome, high_bid, auction_end_date, raw_data)
SELECT pg_temp.e(n), pg_temp.v(n), 'bat', pg_temp.u(n), 'bid_to', 53500, '2024-06-10 19:00Z', '{"extractor":"create_missing_bat_auction_events"}'
FROM generate_series(1, 27) n;
UPDATE auction_events SET high_bid = 31000, outcome = 'no_sale', price_kind = 'high_bid_unsold', price_kind_source = 'page', raw_data = NULL WHERE id = pg_temp.e(9);
UPDATE auction_events SET auction_end_date = now() - interval '10 days' WHERE id = pg_temp.e(7);
UPDATE auction_events SET outcome = 'reserve_not_met', high_bid = 100 WHERE id = pg_temp.e(17);
UPDATE auction_events SET auction_end_date = now() + interval '1 day' WHERE id = pg_temp.e(18);
UPDATE auction_events SET price_kind = 'high_bid_unsold', price_kind_source = 'post_auction_restate_v1:x' WHERE id = pg_temp.e(22);
UPDATE auction_events SET duplicate_of = pg_temp.e(1) WHERE id = pg_temp.e(24);
UPDATE auction_events SET raw_data = '{"live_stream":{"last_frame_received_at":"2024-06-10T19:00:00Z"}}' WHERE id = pg_temp.e(19);
INSERT INTO auction_events (id, vehicle_id, source, source_url, outcome, high_bid, winning_bid, auction_end_date) VALUES
  (pg_temp.e(104), pg_temp.v(4), 'mecum', 'https://house.example/lot/104', 'sold', 60000, 60000, '2025-08-01 19:00Z'),
  (pg_temp.e(110), pg_temp.v(30), 'bat', upper(pg_temp.u(10)) || '/', 'sold', 53500, 53500, '2024-06-10 19:00Z');
UPDATE auction_events SET source_url = 'https://bringatrailer.com/listing/1990-FERRARI-testarossa-10/' WHERE id = pg_temp.e(110);
\ir ../migrations/20261006130000_idx_auction_events_bat_lot_slug.sql
SET statement_timeout = '30s';
TRUNCATE vehicle_sale_carry_queue;
CREATE TRIGGER vehicles_update_timestamp BEFORE UPDATE ON public.vehicles FOR EACH ROW EXECUTE FUNCTION public.simple_vehicle_update_trigger();
CREATE TRIGGER update_vehicle_status_trigger AFTER UPDATE ON public.vehicles FOR EACH ROW EXECUTE FUNCTION public.trigger_update_vehicle_status();
CREATE TEMP TABLE snap AS SELECT 'start'::text AS at, v.id, to_jsonb(v) AS j, v.xmin::text AS x FROM vehicles v;
-- unchanged since a snapshot: same values, and the row was not even written (xmin), and no activity stamp
CREATE FUNCTION pg_temp.same(n integer, p_at text DEFAULT 'start') RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT to_jsonb(v) = s.j AND v.xmin::text = s.x FROM vehicles v JOIN snap s ON s.id = v.id AND s.at = p_at WHERE v.id = pg_temp.v(n) $$;

-- Before: what the triggers do to these cars when a lot is set to sold without the writer. This also shows they are installed.
BEGIN;
UPDATE auction_events SET outcome = 'sold', winning_bid = 53500 WHERE id IN (pg_temp.e(1), pg_temp.e(2), pg_temp.e(5), pg_temp.e(7));
SELECT pg_temp.ok('before: a car already right is written, and its clock moves', NOT pg_temp.same(1) AND (SELECT updated_at IS NOT NULL FROM vehicles WHERE id = pg_temp.v(1)));
SELECT pg_temp.ok('before: an older sale gets the new price on the old day', pg_temp.car(2) = '53500|2022-03-01|sold');
SELECT pg_temp.ok('before: a later sale held only on the car is overwritten', pg_temp.car(5) = '53500|2025-08-01|sold');
SELECT pg_temp.ok('before: a recent lot asks for a transfer', (SELECT count(*) = 1 FROM net.calls));
ROLLBACK;

\ir ../migrations/20261231003900_correct_auction_event_result.sql
\ir ../migrations/20261231003900_correct_auction_event_result.sql
\ir ../migrations/20261231005330_undo_restores_auction_status.sql
\ir ../migrations/20261231005330_undo_restores_auction_status.sql
SET statement_timeout = '30s';
SET lock_timeout = '3s';
CREATE FUNCTION pg_temp.fix(p_rows jsonb, p_batch text DEFAULT 'b1') RETURNS jsonb LANGUAGE sql AS $$
  SELECT public.correct_auction_event_result(p_rows, p_batch, 'contract') $$;

-- A call without its citation, expected values, reason or batch stops whole ------------------------------------------
DO $$
DECLARE c record;
BEGIN
  FOR c IN SELECT * FROM (VALUES
    (pg_temp.r(1, 53500) #- '{source,catalog}', 'b1', '%needs a source%'), (pg_temp.r(1, 53500) #- '{source,page}', 'b1', '%needs a source%'),
    (pg_temp.r(1, 53500) #- '{source,page,vin}', 'b1', '%needs a source%'), (pg_temp.r(1, 53500) #- '{source,url}', 'b1', '%needs a source%'),
    (pg_temp.r(1, 53500) #- '{reason}', 'b1', '%needs a reason%'),
    (pg_temp.r(1, 53500) #- '{corrections,high_bid,expected}', 'b1', '%each {value, expected}%'), (pg_temp.r(1, 53500) #- '{expected_vehicle_id}', 'b1', '%needs expected_vehicle_id%'),
    (jsonb_set(pg_temp.r(1, 53500), '{corrections,high_bid,value}', '1'), 'b1', '%one price%'),
    (jsonb_set(pg_temp.r(1, 53500), '{corrections,winning_bidder}', '{"value":"x","expected":null}'), 'b1', '%one price%'),
    (jsonb_set(pg_temp.r(1, 53500), '{corrections,outcome,value}', '"no_sale"'), 'b1', '%one price%'),
    (pg_temp.r(1, 53500), ' ', '%batch label%')) t(row_, batch, msg)
  LOOP
    BEGIN
      PERFORM pg_temp.fix(jsonb_build_array(pg_temp.r(2, 53500), c.row_), c.batch);
      RAISE EXCEPTION 'accepted %', c.msg USING ERRCODE = 'XX000';
    EXCEPTION WHEN raise_exception THEN
      IF SQLERRM NOT LIKE c.msg THEN RAISE; END IF;
    END;
  END LOOP;
  BEGIN
    PERFORM pg_temp.fix((SELECT jsonb_agg(pg_temp.r(1, 53500)) FROM generate_series(1, 201)));
    RAISE EXCEPTION 'accepted 201 rows' USING ERRCODE = 'XX000';
  EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE '%at most 200%' THEN RAISE; END IF;
  END;
END $$;
SET statement_timeout = 0;
DO $$ BEGIN
  PERFORM pg_temp.fix('[]'); RAISE EXCEPTION 'ran without a timeout' USING ERRCODE = 'XX000';
EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE '%must set statement_timeout%' THEN RAISE; END IF;
END $$;
SET statement_timeout = '30s';
SELECT pg_temp.ok('refused calls changed nothing', (SELECT count(*) = 0 FROM auction_event_result_corrections) AND pg_temp.lot(1) = 'bid_to|-|53500|-' AND pg_temp.lot(2) = 'bid_to|-|53500|-');

-- Every hold reason, by rule ----------------------------------------------------------------------------------------
CREATE TEMP TABLE res(k text PRIMARY KEY, r jsonb);
INSERT INTO res SELECT 'holds', pg_temp.fix(jsonb_build_array(
  pg_temp.r(10, 53500), pg_temp.r(11, 53500), pg_temp.r(12, 53500), pg_temp.r(13, 53500),
  pg_temp.r(14, 53500, '{"catalog":{"currency":"GBP","sold_text":"Sold for GBP £53,500"}}'), pg_temp.r(15, 53500, '{"page":{"amount":53000}}'),
  pg_temp.r(16, 53500, '{"page":{"vin":"ZFFSG17A5L0099999"}}'), pg_temp.r(17, 53500), pg_temp.r(18, 53500), pg_temp.r(19, 53500),
  pg_temp.r(20, 53500, '{"source":{"url":"https://bringatrailer.com/listing/another-lot/"}}'), pg_temp.r(21, 53500, '{"catalog":{"close_at":"2024-06-20T19:00:00Z"}}'),
  pg_temp.r(22, 53500), jsonb_set(pg_temp.r(23, 53500), '{corrections,high_bid,expected}', '53000'), pg_temp.r(24, 53500),
  jsonb_set(pg_temp.r(1, 53500), '{event_id}', to_jsonb(pg_temp.e(999)))));
SELECT pg_temp.ok('nothing in the held set was corrected', (SELECT r ->> 'corrected' = '0' AND r ->> 'noop' = '0' FROM res WHERE k = 'holds'));
SELECT pg_temp.ok('held: ' || w, (SELECT pg_temp.why(r, n) = w FROM res WHERE k = 'holds')) FROM (VALUES
  (10, 'another_row_already_sold'), (11, 'vehicle_gone'), (12, 'vehicle_gone'), (13, 'car_shows_another_price_that_day'), (14, 'not_dollars'),
  (15, 'records_disagree'), (16, 'page_names_another_vin'), (17, 'outcome_is_not_this_repair'), (18, 'not_closed'), (19, 'row_kept_its_live_values'),
  (20, 'source_is_another_lot'), (21, 'closes_disagree'), (22, 'owner_said_not_sold'), (24, 'duplicate_row')) t(n, w);
SELECT pg_temp.ok('a row that moved since the plan is stale', (SELECT r #>> '{stale,0,event_id}' = pg_temp.e(23)::text AND r #>> '{stale,0,live,high_bid}' = '53500' FROM res WHERE k = 'holds'));
SELECT pg_temp.ok('a row that is not there is missing', (SELECT r -> 'missing' = jsonb_build_array(pg_temp.e(999)) FROM res WHERE k = 'holds'));
SELECT pg_temp.ok('no held lot changed', (SELECT count(*) = 0 FROM auction_events WHERE id BETWEEN pg_temp.e(10) AND pg_temp.e(24) AND outcome = 'sold')
  AND (SELECT count(*) = 0 FROM auction_event_result_corrections) AND (SELECT count(*) = 0 FROM vehicle_sale_carry_queue));
SELECT pg_temp.ok('no held car changed', bool_and(pg_temp.same(n))) FROM generate_series(10, 24) n;

-- The batch ---------------------------------------------------------------------------------------------------------
INSERT INTO res SELECT 'b1', pg_temp.fix((SELECT jsonb_agg(pg_temp.r(n, 53500, CASE WHEN n = 1 THEN '{"page":{"vin":"ZFFSG17A5L0079029"}}'::jsonb ELSE '{}' END)) FROM generate_series(1, 9) n));
SELECT pg_temp.ok('nine lots corrected', (SELECT r ->> 'corrected' = '9' AND r -> 'refused' = '[]' AND r -> 'stale' = '[]' FROM res WHERE k = 'b1'));
SELECT pg_temp.ok('the lots say sold, at the price, stamped like any sold lot', bool_and(pg_temp.lot(n) = 'sold|53500|53500|hammer')) FROM generate_series(1, 9) n;
SELECT pg_temp.ok('right after the write no car has moved, not even half way', bool_and(pg_temp.same(n))) FROM generate_series(1, 9) n;
SELECT pg_temp.ok('no transfer is asked for', (SELECT count(*) = 0 FROM net.calls));
SELECT pg_temp.ok('the writer hands back the settings it changed', coalesce(current_setting('app.writer', true), '') = '' AND coalesce(current_setting('app.seed_transfers', true), '') = '');
SELECT pg_temp.ok('old values and the citation are kept', (SELECT count(*) = 9 AND bool_and(old_row ->> 'winning_bid' IS NULL AND source ->> 'type' = 'bat_archive' AND undone_at IS NULL) FROM auction_event_result_corrections WHERE batch = 'b1')
  AND (SELECT old_row ->> 'outcome' = 'no_sale' AND old_row ->> 'high_bid' = '31000' AND old_row ->> 'price_kind' = 'high_bid_unsold' AND new_row ->> 'price_kind' = 'sale' FROM auction_event_result_corrections WHERE auction_event_id = pg_temp.e(9)));
SELECT pg_temp.ok('the row says who changed it and why', (SELECT raw_data #>> '{result_corrections,0,batch}' = 'b1' AND raw_data ->> 'extractor' = 'create_missing_bat_auction_events' FROM auction_events WHERE id = pg_temp.e(1)));
-- a lot stored sold from the start reads the same
INSERT INTO auction_events (id, vehicle_id, source, source_url, outcome, high_bid, winning_bid, auction_end_date)
VALUES (pg_temp.e(31), pg_temp.v(31), 'bat', pg_temp.u(31), 'sold', 53500, 53500, '2024-06-10 19:00Z');
SELECT pg_temp.ok('a repaired lot equals one stored sold from the start', public.auction_event_result_columns(a) - 'vehicle_id' - 'source_url' = public.auction_event_result_columns(b) - 'vehicle_id' - 'source_url')
FROM auction_events a, auction_events b WHERE a.id = pg_temp.e(1) AND b.id = pg_temp.e(31);

SELECT public.vehicle_sale_carry_tick(300, 0);
SELECT pg_temp.ok('a car already right is byte for byte the same, and was not written', pg_temp.same(1) AND pg_temp.same(9));
SELECT pg_temp.ok('a car with a later sale does not change: its lot on record', pg_temp.same(4));
SELECT pg_temp.ok('a car with a later sale does not change: the sale on the car only, lower', pg_temp.same(5));
SELECT pg_temp.ok('a car showing an older, lower sale moves to this one', pg_temp.car(2) = '53500|2024-06-10|sold');
SELECT pg_temp.ok('a car showing an older, higher sale moves to this one', pg_temp.car(3) = '53500|2024-06-10|sold');
SELECT pg_temp.ok('a car sold without a price gets it', pg_temp.car(6) = '53500|2024-06-10|sold');
SELECT pg_temp.ok('a car showing no sale gets it', (SELECT sale_price = 53500 AND sale_status = 'sold' AND auction_outcome = 'sold' AND sale_date = (now() - interval '10 days')::date FROM vehicles WHERE id = pg_temp.v(7)));
SELECT pg_temp.ok('a person''s car is held for them', pg_temp.same(8) AND (SELECT verdict = 'held_owned_car' FROM vehicle_sale_carry_held WHERE vehicle_id = pg_temp.v(8)));
SELECT pg_temp.ok('a clock moved only where the car''s own sale facts changed', NOT EXISTS (
  SELECT 1 FROM vehicles v JOIN snap s ON s.id = v.id AND s.at = 'start' LEFT JOIN vehicle_status_metadata m ON m.vehicle_id = v.id
  WHERE (v.updated_at IS NOT NULL OR m.vehicle_id IS NOT NULL) AND v.id <> pg_temp.v(31)
    AND (v.sale_price, v.sale_date::text, v.sale_status) IS NOT DISTINCT FROM ((s.j ->> 'sale_price')::integer, s.j ->> 'sale_date', s.j ->> 'sale_status')));
SELECT pg_temp.ok('and it did move there', (SELECT count(*) = 4 FROM vehicles WHERE updated_at IS NOT NULL AND id IN (pg_temp.v(2), pg_temp.v(3), pg_temp.v(6), pg_temp.v(7))));

-- Again, and other writers ------------------------------------------------------------------------------------------
INSERT INTO snap SELECT 'after', v.id, to_jsonb(v), v.xmin::text FROM vehicles v;
SELECT pg_temp.ok('the same call again writes nothing', pg_temp.fix((SELECT jsonb_agg(pg_temp.r(n, 53500)) FROM generate_series(1, 9) n)) ->> 'noop' = '9'
  AND (SELECT count(*) = 9 FROM auction_event_result_corrections));
SELECT public.vehicle_sale_carry_tick(300, 0);
SELECT pg_temp.ok('and no car is written', bool_and(pg_temp.same(n, 'after'))) FROM generate_series(1, 9) n;
SELECT pg_temp.ok('a lot stored sold by any other writer still projects at once', (SELECT sale_price = 53500 AND high_bid = 53500 AND sale_status = 'sold' FROM vehicles WHERE id = pg_temp.v(31)));

-- The undo ----------------------------------------------------------------------------------------------------------
-- since the batch: somebody corrected lot 3; somebody corrected car 7
UPDATE auction_events SET winning_bid = 53000, high_bid = 53000 WHERE id = pg_temp.e(3);
DELETE FROM vehicle_sale_carry_queue;
SELECT public.correct_vehicle_sale_provenance_batch(jsonb_build_array(jsonb_build_object('vehicle_id', pg_temp.v(7),
  'source', '{"type":"receipt","ref":"receipt/1"}'::jsonb, 'corrections', '{"sale_price":{"value":"52000","expected":"53500"}}'::jsonb)), 'owner', 'the receipt says so');
INSERT INTO snap SELECT 'undo', v.id, to_jsonb(v), v.xmin::text FROM vehicles v;
INSERT INTO res SELECT 'undo', public.undo_auction_event_result('b1', 'contract');
SELECT pg_temp.ok('eight of nine lots go back', (SELECT r ->> 'lots_restored' = '8' AND r ->> 'still_standing' = '1' FROM res WHERE k = 'undo'));
SELECT pg_temp.ok('a lot changed since is left and listed', pg_temp.lot(3) LIKE 'sold|53000|53000|%'
  AND (SELECT r -> 'lots_left' = jsonb_build_array(jsonb_build_object('event_id', pg_temp.e(3), 'why', 'lot_changed_since')) FROM res WHERE k = 'undo'));
SELECT pg_temp.ok('the lots are as they were, stamp included', bool_and(public.auction_event_result_columns(a) = c.old_row)) FROM auction_events a
  JOIN auction_event_result_corrections c ON c.auction_event_id = a.id WHERE a.id IN (SELECT pg_temp.e(n) FROM unnest(ARRAY[1,2,4,5,6,7,8,9]) n);
SELECT pg_temp.ok('the cars the batch moved are as they were', (SELECT r ->> 'cars_restored' = '2' FROM res WHERE k = 'undo') AND pg_temp.car(2) = '41000|2022-03-01|sold' AND pg_temp.car(6) = '-|-|sold'
  AND (SELECT auction_outcome IS NULL FROM vehicles WHERE id = pg_temp.v(6)));
SELECT pg_temp.ok('a car changed since is left and listed', pg_temp.same(7, 'undo')
  AND (SELECT r -> 'cars_left' = jsonb_build_array(jsonb_build_object('event_id', pg_temp.e(7), 'vehicle_id', pg_temp.v(7), 'why', 'car_changed_since')) FROM res WHERE k = 'undo'));
SELECT pg_temp.ok('a car the batch never moved is not written', bool_and(pg_temp.same(n, 'undo'))) FROM unnest(ARRAY[1, 3, 4, 5, 8, 9]) n;
SELECT public.vehicle_sale_carry_tick(300, 0);
SELECT pg_temp.ok('the carry job leaves the undone cars alone', pg_temp.car(2) = '41000|2022-03-01|sold' AND pg_temp.car(6) = '-|-|sold');
SELECT pg_temp.ok('a second undo has only the changed lot left', public.undo_auction_event_result('b1', 'contract') ->> 'lots_restored' = '0');
DO $$ BEGIN
  PERFORM public.undo_auction_event_result('nope', 'contract'); RAISE EXCEPTION 'undid an unknown batch' USING ERRCODE = 'XX000';
EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE '%no standing correction%' THEN RAISE; END IF;
END $$;

-- and the repair can land again after an undo
SELECT pg_temp.ok('landed again under a new label', pg_temp.fix(jsonb_build_array(pg_temp.r(2, 53500), pg_temp.r(6, 53500)), 'b2') ->> 'corrected' = '2');
SELECT public.vehicle_sale_carry_tick(300, 0);
SELECT pg_temp.ok('the cars follow again', pg_temp.car(2) = '53500|2024-06-10|sold' AND pg_temp.car(6) = '53500|2024-06-10|sold');
SELECT pg_temp.ok('and that batch comes back out', public.undo_auction_event_result('b2', 'contract') ->> 'cars_restored' = '2');
SELECT pg_temp.ok('to the first values', pg_temp.car(2) = '41000|2022-03-01|sold' AND pg_temp.car(6) = '-|-|sold');

-- A sale somebody corrected away with a source: the lot is repaired, the car waits for a person -----------------------
SELECT pg_temp.ok('three more lots corrected', pg_temp.fix((SELECT jsonb_agg(pg_temp.r(n, 53500)) FROM generate_series(25, 27) n), 'b3') ->> 'corrected' = '3');
SELECT public.vehicle_sale_carry_tick(300, 0);
SELECT pg_temp.ok('a price or a status corrected away stays away, held with its reason, and the car is not written', bool_and(pg_temp.same(n)
  AND (SELECT verdict = 'held_sale_was_corrected_away' FROM vehicle_sale_carry_held WHERE vehicle_id = pg_temp.v(n)))) FROM generate_series(25, 26) n;
SELECT pg_temp.ok('without one, the car is marked sold', pg_temp.car(27) = '53500|2024-06-10|sold');

-- The open auction mark ---------------------------------------------------------------------------------------------
-- The sale writer ends it without a note when it settles a car (20261230235400). 40: open, settled by the batch. 41: open and without
-- a close, so it stays open; the close is filled in later, and the undo's own write ends it. 42: ended by the batch, then corrected by
-- somebody with a source, twice. 43: ended before. 44: listed again since. 45, 46: already sold at another price, so the batch does not end
-- the mark; somebody else ends that of 46.
INSERT INTO vehicles (id, year, make, model, sale_price, sale_date, sale_status, auction_outcome, auction_status, auction_end_date, is_for_sale, listing_url)
SELECT pg_temp.v(n), 1990, 'Ferrari', 'Testarossa', CASE WHEN n >= 45 THEN 41000 END, CASE WHEN n >= 45 THEN date '2022-03-01' END,
       CASE WHEN n >= 45 THEN 'sold' ELSE 'bid_to' END, CASE WHEN n >= 45 THEN 'sold' ELSE 'bid_to' END,
       CASE WHEN n IN (43, 44) THEN 'ended' ELSE 'active' END, CASE WHEN n <> 41 THEN '2024-06-10T19:00:00Z' END, false, pg_temp.u(n)
  FROM generate_series(40, 46) n;
INSERT INTO auction_events (id, vehicle_id, source, source_url, outcome, high_bid, winning_bid, auction_end_date)
SELECT pg_temp.e(n), pg_temp.v(n), 'bat', pg_temp.u(n), 'bid_to', 53500, NULL, '2024-06-10 19:00Z' FROM generate_series(40, 46) n;
SELECT public.vehicle_sale_carry_tick(300, 0);
INSERT INTO snap SELECT 'mark', v.id, to_jsonb(v), v.xmin::text FROM vehicles v;
SELECT pg_temp.ok('seven lots corrected', pg_temp.fix((SELECT jsonb_agg(pg_temp.r(n, 53500)) FROM generate_series(40, 46) n), 'mark') ->> 'corrected' = '7');
SELECT public.vehicle_sale_carry_tick(300, 0);
SELECT pg_temp.ok('all seven cars show the sale', bool_and(pg_temp.car(n) = '53500|2024-06-10|sold')) FROM generate_series(40, 46) n;
SELECT pg_temp.ok('and the mark ended where it was open, had a close and the car was settled', string_agg(right(id::text, 2) || ':' || auction_status, ' ' ORDER BY id)
  = '40:ended 41:active 42:ended 43:ended 44:ended 45:active 46:active') FROM vehicles WHERE id IN (SELECT pg_temp.v(n) FROM generate_series(40, 46) n);
UPDATE vehicles SET auction_end_date = '2024-06-10T19:00:00Z' WHERE id = pg_temp.v(41);
UPDATE vehicles SET auction_status = 'active', auction_end_date = (now() + interval '5 days')::text WHERE id = pg_temp.v(44);
UPDATE vehicles SET auction_status = 'ended' WHERE id = pg_temp.v(46);
SELECT public.correct_vehicle_sale_provenance_batch(jsonb_build_array(jsonb_build_object('vehicle_id', pg_temp.v(42),
  'source', '{"type":"receipt","ref":"receipt/2"}'::jsonb, 'corrections', jsonb_build_object('auction_status', jsonb_build_object('value', x.value)))), 'owner', 'checked')
  FROM (VALUES ('cancelled'), ('ended')) x(value);
INSERT INTO res SELECT 'mark', public.undo_auction_event_result('mark', 'contract');
SELECT pg_temp.ok('five of seven go back, with their cars', (SELECT r ->> 'lots_restored' = '5' AND r ->> 'cars_restored' = '5' FROM res WHERE k = 'mark'));
SELECT pg_temp.ok('a car listed again since, or ended by somebody else, is left with its lot, and says why', (SELECT r -> 'lots_left' = jsonb_build_array(
  jsonb_build_object('event_id', pg_temp.e(44), 'why', 'car_not_as_before: auction_status'),
  jsonb_build_object('event_id', pg_temp.e(46), 'why', 'car_not_as_before: auction_status')) FROM res WHERE k = 'mark') AND pg_temp.car(44) = '53500|2024-06-10|sold' AND pg_temp.lot(44) LIKE 'sold|53500|%');
-- every column, not only the sale: the notes and the clock are all that may differ
CREATE FUNCTION pg_temp.differs(n integer) RETURNS text LANGUAGE sql STABLE AS $$
  SELECT coalesce(string_agg(a.key || '=' || a.value, ' ' ORDER BY a.key), '') FROM vehicles v JOIN snap s ON s.id = v.id AND s.at = 'mark', jsonb_each(to_jsonb(v)) a
   WHERE v.id = pg_temp.v(n) AND a.value IS DISTINCT FROM s.j -> a.key AND a.key NOT IN ('updated_at', 'provenance_metadata') $$;
SELECT pg_temp.ok('car ' || n || ' is back in every column', pg_temp.differs(n) = '') FROM unnest(ARRAY[40, 43, 45]) n;
SELECT pg_temp.ok('the undo''s own write does not leave a mark ended', pg_temp.differs(41) = 'auction_end_date="2024-06-10T19:00:00Z"');
SELECT pg_temp.ok('a mark somebody corrected since stays theirs', pg_temp.differs(42) = 'auction_status="ended"');
SELECT pg_temp.ok('the reopened mark is cited to the undo', (SELECT c ->> 'original' = 'ended' AND c ->> 'corrected' = 'active' AND c #>> '{source,type}' = 'auction_event_result_undo'
  FROM vehicles v, jsonb_array_elements(v.provenance_metadata -> 'sale_provenance_corrections') c WHERE v.id = pg_temp.v(40) AND c ->> 'field' = 'auction_status'));
SELECT public.vehicle_sale_carry_tick(300, 0);
SELECT pg_temp.ok('the carry job leaves them alone', pg_temp.differs(40) = '' AND pg_temp.differs(45) = '');
SELECT pg_temp.ok('and the lot lands again', pg_temp.fix(jsonb_build_array(pg_temp.r(40, 53500)), 'mark2') ->> 'corrected' = '1');
SELECT public.vehicle_sale_carry_tick(300, 0);
SELECT pg_temp.ok('with the same result', pg_temp.car(40) = '53500|2024-06-10|sold' AND (SELECT auction_status = 'ended' FROM vehicles WHERE id = pg_temp.v(40)));
SELECT pg_temp.ok('and comes back out again', public.undo_auction_event_result('mark2', 'contract') ->> 'cars_restored' = '1');
SELECT pg_temp.ok('in every column', pg_temp.differs(40) = '');

-- Closed to everyone but the service role ---------------------------------------------------------------------------
SELECT pg_temp.ok('service role only', bool_and(NOT has_function_privilege(r, f, 'EXECUTE')) AND bool_and(NOT has_table_privilege(r, 'public.auction_event_result_corrections', 'SELECT')))
FROM unnest(ARRAY['anon', 'authenticated']) r, unnest(ARRAY['public.correct_auction_event_result(jsonb,text,text)', 'public.undo_auction_event_result(text,text,integer)']) f;
SELECT pg_temp.ok('the service role reads the table and never writes it', has_table_privilege('service_role', 'public.auction_event_result_corrections', 'SELECT')
  AND NOT has_table_privilege('service_role', 'public.auction_event_result_corrections', 'INSERT, UPDATE, DELETE'));

\ir ../rollbacks/20261231005330_undo_restores_auction_status_down.sql
\ir ../rollbacks/20261231003900_correct_auction_event_result_down.sql
SELECT pg_temp.ok('the undo of the file restores both live bodies', (SELECT md5(prosrc) = 'b08e6e02d9a140d0a5e0896e2cfda5e3' FROM pg_proc WHERE proname = 'trg_project_bat_result_to_vehicle')  -- gitleaks:allow
  AND (SELECT md5(prosrc) = 'f3be32673a6208c9579ed1b50616c481' FROM pg_proc WHERE proname = 'vehicle_sale_carry_plan'));  -- gitleaks:allow

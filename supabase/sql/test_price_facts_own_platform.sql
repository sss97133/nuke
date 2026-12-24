-- vehicle_price_facts finds a changed asking price from its receipts and names the event's own platform
-- (20261225003200). Runs in a disposable database; every row is synthetic.
\set ON_ERROR_STOP on
DO $$ DECLARE r text; BEGIN
  FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I', r); END IF;
  END LOOP;
END $$;
SET timezone = 'UTC';
\ir helpers/price_facts_own_platform_fixture.sql
GRANT EXECUTE ON FUNCTION public.vehicle_price_facts(uuid[]) TO anon;

-- One car per case. n is the case; the item id is 100000000000 + n.
CREATE FUNCTION pg_temp.car(n int, platform text, history_source text, note text) RETURNS void LANGUAGE plpgsql AS $f$
DECLARE
  k text := lpad(n::text, 12, '0');
  car uuid := ('10000000-0000-0000-0000-' || k)::uuid;
  obs uuid := ('20000000-0000-0000-0000-' || k)::uuid;
  ev uuid := ('30000000-0000-0000-0000-' || k)::uuid;
  snap text := '50000000-0000-0000-0000-' || k;
  item text := (100000000000 + n)::text;
  url text := 'https://www.ebay.com/itm/' || item;
  t text := '2026-01-03T19:11:23.121Z';
BEGIN
  INSERT INTO vehicles (id, sale_status, asking_price, is_for_sale, listing_url, canonical_platform, notes)
  VALUES (car, 'available', 20000, false, url, 'first_platform', note);
  -- ALLOW_RAW_TESTIMONY_WRITE: a synthetic row in a disposable test database
  INSERT INTO vehicle_observations (id, vehicle_id, kind, observed_at, extraction_method, source_url)
  VALUES (obs, car, 'listing', '2026-01-01', 'ebay_browse_api_v1', url);
  INSERT INTO vehicle_events (id, vehicle_id, source_platform, source_url, source_listing_id, event_type, event_status,
                              current_price, currency_code, metadata)
  VALUES (ev, car, platform, url, item, 'listing', 'active', 17000, 'USD', jsonb_build_object(
    'item_id', 'v1|' || item || '|0', 'observation_id', obs, 'price_kind', 'buy_it_now', 'currency', 'USD',
    'buying_options', '["FIXED_PRICE"]'::jsonb, 'price_snapshot_id', snap,
    'price_original', '{"amount":17000,"currency":"USD","converted":false}'::jsonb,
    'price_changed_at', t, 'source_observed_at', t, 'last_checked_at', t));
  INSERT INTO vehicle_price_history (vehicle_id, price_type, value, source, as_of, proof_type, proof_url, notes)
  VALUES (car, 'asking', 20000, history_source, '2026-01-01', 'listing', url, NULL),
         (car, 'asking', 17000, history_source, t::timestamptz, 'listing', url, 'ebay item ' || item || ' search page ' || snap);
  INSERT INTO classified_asks_live (vehicle_id, event_id, source_platform, current_price, witnessed_at, live_until, observation_id, card)
  VALUES (car, ev, platform, 17000, t::timestamptz, now() + interval '1 hour', obs,
          jsonb_build_object('url', url, 'price_kind', 'buy_it_now'));
END $f$;
-- A second car whose event holds case n's item URL.
CREATE FUNCTION pg_temp.rival(n int, platform text) RETURNS void LANGUAGE plpgsql AS $f$
DECLARE other uuid := ('40000000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid;
BEGIN
  INSERT INTO vehicles (id, sale_status) VALUES (other, 'available');
  INSERT INTO vehicle_events (id, vehicle_id, source_platform, source_url, event_type)
  VALUES (other, other, platform, 'https://ebay.com/itm/' || (100000000000 + n), 'listing');
END $f$;

SELECT pg_temp.car(1, 'ebay_motors', 'ebay_motors', 'every receipt');
SELECT pg_temp.car(2, 'ebay_motors', 'ebay_motors', 'another car holds the same item');
SELECT pg_temp.rival(2, 'ebay_motors');
SELECT pg_temp.car(3, 'ebay_motors', 'elsewhere', 'the price history came from another platform');
SELECT pg_temp.car(4, 'ebay_motors', 'ebay_motors', 'off the board');
DELETE FROM classified_asks_live WHERE vehicle_id = '10000000-0000-0000-0000-000000000004';
SELECT pg_temp.car(5, 'ebay_motors', 'ebay_motors', 'sold');
UPDATE vehicles SET sale_status = 'sold', sale_price = 18000, sale_date = '2026-01-05' WHERE id = '10000000-0000-0000-0000-000000000005';
SELECT pg_temp.car(6, 'ebay_motors', 'ebay_motors', 'flagged as the wrong car');
UPDATE vehicle_events SET identity_check = 'mismatch' WHERE id = '30000000-0000-0000-0000-000000000006';
INSERT INTO vehicles (id, sale_status, asking_price, listing_url, canonical_platform)
VALUES ('10000000-0000-0000-0000-000000000007', 'for_sale', 9000, 'https://example.com/a', 'a_dealer');
-- The same receipts under another platform name, and a rival under another platform name.
SELECT pg_temp.car(8, 'second_name', 'second_name', 'every receipt, another platform name');
SELECT pg_temp.car(9, 'ebay_motors', 'ebay_motors', 'another platform name holds the same item');
SELECT pg_temp.rival(9, 'second_name');
SELECT pg_temp.car(10, 'second_name', 'ebay_motors', 'event and history name different platforms');

-- A sale whose day was corrected from the house's own page: the answer cites that page, not the older listing URL.
-- ALLOW_RAW_TESTIMONY_WRITE: synthetic rows in a disposable test database
CREATE FUNCTION pg_temp.corrected(n int, platform text) RETURNS void LANGUAGE plpgsql AS $f$
DECLARE
  car uuid := ('10000000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid;
  ev uuid := ('30000000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid;
  page text := 'https://barrett-jackson.com/a-city/docket/vehicle/a-car-' || n;
BEGIN
  INSERT INTO vehicles (id, sale_status, auction_outcome, canonical_outcome, canonical_platform, is_for_sale, sale_price, sale_date,
                        listing_url, provenance_metadata)
  VALUES (car, 'sold', 'sold', 'sold', 'barrett-jackson', false, 50000, '2026-01-20', 'https://example.com/old-page',
    jsonb_build_object('sale_provenance_corrections', jsonb_build_array(jsonb_build_object(
      'field', 'sale_date', 'corrected', '2026-01-20', 'source', jsonb_build_object(
        'basis', 'retained_bj_lot_run_day_v1', 'type', 'listing_page_snapshot', 'run_day', '2026-01-20', 'reported_amount', 50000,
        'currency', 'USD', 'amount_basis', 'house_published', 'lot_number', '77', 'ref', page, 'event_id', ev,
        'snapshot_id', 's', 'html_sha256', repeat('a', 64))))));
  INSERT INTO vehicle_events (id, vehicle_id, source_platform, source_url, event_type, event_status, final_price, currency_code, lot_number)
  VALUES (ev, car, platform, page, 'auction', 'sold', 50000, 'USD', '77');
END $f$;
SELECT pg_temp.corrected(11, 'barrettjackson');
SELECT pg_temp.corrected(12, 'second_name');

CREATE FUNCTION pg_temp.answers() RETURNS SETOF jsonb LANGUAGE sql AS
$$ SELECT to_jsonb(f) FROM public.vehicle_price_facts(ARRAY(SELECT id FROM public.vehicles)) f $$;
CREATE FUNCTION pg_temp.answer(n int) RETURNS jsonb LANGUAGE sql AS
$$ SELECT to_jsonb(f) FROM public.vehicle_price_facts(ARRAY[('10000000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid]) f $$;
CREATE FUNCTION pg_temp.body() RETURNS text LANGUAGE sql AS
$$ SELECT md5(prosrc) || xmin::text || proacl::text FROM pg_proc WHERE oid = 'public.vehicle_price_facts(uuid[])'::regprocedure $$;

CREATE TEMP TABLE before_answers AS SELECT a FROM pg_temp.answers() a;
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM before_answers) = (SELECT count(*) FROM vehicles), 'every car answers';
  ASSERT pg_temp.answer(1) @> '{"ask_amount":17000,"platform":"ebay_motors","price_kind":"ask"}', 'the fixture reaches the block';
  ASSERT pg_temp.answer(8) @> '{"ask_amount":20000,"platform":"first_platform"}', 'the old body ignores another platform name';
  ASSERT pg_temp.answer(9) @> '{"ask_amount":17000}', 'the old body ignores a rival under another platform name';
  ASSERT pg_temp.answer(11)->>'source_url' LIKE '%/docket/vehicle/a-car-11', 'the fixture reaches the corrected-sale block';
  ASSERT pg_temp.answer(12)->>'source_url' = 'https://example.com/old-page', 'the old body ignores the cited event there too';
END $$;

\ir ../migrations/20261225003200_price_facts_ask_names_its_own_platform.sql
DO $$ BEGIN
  ASSERT NOT EXISTS (
    SELECT FROM before_answers b FULL JOIN pg_temp.answers() n(a) ON n.a->>'vehicle_id' = b.a->>'vehicle_id'
    WHERE n.a IS DISTINCT FROM b.a AND coalesce(n.a, b.a)->>'vehicle_id' NOT IN
      ('10000000-0000-0000-0000-000000000008', '10000000-0000-0000-0000-000000000009',
       '10000000-0000-0000-0000-000000000012')), 'only cases 8, 9 and 12 change';
  ASSERT pg_temp.answer(2) @> '{"ask_amount":20000}', 'a second car with the item withholds it';
  ASSERT pg_temp.answer(3) @> '{"ask_amount":20000}', 'the history must name the event''s platform';
  ASSERT pg_temp.answer(4) @> '{"ask_amount":17000,"outcome":"unknown","price_kind":null}', 'off the board is not a current offer';
  ASSERT pg_temp.answer(5) @> '{"price_kind":"sold","price_amount":18000}', 'a sale still wins';
  ASSERT pg_temp.answer(6) @> '{"ask_amount":20000}', 'the wrong car gives no price';
  ASSERT pg_temp.answer(8) @> '{"ask_amount":17000,"platform":"second_name","price_kind":"ask"}', 'the answer names its own platform';
  ASSERT pg_temp.answer(9) @> '{"ask_amount":20000}', 'a rival under any platform name withholds it';
  ASSERT pg_temp.answer(10) @> '{"ask_amount":20000,"platform":"first_platform"}', 'event and history must agree';
  ASSERT pg_temp.answer(12)->>'source_url' LIKE '%/docket/vehicle/a-car-12', 'the cited event is used by its id and page';
  ASSERT has_function_privilege('anon', 'public.vehicle_price_facts(uuid[])', 'EXECUTE'), 'grants kept';
END $$;

-- A second run writes nothing.
SELECT pg_temp.body() AS once \gset
\ir ../migrations/20261225003200_price_facts_ask_names_its_own_platform.sql
SELECT :'once' = pg_temp.body() AS same \gset
\if :same
\else
  DO $$ BEGIN RAISE EXCEPTION 'the second run wrote'; END $$;
\endif

-- The undo gives production's earlier body, which answers as main's does; the migration then starts from that body too.
\ir revert_20261225003200_price_facts_ask_names_its_own_platform.sql
DO $$ BEGIN
  ASSERT (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.vehicle_price_facts(uuid[])'::regprocedure)
         = 'f6d764498225fff0c49e9f60b3843db3', 'the undo restores production''s body';
  ASSERT NOT EXISTS ((SELECT a FROM before_answers) EXCEPT (SELECT a FROM pg_temp.answers() a)), 'the undo restores every answer';
END $$;
\ir ../migrations/20261225003200_price_facts_ask_names_its_own_platform.sql
DO $$ BEGIN ASSERT pg_temp.answer(8) @> '{"platform":"second_name"}', 'applies over production''s body'; END $$;

-- An unknown body is refused and left alone.
DO $$ BEGIN
  EXECUTE replace(pg_get_functiondef('public.vehicle_price_facts(uuid[])'::regprocedure), 'LIMIT 1', 'LIMIT 2');
END $$;
SELECT pg_temp.body() AS unknown \gset
\set ON_ERROR_STOP off
\ir ../migrations/20261225003200_price_facts_ask_names_its_own_platform.sql
ROLLBACK;
\ir revert_20261225003200_price_facts_ask_names_its_own_platform.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT :'unknown' = pg_temp.body() AS same \gset
\if :same
  \echo 'price_facts_own_platform: ok'
\else
  DO $$ BEGIN RAISE EXCEPTION 'an unknown body was overwritten'; END $$;
\endif

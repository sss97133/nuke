-- Contract for 20261213053900_vehicle_parse_repair_queue in a fresh dm_refinement_* database: stub vehicles, events, cron
-- and the two writers, apply the migration, then check what the rules propose, that the sweep queues each once and
-- walks to the end, and that the tick records each writer's answer.
\set ON_ERROR_STOP on
DO $guard$ BEGIN
  IF current_database() !~ '^dm_refinement_' THEN RAISE EXCEPTION 'test_vehicle_parse_repair: disposable database only'; END IF;
END $guard$;
DO $roles$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
END $roles$;
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, year integer, make text, model text, vin text, sale_price numeric,
  asking_price numeric, title text, body_style text, auction_source text, discovery_url text, listing_url text,
  listing_kind text DEFAULT 'vehicle', deleted_at timestamptz, merged_into_vehicle_id uuid REFERENCES public.vehicles(id));
CREATE TABLE public.vehicle_events (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), source_platform text,
  source_url text, metadata jsonb);
CREATE TABLE public.platform_config (config_key text PRIMARY KEY, config_value jsonb);
INSERT INTO public.platform_config VALUES ('auction_close_yield', '{"jobs": ["listing-obs-backfill"]}');
CREATE FUNCTION public.auction_close_yield(p_job text) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT false $$;
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid serial, jobname text, schedule text, command text);
CREATE FUNCTION cron.schedule(p_name text, p_schedule text, p_command text) RETURNS bigint LANGUAGE sql AS $$
  INSERT INTO cron.job (jobname, schedule, command) VALUES (p_name, p_schedule, p_command) RETURNING 1::bigint $$;
CREATE FUNCTION cron.unschedule(p_id bigint) RETURNS boolean LANGUAGE sql AS $$ DELETE FROM cron.job WHERE jobid = p_id RETURNING true $$;
-- writer stubs: apply the correction the way the live writers answer
CREATE FUNCTION public.correct_vehicle_sale_provenance_batch(p_rows jsonb, p_asserted_by text, p_reason text) RETURNS jsonb
LANGUAGE plpgsql AS $$
DECLARE r jsonb := p_rows -> 0; v public.vehicles%ROWTYPE; c jsonb := r -> 'corrections'; n int := 0;
BEGIN
  IF (r -> 'source' ->> 'ref') IS NULL THEN RAISE EXCEPTION 'no source ref'; END IF;
  SELECT * INTO v FROM public.vehicles WHERE id = (r ->> 'vehicle_id')::uuid;
  IF v.make = 'Raises' THEN RAISE EXCEPTION 'writer refused this row'; END IF;
  IF c ? 'listing_kind' THEN
    IF v.listing_kind IS DISTINCT FROM (c -> 'listing_kind' ->> 'expected') THEN
      RETURN jsonb_build_object('vehicles_corrected', 0, 'stale', jsonb_build_array(1), 'missing', '[]'::jsonb);
    END IF;
    UPDATE public.vehicles SET listing_kind = c -> 'listing_kind' ->> 'value' WHERE id = v.id; n := 1;
  END IF;
  IF c ? 'sale_price' THEN UPDATE public.vehicles SET sale_price = (c -> 'sale_price' ->> 'value')::numeric WHERE id = v.id; n := 1; END IF;
  IF c ? 'asking_price' THEN UPDATE public.vehicles SET asking_price = (c -> 'asking_price' ->> 'value')::numeric WHERE id = v.id; n := 1; END IF;
  RETURN jsonb_build_object('vehicles_corrected', n, 'stale', '[]'::jsonb, 'missing', '[]'::jsonb);
END $$;
CREATE FUNCTION public.correct_vehicle_vin(p_vehicle_id uuid, p_expected text, p_value text, p_source jsonb, p_reason text) RETURNS jsonb
LANGUAGE plpgsql AS $$
BEGIN
  IF p_value IS NULL AND coalesce(p_source ->> 'finding', '') = '' THEN RAISE EXCEPTION 'retraction needs a finding'; END IF;
  UPDATE public.vehicles SET vin = p_value WHERE id = p_vehicle_id AND vin = p_expected;
  IF NOT FOUND THEN RETURN jsonb_build_object('status', 'stale'); END IF;
  RETURN jsonb_build_object('status', 'corrected');
END $$;

INSERT INTO public.vehicles (id, year, make, model, vin, sale_price, asking_price, title, body_style, auction_source, discovery_url, listing_url, listing_kind) VALUES
  ('00000000-0000-0000-0000-000000000001', 1950, 'Gibble Gas', 'Porcelain Neon', 'RADART', 20000, NULL, NULL, 'Road Art', 'mecum', 'https://mecum.com/lots/1/1950-gibble-gas-porcelain-neon', NULL, 'vehicle'),
  ('00000000-0000-0000-0000-000000000002', 1912, 'National', 'Model 337 Cash Register', NULL, 472, NULL, NULL, NULL, 'mecum', 'https://mecum.com/lots/2/1912-national-cash-register', NULL, 'vehicle'),
  ('00000000-0000-0000-0000-000000000003', 1969, 'Chevrolet', 'Camaro', NULL, 60000, NULL, NULL, 'Coupe', 'mecum', 'https://mecum.com/lots/3/1969-chevrolet-camaro', NULL, 'vehicle'),
  ('00000000-0000-0000-0000-000000000004', 2002, 'Western Golf Cart', 'Woody', '14V7661172W021871', 10030, NULL, NULL, 'Road Art', 'mecum', 'https://mecum.com/lots/4/2002-western-golf-cart-woody', NULL, 'vehicle'),
  ('00000000-0000-0000-0000-000000000005', 2016, 'GMC', 'Sierra', 'AMS33473', NULL, 59995, '2016 Gmc Sierra', NULL, 'classiccars', NULL, 'https://classiccars.com/listings/view/1988472/2016-gmc-sierra', 'vehicle'),
  ('00000000-0000-0000-0000-000000000006', 1988, 'Toyota', 'Pickup', '000000000CBL0406', NULL, 9000, NULL, NULL, 'classiccars', NULL, 'https://classiccars.com/listings/view/1/1988-toyota-pickup', 'vehicle'),
  ('00000000-0000-0000-0000-000000000007', 1972, 'Chevrolet', 'C10', 'CCE142S123456', NULL, 30000, NULL, NULL, 'classiccars', NULL, 'https://classiccars.com/listings/view/2/1972-chevrolet-c10', 'vehicle'),
  ('00000000-0000-0000-0000-000000000008', 1996, 'Toyota', 'MR2', 'SW200105778', 30250, NULL, NULL, NULL, 'cars_and_bids', 'https://carsandbids.com/auctions/9eemwnlg/1996-toyota-mr2', NULL, 'vehicle'),
  ('00000000-0000-0000-0000-000000000009', NULL, NULL, NULL, NULL, 37000000, 37000000, 'The World''s   Luxury Marketplace', NULL, 'jamesedition', 'https://www.jamesedition.com/cars/toyota/supra/2022-toyota-gr-supra-for-sale-17330334', NULL, 'vehicle'),
  ('00000000-0000-0000-0000-00000000000a', NULL, NULL, NULL, NULL, 279990, 279990, 'McLaren 720S for Sale', NULL, 'jamesedition', 'https://jamesedition.com/cars/mclaren/720s/2023-mclaren-720s-for-sale-16920597', NULL, 'vehicle'),
  ('00000000-0000-0000-0000-00000000000b', 1960, 'Raises', 'Neon', NULL, 100, NULL, NULL, 'Road Art', 'mecum', 'https://mecum.com/lots/5/1960-neon', NULL, 'vehicle');
-- Fixture rows only, in a disposable database. -- ALLOW_RAW_TESTIMONY_WRITE
INSERT INTO public.vehicle_events VALUES
  ('10000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-000000000002', 'mecum', 'https://mecum.com/lots/2/1912-national-cash-register', '{"body_style": "Road Art"}'),
  ('10000000-0000-0000-0000-000000000003', '00000000-0000-0000-0000-000000000003', 'mecum', 'https://mecum.com/lots/3/1969-chevrolet-camaro', '{"body_style": "Coupe"}');

\i supabase/migrations/20261213053900_vehicle_parse_repair_queue.sql

DO $t$
DECLARE got jsonb; res jsonb;
BEGIN
  SELECT jsonb_object_agg(right(k.vehicle_id::text, 1), k.repair) INTO got
    FROM public.vehicle_parse_repair_candidates('00000000-0000-0000-0000-000000000000', 'ffffffff-ffff-ffff-ffff-ffffffffffff') k;
  IF got IS DISTINCT FROM '{"1": "mecum_road_art_not_a_vehicle", "2": "mecum_road_art_not_a_vehicle", "b": "mecum_road_art_not_a_vehicle",
       "5": "dealer_stock_number_in_vin", "6": "dealer_stock_number_in_vin", "9": "jamesedition_landing_page_amount"}'::jsonb THEN
    RAISE EXCEPTION 'candidates: %', got;
  END IF;
  -- the event is the citation when it carries the category
  IF (SELECT k.source ->> 'ref' FROM public.vehicle_parse_repair_candidates('00000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000002') k)
     <> 'vehicle_events/10000000-0000-0000-0000-000000000002' THEN RAISE EXCEPTION 'road art citation is not the event'; END IF;

  -- the sweep walks 4 rows a call, queues each candidate once, and finishes a pass
  res := public.vehicle_parse_repair_sweep(4);
  IF (res ->> 'queued')::int <> 2 OR (res ->> 'pass_done')::boolean THEN RAISE EXCEPTION 'first sweep: %', res; END IF;
  res := public.vehicle_parse_repair_sweep(4);
  res := public.vehicle_parse_repair_sweep(4);
  IF NOT (res ->> 'pass_done')::boolean OR (SELECT count(*) FROM public.vehicle_parse_repair_queue) <> 6 THEN
    RAISE EXCEPTION 'pass not finished with 6 queued: % / %', res, (SELECT count(*) FROM public.vehicle_parse_repair_queue);
  END IF;
  IF (SELECT passes_done FROM public.vehicle_parse_repair_cursor) <> 1 THEN RAISE EXCEPTION 'pass not counted'; END IF;

  -- a row that moved before the tick reads as stale; a writer that raises is recorded, the rest still apply
  UPDATE public.vehicles SET listing_kind = 'non_vehicle_item' WHERE id = '00000000-0000-0000-0000-000000000002';
  res := public.vehicle_parse_repair_tick(100);
  IF res IS DISTINCT FROM '{"applied": 4, "stale": 1, "refused": 1}'::jsonb THEN RAISE EXCEPTION 'tick: %', res; END IF;
  IF (SELECT listing_kind FROM public.vehicles WHERE id = '00000000-0000-0000-0000-000000000001') <> 'non_vehicle_item'
     OR (SELECT vin FROM public.vehicles WHERE id = '00000000-0000-0000-0000-000000000005') IS NOT NULL
     OR (SELECT vin FROM public.vehicles WHERE id = '00000000-0000-0000-0000-000000000007') IS NULL
     OR (SELECT vin FROM public.vehicles WHERE id = '00000000-0000-0000-0000-000000000008') IS NULL
     OR (SELECT sale_price FROM public.vehicles WHERE id = '00000000-0000-0000-0000-000000000009') IS NOT NULL
     OR (SELECT asking_price FROM public.vehicles WHERE id = '00000000-0000-0000-0000-000000000009') IS NOT NULL
     OR (SELECT sale_price FROM public.vehicles WHERE id = '00000000-0000-0000-0000-00000000000a') <> 279990
     OR (SELECT listing_kind FROM public.vehicles WHERE id = '00000000-0000-0000-0000-000000000004') <> 'vehicle' THEN
    RAISE EXCEPTION 'vehicles after the tick are wrong';
  END IF;
  IF (SELECT result ->> 'error' FROM public.vehicle_parse_repair_queue WHERE status = 'refused') NOT LIKE '%writer refused%' THEN
    RAISE EXCEPTION 'the refusal was not kept';
  END IF;
  -- nothing is proposed twice, and a second tick has nothing to do
  PERFORM public.vehicle_parse_repair_sweep(100);
  IF (SELECT count(*) FROM public.vehicle_parse_repair_queue) <> 6 OR public.vehicle_parse_repair_tick(100) <> '{}'::jsonb THEN
    RAISE EXCEPTION 'a repair was proposed or applied twice';
  END IF;
  IF (SELECT count(*) FROM cron.job WHERE jobname IN ('vehicle-parse-repair', 'vehicle-parse-repair-sweep') AND command LIKE 'SET client_min_messages = error;%') <> 2 THEN
    RAISE EXCEPTION 'crons not scheduled with the notice prefix';
  END IF;
  IF NOT (SELECT (config_value -> 'jobs') ? 'vehicle-parse-repair' AND (config_value -> 'jobs') ? 'listing-obs-backfill' FROM public.platform_config) THEN
    RAISE EXCEPTION 'auction_close_yield jobs list not extended';
  END IF;
END $t$;
SELECT 'test_vehicle_parse_repair: ok' AS result;

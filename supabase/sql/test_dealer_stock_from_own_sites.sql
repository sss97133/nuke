-- Empty disposable Postgres only: builds the tables this touches as they are on live, runs the migration twice, checks what it does, undoes it.
\set ON_ERROR_STOP on
SET client_min_messages = warning;
DO $$ BEGIN
  IF to_regclass('public.vehicle_events') IS NOT NULL THEN RAISE EXCEPTION 'not an empty database'; END IF;
  IF to_regrole('anon') IS NULL THEN CREATE ROLE anon; END IF;
  IF to_regrole('authenticated') IS NULL THEN CREATE ROLE authenticated; END IF;
  IF to_regrole('service_role') IS NULL THEN CREATE ROLE service_role; END IF;
END $$;
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigserial, jobname text, schedule text, command text);
CREATE FUNCTION cron.schedule(a text, b text, c text) RETURNS bigint LANGUAGE sql AS 'DELETE FROM cron.job WHERE jobname = a; INSERT INTO cron.job (jobname, schedule, command) VALUES (a, b, c) RETURNING jobid';
CREATE FUNCTION cron.unschedule(a bigint) RETURNS boolean LANGUAGE sql AS 'DELETE FROM cron.job WHERE jobid = a RETURNING true';
CREATE TABLE public.job_registry (jobname text PRIMARY KEY);
CREATE FUNCTION public.job_registry_register(a text, b text, c text, d integer, e integer, f numeric, g interval, h numeric, i text, j text, k boolean, l integer, m text)
  RETURNS void LANGUAGE sql AS 'INSERT INTO public.job_registry VALUES (a)';
CREATE FUNCTION public.safe_to_timestamptz(val text) RETURNS timestamptz LANGUAGE plpgsql IMMUTABLE AS $$ BEGIN RETURN val::timestamptz; EXCEPTION WHEN OTHERS THEN RETURN NULL; END $$;
CREATE TABLE public.vehicles (id uuid PRIMARY KEY DEFAULT gen_random_uuid());
INSERT INTO public.vehicles DEFAULT VALUES;
CREATE TABLE public.organizations (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), business_name text NOT NULL, name text, business_type text, entity_type text, website text,
  is_public boolean DEFAULT true, created_at timestamptz DEFAULT now(), city text, state text, source text);
CREATE TABLE public.organization_vehicles (organization_id uuid, vehicle_id uuid REFERENCES public.vehicles(id));
CREATE TABLE public.platform_url_host (platform_key text, host text);
INSERT INTO public.platform_url_host VALUES ('ebay_motors', 'ebay.com'), ('craigslist', 'craigslist.org');
CREATE TABLE public.observation_sources (slug text, display_name text, base_url text, species text, business_id uuid);
CREATE TABLE public.dealer_inventory_seen (dealer_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE, listing_url text NOT NULL,
  first_seen_at timestamptz NOT NULL DEFAULT now(), last_seen_at timestamptz NOT NULL DEFAULT now(), last_seen_status text NOT NULL DEFAULT 'in_stock',
  seen_count integer NOT NULL DEFAULT 1, last_seen_source_url text, PRIMARY KEY (dealer_id, listing_url),
  CONSTRAINT dealer_inventory_seen_last_seen_status_check CHECK (last_seen_status IN ('in_stock', 'sold', 'unknown')));
ALTER TABLE public.dealer_inventory_seen ENABLE ROW LEVEL SECURITY;
CREATE POLICY "Public can view dealer inventory seen" ON public.dealer_inventory_seen FOR SELECT USING (true);
GRANT ALL ON public.dealer_inventory_seen TO anon, authenticated;
CREATE TABLE public.vehicle_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid NOT NULL REFERENCES public.vehicles(id), source_organization_id uuid, source_platform text NOT NULL,
  source_url text, source_listing_id text, event_type text NOT NULL DEFAULT 'auction', event_status text NOT NULL DEFAULT 'active', current_price numeric,
  ended_at timestamptz, sold_at timestamptz, metadata jsonb, created_at timestamptz DEFAULT now(), updated_at timestamptz DEFAULT now());
CREATE INDEX ON public.vehicle_events (source_url);

-- held before the migration: a dealer with a website, one that only its source names, one nobody has a record of, an old sighting, two listings
INSERT INTO public.organizations (id, business_name, business_type, website) VALUES
  ('00000000-0000-4000-8000-000000000001', 'Held Dealer', 'dealer', 'http://www.held-dealer.com/'), ('00000000-0000-4000-8000-000000000002', 'named', 'dealer', NULL),
  ('00000000-0000-4000-8000-000000000003', 'Shop ZZ', 'auction_house', 'https://shop-zz.com');
INSERT INTO public.observation_sources VALUES ('named', 'Named', 'https://www.named-dealer.com', 'dealer', '00000000-0000-4000-8000-000000000002'),
  ('shop-zz', 'Shop ZZ', 'https://www.shop-zz.com', 'dealer', NULL), ('new-zz', 'New ZZ', 'https://cars.new-zz.com/stock', 'dealer', NULL),
  ('store', 'A Store', 'https://www.ebay.com/str/zz', 'dealer', NULL), ('club', 'A Club', 'https://club-zz.org', 'forum', NULL);
INSERT INTO public.dealer_inventory_seen (dealer_id, listing_url, first_seen_at, last_seen_at) VALUES
  ('00000000-0000-4000-8000-000000000001', 'https://www.held-dealer.com/car/1/', '2026-01-02', '2026-01-29');
INSERT INTO public.vehicle_events (vehicle_id, source_platform, source_url, source_listing_id, event_type, event_status, current_price)
  SELECT id, 'Held Dealer', 'https://www.held-dealer.com/car/1', 'h1', 'listing', 'active', 20000 FROM public.vehicles
  UNION ALL SELECT id, 'ebay_motors', 'https://www.ebay.com/itm/1', 'e1', 'listing', 'active', 1 FROM public.vehicles;

\ir ../migrations/20270102021700_dealer_stock_from_own_sites.sql
\ir ../migrations/20270102021700_dealer_stock_from_own_sites.sql

DO $t$
DECLARE j jsonb; r record;
BEGIN
  ASSERT (SELECT count(*) FROM cron.job) = 1 AND (SELECT count(*) FROM job_registry) = 1, 'one job, registered';
  ASSERT (SELECT string_agg(host || ' ' || o.business_name || ' ' || o.is_public, ', ' ORDER BY host) FROM dealer_sites s JOIN organizations o ON o.id = s.organization_id)
       = 'cars.new-zz.com New ZZ false, held-dealer.com Held Dealer true, named-dealer.com named true, shop-zz.com Shop ZZ true', 'each dealer source has one organization, and only a dealer nobody knew gets a new one';
  ASSERT (SELECT count(*) FROM organizations) = 4, 'running twice adds nothing';
  SELECT * INTO r FROM dealer_inventory_seen;
  ASSERT r.last_seen_status = 'unknown' AND r.listing_url = 'https://held-dealer.com/car/1', 'a sighting of a year ago is not stock';
  j := dealer_stock_link_tick(5);
  ASSERT (j ->> 'rows')::int = 1 AND (j ->> 'sites_left')::int = 0, 'the held listing is in stock: ' || j;
  SELECT * INTO r FROM dealer_inventory_seen;
  ASSERT r.last_seen_status = 'in_stock' AND r.first_seen_at = '2026-01-02' AND r.last_price = 20000, 'and is the same car page, still for sale, with its first day';
  ASSERT (SELECT source_organization_id FROM vehicle_events WHERE source_listing_id = 'h1') IS NULL, 'the held row itself was only read';
  UPDATE vehicle_events SET metadata = '{"read":2}' WHERE source_listing_id IN ('h1', 'e1');
  ASSERT (SELECT source_organization_id FROM vehicle_events WHERE source_listing_id = 'h1') = '00000000-0000-4000-8000-000000000001', 'read again, it names its dealer';
  ASSERT (SELECT source_organization_id FROM vehicle_events WHERE source_listing_id = 'e1') IS NULL, 'the eBay listing is not touched';
  INSERT INTO observation_sources VALUES ('later', 'Later ZZ', 'https://later-zz.com', 'dealer', NULL);
  PERFORM dealer_stock_link_tick(5);
  ASSERT EXISTS (SELECT 1 FROM dealer_sites WHERE host = 'later-zz.com'), 'a dealer reader added later joins by itself';
END $t$;

BEGIN;
DO $t$
DECLARE o uuid := gen_random_uuid(); v uuid; w uuid; r record; j jsonb; n int;
  u text := 'https://www.testdealer-zz.com/cars/'; k text := 'https://testdealer-zz.com/cars/';
BEGIN
  INSERT INTO organizations (id, business_name, business_type, website) VALUES (o, 'Test Dealer ZZ', 'dealer', 'https://www.testdealer-zz.com/inventory');
  ASSERT (SELECT organization_id FROM dealer_sites WHERE host = 'testdealer-zz.com') = o, 'a dealer with a website gets its site row';
  INSERT INTO organizations (business_name, business_type, website) VALUES ('Ebay Store ZZ', 'dealer', 'https://www.ebay.com/str/zz'), ('Sub ZZ', 'dealer', 'https://motors.ebay.com/zz');
  ASSERT NOT EXISTS (SELECT 1 FROM dealer_sites WHERE host LIKE '%ebay.com'), 'an eBay store page is never a dealer site';
  BEGIN
    INSERT INTO dealer_sites (host, organization_id) VALUES ('ebay.com', o); ASSERT false, 'marketplace host must be refused';
  EXCEPTION WHEN check_violation THEN NULL; END;

  SELECT id INTO v FROM vehicles LIMIT 1;
  -- a listing from the dealer's own site names the dealer and is in stock
  INSERT INTO vehicle_events (vehicle_id, source_platform, source_url, source_listing_id, event_type, event_status, current_price, created_at, metadata)
  VALUES (v, 'Test Dealer ZZ', u || '1/', 'zz1', 'listing', 'active', 30000, now() - interval '40 days', '{}');
  ASSERT (SELECT source_organization_id FROM vehicle_events WHERE source_listing_id = 'zz1') = o, 'event names its dealer';
  SELECT * INTO r FROM dealer_inventory_seen WHERE dealer_id = o AND listing_url = k || '1';
  ASSERT r.last_seen_status = 'in_stock' AND r.last_price = 30000, 'in stock with its price';
  -- price cut
  UPDATE vehicle_events SET current_price = 27500, metadata = jsonb_build_object('last_checked_at', now() - interval '10 days') WHERE source_listing_id = 'zz1';
  SELECT * INTO r FROM dealer_inventory_seen WHERE dealer_id = o AND listing_url = k || '1';
  ASSERT r.price_changes = 1 AND r.first_price = 30000 AND r.last_price = 27500, 'price change counted';
  -- an unrelated write changes nothing
  UPDATE vehicle_events SET metadata = metadata || '{"x":1}' WHERE source_listing_id = 'zz1';
  ASSERT (SELECT price_changes FROM dealer_inventory_seen WHERE dealer_id = o AND listing_url = k || '1') = 1, 'no second count';
  -- marketplaces never enter, whatever they say about the seller
  INSERT INTO vehicle_events (vehicle_id, source_platform, source_url, source_listing_id, event_type, event_status, current_price, metadata)
  VALUES (v, 'ebay_motors', 'https://www.ebay.com/itm/999000111', '999000111', 'listing', 'active', 1, '{"seller_username":"testdealer-zz","seller_class_claim":{"value":"likely_dealer"}}');
  ASSERT (SELECT source_organization_id FROM vehicle_events WHERE source_listing_id = '999000111') IS NULL, 'eBay row names no dealer';
  ASSERT NOT EXISTS (SELECT 1 FROM dealer_inventory_seen WHERE listing_url LIKE '%ebay.com%'), 'no eBay row in dealer stock';

  -- complete reads
  FOR n IN 2..12 LOOP PERFORM dealer_stock_seen(o, u || n, now() - interval '5 days', 'in_stock', 10000); END LOOP;
  j := dealer_stock_close('testdealer-zz.com', ARRAY[u || '2']);
  ASSERT (j ->> 'ok')::bool = false AND j ->> 'why' = 'short read', 'a broken read closes nothing: ' || j;
  j := dealer_stock_close('testdealer-zz.com', ARRAY[]::text[]);
  ASSERT (j ->> 'ok')::bool = false, 'an empty read closes nothing';
  j := dealer_stock_close('www.testdealer-zz.com', (SELECT array_agg(u || g || '/') FROM generate_series(2, 11) g) || ARRAY['https://elsewhere.com/x']);
  ASSERT (j ->> 'ok')::bool AND (j ->> 'gone')::int = 2, 'cars 1 and 12 left: ' || j;
  SELECT * INTO r FROM dealer_inventory_seen WHERE dealer_id = o AND listing_url = k || '12';
  ASSERT r.last_seen_status = 'gone' AND r.left_basis = 'not_in_full_read' AND r.left_at IS NOT NULL, 'left with its basis';
  ASSERT NOT EXISTS (SELECT 1 FROM dealer_inventory_seen WHERE listing_url LIKE '%elsewhere%'), 'another site is ignored';
  -- cars last seen long ago neither block a good read nor get a made-up leaving day; with and without www is one car
  FOR n IN 21..60 LOOP PERFORM dealer_stock_seen(o, u || n, now() - interval '300 days', 'unknown'); END LOOP;
  j := dealer_stock_close('testdealer-zz.com', (SELECT array_agg(k || g) FROM generate_series(2, 11) g) || ARRAY['http://www.testdealer-zz.com/cars/21#photos']);
  ASSERT (j ->> 'ok')::bool AND (j ->> 'gone')::int = 39 AND (j ->> 'was_in_stock')::int = 10, 'old rows are settled: ' || j;
  SELECT * INTO r FROM dealer_inventory_seen WHERE dealer_id = o AND listing_url = k || '22';
  ASSERT r.last_seen_status = 'gone' AND r.left_at IS NULL, 'no leaving day when nobody looked';
  SELECT * INTO r FROM dealer_inventory_seen WHERE dealer_id = o AND listing_url = k || '21';
  ASSERT r.full_read_at = now() AND r.last_seen_status = 'in_stock' AND r.first_seen_at < now() - interval '299 days' AND r.last_seen_source_url = 'http://www.testdealer-zz.com/cars/21#photos', 'still there, with its first day and the address as read';
  DELETE FROM dealer_inventory_seen WHERE dealer_id = o AND listing_url = k || '21';
  -- back in stock
  PERFORM dealer_stock_seen(o, u || '12', now(), 'in_stock', 9000);
  ASSERT (SELECT left_at IS NULL AND last_seen_status = 'in_stock' FROM dealer_inventory_seen WHERE dealer_id = o AND listing_url = k || '12'), 'a car seen again is back';
  -- evidence from before a complete read never brings back a car that read missed
  INSERT INTO vehicle_events (vehicle_id, source_platform, source_url, source_listing_id, event_type, event_status, created_at, metadata)
  VALUES (v, 'Test Dealer ZZ', u || '30', 'zz30', 'listing', 'active', now() - interval '2 days', '{}');
  ASSERT (SELECT last_seen_status = 'gone' AND last_seen_at > now() - interval '3 days' FROM dealer_inventory_seen WHERE dealer_id = o AND listing_url = k || '30'), 'gone stays gone on older news';
  UPDATE vehicle_events SET metadata = jsonb_build_object('last_checked_at', now() + interval '1 second') WHERE source_listing_id = 'zz30';
  ASSERT (SELECT last_seen_status = 'in_stock' FROM dealer_inventory_seen WHERE dealer_id = o AND listing_url = k || '30'), 'and comes back on newer news';
  DELETE FROM dealer_inventory_seen WHERE dealer_id = o AND listing_url = k || '30';
  -- a row written today about a page read long ago is not a sighting of today
  INSERT INTO vehicle_events (vehicle_id, source_platform, source_url, source_listing_id, event_type, event_status, metadata)
  VALUES (v, 'Test Dealer ZZ', u || 'kept', 'zzkept', 'listing', 'active', '{"source_observed_at":"2025-05-01T00:00:00Z"}');
  ASSERT (SELECT last_seen_at = '2025-05-01T00:00:00Z' FROM dealer_inventory_seen WHERE dealer_id = o AND listing_url = k || 'kept'), 'the page''s clock, not ours';
  DELETE FROM dealer_inventory_seen WHERE dealer_id = o AND listing_url = k || 'kept';
  -- an older sighting never overwrites a newer one
  PERFORM dealer_stock_seen(o, u || '12', now() - interval '60 days', 'sold', 1);
  ASSERT (SELECT last_price = 9000 AND last_seen_status = 'in_stock' AND first_seen_at < now() - interval '59 days' FROM dealer_inventory_seen WHERE dealer_id = o AND listing_url = k || '12'), 'old news changes only the first day';
  -- sold on the site
  UPDATE vehicle_events SET event_status = 'sold' WHERE source_listing_id = 'zz1';
  SELECT * INTO r FROM dealer_stock WHERE organization_id = o;
  ASSERT r.in_stock = 11 AND r.freshness = 'current' AND r.left_30d = 1, format('summary: %s in stock, %s left, %s', r.in_stock, r.left_30d, r.freshness);
  -- already sold when first read: counted as sold, with no made-up leaving day and no claim the site was read today
  INSERT INTO vehicle_events (vehicle_id, source_platform, source_url, source_listing_id, event_type, event_status, created_at, metadata)
  VALUES (v, 'Test Dealer ZZ', u || 'old', 'zzold', 'listing', 'ended', now() - interval '300 days', '{}');
  UPDATE vehicle_events SET metadata = '{"y":1}' WHERE source_listing_id = 'zzold';
  SELECT * INTO r FROM dealer_inventory_seen WHERE dealer_id = o AND listing_url = k || 'old';
  ASSERT r.last_seen_status = 'gone' AND r.left_at IS NULL AND r.last_seen_at < now() - interval '299 days', 'an old sale stays old';
  ASSERT (SELECT left_30d FROM dealer_stock WHERE organization_id = o) = 1, 'and is not counted as leaving this month';
  -- a sale read late keeps the day it was read, and does not override newer news
  INSERT INTO vehicle_events (vehicle_id, source_platform, source_url, source_listing_id, event_type, event_status, created_at, metadata)
  VALUES (v, 'Test Dealer ZZ', u || 'late', 'zzlate', 'listing', 'active', now() - interval '200 days', '{}'),
         (v, 'Test Dealer ZZ', u || 'later', 'zzlater', 'listing', 'active', now() - interval '200 days', '{}');
  PERFORM dealer_stock_seen(o, u || 'later', now(), 'in_stock');
  UPDATE vehicle_events SET event_status = 'sold', metadata = jsonb_build_object('source_observed_at', now() - interval '100 days') WHERE source_listing_id IN ('zzlate', 'zzlater');
  SELECT * INTO r FROM dealer_inventory_seen WHERE dealer_id = o AND listing_url = k || 'late';
  ASSERT r.last_seen_status = 'sold' AND r.left_at = now() - interval '100 days', 'left when it was read as sold';
  ASSERT (SELECT last_seen_status = 'in_stock' AND left_at IS NULL FROM dealer_inventory_seen WHERE dealer_id = o AND listing_url = k || 'later'), 'late news loses to newer news';
  DELETE FROM dealer_inventory_seen WHERE dealer_id = o AND listing_url = k || 'later';
  -- two car records merged: the stock row follows its listing
  INSERT INTO vehicles DEFAULT VALUES RETURNING id INTO w;
  UPDATE vehicle_events SET vehicle_id = w WHERE source_listing_id = 'zz1';
  ASSERT (SELECT vehicle_id = w AND last_seen_status = 'sold' FROM dealer_inventory_seen WHERE dealer_id = o AND listing_url = k || '1'), 'the stock row names the car that stays';
  -- a price read before a priceless complete read still counts; one from before the price held does not
  PERFORM dealer_stock_seen(o, u || 'pr', now() - interval '9 days', 'in_stock', 30000), dealer_stock_seen(o, u || 'pr', now(), 'in_stock');
  PERFORM dealer_stock_seen(o, u || 'pr', now() - interval '4 days', 'in_stock', 28000), dealer_stock_seen(o, u || 'pr', now() - interval '20 days', 'in_stock', 31000);
  SELECT * INTO r FROM dealer_inventory_seen WHERE dealer_id = o AND listing_url = k || 'pr';
  ASSERT r.last_price = 28000 AND r.price_changes = 1 AND r.price_at = now() - interval '4 days', 'newest price read';
  DELETE FROM dealer_inventory_seen WHERE dealer_id = o AND listing_url = k || 'pr';
  -- an address corrected in place, or by replacing the row, takes its stock row along; a page another listing names stays
  INSERT INTO vehicle_events (vehicle_id, source_platform, source_url, source_listing_id, event_type, event_status, metadata)
  VALUES (v, 'Test Dealer ZZ', u || 'wrong', 'zzw1', 'listing', 'active', '{}'), (v, 'Test Dealer ZZ', u || 'shared', 'zzs1', 'listing', 'active', '{}'),
         (v, 'Test Dealer ZZ', 'https://testdealer-zz.com/cars/shared/', 'zzs2', 'listing', 'active', '{}');
  UPDATE vehicle_events SET source_url = u || 'right' WHERE source_listing_id = 'zzw1';
  ASSERT (SELECT string_agg(listing_url, ',') FROM dealer_inventory_seen WHERE dealer_id = o AND listing_url IN (k || 'wrong', k || 'right')) = k || 'right', 'one page, the right one';
  DELETE FROM vehicle_events WHERE source_listing_id IN ('zzw1', 'zzs1');
  ASSERT (SELECT string_agg(listing_url, ',') FROM dealer_inventory_seen WHERE dealer_id = o AND listing_url IN (k || 'right', k || 'shared')) = k || 'shared', 'the page another listing names stays';
  ASSERT dealer_listing_key('HTTPS://WWW.Dealer-X.com/Cars/A1/?p=B#top') = 'https://dealer-x.com/Cars/A1/?p=B' AND dealer_listing_key('https://Dealer-X.com/') = 'https://dealer-x.com'
     AND dealer_listing_key('not a url') = 'not a url', 'host case is one host, path case is kept';
  INSERT INTO vehicle_events (vehicle_id, source_platform, source_url, source_listing_id, event_type, event_status, metadata) VALUES (v, 'Test Dealer ZZ', u || 'seen', 'zzseen', 'listing', 'active', '{}');
  UPDATE dealer_inventory_seen SET full_read_at = (SELECT last_full_read_at FROM dealer_sites WHERE host = 'testdealer-zz.com') WHERE dealer_id = o AND listing_url = k || 'seen';
  DELETE FROM vehicle_events WHERE source_listing_id = 'zzseen';
  ASSERT EXISTS (SELECT 1 FROM dealer_inventory_seen WHERE dealer_id = o AND listing_url = k || 'seen'), 'a page the latest complete read saw stays';
  DELETE FROM dealer_inventory_seen WHERE dealer_id = o AND listing_url = k || 'seen';
  DELETE FROM vehicle_events WHERE source_listing_id = 'zzs2';
  ASSERT NOT EXISTS (SELECT 1 FROM dealer_inventory_seen WHERE dealer_id = o AND listing_url = k || 'shared'), 'and goes with the last one';
  -- a page that does not say stays unstated until a complete read
  INSERT INTO vehicle_events (vehicle_id, source_platform, source_url, source_listing_id, event_type, event_status, metadata)
  VALUES (v, 'Test Dealer ZZ', u || 'un', 'zzun', 'listing', 'unknown', '{}');
  ASSERT (SELECT listed_unstated = 1 AND in_stock = 11 FROM dealer_stock WHERE organization_id = o), 'unstated is counted apart';
  -- a dealer row with a bad address never stops a listing from landing
  INSERT INTO vehicle_events (vehicle_id, source_platform, source_url, source_listing_id, event_type, event_status, metadata)
  VALUES (v, 'Test Dealer ZZ', 'not a url', 'zz9', 'listing', 'active', '{"last_checked_at":"rubbish"}');
  ASSERT EXISTS (SELECT 1 FROM vehicle_events WHERE source_listing_id = 'zz9'), 'a bad address still lands';
  ASSERT NOT has_table_privilege('anon', 'dealer_sites', 'select') AND NOT has_table_privilege('anon', 'dealer_stock', 'select') AND NOT has_table_privilege('anon', 'dealer_inventory_seen', 'select'), 'not public';
END $t$;
ROLLBACK;

\ir ../rollbacks/20270102021700_dealer_stock_from_own_sites_down.sql
DO $$ BEGIN
  ASSERT to_regclass('public.dealer_sites') IS NULL AND to_regclass('public.dealer_stock') IS NULL AND NOT EXISTS (SELECT 1 FROM cron.job)
     AND NOT EXISTS (SELECT 1 FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND proname LIKE '%dealer%')
     AND NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname LIKE '%dealer%'), 'the undo leaves nothing running';
  INSERT INTO public.vehicle_events (vehicle_id, source_platform, source_url, event_type) SELECT id, 'x', 'https://held-dealer.com/car/2', 'listing' FROM public.vehicles;
  RAISE WARNING 'dealer stock: all checks passed';
END $$;

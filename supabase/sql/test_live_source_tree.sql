-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable database only (stub tables, not production).
-- Contract for 20270102003401_live_source_tree.sql. Held to it here:
--   * an ad is live by classified_asks_live's own rule, or, for a source with no row there, for 7 days after it was seen;
--   * an auction lot is live while its end is ahead; with no end, for 3 days after the source last showed it open;
--   * a lot entered in a sale is upcoming while its sale day is ahead, and at a block house for 60 days with no day recorded;
--   * sold, ended and past listings, private cars, unregistered and owner_private sources are never counted or listed;
--   * a source added to the registry appears with its first listing, with no change to this code;
--   * a source with nothing open is quiet, with the day it last landed; a dealer's lots on an auction site are apart;
--   * a second run writes nothing, a closed listing leaves, a new price is followed, an empty read keeps the last fold;
--   * visitors read the two readers and nothing else.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement_* database';
  END IF;
END $$;
DO $$ DECLARE r text; BEGIN
  FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I', r); END IF;
  END LOOP;
END $$;
CREATE TYPE public.source_species AS ENUM ('timed_auction', 'block_house', 'dealer', 'classifieds',
  'auth_walled_marketplace', 'aggregator', 'media_forum_video', 'private_seller', 'owner_private');
CREATE FUNCTION public.source_species_label(p public.source_species) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT p::text $$;
CREATE FUNCTION public.source_species_groups() RETURNS jsonb LANGUAGE sql IMMUTABLE AS $$
  SELECT jsonb_agg(jsonb_build_object('species', s) ORDER BY o) FROM unnest(ARRAY['timed_auction', 'block_house', 'dealer',
    'classifieds', 'auth_walled_marketplace', 'aggregator', 'private_seller', 'owner_private']) WITH ORDINALITY g(s, o) $$;
CREATE TABLE public.organizations (id uuid PRIMARY KEY, name text, logo_url text, business_type text);
CREATE TABLE public.observation_sources (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), slug text, display_name text,
  category text, species public.source_species, base_url text, business_id uuid, market_slug text, created_at timestamptz DEFAULT now());
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, year integer, make text, model text, is_public boolean DEFAULT true,
  deleted_at timestamptz, listing_kind text);
CREATE TABLE public.vehicle_events (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), source_platform text, source_url text, event_type text,
  event_status text, started_at timestamptz, ended_at timestamptz, sold_at timestamptz, duplicate_of_event_id uuid,
  current_price numeric, high_bid numeric, currency_code text, metadata jsonb DEFAULT '{}', created_at timestamptz DEFAULT now(),
  updated_at timestamptz DEFAULT now());
CREATE TABLE public.classified_ask_sources (source_platform text PRIMARY KEY);
CREATE TABLE public.classified_asks_live (vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles(id), event_id uuid UNIQUE, source_platform text, current_price numeric,
  taste integer, seen_at timestamptz, listed_at timestamptz, ends_at timestamptz, live_until timestamptz, card jsonb DEFAULT '{}');
CREATE TABLE public.market_source_hours (hour timestamptz, source_key text, records integer, PRIMARY KEY (hour, source_key));
CREATE TABLE public.source_flow_rules (source_key text PRIMARY KEY, quiet_after interval, active boolean DEFAULT true);
CREATE TABLE public.organization_vehicles (organization_id uuid, vehicle_id uuid REFERENCES public.vehicles(id), listing_status text, hidden_from_public boolean);
CREATE TABLE public.mv_source_holdings (nslug text, level integer, episodes bigint, source_slugs text[], last_seen timestamptz);
CREATE FUNCTION public.compute_taste_score(p_title text, p_parsed_year integer, p_parsed_make text DEFAULT NULL, p_parsed_model text DEFAULT NULL,
  p_location text DEFAULT NULL) RETURNS integer LANGUAGE sql IMMUTABLE AS $$ SELECT CASE WHEN p_parsed_make = 'GMC' THEN 80 ELSE 20 END $$;
CREATE FUNCTION public.vehicle_card_images(p_vehicle_ids uuid[])
RETURNS TABLE(vehicle_id uuid, thumbnail_url text, medium_url text, image_url text, variants jsonb, is_primary boolean, created_at timestamptz)
LANGUAGE sql STABLE AS $$ SELECT u, 'https://img.test/' || u, NULL, NULL, NULL::jsonb, true, now() FROM unnest(p_vehicle_ids) u WHERE u IS NOT NULL $$;
-- The live definitions of the two helpers this migration reads and does not define (20261021193000).
CREATE FUNCTION public.browse_source_keys() RETURNS TABLE (nslug text) LANGUAGE sql STABLE SET search_path = public, pg_temp AS $fn$
  SELECT DISTINCT regexp_replace(lower(o.slug), '[^a-z0-9]', '', 'g') FROM public.observation_sources o
   WHERE o.slug IS NOT NULL AND o.market_slug IS NULL
     AND o.species::text IN ('timed_auction', 'block_house', 'dealer', 'classifieds', 'auth_walled_marketplace', 'aggregator')
     AND regexp_replace(lower(o.slug), '[^a-z0-9]', '', 'g') <> '' $fn$;
CREATE FUNCTION public.browse_source_when(p text, p_end boolean DEFAULT false) RETURNS timestamptz LANGUAGE sql STABLE STRICT
SET search_path = public, pg_temp SET TimeZone = 'UTC' AS $fn$
  SELECT CASE WHEN p_end AND btrim(p) ~ '^\d{4}-\d{2}-\d{2}$' THEN x.t + interval '1 day' - interval '1 second' ELSE x.t END
    FROM (SELECT CASE WHEN btrim(p) ~ '^\d{4}-\d{2}-\d{2}' AND pg_input_is_valid(btrim(p), 'timestamptz') THEN btrim(p)::timestamptz END AS t) x $fn$;

CREATE FUNCTION pg_temp.vid(n integer) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('00000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
CREATE FUNCTION pg_temp.eid(n integer) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('e0000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
CREATE FUNCTION pg_temp.check(ok boolean, label text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN ASSERT ok IS TRUE, label; END $$;

INSERT INTO public.organizations VALUES ('a0000000-0000-4000-8000-000000000001', 'Consigner LLC', NULL, 'dealership');
INSERT INTO public.observation_sources (slug, display_name, species, business_id, market_slug) VALUES
  ('ad-board', 'Ad Board (feed)', 'classifieds', NULL, NULL), ('ad-board-saved', 'Saved', 'classifieds', NULL, 'ad-board'),
  ('timed', 'Timed House', 'timed_auction', NULL, NULL), ('block', 'Block House', 'block_house', NULL, NULL),
  ('consigner', 'Consigner', 'dealer', 'a0000000-0000-4000-8000-000000000001', NULL),
  ('silent', 'Silent Site', 'dealer', NULL, NULL), ('never', 'Never Landed', 'dealer', NULL, NULL),
  ('ledger', 'Owner Ledger', 'owner_private', NULL, NULL), ('nospecies', 'No Species', NULL, NULL, NULL);
INSERT INTO public.classified_ask_sources VALUES ('Ad Board');
INSERT INTO public.mv_source_holdings VALUES ('timed', 0, 9, ARRAY['timed', 'Ti-Med'], now() - interval '40 days'),
  ('silent', 0, 3, ARRAY['silent'], now() - interval '90 days');
INSERT INTO public.market_source_hours VALUES (date_trunc('hour', now()) - interval '2 hours', 'adboard', 5),
  (date_trunc('hour', now()) - interval '3 days', 'adboardsaved', 2), (date_trunc('hour', now()) - interval '9 days', 'timed', 4),
  (date_trunc('hour', now()) - interval '1 day', 'block', 1);
INSERT INTO public.source_flow_rules VALUES ('adboard', interval '2 days');

INSERT INTO public.vehicles (id, year, make, model) SELECT pg_temp.vid(n), 1970 + n % 10, 'Ford', 'F-100' FROM generate_series(1, 60) n;
UPDATE public.vehicles SET make = 'GMC', model = ' K1500 ' WHERE id IN (pg_temp.vid(2), pg_temp.vid(11));
UPDATE public.vehicles SET is_public = false WHERE id = pg_temp.vid(18);

-- Ads: 1 and 2 live, 3 past the time its source's ads last.
INSERT INTO public.vehicle_events (id, vehicle_id, source_platform, source_url, event_type, event_status, current_price) VALUES
  (pg_temp.eid(1), pg_temp.vid(1), 'Ad Board', 'https://ads.test/1', 'listing', 'active', 5000),
  (pg_temp.eid(2), pg_temp.vid(2), 'Ad Board', 'https://ads.test/2', 'listing', 'unknown', 9000),
  (pg_temp.eid(3), pg_temp.vid(3), 'Ad Board', 'https://ads.test/3', 'listing', 'active', 100);
INSERT INTO public.classified_asks_live VALUES
  (pg_temp.vid(1), pg_temp.eid(1), 'Ad Board', 5000, 20, now(), now(), NULL, now() + interval '5 days', '{"city":"Reno","region":"NV"}'),
  (pg_temp.vid(2), pg_temp.eid(2), 'Ad Board', 9000, 70, now(), now() - interval '3 days', NULL, now() + interval '5 days', '{}'),
  (pg_temp.vid(3), pg_temp.eid(3), 'Ad Board', 100, 90, now() - interval '30 days', now() - interval '30 days', NULL, now() - interval '1 day', '{}');
-- Lots. 10 ends ahead; 11 under another spelling, its end in the metadata; 12 past; 13 no end, read today; 14 no end, last
-- read 4 days ago; 15 upcoming with a day; 16 pending, no day, at a block house; 17 the same at a timed house; 18 a private
-- car; 19 sold; 20 the same car twice in one sale; 21 pending with its sale day past; 22 pending, no day, 70 days old.
INSERT INTO public.vehicle_events (id, vehicle_id, source_platform, event_type, event_status, ended_at, high_bid, metadata, created_at, updated_at) VALUES
  (pg_temp.eid(10), pg_temp.vid(10), 'timed', 'auction', 'active', now() + interval '2 days', 1500, '{}', now(), now()),
  (pg_temp.eid(11), pg_temp.vid(11), 'Ti-Med', 'auction', 'live', NULL, NULL, jsonb_build_object('auction_end_date', (now() + interval '3 days')::text), now(), now() - interval '9 days'),
  (pg_temp.eid(12), pg_temp.vid(12), 'timed', 'auction', 'active', now() - interval '1 hour', 10, '{}', now(), now()),
  (pg_temp.eid(13), pg_temp.vid(13), 'timed', 'auction', 'active', NULL, 10, '{}', now(), now()),
  (pg_temp.eid(14), pg_temp.vid(14), 'timed', 'auction', 'active', NULL, 10, '{}', now(), now() - interval '4 days'),
  (pg_temp.eid(15), pg_temp.vid(15), 'block', 'auction', 'upcoming', NULL, NULL, jsonb_build_object('sale_ends_on', (current_date + 20)::text), now(), now()),
  (pg_temp.eid(16), pg_temp.vid(16), 'block', 'auction', 'pending', NULL, NULL, '{}', now() - interval '10 days', now()),
  (pg_temp.eid(17), pg_temp.vid(17), 'timed', 'auction', 'pending', NULL, NULL, '{}', now(), now()),
  (pg_temp.eid(18), pg_temp.vid(18), 'timed', 'auction', 'active', now() + interval '2 days', 10, '{}', now(), now()),
  (pg_temp.eid(19), pg_temp.vid(19), 'timed', 'auction', 'sold', now() + interval '2 days', 10, '{}', now(), now()),
  (pg_temp.eid(20), pg_temp.vid(15), 'block', 'auction', 'upcoming', NULL, NULL, jsonb_build_object('sale_ends_on', (current_date + 20)::text), now(), now() - interval '1 day'),
  (pg_temp.eid(21), pg_temp.vid(21), 'block', 'auction', 'pending', NULL, NULL, jsonb_build_object('auction_date', (current_date - 2)::text), now(), now()),
  (pg_temp.eid(22), pg_temp.vid(22), 'block', 'auction', 'pending', NULL, NULL, '{}', now() - interval '70 days', now()),
  (pg_temp.eid(23), pg_temp.vid(23), 'ledger', 'auction', 'active', now() + interval '2 days', 10, '{}', now(), now()),
  (pg_temp.eid(24), pg_temp.vid(24), 'nospecies', 'auction', 'active', now() + interval '2 days', 10, '{}', now(), now()),
  (pg_temp.eid(25), pg_temp.vid(25), 'stranger', 'auction', 'active', now() + interval '2 days', 10, '{}', now(), now());

\ir ../migrations/20270102003401_live_source_tree.sql
\ir ../migrations/20270102010042_live_source_tree_kept_ready.sql
\ir ../migrations/20270102003401_live_source_tree.sql
\ir ../migrations/20270102010042_live_source_tree_kept_ready.sql

CREATE FUNCTION pg_temp.src(p text) RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT s FROM jsonb_array_elements(public.live_source_tree_build() -> 'groups') g, jsonb_array_elements(g -> 'sources') s WHERE s ->> 'slug' = p $$;
CREATE FUNCTION pg_temp.quiet(p text) RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT s FROM jsonb_array_elements(public.live_source_tree_build() -> 'groups') g, jsonb_array_elements(g -> 'quiet') s WHERE s ->> 'slug' = p $$;

-- The dealer's cars: 10 and 15 are open at an auction, 1 is an ad, 11 is hidden, 12 has closed.
INSERT INTO public.organization_vehicles SELECT 'a0000000-0000-4000-8000-000000000001', pg_temp.vid(n), 'for_sale', n = 11 FROM unnest(ARRAY[10, 15, 1, 11, 12]) n;

-- Before the first run nothing is live, and nothing fails.
SELECT pg_temp.check((public.live_source_tree_build() ->> 'live')::int = 0, 'empty fold reads 0');
CREATE TEMP TABLE run1 AS SELECT public.live_source_listings_refresh(p_lots => true) AS r;
SELECT pg_temp.check((SELECT array_agg(event_id ORDER BY event_id) FROM public.live_source_listings) =
  ARRAY[pg_temp.eid(1), pg_temp.eid(2), pg_temp.eid(10), pg_temp.eid(11), pg_temp.eid(13), pg_temp.eid(15), pg_temp.eid(16)], 'the live listings');
SELECT pg_temp.check((SELECT r ->> 'asks' = '2' AND r ->> 'new' = '7' FROM run1), 'run 1 counts');

SELECT pg_temp.check((pg_temp.src('ad-board') ->> 'live')::int = 2 AND (pg_temp.src('ad-board') ->> 'preferred')::int = 1
  AND pg_temp.src('ad-board') ->> 'name' = 'Ad Board' AND (pg_temp.src('ad-board') ->> 'new_24h')::int = 5
  AND pg_temp.src('ad-board') ->> 'late' = 'false', 'ad board row');
SELECT pg_temp.check((pg_temp.src('timed') ->> 'bidding')::int = 3 AND (pg_temp.src('timed') ->> 'preferred')::int = 1
  AND pg_temp.src('timed') ->> 'late' = 'true', 'timed row: three open lots, nothing landed for 9 days');
SELECT pg_temp.check((pg_temp.src('block') ->> 'upcoming')::int = 2 AND (pg_temp.src('block') ->> 'undated')::int = 1, 'block row');
SELECT pg_temp.check(pg_temp.quiet('silent') ->> 'last_landed' IS NOT NULL AND pg_temp.src('silent') IS NULL, 'silent is quiet, with its day');
SELECT pg_temp.check(pg_temp.quiet('consigner') IS NULL AND pg_temp.src('consigner') IS NULL, 'a dealer live elsewhere holds nothing here');
SELECT pg_temp.check(public.live_source_tree_build()::text !~ '(Never Landed|Owner Ledger|No Species|stranger|ad-board-saved)', 'sources that never show');
SELECT pg_temp.check((public.live_source_tree_build() ->> 'live')::int = 7 AND (public.live_source_tree_build() ->> 'sources')::int = 3
  AND (public.live_source_tree_build() -> 'groups' -> 0 ->> 'species') = 'timed_auction', 'totals, largest group first');

-- Once the dealer has held something, its open lots on an auction site are printed apart and never added.
INSERT INTO public.market_source_hours VALUES (date_trunc('hour', now()) - interval '5 hours', 'consigner', 1);
SELECT pg_temp.check(EXISTS (SELECT 1 FROM jsonb_array_elements(public.live_source_tree_build() -> 'groups') g, jsonb_array_elements(g -> 'elsewhere') e
  WHERE e ->> 'slug' = 'consigner' AND e ->> 'lots' = '2') AND (public.live_source_tree_build() ->> 'live')::int = 7, 'elsewhere is apart');

-- Listings: preferred first, then newest; a make; pages; a slug in any spelling; nothing for a source that may not be browsed.
SELECT pg_temp.check((SELECT array_agg(r ->> 'event_id' ORDER BY o) FROM jsonb_array_elements(public.live_source_listings_read('Ad Board') -> 'rows')
  WITH ORDINALITY x(r, o)) = ARRAY[pg_temp.eid(2)::text, pg_temp.eid(1)::text], 'preferred first');
SELECT pg_temp.check((SELECT array_agg(r ->> 'event_id' ORDER BY o) FROM jsonb_array_elements(public.live_source_listings_read('ad-board', NULL, 'newest') -> 'rows')
  WITH ORDINALITY x(r, o)) = ARRAY[pg_temp.eid(1)::text, pg_temp.eid(2)::text], 'newest first');
SELECT pg_temp.check((public.live_source_listings_read('ad-board', 'gmc') ->> 'total')::int = 1
  AND jsonb_array_length(public.live_source_listings_read('ad-board', 'gmc') -> 'makes') = 2
  AND public.live_source_listings_read('ad-board', ' GMC ') -> 'rows' -> 0 ->> 'model' = 'K1500', 'one make, every make still named');
SELECT pg_temp.check(public.live_source_listings_read('ad-board', 'ford') -> 'rows' -> 0 @> '{"place":"Reno, NV","price":5000,"kind":"ask","preferred":false,"listing_url":"https://ads.test/1"}', 'a row');
SELECT pg_temp.check((public.live_source_listings_read('timed', NULL, 'newest', 2, 2) ->> 'total')::int = 3
  AND jsonb_array_length(public.live_source_listings_read('timed', NULL, 'newest', 2, 2) -> 'rows') = 1, 'page 2');
SELECT pg_temp.check(jsonb_array_length(public.live_source_listings_read('ledger') -> 'rows') = 0
  AND jsonb_array_length(public.live_source_listings_read(NULL) -> 'rows') = 0, 'nothing for what may not be browsed');

-- A second run writes nothing. Then: an ad closes, a bid moves, a car goes private between two runs.
SELECT pg_temp.check((SELECT r ->> 'new' = '0' AND r ->> 'gone' = '0' AND r ->> 'changed' = '0' FROM (SELECT public.live_source_listings_refresh(p_lots => true) r) x), 'run 2 is still');
DELETE FROM public.classified_asks_live WHERE event_id = pg_temp.eid(1);
UPDATE public.vehicle_events SET high_bid = 2500 WHERE id = pg_temp.eid(10);
UPDATE public.vehicles SET is_public = false WHERE id = pg_temp.vid(13);
SELECT pg_temp.check((SELECT r ->> 'gone' = '1' AND r ->> 'changed' = '1' FROM (SELECT public.live_source_listings_refresh(p_lots => true) r) x), 'run 3 follows');
SELECT pg_temp.check((SELECT price FROM public.live_source_listings WHERE event_id = pg_temp.eid(10)) = 2500, 'the new bid');
SELECT pg_temp.check(public.live_source_listings_read('timed')::text NOT LIKE '%' || pg_temp.eid(13)::text || '%', 'a private car is not listed');
UPDATE public.live_source_listings SET folded_at = now() - interval '2 days' WHERE event_id = pg_temp.eid(13);
SELECT public.live_source_listings_refresh(p_lots => true);
SELECT pg_temp.check(NOT EXISTS (SELECT 1 FROM public.live_source_listings WHERE event_id = pg_temp.eid(13)), 'and leaves the count when re-read');
UPDATE public.vehicle_events SET event_status = 'ended' WHERE id = pg_temp.eid(10);
SELECT pg_temp.check(public.live_source_listings_read('timed')::text NOT LIKE '%' || pg_temp.eid(10)::text || '%', 'a lot that closed since the fold is not listed');

-- A source registered today, with no rule and no holdings: its first ad puts it in the tree.
INSERT INTO public.observation_sources (slug, display_name, species) VALUES ('new-dealer', 'New Dealer', 'dealer');
INSERT INTO public.market_source_hours VALUES (date_trunc('hour', now()), 'newdealer', 3);
INSERT INTO public.vehicle_events (id, vehicle_id, source_platform, event_type, event_status, current_price, created_at) VALUES
  (pg_temp.eid(30), pg_temp.vid(30), 'New Dealer', 'listing', 'unknown', 42000, now()),
  (pg_temp.eid(31), pg_temp.vid(31), 'New Dealer', 'listing', 'sold', 42000, now()),
  (pg_temp.eid(32), pg_temp.vid(32), 'New Dealer', 'listing', 'active', 42000, now() - interval '8 days');
SELECT public.live_source_listings_refresh(p_lots => true);
SELECT pg_temp.check((pg_temp.src('new-dealer') ->> 'live')::int = 1, 'a new source appears by itself');
-- The same for a new auction house, known only by its registry spelling.
INSERT INTO public.observation_sources (slug, display_name, species) VALUES ('new_house', 'New House', 'timed_auction');
INSERT INTO public.vehicle_events (id, vehicle_id, source_platform, event_type, event_status, ended_at) VALUES
  (pg_temp.eid(33), pg_temp.vid(33), 'new_house', 'auction', 'active', now() + interval '1 day');
SELECT public.live_source_listings_refresh(p_lots => true);
SELECT pg_temp.check((pg_temp.src('new_house') ->> 'bidding')::int = 1, 'a new house appears by itself');

-- The first fill is bounded, and the next run goes on.
UPDATE public.vehicles SET is_public = true; TRUNCATE public.live_source_listings;
SELECT pg_temp.check((public.live_source_listings_refresh(2, p_lots => true) ->> 'live')::int = 2, 'bounded');
SELECT pg_temp.check((public.live_source_listings_refresh(2, p_lots => true) ->> 'live')::int = 4, 'and goes on');
-- Past one batch of a thousand: a run with no time left stops after the first, a run with time takes them all.
INSERT INTO public.vehicles (id, year, make, model) SELECT pg_temp.vid(n), 1970, 'Ford', 'F-100' FROM generate_series(1000, 3499) n;
INSERT INTO public.vehicle_events (id, vehicle_id, source_platform, event_type, event_status)
  SELECT pg_temp.eid(n), pg_temp.vid(n), 'Ad Board', 'listing', 'active' FROM generate_series(1000, 3499) n;
INSERT INTO public.classified_asks_live (vehicle_id, event_id, source_platform, current_price, taste, seen_at, listed_at, live_until)
  SELECT pg_temp.vid(n), pg_temp.eid(n), 'Ad Board', 5000, 20, now(), now(), now() + interval '9 days' FROM generate_series(1000, 3499) n;
TRUNCATE public.live_source_listings;
SELECT pg_temp.check((public.live_source_listings_refresh(30000, '0 seconds', true) ->> 'live')::int = 1000, 'one batch');
SELECT pg_temp.check((public.live_source_listings_refresh(p_lots => true) ->> 'live')::int > 2500, 'then all');

-- The page reads the kept tree, and a tree over an hour old is made again.
SELECT pg_temp.check((SELECT n.tree = public.live_source_tree() AND n.lots_at IS NOT NULL FROM public.live_source_tree_now n), 'the kept tree');
UPDATE public.live_source_tree_now SET tree = '{"old": 1}';
SELECT pg_temp.check(public.live_source_tree() ? 'old', 'kept within the hour');
UPDATE public.live_source_tree_now SET made_at = now() - interval '2 hours';
SELECT pg_temp.check((public.live_source_tree() ->> 'live')::int > 2500, 'made again after it');
-- Between hourly reads the lots are carried: a new one waits, one past its end leaves.
CREATE TEMP TABLE lots_before AS SELECT count(*) AS n FROM public.live_source_listings WHERE kind <> 'ask';
INSERT INTO public.vehicles (id, year, make, model) VALUES (pg_temp.vid(4000), 1970, 'GMC', 'C1500');
INSERT INTO public.vehicle_events (id, vehicle_id, source_platform, event_type, event_status, ended_at) VALUES
  (pg_temp.eid(4000), pg_temp.vid(4000), 'new_house', 'auction', 'active', now() + interval '1 day');
SELECT public.live_source_listings_refresh(p_lots => false);
SELECT pg_temp.check((SELECT count(*) FROM public.live_source_listings WHERE kind <> 'ask') = (SELECT n FROM lots_before), 'lots carried');
UPDATE public.live_source_listings SET ends_at = now() - interval '1 minute' WHERE event_id = pg_temp.eid(33);
SELECT public.live_source_listings_refresh(p_lots => false);
SELECT pg_temp.check((SELECT count(*) FROM public.live_source_listings WHERE kind <> 'ask') = (SELECT n - 1 FROM lots_before), 'an ended lot leaves');
SELECT public.live_source_listings_refresh(p_lots => true);
SELECT pg_temp.check((SELECT count(*) FROM public.live_source_listings WHERE event_id IN (pg_temp.eid(33), pg_temp.eid(4000))) = 2, 'read again');

-- Visitors.
SET ROLE anon;
SELECT public.live_source_tree(), public.live_source_listings_read('timed');
DO $$ BEGIN
  BEGIN PERFORM 1 FROM public.live_source_listings; RAISE EXCEPTION 'anon reads the fold'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN PERFORM public.live_source_listings_refresh(p_lots => true); RAISE EXCEPTION 'anon runs the refresh'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET ROLE;

-- Nothing read at all is a failed read: the last fold stays.
DELETE FROM public.classified_asks_live; UPDATE public.vehicle_events SET event_status = 'sold';
DO $$ BEGIN
  BEGIN PERFORM public.live_source_listings_refresh(p_lots => true); EXCEPTION WHEN raise_exception THEN RETURN; END;
  RAISE EXCEPTION 'an empty read emptied the fold';
END $$;
SELECT pg_temp.check((SELECT count(*) FROM public.live_source_listings) > 0, 'the last fold stays');
SELECT 'live_source_tree contract passed';

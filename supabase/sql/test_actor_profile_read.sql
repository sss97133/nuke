-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_actor_profile -f this-file.sql
-- Proves actor_profile_read for both kinds, as anon, one public projection, no amount anywhere:
--   an organization with a linked Bring a Trailer handle sells from its lot rows (not the events table), the same number the handle's
--   identity read gives (case variants of the handle counted once); an organization with no link falls back to the
--   seller-stats fold, ranked among public selling organizations with venues excluded, its conflicts named and its
--   clock the inputs' extraction; a venue is not aggregated; bidding shows values with the snapshot's date and no
--   percentile; answers to bidders count only on the actor's own listings; specialization and open books as before;
--   every row from a handle names its house; one handle at two houses reads as two people, each ranked in its own house;
--   a house is loaded in batches that resume and shows nothing until its load has finished; the undo puts the old read back;
--   the superseded org reader is revoked; private organizations, unknown ids and unread kinds read as nothing.
-- The seeds are a disposable test database's rows, never production testimony.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
    OR current_setting('server_version_num')::int / 10000 <> 17
    OR to_regclass('public.organizations') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;

-- The tables and readers the function reads, with the columns it uses.
CREATE TABLE public.organizations (id uuid PRIMARY KEY, business_name text, business_type text, city text, state text,
  zip_code text, is_public boolean DEFAULT true);
CREATE TABLE public.organization_seller_stats (organization_id uuid PRIMARY KEY, total_listings integer, total_sold integer,
  total_unsold integer, avg_bid_count numeric, avg_comment_count numeric, avg_view_count numeric,
  calculated_at timestamptz DEFAULT '2026-10-13T23:50:00Z', evidence_summary jsonb DEFAULT '{}');
CREATE TABLE public.organization_external_profiles (organization_id uuid, platform text, username text);
CREATE TABLE public.external_identities (id uuid PRIMARY KEY, platform text, handle text, display_name text);
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, year integer, make text, is_public boolean DEFAULT true, deleted_at timestamptz,
  sale_price numeric, sold_price numeric, bat_sold_price numeric, purchase_price numeric);
CREATE TABLE public.organization_vehicles (organization_id uuid, vehicle_id uuid, relationship_type text, status text);
CREATE TABLE public.vehicle_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid, source_url text, event_type text,
  event_status text, seller_external_identity_id uuid, created_at timestamptz DEFAULT '2026-09-30T00:00:00Z');
CREATE TABLE public.auction_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid, source text, source_url text,
  outcome text, seller_external_identity_id uuid, winning_bidder_external_identity_id uuid, auction_end_date timestamptz, scraped_at timestamptz, updated_at timestamptz DEFAULT '2026-09-30T00:00:00Z',
  duplicate_of uuid REFERENCES public.auction_events(id));
CREATE VIEW public.auction_events_canonical AS SELECT * FROM public.auction_events WHERE duplicate_of IS NULL;
CREATE TABLE public.auction_comments (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid, author_external_identity_id uuid, comment_type text,
  auction_event_id uuid REFERENCES public.auction_events(id));
CREATE TABLE public.mv_bidder_profiles (bat_username text PRIMARY KEY, total_bids bigint, auctions_entered bigint, wins bigint,
  win_rate numeric, avg_bid numeric, max_bid numeric, first_seen timestamptz, last_seen timestamptz);
-- The market: 1970s are 10% of dated records; Ford is 30% of resolved makes.
CREATE FUNCTION public.market_pulse(p_dimension text, p_limit integer DEFAULT 60)
RETURNS TABLE(name text, count bigint, value bigint, median_price bigint, image_url text) LANGUAGE sql STABLE AS $$
  SELECT t.name, t.count, x.value, x.median_price, x.image_url FROM (VALUES
    ('year', '1975', 100::bigint), ('year', '1995', 400::bigint), ('year', '2005', 500::bigint), ('year', 'Unknown', 999::bigint),
    ('make', 'Chevrolet', 200::bigint), ('make', 'Ford', 300::bigint), ('make', 'Toyota', 500::bigint), ('make', 'Unresolved', 9999::bigint)
  ) t(dim, name, count)
  CROSS JOIN LATERAL (SELECT NULL::bigint, NULL::bigint, NULL::text) x(value, median_price, image_url)
  WHERE t.dim = p_dimension
$$;
-- The superseded reader, as production has it: executable by anyone.
CREATE FUNCTION public.get_org_profile_fast(p_org_id uuid) RETURNS json LANGUAGE sql AS $$ SELECT NULL::json $$;
GRANT EXECUTE ON FUNCTION public.get_org_profile_fast(uuid) TO anon, authenticated;

\ir ../migrations/20261014001500_actor_profile_read.sql
-- Production's definition: 20261028121000 and 20261109033000 changed these fragments and nothing else (md5 99ee7c29).
SELECT replace(replace(pg_get_functiondef('public.actor_profile_read(text,uuid)'::regprocedure),
  'FROM public.auction_events ae', 'FROM public.auction_events_canonical ae'),
  'FROM public.auction_comments WHERE author_external_identity_id = ANY (ids);',
  E'FROM public.auction_comments WHERE author_external_identity_id = ANY (ids)\n      AND (auction_comments.auction_event_id IS NULL OR EXISTS (SELECT 1 FROM public.auction_events_canonical canonical_event WHERE canonical_event.id = auction_comments.auction_event_id OFFSET 0));') \gexec
SELECT replace(pg_get_functiondef('public.actor_profile_read(text,uuid)'::regprocedure),
  'public.actor_profile_read', 'public.prior_actor_profile_read') \gexec
CREATE TABLE public.auction_source_identity_platforms (source text PRIMARY KEY, platform text NOT NULL);
INSERT INTO public.auction_source_identity_platforms VALUES ('bat', 'bat'), ('bringatrailer', 'bat'), ('cars_and_bids', 'cars_and_bids'), ('pcarmarket', 'pcarmarket');
CREATE TABLE public.observation_sources (slug text PRIMARY KEY, display_name text);
INSERT INTO public.observation_sources VALUES ('bat', 'Bring a Trailer'), ('cars_and_bids', 'Cars & Bids');
CREATE TABLE public.external_auction_bids (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), bidder_external_identity_id uuid, auction_event_id uuid,
  bid_amount integer, bid_timestamp timestamptz, superseded_by uuid);
-- The bidder snapshot as production holds it before these files: one house, no house column.
INSERT INTO public.mv_bidder_profiles VALUES
 ('DesertSeller', 70, 25, 6, 0.24, NULL, NULL, '2015-01-01', '2026-02-01'),
 ('B4', 25, 5, 0, 0.00, NULL, NULL, '2015-01-01', '2026-02-09'),
 ('B5', 50, 30, 9, 0.30, NULL, NULL, '2015-01-01', '2026-01-15'),
 ('B9', 3, 4, 3, 0.75, NULL, NULL, '2015-01-01', '2026-01-01');
\ir ../migrations/20261225070500_bidder_profiles_by_house.sql
-- The loader waits for the read that knows houses.
DO $$ BEGIN
  PERFORM public.load_bidder_profiles('cars_and_bids');
  RAISE EXCEPTION 'FAIL: loaded while the one-house key stood';
EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE '%one-house key%' THEN RAISE; END IF; END $$;
\ir ../migrations/20261225070700_bidder_profiles_house_indexes.sql
RESET statement_timeout;
RESET lock_timeout;
\ir ../migrations/20261225071000_actor_profile_read_by_house.sql
-- Each file can run again.
\ir ../migrations/20261225070500_bidder_profiles_by_house.sql
\ir ../migrations/20261225070700_bidder_profiles_house_indexes.sql
RESET statement_timeout;
RESET lock_timeout;
\ir ../migrations/20261225071000_actor_profile_read_by_house.sql
-- One row a handle at a house whatever its case, and an insert must say its house.
DO $$ BEGIN
  INSERT INTO public.mv_bidder_profiles (house, bat_username) VALUES ('bat', 'Case'), ('bat', 'case');
  RAISE EXCEPTION 'FAIL: two spellings of one handle were accepted';
EXCEPTION WHEN unique_violation THEN NULL; END $$;
DO $$ BEGIN
  INSERT INTO public.mv_bidder_profiles (bat_username) VALUES ('nohouse');
  RAISE EXCEPTION 'FAIL: a profile without a house was accepted';
EXCEPTION WHEN not_null_violation THEN NULL; END $$;

-- Seeds.
--   D  dealer, public, linked to the handle DesertSeller (stored under two case variants), 5 public vehicles
--   U  a dealer with stats and no linked handle (the fallback); F1..F4 the public selling cohort
--   B  a venue (auction house) with stats; X private with stats
INSERT INTO public.organizations (id, business_name, business_type, city, state, zip_code, is_public) VALUES
 ('00000000-0000-0000-0000-0000000000d1', 'Desert Classics', 'dealer', 'Boulder City', 'NV', '89005', true),
 ('00000000-0000-0000-0000-0000000000c1', 'Unlinked Motors', 'dealer', NULL, NULL, NULL, true),
 ('00000000-0000-0000-0000-0000000000f1', 'Peer One', NULL, NULL, NULL, NULL, true),
 ('00000000-0000-0000-0000-0000000000f2', 'Peer Two', NULL, NULL, NULL, NULL, true),
 ('00000000-0000-0000-0000-0000000000f3', 'Peer Three', 'dealer', NULL, NULL, NULL, true),
 ('00000000-0000-0000-0000-0000000000f4', 'Peer Four', NULL, NULL, NULL, NULL, true),
 ('00000000-0000-0000-0000-0000000000b1', 'Big Auction Site', 'auction_house', NULL, NULL, NULL, true),
 ('00000000-0000-0000-0000-0000000000a9', 'Private Garage LLC', 'dealer', 'Henderson', 'NV', '89002', false);
INSERT INTO public.organization_seller_stats (organization_id, total_listings, total_sold, total_unsold, evidence_summary) VALUES
 ('00000000-0000-0000-0000-0000000000d1', 20, 9, 1, '{}'),
 ('00000000-0000-0000-0000-0000000000c1', 20, 9, 1, '{"outcome_conflicts": 2, "identity_conflicts": 7, "latest_input_extracted_at": "2026-09-30T22:37:04+00:00"}'),
 ('00000000-0000-0000-0000-0000000000f1', 40, 5, 5, '{}'),
 ('00000000-0000-0000-0000-0000000000f2', 30, 6, 4, '{}'),
 ('00000000-0000-0000-0000-0000000000f3', 10, 7, 3, '{}'),
 ('00000000-0000-0000-0000-0000000000f4', 50, 8, 2, '{}'),
 ('00000000-0000-0000-0000-0000000000b1', 900, 899, 1, '{}'),
 ('00000000-0000-0000-0000-0000000000a9', 9, 9, 0, '{}');
INSERT INTO public.organization_external_profiles VALUES
 ('00000000-0000-0000-0000-0000000000d1', 'bringatrailer', 'DesertSeller');
INSERT INTO public.external_identities VALUES
 ('00000000-0000-0000-0000-0000000000e1', 'bat', 'DesertSeller', 'DesertSeller'),
 ('00000000-0000-0000-0000-0000000000e4', 'bat', 'desertseller', NULL),
 ('00000000-0000-0000-0000-0000000000e2', 'bat', 'quietlurker', NULL),
 ('00000000-0000-0000-0000-0000000000e3', 'bat', 'someoneelse', NULL);
-- D's lot rows (auction_events, the canonical lot row): A sold; B reserve not met, then a second lot row on the same
-- page sold; C sold, also under a URL variant on a duplicate vehicle record; D bid to (ended without a sale); D2 its
-- relist, sold, keyed to the lowercase variant; E still live. Six listing pages; 4 sold, 1 unsold, 1 without an outcome.
-- Another seller's lot (F, G) is excluded.
INSERT INTO public.auction_events (vehicle_id, source, source_url, outcome, seller_external_identity_id, scraped_at) VALUES
 ('00000000-0000-0000-0000-000000000101', 'bat', 'https://bringatrailer.com/listing/a', 'sold', '00000000-0000-0000-0000-0000000000e1', '2026-09-01'),
 ('00000000-0000-0000-0000-000000000102', 'bat', 'https://bringatrailer.com/listing/b', 'reserve_not_met', '00000000-0000-0000-0000-0000000000e1', '2026-09-02'),
 ('00000000-0000-0000-0000-000000000102', 'bat', 'https://bringatrailer.com/listing/b', 'sold', '00000000-0000-0000-0000-0000000000e1', '2026-09-03'),
 ('00000000-0000-0000-0000-000000000103', 'bat', 'https://bringatrailer.com/listing/c', 'sold', '00000000-0000-0000-0000-0000000000e1', '2026-09-04'),
 ('00000000-0000-0000-0000-000000000107', 'bat', 'https://BringATrailer.com/listing/c/?utm=x', 'sold', '00000000-0000-0000-0000-0000000000e1', '2026-09-05'),
 ('00000000-0000-0000-0000-000000000104', 'bat', 'https://bringatrailer.com/listing/d', 'bid_to', '00000000-0000-0000-0000-0000000000e1', '2026-09-06'),
 ('00000000-0000-0000-0000-000000000104', 'bat', 'https://bringatrailer.com/listing/d-2', 'sold', '00000000-0000-0000-0000-0000000000e4', '2026-09-20'),
 ('00000000-0000-0000-0000-000000000105', 'bat', 'https://bringatrailer.com/listing/e', 'live', '00000000-0000-0000-0000-0000000000e1', '2026-09-08'),
 ('00000000-0000-0000-0000-000000000106', 'bat', 'https://bringatrailer.com/listing/f', 'sold', '00000000-0000-0000-0000-0000000000e3', '2026-09-09'),
 ('00000000-0000-0000-0000-000000000108', 'bat', 'https://bringatrailer.com/listing/g', 'sold', '00000000-0000-0000-0000-0000000000e3', '2026-09-25');
-- The events table disagrees, as it did for Viva on 2026-10-14: it credits D with G (another seller's lot) and calls
-- D's bid-to lot sold, both later than D's last lot. The read takes the lot rows, so neither moves D's numbers or clock.
INSERT INTO public.vehicle_events (vehicle_id, source_url, event_type, event_status, seller_external_identity_id, created_at) VALUES
 ('00000000-0000-0000-0000-000000000108', 'https://bringatrailer.com/listing/g', 'auction', 'sold', '00000000-0000-0000-0000-0000000000e1', '2026-09-25'),
 ('00000000-0000-0000-0000-000000000104', 'https://bringatrailer.com/listing/d', 'auction', 'sold', '00000000-0000-0000-0000-0000000000e1', '2026-09-26');
-- Comments: 4 answers on D's own listed vehicles, 1 answer on another seller's vehicle (not counted), 1 observation.
INSERT INTO public.auction_comments (vehicle_id, author_external_identity_id, comment_type) VALUES
 ('00000000-0000-0000-0000-000000000101', '00000000-0000-0000-0000-0000000000e1', 'seller_response'),
 ('00000000-0000-0000-0000-000000000101', '00000000-0000-0000-0000-0000000000e1', 'seller_response'),
 ('00000000-0000-0000-0000-000000000102', '00000000-0000-0000-0000-0000000000e4', 'seller_response'),
 ('00000000-0000-0000-0000-000000000104', '00000000-0000-0000-0000-0000000000e1', 'seller_response'),
 ('00000000-0000-0000-0000-000000000106', '00000000-0000-0000-0000-0000000000e1', 'seller_response'),
 ('00000000-0000-0000-0000-000000000102', '00000000-0000-0000-0000-0000000000e1', 'observation');
-- One of the six is on a canonical lot row, the rest name no lot row; a seventh, on a duplicate lot row, is not counted.
UPDATE public.auction_comments SET auction_event_id = (SELECT id FROM public.auction_events WHERE source_url LIKE '%/listing/b' AND outcome = 'sold')
 WHERE comment_type = 'observation';
INSERT INTO public.auction_events (id, vehicle_id, source, source_url, outcome, seller_external_identity_id, scraped_at, duplicate_of)
SELECT '00000000-0000-0000-0000-00000000dd01', vehicle_id, source, source_url || '?dup', 'reserve_not_met', seller_external_identity_id, '2026-10-01', id
  FROM public.auction_events WHERE source_url LIKE '%/listing/a';
INSERT INTO public.auction_comments (vehicle_id, author_external_identity_id, comment_type, auction_event_id) VALUES
 ('00000000-0000-0000-0000-000000000101', '00000000-0000-0000-0000-0000000000e1', 'seller_response', '00000000-0000-0000-0000-00000000dd01');
-- D's vehicles: 101..104 Ford of the 1970s, 105 a 1995 Chevrolet (public, undeleted); 107 private, 108 deleted.
INSERT INTO public.vehicles (id, year, make, is_public, deleted_at, sale_price, sold_price, bat_sold_price, purchase_price) VALUES
 ('00000000-0000-0000-0000-000000000101', 1970, 'Ford', true, NULL, 41001, NULL, NULL, 23001),
 ('00000000-0000-0000-0000-000000000102', 1971, 'Ford', true, NULL, NULL, NULL, 52002, NULL),
 ('00000000-0000-0000-0000-000000000103', 1972, 'ford ', true, NULL, NULL, NULL, NULL, NULL),
 ('00000000-0000-0000-0000-000000000104', 1973, 'Ford', true, NULL, NULL, NULL, NULL, 17004),
 ('00000000-0000-0000-0000-000000000105', 1995, 'Chevrolet', true, NULL, NULL, NULL, NULL, NULL),
 ('00000000-0000-0000-0000-000000000107', 1974, 'Ford', false, NULL, 99007, NULL, NULL, 99007),
 ('00000000-0000-0000-0000-000000000108', 1975, 'Ford', true, '2026-01-01', 99008, NULL, NULL, 99008);
INSERT INTO public.organization_vehicles VALUES
 ('00000000-0000-0000-0000-0000000000d1', '00000000-0000-0000-0000-000000000101', 'sold_by', 'past'),
 ('00000000-0000-0000-0000-0000000000d1', '00000000-0000-0000-0000-000000000102', 'consigner', 'sold'),
 ('00000000-0000-0000-0000-0000000000d1', '00000000-0000-0000-0000-000000000103', 'sold_by', 'active'),
 ('00000000-0000-0000-0000-0000000000d1', '00000000-0000-0000-0000-000000000104', 'owner', 'active'),
 ('00000000-0000-0000-0000-0000000000d1', '00000000-0000-0000-0000-000000000105', 'consigner', 'active'),
 ('00000000-0000-0000-0000-0000000000d1', '00000000-0000-0000-0000-000000000107', 'owner', 'active'),
 ('00000000-0000-0000-0000-0000000000d1', '00000000-0000-0000-0000-000000000108', 'owner', 'active'),
 ('00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-000000000101', 'consigner', 'active');

CREATE FUNCTION public.t_assert(p_ok boolean, p_what text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF NOT coalesce(p_ok, false) THEN RAISE EXCEPTION 'FAIL: %', p_what; END IF; END $$;
GRANT EXECUTE ON FUNCTION public.t_assert(boolean, text) TO anon;
CREATE FUNCTION public.t_measure(d jsonb, p_stack text, p_label text) RETURNS jsonb LANGUAGE sql IMMUTABLE AS $$
  SELECT m FROM jsonb_array_elements(d->'sections') sec, jsonb_array_elements(sec->'items') m
   WHERE sec->>'stack' = p_stack AND m->>'label' = p_label $$;
GRANT EXECUTE ON FUNCTION public.t_measure(jsonb, text, text) TO anon;
CREATE FUNCTION public.t_section(d jsonb, p_stack text) RETURNS jsonb LANGUAGE sql IMMUTABLE AS $$
  SELECT sec FROM jsonb_array_elements(d->'sections') sec WHERE sec->>'stack' = p_stack $$;
GRANT EXECUTE ON FUNCTION public.t_section(jsonb, text) TO anon;

SET ROLE anon;
DO $$
DECLARE d jsonb; i jsonb; m jsonb; sec jsonb;
BEGIN
  -- 1. The linked dealer sells from its lot rows: six listing pages, 4 sold of 5 with an outcome; the events table's
  --    extra lot and wrong outcome do not count.
  d := public.actor_profile_read('organization', '00000000-0000-0000-0000-0000000000d1');
  PERFORM public.t_assert(d->'subject'->>'name' = 'Desert Classics' AND (d->'subject'->>'handles')::int = 2 AND d->'subject'->>'venue' = 'false', format('dealer subject; got %s', d->'subject'));
  PERFORM public.t_assert((public.t_measure(d, 'performance', 'Listings')->>'value')::int = 6, format('six listings; got %s', public.t_measure(d, 'performance', 'Listings')));
  PERFORM public.t_assert(public.t_measure(d, 'performance', 'Vehicles') IS NULL, 'no vehicle count: duplicate vehicle records of one lot would inflate it');
  m := public.t_measure(d, 'performance', 'Sell-through');
  PERFORM public.t_assert((m->>'value')::numeric = 80.0 AND m->'rank' = 'null'::jsonb AND (m->'coverage'->>'n')::int = 5 AND (m->'coverage'->>'of')::int = 6, format('sell-through 80.0 on 5 of 6; got %s', m));
  PERFORM public.t_assert(m->'coverage'->>'as_of' LIKE '2026-09-20%', format('clock = latest capture of its lots, not the later events; got %s', m->'coverage'));
  -- 2. Its handle's identity read gives the same number (the lowercase variant reads the same account).
  i := public.actor_profile_read('identity', '00000000-0000-0000-0000-0000000000e4');
  PERFORM public.t_assert(public.t_measure(i, 'performance', 'Sell-through') = m, format('one seller, one sell-through; org %s, identity %s', m, public.t_measure(i, 'performance', 'Sell-through')));
  -- 3. Bidding: the handle's own row whatever its case (25 entered, 6 wins: 24.0%), the snapshot's date, ranked among handles with
  -- five or more auctions (desertseller 25, B4 5, B5 30; B9 has three): win rate 0.24 against 0.00 and 0.30, one
  -- below of three: P50; auctions entered 25 against 5 and 30: P50.
  m := public.t_measure(i, 'bidding', 'Win rate');
  PERFORM public.t_assert((m->>'value')::numeric = 24.0 AND (m->'rank'->>'p')::numeric = 50.0 AND (m->'rank'->>'n')::int = 3 AND m->'coverage'->>'as_of' LIKE '2026-02-09%', format('win rate 24.0 at P50 of 3, dated; got %s', m));
  m := public.t_measure(i, 'bidding', 'Auctions entered');
  PERFORM public.t_assert((m->>'value')::int = 25 AND (m->'rank'->>'p')::numeric = 50.0, format('auctions entered, P50; got %s', m));
  -- 4. Talking: 6 comments on 5 lots; answers on own listed vehicles = 4 (the answer on vehicle 106 is not theirs).
  PERFORM public.t_assert((public.t_measure(d, 'talking', 'Comments')->>'value')::int = 6, 'six comments');
  m := public.t_measure(d, 'talking', 'Answers to bidders per listing');
  PERFORM public.t_assert((m->'coverage'->>'n')::int = 4 AND (m->>'value')::numeric = 0.7, format('4 answers on own listings over 6 listings; got %s', m));
  -- 5. Specialization: 1970s 4 of 5 = 80% against 10%: 8.0x; Ford 4 of 5 = 80% against 30%: 2.7x.
  PERFORM public.t_assert((public.t_measure(d, 'specialization', '1970s')->>'value')::numeric = 8.0, format('1970s 8.0x; got %s', public.t_measure(d, 'specialization', '1970s')));
  PERFORM public.t_assert((public.t_measure(d, 'specialization', 'Ford')->>'value')::numeric = 2.7, format('Ford 2.7x; got %s', public.t_measure(d, 'specialization', 'Ford')));
  -- 6. Open books: sold 101, 102, 103 (2 with an amount); held 104, 105 (1 with a cost); 101 carries both. No amount.
  PERFORM public.t_assert((public.t_measure(d, 'open_books', 'Sales with a recorded amount')->'coverage'->>'n')::int = 2, 'two sales with an amount');
  PERFORM public.t_assert((public.t_measure(d, 'open_books', 'Return computable')->>'value')::int = 1, 'return computable on one vehicle');
  PERFORM public.t_assert(d::text !~ '(^|[^0-9a-f-])(41001|52002|23001|17004|99007|99008)([^0-9a-f-]|$)', 'no amount anywhere in the document');
  -- 7. The fallback: no linked handle, the stats fold, ranked among public selling organizations with venues and
  -- private organizations excluded (U 90% against 50, 60, 70, 80 and the linked dealer's 90: 4 below of 6, P80),
  -- conflicts named, clock = the inputs' extraction, no per-listing means without their coverage.
  d := public.actor_profile_read('organization', '00000000-0000-0000-0000-0000000000c1');
  m := public.t_measure(d, 'performance', 'Sell-through');
  PERFORM public.t_assert((m->>'value')::numeric = 90.0 AND (m->'rank'->>'n')::int = 6 AND (m->'rank'->>'p')::numeric = 80.0, format('fallback 90.0 at P80 of 6, venue excluded; got %s', m));
  PERFORM public.t_assert(m->>'method' LIKE '%2 outcome and 7 identity conflicts%', format('conflicts named; got %s', m->>'method'));
  PERFORM public.t_assert(m->>'method' LIKE '%ranked among 6 public selling organizations%3 of the 6 carry no business type%', format('cohort make-up named; got %s', m->>'method'));
  PERFORM public.t_assert(m->'coverage'->>'as_of' LIKE '2026-09-30%', format('clock = inputs extraction; got %s', m->'coverage'));
  PERFORM public.t_assert(public.t_measure(d, 'performance', 'Bids per listing') IS NULL, 'no per-listing means without their coverage');
  -- 8. A venue is not aggregated.
  d := public.actor_profile_read('organization', '00000000-0000-0000-0000-0000000000b1');
  sec := public.t_section(d, 'specialization');
  PERFORM public.t_assert(d->'subject'->>'venue' = 'true' AND jsonb_array_length(sec->'items') = 0 AND sec->'coverage'->>'grain' LIKE '%venue%', format('venue not aggregated; got %s', sec));
  PERFORM public.t_assert(public.t_section(d, 'open_books') IS NULL, 'no open books for a venue');
  -- 9. Nothing for a private organization, an unknown id or an unread kind.
  PERFORM public.t_assert(public.actor_profile_read('organization', '00000000-0000-0000-0000-0000000000a9') IS NULL, 'private organization reads as nothing');
  PERFORM public.t_assert(public.actor_profile_read('identity', '00000000-0000-0000-0000-0000000000ff') IS NULL, 'unknown identity reads as nothing');
  PERFORM public.t_assert(public.actor_profile_read('person', '00000000-0000-0000-0000-0000000000d1') IS NULL, 'unread kind reads as nothing');
END $$;
RESET ROLE;
-- 10. The superseded org reader is revoked from PUBLIC, anon and authenticated.
SELECT public.t_assert(NOT has_function_privilege('anon', 'public.get_org_profile_fast(uuid)', 'execute')
  AND NOT has_function_privilege('authenticated', 'public.get_org_profile_fast(uuid)', 'execute'), 'get_org_profile_fast revoked');
-- 11. For everyone at the first house the definition before 20261225071000 gives the same document but for the added
-- keys, as the owner and as anon. t_plain takes the added keys out.
CREATE FUNCTION public.t_plain(d jsonb) RETURNS jsonb LANGUAGE sql AS $$
  SELECT CASE WHEN d IS NULL THEN NULL ELSE jsonb_set(d, '{sections}', coalesce((
    SELECT jsonb_agg((s - 'house') || CASE WHEN jsonb_typeof(s->'items') = 'array' THEN jsonb_build_object('items', coalesce((
        SELECT jsonb_agg((x - 'house') || CASE WHEN jsonb_typeof(x->'rank') = 'object' THEN jsonb_build_object('rank', (x->'rank') - 'house' - 'as_of') ELSE '{}'::jsonb END ORDER BY o)
          FROM jsonb_array_elements(s->'items') WITH ORDINALITY i(x, o)), '[]'::jsonb)) ELSE '{}'::jsonb END ORDER BY n)
      FROM jsonb_array_elements(d->'sections') WITH ORDINALITY t(s, n)), '[]'::jsonb)) END $$;
GRANT EXECUTE ON FUNCTION public.prior_actor_profile_read(text, uuid) TO anon;
CREATE FUNCTION public.t_same() RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE a record; n bigint := 0; o jsonb; w jsonb;
BEGIN
  FOR a IN SELECT k, ('00000000-0000-0000-0000-0000000000' || s)::uuid AS id
             FROM unnest(ARRAY['organization', 'identity']) k,
                  unnest(ARRAY['d1','c1','f1','f2','f3','f4','b1','a9','e1','e2','e3','e4','ff']) s LOOP
    o := public.prior_actor_profile_read(a.k, a.id); w := public.actor_profile_read(a.k, a.id);
    PERFORM public.t_assert(o IS NOT DISTINCT FROM public.t_plain(w), format('%s %s changed: %s became %s', a.k, a.id, o, w));
    PERFORM public.t_assert(w IS NULL OR a.k = 'organization' OR w <> o, 'the added keys are there');
    n := n + (w IS NOT NULL)::int;
  END LOOP;
  RETURN n;
END $$;
SELECT public.t_assert(public.t_same() = 11, 'eleven documents, the same but for the added keys (owner)');
SET ROLE anon;
SELECT public.t_assert(public.t_same() = 11, 'eleven documents, the same but for the added keys (anon)');
RESET ROLE;

CREATE TABLE public.t_before AS SELECT i.id, public.t_section(public.actor_profile_read('identity', i.id), 'bidding') AS d
  FROM public.external_identities i WHERE i.platform = 'bat';

-- 12. A second house. DesertSeller bids there too (two spellings) and is someone else there: three lots entered, one
-- of them won with no bid held, a superseded bid, a bid after the date and a duplicate lot row's copy of a bid not
-- counted. p1..p6 are the house's other bidders; six handles have five or more auctions.
INSERT INTO public.external_identities VALUES
 ('00000000-0000-0000-0000-0000000002e1', 'cars_and_bids', 'desertseller', NULL),
 ('00000000-0000-0000-0000-0000000002e2', 'cars_and_bids', 'DesertSeller', NULL),
 ('00000000-0000-0000-0000-0000000002e9', 'cars_and_bids', 'neverbid', NULL);
INSERT INTO public.external_identities SELECT ('00000000-0000-0000-0000-0000000003e' || g)::uuid, 'cars_and_bids', 'p' || g, NULL FROM generate_series(1, 6) g;
INSERT INTO public.auction_events (id, source, source_url, outcome, winning_bidder_external_identity_id, auction_end_date)
SELECT ('00000000-0000-0000-0000-0000000004' || lpad(g::text, 2, '0'))::uuid, 'cars_and_bids', 'https://carsandbids.com/auctions/' || g,
       CASE WHEN g = 2 THEN 'reserve_not_met' ELSE 'sold' END,
       CASE WHEN g IN (2, 3) THEN '00000000-0000-0000-0000-0000000002e1'::uuid WHEN g = 1 THEN '00000000-0000-0000-0000-0000000003e1' END, '2026-05-01'
  FROM generate_series(1, 10) g;
INSERT INTO public.auction_events (id, source, source_url, outcome, duplicate_of)
VALUES ('00000000-0000-0000-0000-000000000499', 'cars_and_bids', 'https://carsandbids.com/auctions/1?x', 'sold', '00000000-0000-0000-0000-000000000401');
INSERT INTO public.external_auction_bids (bidder_external_identity_id, auction_event_id, bid_amount, bid_timestamp, superseded_by) VALUES
 ('00000000-0000-0000-0000-0000000002e1', '00000000-0000-0000-0000-000000000401', 100, '2026-04-01', NULL),
 ('00000000-0000-0000-0000-0000000002e1', '00000000-0000-0000-0000-000000000499', 100, '2026-04-01', NULL),
 ('00000000-0000-0000-0000-0000000002e2', '00000000-0000-0000-0000-000000000401', 300, '2026-04-02', NULL),
 ('00000000-0000-0000-0000-0000000002e2', '00000000-0000-0000-0000-000000000402', 200, '2026-04-03', NULL),
 ('00000000-0000-0000-0000-0000000002e2', '00000000-0000-0000-0000-000000000404', 200, '2026-04-03', gen_random_uuid()),
 ('00000000-0000-0000-0000-0000000002e2', '00000000-0000-0000-0000-000000000405', 200, '2026-12-01', NULL);
INSERT INTO public.external_auction_bids (bidder_external_identity_id, auction_event_id, bid_amount, bid_timestamp)
SELECT ('00000000-0000-0000-0000-0000000003e' || p)::uuid, ('00000000-0000-0000-0000-0000000004' || lpad(g::text, 2, '0'))::uuid, 10 * p + g, '2026-04-04'
  FROM generate_series(1, 6) p, generate_series(1, 4 + p) g;

DO $$
DECLARE r jsonb; m jsonb; was jsonb := (SELECT jsonb_agg(to_jsonb(b) ORDER BY bat_username) FROM public.mv_bidder_profiles b WHERE house = 'bat');
        calls int := 1;
BEGIN
  -- Two handles a batch, one batch a call: the page shows nothing for the house until the load has finished.
  r := public.load_bidder_profiles('cars_and_bids', '2026-06-01', 2, 0);
  PERFORM public.t_assert(r->>'done' = 'false' AND (r->>'batches')::int = 1 AND (r->>'handles_read')::int = 2, format('both spellings in one batch; got %s', r));
  m := public.t_section(public.actor_profile_read('identity', '00000000-0000-0000-0000-0000000002e1'), 'bidding');
  PERFORM public.t_assert(jsonb_array_length(m->'items') = 0 AND m->'coverage'->>'as_of' IS NULL, format('a half-loaded house shows nothing; got %s', m));
  BEGIN
    PERFORM public.load_bidder_profiles('cars_and_bids', '2026-07-01', 2, 0);
    RAISE EXCEPTION 'FAIL: one load counted to two dates';
  EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE '%counts to%' THEN RAISE; END IF; END;
  WHILE r->>'done' = 'false' LOOP r := public.load_bidder_profiles('cars_and_bids', NULL, 2, 0); calls := calls + 1; END LOOP;
  PERFORM public.t_assert(calls = 5 AND (r->>'handles_read')::int = 9 AND (r->>'profiles')::int = 7, format('nine identities, seven profiles, five calls; got %s in %s', r, calls));
  -- A finished house is left alone, the first house's rows are untouched, and an unmapped house is refused.
  r := public.load_bidder_profiles('bat');
  PERFORM public.t_assert(r->>'done' = 'true' AND (r->>'batches')::int = 0 AND was = (SELECT jsonb_agg(to_jsonb(b) ORDER BY bat_username) FROM public.mv_bidder_profiles b WHERE house = 'bat'), format('first house untouched; got %s', r));
  BEGIN
    PERFORM public.load_bidder_profiles('nowhere');
    RAISE EXCEPTION 'FAIL: loaded an unmapped house';
  EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE '%no auction source%' THEN RAISE; END IF; END;
END $$;
SELECT public.t_assert((total_bids, auctions_entered, wins, win_rate, avg_bid, max_bid) = (3, 3, 1, 33.3, 200, 300), format('the folded row; got %s', to_jsonb(p)))
  FROM public.mv_bidder_profiles p WHERE house = 'cars_and_bids' AND lower(bat_username) = 'desertseller';
SELECT public.t_assert(count(*) = 2, 'one handle, two houses, two rows') FROM public.mv_bidder_profiles WHERE lower(bat_username) = 'desertseller';

SET ROLE anon;
DO $$
DECLARE d jsonb; m jsonb;
BEGIN
  -- The same handle at each house: its own numbers, its own cohort, its own date.
  d := public.actor_profile_read('identity', '00000000-0000-0000-0000-0000000002e2');
  m := public.t_measure(d, 'bidding', 'Auctions entered');
  PERFORM public.t_assert((m->>'value')::int = 3 AND m->>'house' = 'cars_and_bids' AND m->'rank' = 'null'::jsonb AND m->'coverage'->>'as_of' LIKE '2026-06-01%', format('three auctions at the second house, unranked; got %s', m));
  m := public.t_measure(public.actor_profile_read('identity', '00000000-0000-0000-0000-0000000000e1'), 'bidding', 'Auctions entered');
  PERFORM public.t_assert((m->>'value')::int = 25 AND m->>'house' = 'bat' AND (m->'rank'->>'n')::int = 3 AND m->'rank'->>'as_of' LIKE '2026-02-0%', format('25 at the first house, ranked among its three; got %s', m));
  -- p1 to p6 entered 5 to 10: p1 is lowest of six and the only one with a win.
  d := public.actor_profile_read('identity', '00000000-0000-0000-0000-0000000003e1');
  m := public.t_measure(d, 'bidding', 'Win rate');
  PERFORM public.t_assert((m->>'value')::numeric = 20.0 AND (m->'rank'->>'n')::int = 6 AND (m->'rank'->>'p')::numeric = 100.0 AND m->'rank'->>'house' = 'cars_and_bids' AND m->'rank'->>'as_of' LIKE '2026-06-01%', format('ranked among the second house''s six; got %s', m));
END $$;
-- The first house still reads as before with the second loaded.
RESET ROLE;
CREATE FUNCTION public.t_first_house() RETURNS bigint LANGUAGE sql AS $$
  SELECT count(*) FROM unnest(ARRAY['e1','e2','e3','e4']) s, LATERAL (SELECT ('00000000-0000-0000-0000-0000000000' || s)::uuid AS id) i
   WHERE public.t_section(public.actor_profile_read('identity', i.id), 'bidding') = (SELECT d FROM public.t_before b WHERE b.id = i.id) $$;
SELECT public.t_assert(public.t_first_house() = 4, 'four people at the first house read as they did before the second was loaded');

-- A selling page names the person's own house; an organization is linked through the source map, at any house in it.
UPDATE public.auction_events SET seller_external_identity_id = '00000000-0000-0000-0000-0000000003e2' WHERE source_url = 'https://carsandbids.com/auctions/1';
INSERT INTO public.organization_external_profiles VALUES ('00000000-0000-0000-0000-0000000000f1', 'cars_and_bids', 'P2'), ('00000000-0000-0000-0000-0000000000f2', 'facebook', 'p2');
SELECT public.t_assert(m->>'method' LIKE 'Cars & Bids lots whose%' AND m->>'house' = 'cars_and_bids' AND (m->>'value')::int = 1, format('its own house named; got %s', m))
  FROM (VALUES ('identity', '00000000-0000-0000-0000-0000000003e2'::uuid), ('organization', '00000000-0000-0000-0000-0000000000f1')) a(k, id),
       LATERAL (SELECT public.t_measure(public.actor_profile_read(a.k, a.id), 'performance', 'Listings') AS m) x;
SELECT public.t_assert((public.actor_profile_read('organization', '00000000-0000-0000-0000-0000000000f2')->'subject'->>'handles')::int = 0, 'a page that is not an auction house links nothing');

-- 13. Only the service role loads, and nobody else reads the load state.
SELECT public.t_assert(NOT has_function_privilege(r, 'public.load_bidder_profiles(text,timestamptz,integer,numeric)', 'execute')
  AND NOT has_table_privilege(r, 'public.bidder_profile_houses', 'select'), r || ' cannot load or read the load state') FROM unnest(ARRAY['anon', 'authenticated']) r;
SELECT public.t_assert(has_function_privilege('service_role', 'public.load_bidder_profiles(text,timestamptz,integer,numeric)', 'execute'), 'the service role loads');

-- 14. The undo: the old definition, the old key, the first house's rows only; and the way forward again.
\ir revert_20261225071000_actor_profile_read_by_house.sql
SELECT public.t_assert((SELECT count(*) FROM public.mv_bidder_profiles WHERE house <> 'bat') = 0
  AND EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'mv_bidder_profiles_pkey')
  AND replace(pg_get_functiondef('public.prior_actor_profile_read(text,uuid)'::regprocedure), 'prior_actor', 'actor') = pg_get_functiondef('public.actor_profile_read(text,uuid)'::regprocedure), 'the undo restores what was there');
\ir ../migrations/20261225071000_actor_profile_read_by_house.sql

-- 15. 20261231001500: a name is counted from the rows still being written. New comments carry only external_identity_id.
ALTER TABLE public.auction_comments ADD COLUMN external_identity_id uuid;
UPDATE public.auction_comments SET external_identity_id = author_external_identity_id;
CREATE TABLE public.t_selling AS
SELECT public.t_section(public.actor_profile_read('identity', '00000000-0000-0000-0000-0000000000e1'), 'performance') AS d;
\ir ../migrations/20261231001500_actor_profile_read_live_counts.sql
\ir ../migrations/20261231001500_actor_profile_read_live_counts.sql
INSERT INTO public.external_identities VALUES
 ('00000000-0000-0000-0000-0000000005e1', 'cars_and_bids', 'newcomer', NULL),
 ('00000000-0000-0000-0000-0000000005e2', 'pcarmarket', 'winsonly', NULL),
 ('00000000-0000-0000-0000-0000000005e3', 'bat', 'talksalot', NULL),
 ('00000000-0000-0000-0000-0000000005e4', 'bat', 'bidsalot', NULL),
 ('00000000-0000-0000-0000-0000000005e5', 'pcarmarket', 'bidsonly', NULL);
-- newcomer joined after the profiles were loaded: bids on lots 5 (twice, one of them superseded), 6 and 7, won 7; two
-- comments on two cars beside its three bids stored as comments, and one comment on a duplicate lot row.
UPDATE public.auction_events SET winning_bidder_external_identity_id = '00000000-0000-0000-0000-0000000005e1'
 WHERE id = '00000000-0000-0000-0000-000000000407';
INSERT INTO public.external_auction_bids (bidder_external_identity_id, auction_event_id, bid_amount, bid_timestamp, superseded_by) VALUES
 ('00000000-0000-0000-0000-0000000005e1', '00000000-0000-0000-0000-000000000405', 100, '2026-12-20', NULL),
 ('00000000-0000-0000-0000-0000000005e1', '00000000-0000-0000-0000-000000000408', 100, '2026-12-20', gen_random_uuid()),
 ('00000000-0000-0000-0000-0000000005e1', '00000000-0000-0000-0000-000000000406', 100, '2026-12-21', NULL),
 ('00000000-0000-0000-0000-0000000005e1', '00000000-0000-0000-0000-000000000407', 100, '2026-12-22', NULL);
INSERT INTO public.auction_comments (vehicle_id, external_identity_id, comment_type, auction_event_id) VALUES
 ('00000000-0000-0000-0000-000000000101', '00000000-0000-0000-0000-0000000005e1', 'bid', '00000000-0000-0000-0000-000000000405'),
 ('00000000-0000-0000-0000-000000000101', '00000000-0000-0000-0000-0000000005e1', 'bid', '00000000-0000-0000-0000-000000000406'),
 ('00000000-0000-0000-0000-000000000102', '00000000-0000-0000-0000-0000000005e1', 'bid', '00000000-0000-0000-0000-000000000407'),
 ('00000000-0000-0000-0000-000000000101', '00000000-0000-0000-0000-0000000005e1', 'observation', '00000000-0000-0000-0000-000000000405'),
 ('00000000-0000-0000-0000-000000000102', '00000000-0000-0000-0000-0000000005e1', 'question', NULL),
 ('00000000-0000-0000-0000-000000000103', '00000000-0000-0000-0000-0000000005e1', 'question', '00000000-0000-0000-0000-000000000499');
-- winsonly won lots at a house that names its buyers, and no bid of it is stored.
INSERT INTO public.auction_events (source, source_url, outcome, winning_bidder_external_identity_id) VALUES
 ('pcarmarket', 'https://www.pcarmarket.com/auction/1', 'sold', '00000000-0000-0000-0000-0000000005e2'),
 ('pcarmarket', 'https://www.pcarmarket.com/auction/2', 'sold', '00000000-0000-0000-0000-0000000005e2'),
 ('pcarmarket', 'https://www.pcarmarket.com/auction/3', 'reserve_not_met', '00000000-0000-0000-0000-0000000005e2'),
 ('pcarmarket', 'https://www.pcarmarket.com/auction/4', 'sold', '00000000-0000-0000-0000-0000000005e5');
-- bidsonly is at the house that stores bids as comments and nowhere else: two on the lot it won, one on another, one on a
-- duplicate lot row.
INSERT INTO public.auction_comments (vehicle_id, external_identity_id, comment_type, auction_event_id)
SELECT '00000000-0000-0000-0000-000000000102', '00000000-0000-0000-0000-0000000005e5', 'bid', x.lot
  FROM (SELECT id AS lot FROM public.auction_events WHERE source_url IN ('https://www.pcarmarket.com/auction/3', 'https://www.pcarmarket.com/auction/4')
        UNION ALL SELECT id FROM public.auction_events WHERE source_url = 'https://www.pcarmarket.com/auction/4'
        UNION ALL SELECT '00000000-0000-0000-0000-000000000499') x;
-- talksalot has 2,001 comments, one of them a bid; bidsalot has 10,001 bids and a dated profile that says 40 auctions.
INSERT INTO public.auction_comments (vehicle_id, external_identity_id, comment_type)
SELECT '00000000-0000-0000-0000-000000000101', '00000000-0000-0000-0000-0000000005e3',
       CASE WHEN g = 1 THEN 'bid' ELSE 'observation' END FROM generate_series(1, 2001) g;
INSERT INTO public.external_auction_bids (bidder_external_identity_id, auction_event_id, bid_amount, bid_timestamp)
VALUES ('00000000-0000-0000-0000-0000000005e3', '00000000-0000-0000-0000-000000000405', 5, '2026-12-22');
INSERT INTO public.external_auction_bids (bidder_external_identity_id, auction_event_id, bid_amount, bid_timestamp)
SELECT '00000000-0000-0000-0000-0000000005e4', '00000000-0000-0000-0000-000000000405', g, '2026-12-22' FROM generate_series(1, 10001) g;
INSERT INTO public.mv_bidder_profiles (house, bat_username, total_bids, auctions_entered, wins) VALUES ('bat', 'BidsALot', 900, 40, 7);
SET ROLE anon;
DO $$
DECLARE d jsonb; m jsonb;
BEGIN
  d := public.actor_profile_read('identity', '00000000-0000-0000-0000-0000000005e1');
  m := public.t_measure(d, 'bidding', 'Auctions entered');
  PERFORM public.t_assert((m->>'value')::int = 3 AND m->'rank' = 'null'::jsonb AND (m->'coverage'->>'as_of')::timestamptz > now() - interval '1 minute',
    format('three auctions, as of now, no rank without a dated profile; got %s', m));
  PERFORM public.t_assert((public.t_measure(d, 'bidding', 'Wins')->>'value')::int = 1
    AND (public.t_measure(d, 'bidding', 'Win rate')->>'value')::numeric = 33.3, format('one of three won; got %s', d));
  m := public.t_measure(d, 'talking', 'Comments');
  PERFORM public.t_assert((m->>'value')::int = 2 AND (m->'coverage'->>'n')::int = 2,
    format('two comments on two cars: no bids, nothing from a duplicate lot row; got %s', m));

  d := public.actor_profile_read('identity', '00000000-0000-0000-0000-0000000005e2');
  PERFORM public.t_assert((public.t_measure(d, 'bidding', 'Wins')->>'value')::int = 2 AND public.t_measure(d, 'bidding', 'Win rate') IS NULL
    AND public.t_section(d, 'bidding')->'coverage'->>'grain' = 'lots won', format('wins without a stored bid; got %s', d));

  d := public.actor_profile_read('identity', '00000000-0000-0000-0000-0000000005e5');
  PERFORM public.t_assert((public.t_measure(d, 'bidding', 'Auctions entered')->>'value')::int = 2 AND (public.t_measure(d, 'bidding', 'Wins')->>'value')::int = 1
    AND (public.t_measure(d, 'bidding', 'Win rate')->>'value')::numeric = 50 AND public.t_measure(d, 'talking', 'Comments') IS NULL,
    format('bids stored only as comments are bids, not talk; got %s', d));

  d := public.actor_profile_read('identity', '00000000-0000-0000-0000-0000000005e3');
  m := public.t_measure(d, 'talking', 'Comments');
  PERFORM public.t_assert((m->>'value')::int = 2000 AND m->'coverage'->>'grain' = 'comments'
    AND m->>'method' LIKE '%duplicate lot row are still in the count', format('a busy handle is counted, its one bid taken off; got %s', m));

  d := public.actor_profile_read('identity', '00000000-0000-0000-0000-0000000005e4');
  m := public.t_measure(d, 'bidding', 'Auctions entered');
  PERFORM public.t_assert((m->>'value')::int = 40 AND (m->'coverage'->>'as_of')::timestamptz < now() - interval '1 day'
    AND m->>'method' LIKE '%more than 10,000 bids%', format('too many bids to open: the dated count under its own date; got %s', m));
END $$;
RESET ROLE;
SELECT public.t_assert(public.t_section(public.actor_profile_read('identity', '00000000-0000-0000-0000-0000000000e1'), 'performance') = t.d, 'selling is unchanged')
  FROM public.t_selling t;
SELECT 'actor_profile_read contract: PASS' AS result;

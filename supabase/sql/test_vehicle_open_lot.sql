-- Empty disposable PG17 only, run from the repository root:
--   psql -X -v ON_ERROR_STOP=1 -d dm_refinement_open_lot -f supabase/sql/test_vehicle_open_lot.sql
-- Contract for 20261231214500_vehicle_open_lot.sql: one car's open lot says what the auctions board says about it, lot by lot
-- (bid, count, opening price, close, currency, house, link, reserve, clock); a car the board does not list has none, unless
-- its house has gone quiet, when the board drops the house and names it; a visitor reads the same; the daily check finds a
-- difference.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
    OR current_setting('server_version_num')::int / 10000 <> 17
    OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
  RAISE NOTICE 'PASS %', label;
END $$;

CREATE TABLE public.canonical_makes (id uuid PRIMARY KEY, canonical_name text);
CREATE TABLE public.vehicles (
  id uuid PRIMARY KEY, year integer, make text, model text, canonical_make_id uuid, high_bid numeric, sale_price numeric,
  auction_end_date text, updated_at timestamptz DEFAULT now(), created_at timestamptz DEFAULT now(), primary_image_url text,
  origin_metadata jsonb, listing_url text, title text, listing_title text, is_public boolean NOT NULL DEFAULT true,
  deleted_at timestamptz, listing_kind text, sale_status text DEFAULT 'auction_live', platform_source text, auction_outcome text);
CREATE TABLE public.vehicle_events (vehicle_id uuid REFERENCES public.vehicles(id), source_platform text, source_url text, event_type text, event_status text,
  ended_at timestamptz, duplicate_of_event_id uuid);
CREATE TABLE public.auction_events_canonical (vehicle_id uuid REFERENCES public.vehicles(id), source text, source_url text, outcome text, auction_end_date timestamptz);
CREATE TABLE public.live_board_houses (house text PRIMARY KEY, label text NOT NULL, host_pattern text, enabled boolean NOT NULL DEFAULT false,
  note text, bid_max_age interval, last_full_read_at timestamptz, last_full_read_lots uuid[]);
CREATE TABLE public.done_checks (key text PRIMARY KEY, expectation text NOT NULL, count_sql text NOT NULL, said_done_in text NOT NULL,
  stall_days integer NOT NULL DEFAULT 7, added_at timestamptz NOT NULL DEFAULT now(), closed_at timestamptz, closed_reason text);
GRANT SELECT ON public.vehicles, public.canonical_makes, public.vehicle_events, public.auction_events_canonical, public.live_board_houses TO anon, authenticated;

INSERT INTO public.live_board_houses (house, label, host_pattern, enabled, bid_max_age) VALUES
  ('collecting-cars', 'Collecting Cars', '^https?://([a-z0-9-]+\.)*collectingcars\.com/', true, NULL),
  ('ebay-motors', 'eBay Motors', '^https?://([a-z0-9-]+\.)*ebay\.com/', true, interval '36 hours'),
  ('purplewave', 'Purple Wave', '^https://(www[.])?purplewave[.]com/auction/', true, interval '12 hours'),
  ('gooding', 'Gooding Christie''s', '^https?://([a-z0-9-]+\.)*goodingco\.com/', true, NULL),
  ('bonhams', 'Bonhams', '^https?://([a-z0-9-]+\.)*bonhams\.com/', false, NULL);

-- One lot a line: what the car's row says, and what a visitor to its page should read
-- (bid / count / opening price / hours since the read, currency, no reserve); nothing expected means no open lot.
CREATE TEMP TABLE lots (n integer PRIMARY KEY, says text, bid numeric, sale numeric, ends interval, house text, url text, m jsonb, expected text,
  public boolean NOT NULL DEFAULT true, deleted boolean NOT NULL DEFAULT false, kind text, status text NOT NULL DEFAULT 'auction_live', outcome text);
CREATE FUNCTION pg_temp.h(p_hours numeric) RETURNS text LANGUAGE sql AS $$
  SELECT to_char((now() - p_hours * interval '1 hour') AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') $$;
INSERT INTO lots (n, says, bid, sale, ends, house, url, m, expected) VALUES
  (1, 'a bid in the house''s own currency, no reserve', 44694, NULL, '2 days', 'collecting-cars', 'https://collectingcars.com/for-sale/a',
      jsonb_build_object('currency', 'gbp', 'no_reserve', true, 'bid_count', 71, 'last_sync', pg_temp.h(4)), '44694/71/-/4 GBP t'),
  (2, 'nobody has bid, and what it opens at', NULL, NULL, '1 hour', 'ebay-motors', 'https://ebay.com/itm/2',
      jsonb_build_object('bid_count', 0, 'current_bid', '5000.50', 'current_bid_kind', 'opening_price', 'source_observed_at', pg_temp.h(3)), '-/0/5000.50/3 USD f'),
  (3, 'a bid last read past the house''s limit is withheld with its count', 700, NULL, '1 hour', 'ebay-motors', 'https://ebay.com/itm/3',
      jsonb_build_object('bid_count', 4, 'current_bid', '700', 'current_bid_kind', 'high_bid', 'source_observed_at', pg_temp.h(90)), '-/-/-/90 USD f'),
  (4, 'the same old bid, confirmed by the house''s complete read five hours ago', 700, NULL, '1 hour', 'ebay-motors', 'https://ebay.com/itm/4',
      jsonb_build_object('bid_count', 4, 'current_bid', '700', 'current_bid_kind', 'high_bid', 'source_observed_at', pg_temp.h(90)), '700/4/-/5 USD f'),
  (5, 'eleven hours old at a house with a twelve hour limit', 400, NULL, '12 days', 'purplewave', 'https://purplewave.com/auction/270112/item/EW5',
      jsonb_build_object('bid_count', 3, 'purplewave_observed_at', pg_temp.h(11)), '400/3/-/11 USD f'),
  (6, 'thirteen hours old there', 325, NULL, '12 days', 'purplewave', 'https://purplewave.com/auction/270112/item/EW6',
      jsonb_build_object('bid_count', 2, 'purplewave_observed_at', pg_temp.h(13)), '-/-/-/13 USD f'),
  (7, 'no source name: the link names the house', NULL, 9000, '3 days', NULL, 'https://www.ebay.com/itm/7', NULL, '9000/-/-/- USD f'),
  (8, 'a source name of one house and a link of another: the link wins, and words where numbers belong say nothing', 610, NULL, '3 days', 'purplewave', 'https://collectingcars.com/for-sale/h',
      jsonb_build_object('last_sync', 'yesterday', 'bid_count', 'many', 'current_bid', 'TBD', 'current_bid_kind', 'opening_price'), '610/-/-/- USD f'),
  (9, 'a house that has gone quiet: the board drops it, the car''s page still knows its close', 50000, NULL, '9 days', 'gooding', 'https://goodingco.com/lot/9',
      jsonb_build_object('last_sync', pg_temp.h(90)), '50000/-/-/90 USD f');
INSERT INTO lots (n, says, bid, ends, house, url, public, deleted, kind, status, outcome, expected) VALUES
  -- An outcome alone does not take a lot off: this one closed under another link.
  (10, 'an earlier outcome under another link', 100, '5 days', 'collecting-cars', 'https://collectingcars.com/for-sale/again', true, false, NULL, 'auction_live', 'reserve_not_met', '100/-/-/- USD f'),
  (20, 'a Bring a Trailer lot is on its own board', 100, '1 day', 'bringatrailer', 'https://bringatrailer.com/listing/x', true, false, NULL, 'auction_live', NULL, NULL),
  (21, 'a house that is switched off', 100, '1 day', 'bonhams', 'https://www.bonhams.com/auction/1/lot/2', true, false, NULL, 'auction_live', NULL, NULL),
  (22, 'past its close', 100, '-1 minute', 'ebay-motors', 'https://ebay.com/itm/22', true, false, NULL, 'auction_live', NULL, NULL),
  (23, 'private', 100, '1 day', 'ebay-motors', 'https://ebay.com/itm/23', false, false, NULL, 'auction_live', NULL, NULL),
  (24, 'deleted', 100, '1 day', 'ebay-motors', 'https://ebay.com/itm/24', true, true, NULL, 'auction_live', NULL, NULL),
  (25, 'not a vehicle', 100, '1 day', 'ebay-motors', 'https://ebay.com/itm/25', true, false, 'non_vehicle_item', 'auction_live', NULL, NULL),
  (26, 'not at auction', 100, '1 day', 'ebay-motors', 'https://ebay.com/itm/26', true, false, NULL, 'for_sale', NULL, NULL),
  (27, 'closed in both ledgers under this very link: the later deadline is the next lot''s', 100, '5 days', 'collecting-cars', 'https://collectingcars.com/for-sale/old', true, false, NULL, 'auction_live', 'reserve_not_met', NULL);
INSERT INTO public.vehicles (id, year, make, model, high_bid, sale_price, auction_end_date, origin_metadata, listing_url, platform_source, is_public, deleted_at, listing_kind, sale_status, auction_outcome, updated_at)
SELECT format('cccccccc-0000-0000-0000-%s', lpad(n::text, 12, '0'))::uuid, 1990, 'X', 'Y', bid, sale, (now() + ends)::text, m, url, house, public,
       CASE WHEN deleted THEN now() END, kind, status, outcome, CASE WHEN house = 'gooding' THEN now() - interval '2 days' ELSE now() END FROM lots;
INSERT INTO public.auction_events_canonical
SELECT id, 'collecting_cars', CASE WHEN listing_url ~ 'old$' THEN listing_url || '/' ELSE 'https://collectingcars.com/for-sale/first' END,
       'reserve_not_met', now() - interval '2 months' FROM public.vehicles WHERE auction_outcome IS NOT NULL;
INSERT INTO public.vehicle_events SELECT vehicle_id, source, source_url, 'auction', 'ended', auction_end_date FROM public.auction_events_canonical;
UPDATE public.live_board_houses SET last_full_read_at = now() - interval '5 hours', last_full_read_lots = '{cccccccc-0000-0000-0000-000000000004}' WHERE house = 'ebay-motors';

\ir helpers/market_pulse_live_houses_live_20261231.sql
\ir ../migrations/20261231214500_vehicle_open_lot.sql
\ir ../migrations/20261231214500_vehicle_open_lot.sql

CREATE FUNCTION pg_temp.line(j jsonb) RETURNS text LANGUAGE sql AS $$
  SELECT format('%s/%s/%s/%s %s %s', coalesce(j->>'current_bid', '-'), coalesce(j->>'bid_count', '-'), coalesce(j->>'opening_price', '-'),
    coalesce(round(extract(epoch FROM now() - (j->>'read_at')::timestamptz) / 3600)::text, '-'), j->>'currency', left(j->>'no_reserve', 1)) WHERE j IS NOT NULL $$;
SELECT pg_temp.ok(l.says, pg_temp.line(public.vehicle_open_lot(v.id)) IS NOT DISTINCT FROM l.expected)
  FROM lots l JOIN public.vehicles v ON v.listing_url = l.url ORDER BY l.n;
SELECT pg_temp.ok('the link names the house before the source name does', public.vehicle_open_lot('cccccccc-0000-0000-0000-000000000008')->>'label' = 'Collecting Cars'
  AND public.vehicle_open_lot('cccccccc-0000-0000-0000-000000000007')->>'house' = 'ebay-motors');
SELECT pg_temp.ok('no car, no lot', public.vehicle_open_lot(NULL) IS NULL AND public.vehicle_open_lot('00000000-0000-0000-0000-000000000000') IS NULL);

-- The board and the page of the car, lot by lot, with the count the daily check runs.
SELECT count_sql AS daily FROM public.done_checks WHERE key = 'open-lot-same-on-page-and-board' \gset
CREATE TEMP TABLE counted (step text, left_n bigint, of_n bigint);
INSERT INTO counted SELECT 'same', x.* FROM (:daily) x;
SELECT pg_temp.ok('every lot on the board says the same on its car''s page', left_n = 0 AND of_n = 9) FROM counted WHERE step = 'same';
SELECT pg_temp.ok('the cars with an open lot are the board''s, the quiet house''s included',
  (SELECT count(*) FROM public.vehicles v WHERE public.vehicle_open_lot(v.id) IS NOT NULL)
  = (SELECT sum((h->>'lots')::int) FROM jsonb_array_elements(public.market_pulse_live_houses()->'houses') h));
SELECT pg_temp.ok('the check may stand in done_checks', count_sql ~* '^\s*(select|with)\s' AND position(';' IN count_sql) = 0
  AND length(expectation) BETWEEN 12 AND 200 AND key ~ '^[a-z0-9]+(-[a-z0-9]+){1,8}$') FROM public.done_checks;

-- Who may read it: a visitor, the same words; not everybody by default.
CREATE TEMP TABLE seen AS SELECT v.id, public.vehicle_open_lot(v.id) AS j FROM public.vehicles v;
GRANT SELECT ON seen TO anon;
SET ROLE anon;
SELECT count(*) FILTER (WHERE public.vehicle_open_lot(id) IS DISTINCT FROM j) AS differs, count(j) AS open FROM seen \gset
RESET ROLE;
SELECT pg_temp.ok('a visitor reads what an admin reads', :differs = 0 AND :open = 10
  AND (SELECT array_agg(a.grantee::regrole::text ORDER BY a.grantee::regrole::text) FROM pg_proc p, aclexplode(p.proacl) a
        WHERE p.oid = 'public.vehicle_open_lot(uuid)'::regprocedure AND a.grantee <> p.proowner) = '{anon,authenticated,service_role}');

-- A board whose rule changes alone is found out by the daily check.
DO $$ BEGIN EXECUTE replace(pg_get_functiondef('public.market_pulse_live_houses()'::regprocedure), 'COALESCE(v.high_bid, v.sale_price)', 'v.high_bid'); END $$;
INSERT INTO counted SELECT 'changed', x.* FROM (:daily) x;
SELECT pg_temp.ok('a rule changed in one place only is counted', left_n = 1) FROM counted WHERE step = 'changed';

\ir ../rollbacks/20261231214500_vehicle_open_lot_down.sql
\ir ../rollbacks/20261231214500_vehicle_open_lot_down.sql
SELECT pg_temp.ok('the undo takes the reader away and ends the check', to_regprocedure('public.vehicle_open_lot(uuid)') IS NULL
  AND NOT EXISTS (SELECT FROM public.done_checks WHERE closed_at IS NULL));
\ir ../migrations/20261231214500_vehicle_open_lot.sql
SELECT pg_temp.ok('and applying it again opens both', public.vehicle_open_lot('cccccccc-0000-0000-0000-000000000005') IS NOT NULL
  AND (SELECT closed_at IS NULL AND closed_reason IS NULL FROM public.done_checks));

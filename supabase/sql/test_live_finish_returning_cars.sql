-- Empty disposable PG17 dm_refinement_* database only. Synthetic rows; never run on production.
-- Contract for 20270101024500_live_finish_returning_cars.sql:
--   * a car whose row still reads as its last auction left it (sold, ended), or that was first seen on a site that is not a
--     board house, is given the estimate of the lot open now;
--   * a lot whose own end a late bid moved is given its estimate after its car's row has passed the scheduled end;
--   * the house is not asked: a lot open anywhere counts;
--   * a lot that is over, sold or a duplicate opens nothing, and neither does a car that is private, deleted or not a
--     vehicle;
--   * a car open by both its row and its lot is given once; naming cars narrows both;
--   * the estimate itself still has to be the hourly run's, computed or confirmed within two hours.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
     OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.hammer_predictions') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 dm_refinement_* database';
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
CREATE FUNCTION pg_temp.ok(label text, value boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF value IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
  RAISE NOTICE 'PASS %', label;
END $$;

CREATE TABLE public.vehicles (id uuid PRIMARY KEY, is_public boolean, deleted_at timestamptz, listing_kind text,
  sale_status text, platform_source text, auction_end_date text, listing_url text);
CREATE TABLE public.vehicle_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles(id),
  source_platform text, event_type text, event_status text, ended_at timestamptz, sold_at timestamptz,
  duplicate_of_event_id uuid);
CREATE TABLE public.live_board_houses (house text PRIMARY KEY, label text, host_pattern text, enabled boolean);
CREATE TABLE public.auction_events_canonical (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), source text, source_url text, outcome text,
  auction_end_date timestamptz);
CREATE TABLE public.hammer_predictions (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles(id),
  model_version integer, predicted_hammer numeric, predicted_low numeric, predicted_high numeric, confidence_score numeric,
  current_bid numeric, predicted_at timestamptz, notes text);
CREATE TABLE public.done_checks (key text PRIMARY KEY, expectation text NOT NULL, count_sql text NOT NULL,
  said_done_in text NOT NULL, stall_days integer NOT NULL DEFAULT 7);
CREATE FUNCTION public.market_pulse_live() RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT '{}'::jsonb $$;

\ir ../migrations/20261230204500_live_finish_checks.sql

-- Every car has an estimate of ten minutes ago, but for 14, whose estimate nobody confirmed for five hours.
CREATE FUNCTION pg_temp.car(n int, p_status text, p_row_ends interval, p_public boolean DEFAULT true, p_deleted timestamptz DEFAULT NULL,
                            p_kind text DEFAULT 'vehicle', p_age interval DEFAULT '10 minutes') RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.vehicles VALUES (('00000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid, p_public, p_deleted, p_kind,
    p_status, 'bringatrailer', (now() + p_row_ends)::text, 'https://bringatrailer.com/listing/fixture-' || n);
  INSERT INTO public.hammer_predictions (vehicle_id, model_version, predicted_hammer, predicted_low, predicted_high, confidence_score, current_bid, predicted_at, notes)
  VALUES (('00000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid, 32, n * 1000, n * 800, n * 1300, 0.8, n * 900, now() - p_age, '{"grade":"A"}');
$$;
CREATE FUNCTION pg_temp.lot(n int, p_ends interval, p_status text DEFAULT 'active', p_venue text DEFAULT 'bat', p_type text DEFAULT 'auction',
                            p_sold timestamptz DEFAULT NULL, p_duplicate uuid DEFAULT NULL) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.vehicle_events (vehicle_id, source_platform, event_type, event_status, ended_at, sold_at, duplicate_of_event_id)
  VALUES (('00000000-0000-4000-8000-0000000000' || lpad(n::text, 2, '0'))::uuid, p_venue, p_type, p_status, now() + p_ends, p_sold, p_duplicate);
$$;
SELECT pg_temp.car(1, 'auction_live', '5 hours'),   pg_temp.lot(1, '5 hours');                     -- open by both
SELECT pg_temp.car(2, 'sold', '-400 days'),         pg_temp.lot(2, '-400 days', 'sold', p_sold => now() - interval '400 days'),
       pg_temp.lot(2, '5 hours');                                                                  -- sold before, open now
SELECT pg_temp.car(3, 'ended', '-90 days'),         pg_temp.lot(3, '2 days', 'live');              -- offered before, open now
SELECT pg_temp.car(4, 'auction_live', '-4 minutes'), pg_temp.lot(4, '90 seconds');                 -- overtime
SELECT pg_temp.car(5, 'auction_live', '-4 minutes'), pg_temp.lot(5, '-1 minute');                  -- over
SELECT pg_temp.car(6, 'sold', '-1 minute'),         pg_temp.lot(6, '1 hour', p_sold => now());     -- its lot has a sale
SELECT pg_temp.car(7, 'sold', '-400 days'),         pg_temp.lot(7, '5 hours', p_duplicate => '00000000-0000-4000-8000-0000000000ff');
SELECT pg_temp.car(8, 'sold', '-400 days'),         pg_temp.lot(8, '5 hours', p_venue => 'collecting_cars');  -- open at another house
SELECT pg_temp.car(9, 'sold', '-400 days'),         pg_temp.lot(9, '5 hours', p_type => 'listing');
SELECT pg_temp.car(10, 'sold', '-400 days', p_public => false),          pg_temp.lot(10, '5 hours');
SELECT pg_temp.car(11, 'sold', '-400 days', p_deleted => now()),         pg_temp.lot(11, '5 hours');
SELECT pg_temp.car(12, 'sold', '-400 days', p_kind => 'non_vehicle_item'), pg_temp.lot(12, '5 hours');
SELECT pg_temp.car(13, 'auction_live', '5 hours');                                                 -- open by its row alone
SELECT pg_temp.car(14, 'sold', '-400 days', p_age => '5 hours'), pg_temp.lot(14, '5 hours');       -- open, estimate too old
SELECT pg_temp.car(15, 'sold', '-400 days'),        pg_temp.lot(15, '5 hours', 'unknown');         -- its lot is not known to be open
SELECT pg_temp.car(16, 'auction_live', '5 hours'),  pg_temp.lot(16, '5 hours');                    -- first seen in a dealer's ad
UPDATE public.vehicles SET platform_source = 'classiccars', listing_url = 'https://classiccars.com/listings/view/16' WHERE id = '00000000-0000-4000-8000-000000000016';

CREATE FUNCTION pg_temp.shown(p uuid[] DEFAULT NULL) RETURNS int[] LANGUAGE sql AS $$
  SELECT coalesce(array_agg(right(r->>0, 2)::int ORDER BY r->>0), '{}') FROM jsonb_array_elements(public.live_finish_estimates(p)->'rows') r
$$;
SELECT pg_temp.ok('before: only the cars whose own row says the lot is open', pg_temp.shown() = '{1,13}');

\ir ../migrations/20270101024500_live_finish_returning_cars.sql
SELECT pg_temp.ok('returning cars and the lot in overtime are given theirs, once each, and nothing else opens', pg_temp.shown() = '{1,2,3,4,8,13,16}');
SELECT pg_temp.ok('the estimate given is the lot''s own row',
  (SELECT r->>1 = '2000' AND r->>2 = '1600' AND r->>3 = '2600' AND r->>4 = 'A' FROM jsonb_array_elements(public.live_finish_estimates()->'rows') r
   WHERE r->>0 LIKE '%02'));
SELECT pg_temp.ok('naming cars narrows both ways in',
  pg_temp.shown(ARRAY['00000000-0000-4000-8000-000000000002', '00000000-0000-4000-8000-000000000005', '00000000-0000-4000-8000-000000000013']::uuid[]) = '{2,13}');

-- The hammer falls: the lot closes by itself, with the car's row untouched.
UPDATE public.vehicle_events SET ended_at = now() - interval '1 second' WHERE vehicle_id = '00000000-0000-4000-8000-000000000004';
SELECT pg_temp.ok('a lot in overtime leaves when its own end passes', pg_temp.shown() = '{1,2,3,8,13,16}');

\ir ../migrations/20270101024500_live_finish_returning_cars.sql
SELECT pg_temp.ok('applying it twice changes nothing', pg_temp.shown() = '{1,2,3,8,13,16}');
SELECT pg_temp.ok('still a stable definer with a pinned path', p.prosecdef AND p.provolatile = 's' AND p.proconfig @> ARRAY['search_path=public, pg_temp'])
FROM pg_proc p WHERE p.oid = 'public.live_finish_estimates(uuid[])'::regprocedure;

-- A body this migration was not written on is refused, not overwritten: the transaction it runs in does not commit.
CREATE OR REPLACE FUNCTION public.live_finish_estimates(p_vehicle_ids uuid[] DEFAULT NULL::uuid[]) RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT '{"other": true}'::jsonb $$;
\set ON_ERROR_STOP off
BEGIN;
\ir ../migrations/20270101024500_live_finish_returning_cars.sql
COMMIT;
\set ON_ERROR_STOP on
SELECT pg_temp.ok('a body it was not written on is left alone', public.live_finish_estimates() = '{"other": true}');

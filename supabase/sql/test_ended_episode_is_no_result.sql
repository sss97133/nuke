-- Isolated PostgreSQL 17 contract for 20261231002100_ended_episode_is_no_result.sql. Synthetic rows only; never production.
--   createdb dm_refinement_ended_episode_ci
--   psql -X -v ON_ERROR_STOP=1 -d dm_refinement_ended_episode_ci -f supabase/sql/test_ended_episode_is_no_result.sql
-- An episode that only says it ended never becomes a lot row, whatever bid or buyer it carries; one that sold becomes 'sold';
-- one that says the reserve was not met becomes 'reserve_not_met'. A feed row whose own text says "Bid to" keeps 'bid_to'.
-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable database (the guard below refuses any other).
-- The bug is shown first on the function as it stood. Fixtures are those of test_missing_bat_lots.sql.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
     OR to_regclass('public.auction_events') IS NOT NULL
     OR to_regclass('public.vehicle_events') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty, disposable dm_refinement_* database';
  END IF;
END $$;
SET statement_timeout = '30s';
SET lock_timeout = '3s';

DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;

CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
  RAISE NOTICE 'PASS %', label;
END $$;

-- Prod shapes (columns the writer and the trigger touch; constraints as on prod 2026-10-06).
CREATE TABLE public.vehicles (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), status text DEFAULT 'active',
  merged_into_vehicle_id uuid, deleted_at timestamptz
);
CREATE TABLE public.auction_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  vehicle_id uuid, source text NOT NULL, source_url text, source_listing_id text, lot_number text,
  auction_start_date timestamptz, auction_end_date timestamptz,
  outcome text NOT NULL CONSTRAINT auction_events_outcome_check
    CHECK (outcome = ANY (ARRAY['sold','reserve_not_met','no_sale','bid_to','cancelled','relisted','pending','live'])),
  high_bid numeric, winning_bid numeric, winning_bidder text, seller_name text, total_bids integer,
  unique_bidders integer, page_views integer, watchers integer, comments_count integer,
  scraped_at timestamptz DEFAULT now(), raw_data jsonb,
  created_at timestamptz DEFAULT now(), updated_at timestamptz DEFAULT now()
);
ALTER TABLE public.auction_events ADD CONSTRAINT auction_events_vehicle_id_fkey
  FOREIGN KEY (vehicle_id) REFERENCES public.vehicles(id) ON DELETE RESTRICT NOT VALID;
CREATE UNIQUE INDEX idx_auction_events_vehicle_source_url ON public.auction_events (vehicle_id, source_url);
CREATE INDEX idx_auction_events_vehicle ON public.auction_events (vehicle_id);
CREATE TABLE public.vehicle_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid NOT NULL, source_platform text NOT NULL,
  source_url text, source_listing_id text, event_type text NOT NULL DEFAULT 'auction', event_status text NOT NULL,
  ended_at timestamptz, sold_at timestamptz, current_price numeric, final_price numeric,
  bid_count integer DEFAULT 0, comment_count integer DEFAULT 0, view_count integer DEFAULT 0, watcher_count integer DEFAULT 0,
  seller_identifier text, buyer_identifier text, metadata jsonb DEFAULT '{}'::jsonb,
  extracted_at timestamptz DEFAULT now(), extraction_method text, extraction_source text,
  created_at timestamptz DEFAULT now(), updated_at timestamptz DEFAULT now(),
  pad text DEFAULT repeat('p', 5000)  -- test only: PLAIN storage puts one row per heap block
);
ALTER TABLE public.vehicle_events ALTER COLUMN pad SET STORAGE PLAIN;
CREATE INDEX idx_vehicle_events_source_url ON public.vehicle_events (source_url);
CREATE TABLE public.bat_listings (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid, bat_listing_url text NOT NULL UNIQUE,
  bat_lot_number text, auction_end_date date, sale_date date, sale_price integer, final_bid integer,
  seller_username text, buyer_username text, comment_count integer DEFAULT 0, bid_count integer DEFAULT 0,
  view_count integer DEFAULT 0, listing_status text, scraped_at timestamptz DEFAULT now(), raw_data jsonb,
  created_at timestamptz DEFAULT now(), updated_at timestamptz DEFAULT now()
);
CREATE TABLE public.auction_comments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  auction_event_id uuid REFERENCES public.auction_events(id) ON DELETE CASCADE,
  vehicle_id uuid, platform text, source_url text, content_hash text, comment_text text
);
CREATE INDEX idx_auction_comments_auction ON public.auction_comments (auction_event_id);
CREATE TABLE public.pipeline_registry (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), table_name text NOT NULL, column_name text,
  owned_by text NOT NULL, description text NOT NULL, valid_values text[],
  do_not_write_directly boolean NOT NULL DEFAULT false, write_via text,
  created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (table_name, column_name)
);
-- The live transfer trigger, with pg_net stubbed: every call is logged.
CREATE TABLE public._app_secrets (key text PRIMARY KEY, value text);
CREATE SCHEMA net;
CREATE TABLE net.calls (id bigint GENERATED ALWAYS AS IDENTITY, url text, body jsonb);
CREATE FUNCTION net.http_post(url text, headers jsonb, body jsonb, timeout_milliseconds integer) RETURNS bigint
LANGUAGE sql AS $$ INSERT INTO net.calls (url, body) VALUES (url, body) RETURNING id $$;
-- pg_get_functiondef of 2026-10-06 ~12:45Z, verbatim (md5 29cd0119a2a2fae0e77d0962c68a0dd0 on prod and on PG17 17.9).
CREATE OR REPLACE FUNCTION public.auto_create_transfer_on_auction_close()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
  v_url text;
  v_key text;
BEGIN
  IF NEW.outcome IS DISTINCT FROM 'sold' THEN
    RETURN NEW;
  END IF;
  IF OLD.outcome = 'sold' THEN
    RETURN NEW;
  END IF;

  v_key := COALESCE(
    (SELECT value FROM public._app_secrets WHERE key = 'service_role_key' LIMIT 1),
    current_setting('app.settings.service_role_key', true),
    current_setting('app.service_role_key', true)
  );

  v_url := 'https://qkgaybvrernstplzjaam.supabase.co/functions/v1/transfer-automator';

  BEGIN
    PERFORM net.http_post(
      url := v_url,
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'Authorization', 'Bearer ' || COALESCE(v_key, '')
      ),
      body := jsonb_build_object(
        'action', 'seed_from_auction',
        'auction_event_id', NEW.id::text
      ),
      timeout_milliseconds := 30000
    );
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING '[auto_create_transfer] pg_net call failed: %', SQLERRM;
  END;

  RETURN NEW;
END;
$function$;
SELECT pg_temp.ok('trigger fixture is the live definition (fingerprint)',
  md5(pg_get_functiondef('public.auto_create_transfer_on_auction_close()'::regprocedure)) = '29cd0119a2a2fae0e77d0962c68a0dd0'); -- gitleaks:allow (function fingerprint, not a secret)
CREATE TRIGGER trg_auto_create_transfer_on_auction_close AFTER INSERT OR UPDATE OF outcome ON public.auction_events
FOR EACH ROW EXECUTE FUNCTION public.auto_create_transfer_on_auction_close();
CREATE FUNCTION pg_temp.u(s text) RETURNS text LANGUAGE sql AS $$ SELECT 'https://bringatrailer.com/listing/' || s $$;
CREATE FUNCTION pg_temp.vid(n int) RETURNS uuid LANGUAGE sql AS $$ SELECT ('10000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
CREATE FUNCTION pg_temp.lot(s text) RETURNS text LANGUAGE sql AS $$
  SELECT concat_ws('|', outcome, high_bid, coalesce(winning_bid::text, '-'), coalesce(winning_bidder, '-'))
  FROM public.auction_events WHERE source_url = pg_temp.u(s) $$;
INSERT INTO public.vehicles (id) SELECT pg_temp.vid(n) FROM generate_series(1, 12) n;

\ir ../migrations/20261006130000_idx_auction_events_bat_lot_slug.sql
\ir ../migrations/20261006133500_idx_evidence_bat_lot_slug.sql
\ir ../migrations/20261006130500_idx_auction_comments_unkeyed_lot_slug.sql
SET statement_timeout = '30s';
SET lock_timeout = '3s';
\ir ../migrations/20261006131500_create_missing_bat_auction_events.sql
SET statement_timeout = '30s';
CREATE FUNCTION pg_temp.run(p_source text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT public.create_missing_bat_auction_events(500, 0, p_source, 5000) $$;

-- the shape of the 11,746: ended, a bid that is the sale price, a buyer named, no price of its own
INSERT INTO public.vehicle_events (vehicle_id, source_platform, source_url, event_status, final_price, current_price, buyer_identifier, sold_at) VALUES
  (pg_temp.vid(1), 'bat', pg_temp.u('was-the-bug'), 'ended', NULL, 11800, 'buyer1', NULL);
SELECT pg_temp.run('vehicle_events');
SELECT pg_temp.ok('before: an ended episode with a bid was written as not sold', pg_temp.lot('was-the-bug') = 'bid_to|11800|-|-');

INSERT INTO public.vehicle_events (vehicle_id, source_platform, source_url, event_status, final_price, current_price, buyer_identifier, sold_at) VALUES
  (pg_temp.vid(2), 'bat', pg_temp.u('ended-bid-buyer'), 'ended', NULL, 17400, 'buyer2', NULL),
  (pg_temp.vid(3), 'bat', pg_temp.u('ended-bid'), 'ended', NULL, 23255, NULL, NULL),
  (pg_temp.vid(4), 'bat', pg_temp.u('sold'), 'sold', 25000, 25000, 'buyer4', '2025-05-13 00:00Z'),
  (pg_temp.vid(5), 'bat', pg_temp.u('reserve'), 'reserve_not_met', NULL, 31000, NULL, NULL),
  (pg_temp.vid(6), 'bat', pg_temp.u('reserve-no-bid'), 'reserve_not_met', NULL, NULL, NULL, NULL),
  (pg_temp.vid(7), 'bat', pg_temp.u('unsold'), 'unsold', NULL, 9000, NULL, NULL),   -- 1,064 lots that sold carry this word
  (pg_temp.vid(8), 'bat', pg_temp.u('reserve-feed-price'), 'reserve_not_met', NULL, 8000, NULL, NULL);
INSERT INTO public.bat_listings (vehicle_id, bat_listing_url, listing_status, sale_price, final_bid, raw_data) VALUES
  (pg_temp.vid(8), pg_temp.u('reserve-feed-price') || '/', 'reserve_not_met', 9500, 8000, '{}'),
  (pg_temp.vid(9), pg_temp.u('feed-ended') || '/', 'ended', NULL, 6000, '{}'),
  (pg_temp.vid(10), pg_temp.u('feed-sold') || '/', 'sold', 7000, 7000, '{}'),
  (NULL, pg_temp.u('text-bid-to') || '/', 'ended', NULL, 6100, '{"timestamp_end":1767380700,"sold_text":"Bid to USD $6,100"}'),
  (NULL, pg_temp.u('text-none') || '/', 'ended', NULL, 6200, '{"timestamp_end":1767380700}'),
  (NULL, pg_temp.u('text-sold-for') || '/', 'ended', NULL, 6300, '{"timestamp_end":1767380700,"sold_text":"Sold for USD $6,300"}');
INSERT INTO public.auction_comments (vehicle_id, platform, source_url, content_hash) VALUES
  (pg_temp.vid(11), 'bat', pg_temp.u('text-bid-to'), 'a'), (pg_temp.vid(12), 'bat', pg_temp.u('text-none'), 'b'),
  (pg_temp.vid(12), 'bat', pg_temp.u('text-sold-for'), 'c');

\ir ../migrations/20261231002100_ended_episode_is_no_result.sql
\ir ../migrations/20261231002100_ended_episode_is_no_result.sql
SET statement_timeout = '30s';

CREATE TEMP TABLE r AS SELECT s AS source, pg_temp.run(s) AS result FROM unnest(ARRAY['vehicle_events', 'bat_listings', 'bat_listings_comment_vehicle']) s;
SELECT pg_temp.ok('ended with a bid and a buyer: no result, no row', pg_temp.lot('ended-bid-buyer') IS NULL);
SELECT pg_temp.ok('ended with a bid: no result, no row', pg_temp.lot('ended-bid') IS NULL);
SELECT pg_temp.ok('sold: price, winner', pg_temp.lot('sold') = 'sold|25000|25000|buyer4');
SELECT pg_temp.ok('reserve not met: said by the episode, high bid only', pg_temp.lot('reserve') = 'reserve_not_met|31000|-|-');
SELECT pg_temp.ok('reserve not met without a bid: no row', pg_temp.lot('reserve-no-bid') IS NULL);
SELECT pg_temp.ok('"unsold" is still not a result', pg_temp.lot('unsold') IS NULL);
SELECT pg_temp.ok('reserve not met against a feed price: conflicting, no row', pg_temp.lot('reserve-feed-price') IS NULL);
SELECT pg_temp.ok('the episode skips are counted by reason',
  (SELECT result -> 'skipped' ->> 'no_result' = '4' AND result -> 'skipped' ->> 'conflicting_evidence' = '1'
     AND result ->> 'created' = '2' AND result ->> 'created_bid_to' = '0' FROM r WHERE source = 'vehicle_events'));
SELECT pg_temp.ok('feed row naming a car, ended: no row', pg_temp.lot('feed-ended') IS NULL);
SELECT pg_temp.ok('feed row naming a car, sold', pg_temp.lot('feed-sold') = 'sold|7000|7000|-');
SELECT pg_temp.ok('feed text "Bid to" is a stated result', pg_temp.lot('text-bid-to') = 'bid_to|6100|-|-');
SELECT pg_temp.ok('feed row ended with no text: no row', pg_temp.lot('text-none') IS NULL);
SELECT pg_temp.ok('feed row ended whose text says sold: no row', pg_temp.lot('text-sold-for') IS NULL);
SELECT pg_temp.ok('a lot already written is not touched', pg_temp.lot('was-the-bug') = 'bid_to|11800|-|-');
SELECT pg_temp.ok('the function says so', obj_description('public.create_missing_bat_auction_events(integer,bigint,text,integer,boolean)'::regprocedure)
  LIKE '%an episode that only says ended is skipped as no_result%');
SELECT pg_temp.ok('still service role only', NOT has_function_privilege('anon', 'public.create_missing_bat_auction_events(integer,bigint,text,integer,boolean)', 'EXECUTE')
  AND NOT has_function_privilege('authenticated', 'public.create_missing_bat_auction_events(integer,bigint,text,integer,boolean)', 'EXECUTE'));

\ir ../rollbacks/20261231002100_ended_episode_is_no_result_down.sql
SELECT pg_temp.ok('the undo restores the body as it was', md5(prosrc) = '13a482bfaaff18a4e67ac7e399fba956') FROM pg_proc WHERE proname = 'create_missing_bat_auction_events';

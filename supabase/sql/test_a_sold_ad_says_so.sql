-- Disposable PostgreSQL 17 contract of 20270101020000_a_sold_ad_says_so: what Facebook showed of an ad, on the listing, on the car's event and for
-- the market feed. Before and after, the rows already on file, the daily count and the undo. Synthetic rows only.
-- The words on the page are tested on the page reader's own chain: test_a_sold_ad_says_so_on_its_page.sql.
-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm\_refinement\_%' THEN RAISE EXCEPTION 'run this in a disposable database named dm_refinement_*'; END IF;
END $$;
SET client_min_messages = warning;
SET timezone = 'UTC';
DO $$ BEGIN
  CREATE ROLE anon; CREATE ROLE authenticated; CREATE ROLE service_role BYPASSRLS;
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

CREATE TABLE vehicles (id uuid PRIMARY KEY, is_for_sale boolean);
CREATE TABLE marketplace_listings (id uuid PRIMARY KEY, facebook_id text UNIQUE, title text, price integer, current_price numeric, location text, url text,
  image_url text, all_images text[], description text, mileage integer, platform text DEFAULT 'facebook_marketplace', status text DEFAULT 'active', user_saved boolean DEFAULT false,
  parsed_year integer, vehicle_id uuid REFERENCES public.vehicles(id), created_at timestamptz DEFAULT now(), first_seen_at timestamptz, last_seen_at timestamptz, scraped_at timestamptz,
  removed_at timestamptz, removal_reason text, raw_scrape_data jsonb);
CREATE TABLE fb_listing_sightings (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), listing_id uuid NOT NULL REFERENCES marketplace_listings(id), sweep_job_id uuid,
  price_at_sighting numeric, seen_at timestamptz NOT NULL DEFAULT now(), source text DEFAULT 'sweep', submitted_by text, state text);
CREATE TABLE marketplace_revisit_queue (listing_id uuid);
CREATE TABLE listing_observations (id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, marketplace_listing_id uuid, vehicle_id uuid REFERENCES public.vehicles(id), type_key text, value_text text,
  value_num numeric, evidence_kind text, source_field text, confidence real, extractor text);
CREATE TABLE vehicle_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid NOT NULL REFERENCES public.vehicles(id), source_platform text NOT NULL, source_listing_id text, source_url text,
  event_type text NOT NULL DEFAULT 'auction', event_status text NOT NULL DEFAULT 'active', current_price numeric, final_price numeric, sold_at timestamptz, ended_at timestamptz, extracted_at timestamptz,
  extraction_method text, extraction_run_id text, metadata jsonb DEFAULT '{}', created_at timestamptz DEFAULT now(), updated_at timestamptz DEFAULT now());
CREATE UNIQUE INDEX ON vehicle_events (vehicle_id, source_platform, source_listing_id) WHERE source_listing_id IS NOT NULL;
CREATE TABLE listing_outcomes (id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, marketplace_listing_id uuid, vehicle_id uuid REFERENCES public.vehicles(id), outcome_kind text NOT NULL, outcome_at timestamptz NOT NULL,
  price numeric, prev_price numeric, days_from_first_seen numeric, origin_table text NOT NULL, origin_id text NOT NULL, UNIQUE (origin_table, origin_id, outcome_kind, outcome_at));

-- The count table, the writer as it is, its trigger, the look and the feed's change clock, from the files that define them.
\set counts `sed -n '/^CREATE TABLE IF NOT EXISTS public.done_checks (/,/^);/p' supabase/migrations/20261230091500_done_checks.sql`
:counts
\set landing `sed -n '/^CREATE TABLE IF NOT EXISTS public.marketplace_listing_event_log/,/^);/p; /^CREATE OR REPLACE FUNCTION public.trg_land_marketplace_listing_event/,/^\$fn\$;/p; /^CREATE TRIGGER trg_land_marketplace_listing_event/,/;$/p' supabase/migrations/20261201113419_land_marketplace_listing_event.sql`
:landing
\set writer `sed -n '/^CREATE OR REPLACE FUNCTION public.marketplace_listing_posted_at/,/^\$fn\$;/p; /^CREATE OR REPLACE FUNCTION public.land_marketplace_listing_event(/,/^\$fn\$;/p' supabase/migrations/20261201160809_marketplace_listing_posted_at_clock.sql`
:writer
\set look `sed -n '/^CREATE OR REPLACE FUNCTION public.marketplace_revisit_record(/,/^END \$fn\$;/p' supabase/migrations/20270101010000_facebook_ads_are_followed.sql`
:look
-- The log of what became of a listing, written as trg_listing_snapshot_capture does: on every change, after the first row.
\set outcomes `sed -n '/^CREATE OR REPLACE FUNCTION public.listing_outcome_from_ml(/,/^END \$fn\$;/p' supabase/migrations/20261209280000_listing_observation_layer.sql`
:outcomes
CREATE FUNCTION outcomes() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN PERFORM listing_outcome_from_ml(OLD, NEW); RETURN NULL; END $$;
CREATE TRIGGER trg_listing_snapshot_capture_upd AFTER UPDATE OF price, current_price, status, removed_at ON marketplace_listings FOR EACH ROW EXECUTE FUNCTION outcomes();
CREATE FUNCTION update_updated_at_column() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN NEW.updated_at = now(); RETURN NEW; END $$;
\set clock `sed -n '/^  CREATE TRIGGER trg_vehicle_events_classified_change_clock/,/update_updated_at_column();/p' supabase/migrations/20261228130917_classified_listing_change_clock.sql`
:clock
SET check_function_bodies = off;  -- the page's words need the page reader's tables, which are not here
\set words `sed -n '/^CREATE OR REPLACE FUNCTION public.vehicle_ad_ask_claim(/,/^\$function\$;/p' supabase/migrations/20261231235958_a_live_ad_states_the_ask.sql`
:words
CREATE TEMP TABLE texts AS SELECT p.oid::regprocedure::text AS name, md5(p.prosrc) AS body FROM pg_proc p
WHERE p.proname IN ('land_marketplace_listing_event', 'vehicle_ad_ask_claim');

-- An ad by name, on its own car: listed, first and last seen this many hours ago. h(5) is five hours ago.
CREATE FUNCTION h(numeric) RETURNS timestamptz LANGUAGE sql STABLE AS $$ SELECT date_trunc('milliseconds', now()) - $1 * interval '1 hour' $$;
CREATE FUNCTION ad(p_name text, p_listed numeric, p_first numeric, p_last numeric, p_more jsonb DEFAULT '{}') RETURNS uuid LANGUAGE plpgsql AS $$ BEGIN
  INSERT INTO vehicles VALUES (md5('car ' || p_name)::uuid) ON CONFLICT DO NOTHING;
  INSERT INTO marketplace_listings (id, facebook_id, price, vehicle_id, first_seen_at, last_seen_at, created_at, status, user_saved, removed_at, removal_reason, raw_scrape_data)
  VALUES (md5(p_name)::uuid, p_name, 5000, md5('car ' || p_name)::uuid, h(p_first), h(p_last), h(p_first), coalesce(p_more->>'status', 'active'), p_more ? 'saved',
    (p_more->>'removed_at')::timestamptz, p_more->>'reason',
    CASE WHEN p_listed IS NULL THEN '{}' WHEN p_more ? 'saved' THEN jsonb_build_object('listing_created_at', h(p_listed))
         ELSE jsonb_build_object('original_direct_input', jsonb_build_object('posted_at', h(p_listed))) END);
  RETURN md5(p_name)::uuid;
END $$;
CREATE FUNCTION look(p_name text, p_ago numeric, p_state text, p_price numeric DEFAULT 5000) RETURNS jsonb LANGUAGE sql AS $$ SELECT marketplace_revisit_record(p_name, h(p_ago), p_state, p_price) $$;
-- What the car's event says, in hours ago: status, end | reason read then | reopened how often | listed | last check | told to the feed in this session.
CREATE FUNCTION ago(timestamptz) RETURNS text LANGUAGE sql STABLE AS $$ SELECT coalesce(round(extract(epoch FROM now() - $1) / 3600, 1)::text, '-') $$;
CREATE FUNCTION says(p_name text) RETURNS text LANGUAGE sql STABLE AS $$
  SELECT concat_ws(' ', e.event_status, ago(e.ended_at), '|', coalesce(e.metadata #>> '{removal,reason}', '-'), ago((e.metadata #>> '{removal,observed_at}')::timestamptz),
    '|', coalesce(jsonb_array_length(e.metadata->'reopened'), 0), '|', ago((e.metadata->>'listing_posted_at')::timestamptz), '|', ago((e.metadata->>'last_checked_at')::timestamptz),
    '|', CASE WHEN e.updated_at > now() - interval '1 minute' THEN 'told' ELSE 'not told' END)
  FROM vehicle_events e WHERE e.source_listing_id = p_name $$;
-- An hour passes for the feed's clock: what happens next has to move it.
CREATE FUNCTION later() RETURNS void LANGUAGE sql AS $$
  UPDATE vehicle_events SET updated_at = now() - interval '1 hour' WHERE updated_at > now() - interval '1 minute';
  UPDATE marketplace_listing_event_log SET created_at = created_at - interval '1 hour' $$;
CREATE FUNCTION left_n() RETURNS bigint LANGUAGE plpgsql AS $$ DECLARE v bigint; BEGIN
  EXECUTE (SELECT 'SELECT left_n FROM (' || count_sql || ') x' FROM done_checks WHERE key = 'facebook-ads-say-what-was-seen') INTO v; RETURN v; END $$;

-- As it was. Each ad was found up, and then something happened to it.
SELECT ad('arrived sold', 5000, 700, 700, '{"saved": 1, "status": "Sold"}'), ad('old page sold', NULL, 5000, 4900, '{"status": "Sold"}');
SELECT ad('turned sold', 50, 48, 48, '{"saved": 1, "status": "Available"}'), ad('sold at a look', 30, 28, 28), ad('gone at a look', 30, 28, 28), ad('up again', 30, 28, 28), ad('still up', 30, 28, 28),
  ad('saved and up', 3000, 26, 26, '{"saved": 1, "status": "Available"}'), ad('sold in april', NULL, 6000, 6000, '{"status": "sold"}');
SELECT later();
UPDATE marketplace_listings SET status = 'Sold' WHERE facebook_id = 'turned sold';
SELECT look('sold at a look', 2, 'sold'), look('gone at a look', 2, 'gone'), look('up again', 3, 'gone'), look('still up', 2, 'alive'), look('saved and up', 2, 'alive');
SELECT look('up again', 2, 'alive');
-- One the other writer rewrote, and one whose end a person's correction holds.
UPDATE vehicle_events SET metadata = '{"source": "finds-landing"}' WHERE source_listing_id = 'gone at a look';
CREATE TEMP TABLE was AS SELECT facebook_id AS name, says(facebook_id) AS then_said FROM marketplace_listings;
DO $$ BEGIN
  ASSERT (SELECT then_said FROM was WHERE name = 'turned sold') = 'ended 48.0 | - - | 0 | 50.0 | - | told', 'before: Sold now, and ended the last time it was for sale: ' || says('turned sold');
  ASSERT (SELECT then_said FROM was WHERE name = 'sold at a look') = 'ended 2.0 | - - | 0 | - | - | told', 'before: no reason, no posting time: ' || says('sold at a look');
  ASSERT (SELECT then_said FROM was WHERE name = 'up again') = 'ended 3.0 | - - | 0 | - | - | told', 'before: up again and still ended: ' || says('up again');
  ASSERT (SELECT then_said FROM was WHERE name = 'still up') = 'unknown - | - - | 0 | - | - | not told', 'before: the feed is not told: ' || says('still up');
  ASSERT (SELECT then_said FROM was WHERE name = 'saved and up') = 'unknown - | - - | 0 | 3000.0 | - | not told', 'before: known by its posting day only: ' || says('saved and up');
END $$;
-- The landing that found 'turned sold' was a while after it was last seen up, and an hour ago.
SELECT later();

\ir ../migrations/20270101020000_a_sold_ad_says_so.sql
DO $$ DECLARE r record; BEGIN
  FOR r IN SELECT * FROM (VALUES
    -- Read as Sold when it was last seen: 700 hours ago, and listed too long before for a "within".
    ('arrived sold', 'ended 700.0 | displayed_sold 700.0 | 0 | 5000.0 | 700.0 | told'),
    ('old page sold', 'ended 4900.0 | displayed_sold 4900.0 | 0 | - | - | told'),
    -- Dated by the landing that found it Sold, an hour ago, and not by the 48 hours ago it was last for sale.
    ('turned sold', 'ended 1.0 | displayed_sold 1.0 | 0 | 50.0 | 48.0 | told'),
    ('sold at a look', 'ended 2.0 | displayed_sold 2.0 | 0 | 30.0 | - | told'),
    ('gone at a look', 'ended 2.0 | revisit_unavailable 2.0 | 0 | 30.0 | - | told'),
    ('up again', 'active - | - - | 1 | 30.0 | - | told'),
    ('still up', 'unknown - | - - | 0 | 30.0 | - | told'),
    ('saved and up', 'unknown - | - - | 0 | 3000.0 | 2.0 | told'),
    -- "sold" in small letters without a reason: nobody knows who said it, and it is left alone.
    ('sold in april', 'ended 6000.0 | - - | 0 | - | - | not told')) x(name, now_says) LOOP
    ASSERT says(r.name) = r.now_says, format('%s: %s', r.name, says(r.name));
  END LOOP;
  ASSERT (SELECT metadata #>> '{reopened,0,ended_at}' IS NOT NULL AND metadata #>> '{reopened,0,up_at}' IS NOT NULL FROM vehicle_events WHERE source_listing_id = 'up again'), 'the end it had is kept';
  ASSERT (SELECT detail LIKE 'ended\_at was %' FROM marketplace_listing_event_log WHERE listing_id = md5('turned sold')::uuid AND run_id LIKE 'land%' ORDER BY created_at DESC LIMIT 1), 'and so is one that was moved';
  ASSERT NOT EXISTS (SELECT FROM vehicle_events WHERE final_price IS NOT NULL OR sold_at IS NOT NULL OR event_status = 'sold'), 'an ask is never written as a sale';
  -- An ad that arrived as Sold was never seen up: no day it was taken down, and no life of 0 days for whoever measures how fast ads sell.
  ASSERT (SELECT bool_and(removed_at IS NULL AND removal_reason = 'displayed_sold') FROM marketplace_listings WHERE facebook_id IN ('arrived sold', 'old page sold'))
    AND NOT EXISTS (SELECT FROM listing_outcomes o JOIN marketplace_listings m ON m.id = o.marketplace_listing_id WHERE m.facebook_id IN ('arrived sold', 'old page sold')), 'arrived as Sold';
  ASSERT (SELECT string_agg(o.outcome_kind || ' ' || round(o.days_from_first_seen, 2), ', ' ORDER BY o.outcome_kind) = 'delisted 1.96, sold 1.96' FROM listing_outcomes o WHERE o.marketplace_listing_id = md5('turned sold')::uuid),
    'sold 47 hours after it was first seen, not 0: ' || (SELECT string_agg(o.outcome_kind || ' ' || round(o.days_from_first_seen, 2), ', ' ORDER BY o.outcome_kind) FROM listing_outcomes o WHERE o.marketplace_listing_id = md5('turned sold')::uuid);
  ASSERT NOT EXISTS (SELECT FROM marketplace_listing_event_log WHERE action = 'error'), 'nothing failed: ' || (SELECT string_agg(detail, '; ') FROM marketplace_listing_event_log WHERE action = 'error');
END $$;
SELECT left_n() = 0 AS nothing_left \gset
\if :nothing_left
\else
  SELECT 'left', left_n(); DO $$ BEGIN RAISE EXCEPTION 'the count is not zero'; END $$;
\endif

-- From here on, by itself. A second run of the file changes nothing it said.
CREATE TEMP TABLE once AS SELECT source_listing_id AS name, says(source_listing_id) AS said, metadata - 'source_sighted_at' AS metadata FROM vehicle_events;
\ir ../migrations/20270101020000_a_sold_ad_says_so.sql
DO $$ BEGIN
  ASSERT NOT EXISTS (SELECT FROM once o JOIN vehicle_events e ON e.source_listing_id = o.name WHERE says(o.name) <> o.said OR e.metadata - 'source_sighted_at' <> o.metadata), 'twice is once';
END $$;
SELECT later();
SELECT ad('s1', 47, 46, 46, '{"saved": 1, "status": "Available"}'), ad('s2', 5000, 1, 1, '{"saved": 1, "status": "Sold"}'), ad('s3', 47, 46, 46, '{"saved": 1, "status": "Available"}'), ad('n1', 26.5, 25, 25), ad('n2', 26, 25, 25), ad('n3', 26, 25, 25), ad('n4', 26, 25, 25), ad('n5', 26, 25, 25);
SELECT later();
UPDATE marketplace_listings SET status = 'Sold' WHERE facebook_id = 's1';
SELECT look('s3', 1, 'gone');
UPDATE marketplace_listings SET status = 'Sold' WHERE facebook_id = 's3';
SELECT look('n1', 0.5, 'sold'), look('n2', 1, 'gone'), look('n3', 1, 'gone'), look('n4', 1, 'alive', 4500), look('n5', 1, 'gone');
SELECT look('n2', 0.5, 'sold'), look('n3', 0.5, 'alive'), look('n5', 0.5, 'gone');
DO $$ DECLARE r record; BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('s1', 'ended 0.0 | displayed_sold 0.0 | 0 | 47.0 | 0.0 | told'), ('s2', 'ended 1.0 | displayed_sold 1.0 | 0 | 5000.0 | 1.0 | not told'),
    ('s3', 'ended 1.0 | displayed_sold 0.0 | 0 | 47.0 | 0.0 | told'),
    ('n1', 'ended 0.5 | displayed_sold 0.5 | 0 | 26.5 | - | told'),
    -- Not there an hour ago, Sold half an hour ago: it ended then, and we know since now.
    ('n2', 'ended 1.0 | displayed_sold 0.5 | 0 | 26.0 | - | told'), ('n3', 'active - | - - | 1 | 26.0 | - | told'),
    ('n4', 'unknown - | - - | 0 | 26.0 | - | told'), ('n5', 'ended 1.0 | revisit_unavailable 1.0 | 0 | 26.0 | - | told')) x(name, now_says) LOOP
    ASSERT says(r.name) = r.now_says, format('%s: %s', r.name, says(r.name));
  END LOOP;
  ASSERT (SELECT current_price = 4500 FROM vehicle_events WHERE source_listing_id = 'n4'), 'the ask it had at the look';
END $$;

-- Sold said again by a writer that sends every column, and Sold taken back by one that sends the status alone.
CREATE TEMP TABLE sold_day AS SELECT facebook_id AS name, removed_at FROM marketplace_listings WHERE facebook_id IN ('s1', 's2');
UPDATE marketplace_listings SET status = 'Sold', removed_at = NULL, removal_reason = NULL WHERE facebook_id IN ('s1', 's2');
DO $$ BEGIN
  ASSERT says('s1') LIKE 'ended 0.0 | displayed_sold 0.0 |%' AND says('s2') LIKE 'ended 1.0 | displayed_sold 1.0 |%', 'Sold stays as it was read: ' || says('s1') || ', ' || says('s2');
  ASSERT (SELECT bool_and(m.removed_at IS NOT DISTINCT FROM d.removed_at AND (m.removed_at IS NULL) = (d.name = 's2') AND m.removal_reason = 'displayed_sold')
    FROM marketplace_listings m JOIN sold_day d ON d.name = m.facebook_id), 'and so does its day, or that there is none';
END $$;
UPDATE marketplace_listings SET status = 'Available' WHERE facebook_id = 's1';
DO $$ BEGIN
  ASSERT says('s1') LIKE 'active - | - - | 1 |%' AND (SELECT removed_at IS NULL AND removal_reason IS NULL FROM marketplace_listings WHERE facebook_id = 's1'), 'for sale again: ' || says('s1');
END $$;

-- What it does not touch: an end held by a correction, an episode on file as a sale, an older reading, a removal somebody else explained.
SELECT ad('held', 100, 90, 90), ad('a sale', 100, 90, 90), ad('older', 100, 90, 90), ad('explained', 100, 90, 90);
UPDATE vehicle_events SET ended_at = h(80), event_status = 'ended', metadata = metadata || '{"clock_locked_by_supersession": true}' WHERE source_listing_id = 'held';
UPDATE vehicle_events SET ended_at = h(80), event_status = 'sold', final_price = 4000 WHERE source_listing_id = 'a sale';
UPDATE vehicle_events SET metadata = metadata || jsonb_build_object('source_sighted_at', now()) WHERE source_listing_id = 'older';
SELECT look('held', 1, 'alive'), look('a sale', 1, 'alive'), look('older', 1, 'sold');
UPDATE marketplace_listings SET status = 'sold', removed_at = h(3), removal_reason = 'disappeared' WHERE facebook_id = 'explained';
DO $$ BEGIN
  ASSERT says('held') LIKE 'ended 80.0 |%', 'a held end stays: ' || says('held');
  ASSERT says('a sale') LIKE 'sold 80.0 |%' AND (SELECT final_price = 4000 FROM vehicle_events WHERE source_listing_id = 'a sale'), 'a sale on file stays: ' || says('a sale');
  ASSERT says('older') LIKE 'unknown - | - - |%', 'an older reading says nothing: ' || says('older');
  ASSERT says('explained') LIKE 'ended 3.0 | disappeared 3.0 |%' AND ad_marked_sold((SELECT metadata FROM vehicle_events WHERE source_listing_id = 'explained')) IS NULL, 'an inference is not a Sold sign: ' || says('explained');
  ASSERT left_n() = 1, 'the count names the ad whose event is newer than its look: ' || left_n();
END $$;

-- What an event says of its sale.
CREATE FUNCTION sold(p_listed text, p_read text, p_reason text DEFAULT 'displayed_sold') RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT ad_marked_sold(jsonb_strip_nulls(jsonb_build_object('listing_posted_at', p_listed, 'removal', jsonb_build_object('reason', p_reason, 'observed_at', p_read)))) $$;
SET ROLE anon;
DO $$ DECLARE r record; BEGIN
  FOR r IN SELECT * FROM (VALUES (0.2, '1 hour'), (1, '1 hour'), (1.1, '2 hours'), (45.35, '46 hours'), (72, '72 hours'), (72.5, '4 days'), (96, '4 days'), (720, '30 days'), (720.1, NULL), (0, NULL), (-1, NULL)) x(after, within) LOOP
    ASSERT sold((h(800))::text, (h(800 - r.after))::text) ->> 'within' IS NOT DISTINCT FROM r.within, format('%s hours: %s', r.after, sold((h(800))::text, (h(800 - r.after))::text));
  END LOOP;
  ASSERT sold(NULL, h(5)::text) - 'by' = '{}' AND sold('soon', h(5)::text) - 'by' = '{}', 'by when, without a posting time';
  ASSERT (sold(h(30)::text, h(5)::text) ->> 'by')::timestamptz = h(5) AND (sold(h(30)::text, h(5)::text) ->> 'listed_at')::timestamptz = h(30), 'both days';
  ASSERT coalesce(sold(h(30)::text, h(5)::text, 'revisit_unavailable'), sold(h(30)::text, h(5)::text, 'not_seen_in_sweep'), sold(h(30)::text, 'soon'), sold(h(30)::text, h(-5)::text), ad_marked_sold(NULL), ad_marked_sold('{}')) IS NULL,
    'gone is not sold, a day that is no day or still ahead says nothing';
END $$;
RESET ROLE;
DO $$ BEGIN
  ASSERT NOT has_function_privilege('anon', 'land_marketplace_listing_event(uuid,text,boolean)', 'EXECUTE') OR (SELECT proacl IS NULL FROM pg_proc WHERE proname = 'land_marketplace_listing_event'), 'the writer''s rights are as they were';
  ASSERT NOT has_function_privilege('anon', 'marketplace_listing_sold_clock()', 'EXECUTE'), 'the trigger''s function is nobody''s to call';
END $$;

-- The undo, twice: the earlier texts, no trigger, no reader, a closed count. What was written stays.
\ir ../rollbacks/20270101020000_a_sold_ad_says_so_down.sql
\ir ../rollbacks/20270101020000_a_sold_ad_says_so_down.sql
DO $$ BEGIN
  ASSERT NOT EXISTS (SELECT FROM texts t JOIN pg_proc p ON p.oid::regprocedure::text = t.name WHERE md5(p.prosrc) <> t.body), 'the earlier texts';
  ASSERT to_regprocedure('ad_marked_sold(jsonb)') IS NULL AND NOT EXISTS (SELECT FROM pg_trigger WHERE tgname = 'trg_01_sold_clock'), 'nothing left behind';
  ASSERT (SELECT closed_at IS NOT NULL FROM done_checks WHERE key = 'facebook-ads-say-what-was-seen'), 'the count is closed';
  ASSERT says('n1') LIKE 'ended 0.5 | displayed_sold 0.5 |%', 'the reason stays';
END $$;
SELECT 'a sold ad says so: 9 kinds on file, 8 after, 4 left alone, the count and the undo' AS result;

-- Disposable PostgreSQL 17 contract of 20270101031500_facebook_finds_get_a_record: an ad that came in as an event only gets its listing record, is
-- picked for a look, and what the look saw reaches the car's event. Then what it leaves alone, the job, the count and the undo. Synthetic rows only.
-- It stands on the contract of 20270101020000_a_sold_ad_says_so: the writer of the event, the look and their triggers are the live ones.
-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
\ir test_a_sold_ad_says_so.sql
\ir ../migrations/20270101020000_a_sold_ad_says_so.sql

ALTER TABLE vehicles ADD year int, ADD make text, ADD model text;
ALTER TABLE marketplace_listings ALTER id SET DEFAULT gen_random_uuid(), ALTER first_seen_at SET DEFAULT now(), ALTER last_seen_at SET DEFAULT now(), ADD parsed_make text, ADD parsed_model text;
-- As on the live table: a trigger that names its function without the schema (trigger_compute_taste_score, which is in no migration). It fails under
-- a caller whose search_path leaves out public: the first release of this file was refused for that.
ALTER TABLE marketplace_listings ADD taste_score int;
CREATE FUNCTION compute_taste_score(text, int, text, text, text) RETURNS int LANGUAGE sql AS $$ SELECT 5 $$;
CREATE FUNCTION trigger_compute_taste_score() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN
  NEW.taste_score := compute_taste_score(NEW.title, NEW.parsed_year, NEW.parsed_make, NEW.parsed_model, NEW.location); RETURN NEW; END $$;
CREATE TRIGGER trg_taste_score_on_insert BEFORE INSERT ON marketplace_listings FOR EACH ROW EXECUTE FUNCTION trigger_compute_taste_score();
-- Which ads the next looks go to, from the file that defines it. It reads the ladder of ages from the rule row.
CREATE TABLE classified_ask_sources (source_platform text PRIMARY KEY, look_again_hours int[]);
INSERT INTO classified_ask_sources VALUES ('facebook_marketplace', '{4,24,72,168,336,720}');
\set due `sed -n '/^CREATE OR REPLACE FUNCTION public.marketplace_revisit_due(/,/^\$fn\$;/p' supabase/migrations/20270101010000_facebook_ads_are_followed.sql`
:due
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigint PRIMARY KEY, jobname text, command text);
CREATE FUNCTION cron.alter_job(job_id bigint, command text DEFAULT NULL) RETURNS void LANGUAGE sql AS $$ UPDATE cron.job SET command = $2 WHERE jobid = $1 $$;
CREATE TABLE job_registry (jobname text PRIMARY KEY, purpose text);
CREATE TABLE ops_cron_change_log (id bigint GENERATED ALWAYS AS IDENTITY, jobid bigint, jobname text, change text, reason text, revert_sql text);
CREATE FUNCTION auction_close_yield(text) RETURNS boolean LANGUAGE sql AS $$ SELECT current_setting('test.closing', true) = 'yes' $$;
CREATE FUNCTION marketplace_revisit_queue_refresh(int) RETURNS int LANGUAGE sql AS $$ SELECT 48 $$;
INSERT INTO job_registry VALUES ('marketplace-revisit-queue', 'Refreshes the queue.');
INSERT INTO cron.job VALUES (7, 'marketplace-revisit-queue', $c$SET client_min_messages = error; SET statement_timeout = '60s'; SET lock_timeout = '5s'; SELECT public.marketplace_revisit_queue_refresh(48) WHERE NOT public.auction_close_yield('marketplace-revisit-queue');$c$);

-- A find: the car and the event the importer writes itself, hours ago, and nothing on marketplace_listings. The ad's number is made of its name.
CREATE FUNCTION no(p_name text) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT (100000000000 + abs(hashtextextended(p_name, 0)) % 900000000000)::text $$;
CREATE FUNCTION find(p_name text, p_listed numeric, p_first numeric, p_price numeric DEFAULT 6000, p_more jsonb DEFAULT '{}') RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  INSERT INTO vehicles (id, year, make, model) VALUES (md5('car ' || p_name)::uuid, 1966, 'Ford', 'F-100') ON CONFLICT DO NOTHING;
  INSERT INTO vehicle_events (vehicle_id, source_platform, source_listing_id, source_url, event_type, event_status, current_price, ended_at, extraction_method, metadata, created_at)
  VALUES (md5('car ' || p_name)::uuid, coalesce(p_more->>'site', 'facebook_marketplace'), coalesce(p_more->>'number', no(p_name)), 'https://www.facebook.com/marketplace/item/' || no(p_name), 'listing',
    CASE WHEN p_more ? 'ended' THEN 'ended' ELSE 'active' END, p_price, h((p_more->>'ended')::numeric), 'unattributed:service_role',
    jsonb_build_object('source', coalesce(p_more->>'by', 'finds-landing'), 'platform', 'facebook_marketplace', 'listing_posted_at', h(p_listed)), h(p_first));
END $$;
CREATE FUNCTION rec(p_name text) RETURNS marketplace_listings LANGUAGE sql STABLE AS $$ SELECT m FROM marketplace_listings m WHERE m.facebook_id = no(p_name) $$;
CREATE FUNCTION left_f(OUT left_n bigint, OUT of_n bigint) LANGUAGE plpgsql AS $$ BEGIN
  EXECUTE (SELECT count_sql FROM done_checks WHERE key = 'facebook-finds-have-a-record') INTO left_n, of_n; END $$;

SELECT find('truck', 9, 7), find('no price', 9, 7, NULL), find('two days old', 60, 47), find('older than that', 90, 49), find('came as ended', 9, 7, 6000, '{"ended": 1}'),
  find('no number', 9, 7, 6000, '{"number": "2085-F100"}'), find('somebody else''s', 9, 7, 6000, '{"by": "another writer"}'), find('another site', 9, 7, 6000, '{"site": "craigslist"}');
-- One with a record of its own, and one ad on two cars.
SELECT find('known', 9, 7);
INSERT INTO marketplace_listings (facebook_id, title, price, location, url, vehicle_id, first_seen_at, last_seen_at, raw_scrape_data) VALUES (no('known'), 'Its own title', 5500, 'Shawnee, OK', 'x', NULL, h(8), h(8), '{"a": 1}');
SELECT find('one ad', 9, 7), find('one ad again', 9, 6.5, 6000, jsonb_build_object('number', no('one ad')));
CREATE TEMP TABLE known AS SELECT to_jsonb(m) AS was FROM marketplace_listings m;
DO $$ BEGIN
  ASSERT NOT EXISTS (SELECT FROM marketplace_revisit_due(48) d WHERE d.facebook_id = no('truck')), 'before: a find is never looked at again';
  ASSERT look(no('truck'), 0.1, 'sold') ->> 'found' = 'false', 'before: a look at it cannot be filed: ' || look(no('truck'), 0.1, 'sold')::text;
END $$;

\ir ../migrations/20270101031500_facebook_finds_get_a_record.sql
DO $$ DECLARE m marketplace_listings; e vehicle_events; BEGIN
  m := rec('truck');
  ASSERT m.vehicle_id = md5('car truck')::uuid AND m.url = 'https://www.facebook.com/marketplace/item/' || no('truck') || '/' AND m.price = 6000 AND m.current_price = 6000 AND m.status = 'active'
    AND (m.parsed_year, m.parsed_make, m.parsed_model) = (1966, 'Ford', 'F-100') AND ago(m.first_seen_at) = '7.0' AND ago(m.last_seen_at) = '7.0', 'the record: ' || to_jsonb(m)::text;
  ASSERT m.title IS NULL AND m.location IS NULL AND m.description IS NULL AND m.all_images IS NULL AND m.mileage IS NULL, 'what was not handed over is not made up: ' || to_jsonb(m)::text;
  SELECT * INTO e FROM vehicle_events WHERE source_listing_id = no('truck');
  ASSERT m.raw_scrape_data = jsonb_build_object('source', 'finds-landing', 'from_event', e.id), 'where it comes from: ' || m.raw_scrape_data::text;
  -- The ad's own clocks stay: listed nine hours ago, seen seven hours ago, still up.
  ASSERT (e.metadata->>'marketplace_listing_id')::uuid = m.id AND says(no('truck')) = 'active - | - - | 0 | 9.0 | - | told' AND (e.metadata->>'source_observed_at')::timestamptz = e.created_at AND e.created_at = m.first_seen_at, 'its event: ' || to_jsonb(e)::text;
  ASSERT (rec('no price')).id IS NOT NULL AND (rec('no price')).price IS NULL AND (rec('two days old')).id IS NOT NULL, 'one without a price, and one of 47 hours ago';
  ASSERT (rec('older than that')).id IS NULL AND (rec('came as ended')).id IS NULL AND (rec('somebody else''s')).id IS NULL AND (rec('another site')).id IS NULL
    AND NOT EXISTS (SELECT FROM marketplace_listings WHERE facebook_id = '2085-F100'), 'left alone: older, ended, another writer''s, another site''s, no number of Facebook''s';
  ASSERT (SELECT to_jsonb(k) = (SELECT was FROM known WHERE was->>'facebook_id' = no('known')) FROM rec('known') k), 'a record somebody wrote is as it was: ' || to_jsonb(rec('known'))::text;
  ASSERT (SELECT count(*) = 1 FROM marketplace_listings WHERE facebook_id = no('one ad')), 'one ad, one record';
  ASSERT NOT EXISTS (SELECT FROM marketplace_listing_event_log WHERE action = 'error'), 'nothing failed';
  -- Six hours after it came in: the truck, the one without a price and the ad on two cars have one, and so has the known one. The one another writer sent and the one without a number have none.
  ASSERT (SELECT left_n FROM left_f()) = 3, 'the count: ' || to_jsonb(left_f())::text;
END $$;

-- It is looked at again, and what the look says reaches the car.
DO $$ BEGIN
  ASSERT EXISTS (SELECT FROM marketplace_revisit_due(48) d WHERE d.facebook_id = no('truck') AND d.ask = 6000 AND d.parsed_year = 1966), 'the next looks go to it too';
  ASSERT look(no('truck'), 0.1, 'sold') ->> 'applied' = 'true', 'and one of them reads Sold';
  ASSERT says(no('truck')) LIKE 'ended 0.1 | displayed\_sold 0.1 | 0 | 9.0 |%' AND ad_marked_sold((SELECT metadata FROM vehicle_events WHERE source_listing_id = no('truck'))) ->> 'within' = '9 hours',
    'its event says so: ' || says(no('truck'));
END $$;

-- An hour later: only what is new, and never more than asked for. While auctions close the job waits.
SELECT find('n1', 1, 0.5), find('n2', 1, 0.6), find('n3', 1, 0.7), find('has one', 1, 0.4);
INSERT INTO marketplace_listings (facebook_id, url, vehicle_id) VALUES (no('has one'), 'x', NULL);
DO $$ BEGIN
  ASSERT marketplace_listings_from_events(interval '12 hours', 2) = 2, 'as many as asked for, and those that have one are not counted';
  ASSERT (rec('n1')).id IS NOT NULL AND (rec('n3')).id IS NULL, 'the newest first';
  ASSERT marketplace_listings_from_events() = 1, 'then the rest';
  ASSERT (rec('n3')).id IS NOT NULL AND marketplace_listings_from_events() = 0, 'once';
END $$;
SELECT find('from the job', 1, 0.5);
SET test.closing = 'yes';
SELECT command AS job FROM cron.job \gset
:job
DO $$ BEGIN ASSERT (rec('from the job')).id IS NULL, 'auctions are closing'; END $$;
SET test.closing = 'no';
:job
DO $$ BEGIN
  ASSERT (rec('from the job')).id IS NOT NULL, 'the job writes it';
  ASSERT (SELECT count(*) = 1 AND bool_and(revert_sql LIKE '%alter\_job%') FROM ops_cron_change_log), 'the change of the job is on file';
  ASSERT (SELECT purpose LIKE '% Then writes the listing record of every ad %' FROM job_registry), 'and so is what it does now';
  ASSERT NOT has_function_privilege('anon', 'marketplace_listings_from_events(interval,int)', 'EXECUTE') AND NOT has_function_privilege('authenticated', 'marketplace_listings_from_events(interval,int)', 'EXECUTE')
    AND has_function_privilege('service_role', 'marketplace_listings_from_events(interval,int)', 'EXECUTE'), 'nobody else calls it';
END $$;
RESET statement_timeout; RESET lock_timeout; SET client_min_messages = warning;

-- A second run changes nothing. A job that is not the one it was built on is refused.
CREATE TEMP TABLE first_run AS SELECT (SELECT command FROM cron.job) AS command, (SELECT purpose FROM job_registry) AS purpose, (SELECT count(*) FROM marketplace_listings) AS n;
\ir ../migrations/20270101031500_facebook_finds_get_a_record.sql
DO $$ BEGIN
  ASSERT (SELECT o.command = j.command AND o.purpose = r.purpose AND o.n = (SELECT count(*) FROM marketplace_listings) AND (SELECT count(*) FROM ops_cron_change_log) = 1 FROM first_run o, cron.job j, job_registry r), 'twice is once';
END $$;
UPDATE cron.job SET command = 'SELECT 1';
\set ON_ERROR_STOP off
\ir ../migrations/20270101031500_facebook_finds_get_a_record.sql
\set ON_ERROR_STOP on
DO $$ BEGIN ASSERT (SELECT command = 'SELECT 1' FROM cron.job), 'another job is left as it is'; END $$;
UPDATE cron.job SET command = (SELECT command FROM first_run);

\ir ../rollbacks/20270101031500_facebook_finds_get_a_record_down.sql
\ir ../rollbacks/20270101031500_facebook_finds_get_a_record_down.sql
DO $$ BEGIN
  ASSERT (SELECT command LIKE '%marketplace\_revisit\_queue\_refresh(48) WHERE NOT public.auction\_close\_yield(''marketplace-revisit-queue'');' FROM cron.job) AND (SELECT purpose = 'Refreshes the queue.' FROM job_registry), 'the job as it was';
  ASSERT to_regprocedure('marketplace_listings_from_events(interval,int)') IS NULL AND (SELECT closed_at IS NOT NULL FROM done_checks WHERE key = 'facebook-finds-have-a-record'), 'the function and the count are gone';
  ASSERT (rec('truck')).id IS NOT NULL, 'the records stay';
END $$;
SELECT 'a find gets a record: written, looked at, read as sold; 7 kinds left alone, the job, the count and the undo' AS result;

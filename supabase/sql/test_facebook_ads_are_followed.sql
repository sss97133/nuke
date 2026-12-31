-- Disposable PostgreSQL 17 contract of 20270101010000_facebook_ads_are_followed: what a look writes down, which ads the next looks go
-- to, how long ads are said to last, and that the feed's rows follow. Synthetic rows only.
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

CREATE TABLE vehicles (id uuid PRIMARY KEY);
CREATE TABLE observation_sources (id uuid PRIMARY KEY, slug text UNIQUE);
CREATE TABLE marketplace_listings (id uuid PRIMARY KEY, facebook_id text UNIQUE, title text, price integer, current_price numeric, location text, url text,
  image_url text, all_images text[], description text, mileage integer, platform text DEFAULT 'facebook_marketplace', status text DEFAULT 'active', user_saved boolean DEFAULT false,
  parsed_year integer, vehicle_id uuid REFERENCES public.vehicles(id), created_at timestamptz DEFAULT now(), first_seen_at timestamptz, last_seen_at timestamptz, removed_at timestamptz,
  removal_reason text, raw_scrape_data jsonb);
CREATE TABLE fb_listing_sightings (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), listing_id uuid NOT NULL REFERENCES marketplace_listings(id), sweep_job_id uuid,
  price_at_sighting numeric, seen_at timestamptz NOT NULL DEFAULT now(), source text DEFAULT 'sweep', submitted_by text);
CREATE TABLE listing_observations (id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, marketplace_listing_id uuid, vehicle_id uuid REFERENCES public.vehicles(id), type_key text, value_text text,
  value_num numeric, evidence_kind text, source_field text, confidence real, extractor text);
CREATE TABLE vehicle_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), source_platform text, event_type text, created_at timestamptz, ended_at timestamptz);
CREATE TABLE classified_asks_live (vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles(id), source_platform text, seen_at timestamptz NOT NULL, ends_at timestamptz, live_until timestamptz NOT NULL);

-- The rule table with its trigger, the count table, the queue and the earlier texts, from the files that define them.
\set sources `sed -n '/^CREATE TABLE IF NOT EXISTS public.classified_ask_sources/,/^);/p' supabase/migrations/20261203051500_classified_asks_live_fold.sql`
:sources
\set widened `sed -n '/^ALTER TABLE public.classified_ask_sources$/,/swept_at timestamptz;$/p; /^CREATE OR REPLACE FUNCTION public.classified_ask_sources_rule_widened/,/^\$fn\$;/p; /^CREATE TRIGGER classified_ask_sources_rule_widened/,/;$/p' supabase/migrations/20261203123700_classified_asks_live_more_sources_places.sql`
:widened
\set measure `sed -n '/^CREATE OR REPLACE FUNCTION public.classified_ask_sources_measure/,/^\$fn\$;/p' supabase/migrations/20261203051500_classified_asks_live_fold.sql`
:measure
REVOKE ALL ON FUNCTION classified_ask_sources_measure(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION classified_ask_sources_measure(text) TO service_role;
\set counts `sed -n '/^CREATE TABLE IF NOT EXISTS public.done_checks (/,/^);/p' supabase/migrations/20261230091500_done_checks.sql`
:counts
\set sweep `sed '/^-- 5\. Cadence/,$d' supabase/migrations/20261223113700_marketplace_revisit_sweep.sql`
:sweep
\ir ../migrations/20270101000130_saved_listings_reread_first.sql

INSERT INTO observation_sources VALUES (md5('fb')::uuid, 'facebook_marketplace'), (md5('cl')::uuid, 'craigslist');
INSERT INTO classified_ask_sources (source_platform, observation_source_id, measured_live_hours, measured_endings, swept_at, basis)
VALUES ('facebook_marketplace', md5('fb')::uuid, 31, 234, now(), 'test'), ('craigslist', md5('cl')::uuid, 770, 39935, now(), 'test');

-- An ad by name: seen first p_age hours ago, and looked at since at the given ages with the given answers.
CREATE FUNCTION ad(p_name text, p_age numeric, p_looks jsonb DEFAULT '[]', p_more jsonb DEFAULT '{}') RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE l jsonb; t0 timestamptz := now() - p_age * interval '1 hour'; v uuid := coalesce(p_more->>'id', md5(p_name))::uuid; BEGIN
  INSERT INTO marketplace_listings (id, facebook_id, url, price, parsed_year, first_seen_at, last_seen_at, created_at, user_saved, status, raw_scrape_data)
  VALUES (v, p_name, 'https://example.test/' || p_name, coalesce((p_more->>'price')::int, CASE WHEN p_more ? 'price' THEN NULL ELSE 5000 END), coalesce((p_more->>'year')::int, 1972), t0, t0, t0,
    coalesce((p_more->>'saved')::boolean, false), coalesce(p_more->>'status', 'active'), '{"original_direct_input": {}}');
  FOR l IN SELECT * FROM jsonb_array_elements(p_looks) LOOP
    PERFORM marketplace_revisit_record(p_name, t0 + (l->>0)::numeric * interval '1 hour', l->>1);
  END LOOP;
  RETURN v;
END $$;
CREATE FUNCTION clear() RETURNS void LANGUAGE sql AS $$ DELETE FROM fb_listing_sightings; DELETE FROM marketplace_revisit_queue; DELETE FROM marketplace_listings $$;
CREATE FUNCTION chosen(p_limit int DEFAULT 48) RETURNS text[] LANGUAGE sql AS $$ SELECT coalesce(array_agg(d.facebook_id ORDER BY d.facebook_id), '{}') FROM marketplace_revisit_due(p_limit) d $$;

-- As it was: 1,000 ads looked at once, about a day after we first saw them. 95 had ended, and the lifetime was the hour of that look.
SELECT count(ad('once ' || i, 26, jsonb_build_array(jsonb_build_array(25, CASE WHEN i <= 36 THEN 'sold' WHEN i <= 95 THEN 'gone' ELSE 'alive' END)))) FROM generate_series(1, 1000) i;
INSERT INTO vehicle_events (source_platform, event_type, created_at, ended_at)
SELECT 'facebook_marketplace', 'listing', m.first_seen_at, m.removed_at FROM marketplace_listings m, generate_series(1, 3) WHERE m.removed_at IS NOT NULL;
INSERT INTO vehicle_events (source_platform, event_type, created_at, ended_at) SELECT 'craigslist', 'listing', now() - interval '80 days', now() - interval '80 days' + i * interval '1 hour' FROM generate_series(1, 1000) i;
SELECT classified_ask_sources_measure('facebook_marketplace'), classified_ask_sources_measure('craigslist');
DO $$ BEGIN
  ASSERT (SELECT live_hours = 25 FROM classified_ask_sources WHERE source_platform = 'facebook_marketplace'), 'the old measure: the hour of the only look';
  ASSERT (SELECT live_hours = 750 FROM classified_ask_sources WHERE source_platform = 'craigslist'), 'a source whose endings are all recorded';
END $$;
-- What the feed holds then: two rows folded with that lifetime (one an hour off), one that ends earlier by itself, a search card's, and one of Craigslist's.
INSERT INTO vehicles SELECT md5('car ' || i)::uuid FROM generate_series(1, 6) i;
INSERT INTO classified_asks_live VALUES
  (md5('car 1')::uuid, 'facebook_marketplace', now() - interval '20 hours', NULL, now() + interval '5 hours'),
  (md5('car 2')::uuid, 'facebook_marketplace', now() - interval '20 hours', NULL, now() + interval '6 hours'),
  (md5('car 3')::uuid, 'facebook_marketplace', now() - interval '20 hours', now() + interval '30 hours', now() + interval '5 hours'),
  (md5('car 4')::uuid, 'facebook_marketplace', now() - interval '20 hours', NULL, now() + interval '52 hours'),
  (md5('car 5')::uuid, 'craigslist', now() - interval '20 hours', NULL, now() + interval '730 hours');

-- What the saves got from the version before.
SELECT count(ad('blank ' || i, 200 + i, '[]', '{"saved": true, "price": null, "status": "Available"}')) + count(ad('save ' || i, 300 + i, '[]', '{"saved": true}')) FROM generate_series(1, 20) i;
CREATE TABLE saves_before AS SELECT facebook_id, tier FROM marketplace_revisit_due(48) WHERE tier <= 0;
CREATE TABLE texts AS SELECT p.oid::regprocedure::text AS name, p.prosrc, p.proacl::text AS acl, p.proconfig::text AS cfg FROM pg_proc p
  WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('marketplace_revisit_due', 'marketplace_revisit_record', 'classified_ask_sources_measure');
CREATE FUNCTION old_measure(p text) RETURNS integer LANGUAGE sql AS $$ SELECT percentile_disc(0.75) WITHIN GROUP (ORDER BY ceil(extract(epoch FROM ended_at - created_at) / 3600))::integer
  FROM vehicle_events WHERE source_platform = p AND created_at >= now() - interval '90 days' AND ended_at > created_at $$;
-- A look the log cannot place, and a listing whose looks are not a list.
UPDATE marketplace_listings SET raw_scrape_data = '{"revisits": {"state": "sold"}}' WHERE facebook_id = 'once 500';

\ir ../migrations/20270101010000_facebook_ads_are_followed.sql
\ir ../migrations/20270101010000_facebook_ads_are_followed.sql

DO $$ DECLARE r record; BEGIN
  -- 1. The log.
  SELECT count(*) FILTER (WHERE state = 'sold') sold, count(*) FILTER (WHERE state = 'gone') gone, count(*) FILTER (WHERE state = 'alive') up, count(*) FILTER (WHERE state IS NULL) unknown INTO r FROM fb_listing_sightings;
  ASSERT (r.sold, r.gone, r.up, r.unknown) = (36, 59, 904, 1), 'the looks already made say what they saw, and one nobody wrote down says nothing: ' || r::text;
  -- 5. The lifetime: 95 of 1,000 ended in a day says nothing about when three in four have.
  SELECT * INTO r FROM classified_ask_sources WHERE source_platform = 'facebook_marketplace';
  ASSERT r.measured_live_hours IS NULL AND r.live_hours = 168 AND r.measured_endings = 95 AND r.swept_at IS NULL AND r.look_again_hours = '{4,24,72,168,336,720}', 'no measure, so the fallback, and the source is walked again: ' || r::text;
  ASSERT (SELECT array_agg(round(extract(epoch FROM live_until - now()) / 3600)::int ORDER BY vehicle_id = md5('car 1')::uuid DESC, vehicle_id = md5('car 2')::uuid DESC, vehicle_id = md5('car 3')::uuid DESC,
    vehicle_id = md5('car 4')::uuid DESC) FROM classified_asks_live) = '{148,148,30,52,730}', 'the rows folded with the old lifetime get the new one; an end of its own, another life and another site stay';
  -- What the saves get is what they got.
  ASSERT NOT EXISTS (SELECT facebook_id, tier FROM marketplace_revisit_due(48) WHERE tier <= 0 EXCEPT TABLE saves_before) AND (SELECT count(*) FROM saves_before) = 24
    AND (SELECT count(*) = 24 FROM marketplace_revisit_due(48)), 'saved ads keep their 24 looks, and an ad looked at an hour ago is not due';
END $$;

-- A look writes its state down; one that is neither is refused.
SELECT clear();
SELECT ad('a', 30, '[[5, "alive"], [25, "sold"]]'), ad('b', 30, '[[5, "gone"]]');
DO $$ BEGIN
  ASSERT (SELECT array_agg(state ORDER BY listing_id = md5('a')::uuid DESC, seen_at) FROM fb_listing_sightings) = '{alive,sold,gone}', 'alive, sold, gone';
  BEGIN PERFORM marketplace_revisit_record('a', now(), 'maybe'); ASSERT false, 'refused'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  BEGIN INSERT INTO fb_listing_sightings (listing_id, state) VALUES (md5('a')::uuid, 'maybe'); ASSERT false, 'refused'; EXCEPTION WHEN check_violation THEN NULL; END;
END $$;

-- 3. Which ads are looked at next.
SELECT clear();
SELECT ad('new 3.9', 3.9), ad('new 4.1', 4.1), ad('new 9.9', 9.9), ad('new 10.1', 10.1), ad('new 30', 30),
  ad('up 23.9', 23.9, '[[4.2, "alive"]]'), ad('up 24.1', 24.1, '[[4.2, "alive"]]'), ad('up 26', 26, '[[4.2, "alive"], [24.5, "alive"]]'), ad('up 72.5', 72.5, '[[30, "alive"]]'), ad('up 100', 100, '[[30, "alive"]]'),
  ad('up 100 seen', 100, '[[30, "alive"], [73, "alive"]]'), ad('up 721', 721, '[[340, "alive"]]'), ad('up 760 seen', 760, '[[340, "alive"], [722, "alive"]]'),
  ad('sold', 80, '[[30, "sold"]]'), ad('gone 23', 53, '[[30, "gone"]]'), ad('gone 25', 55, '[[30, "gone"]]'), ad('gone 97', 127, '[[30, "gone"]]'), ad('gone twice', 100, '[[30, "gone"], [55, "gone"]]'),
  ad('gone, up', 75, '[[30, "gone"], [55, "alive"]]'), ad('up, gone', 80, '[[5, "alive"], [30, "gone"]]'), ad('gone, up, gone', 100, '[[30, "gone"], [55, "alive"], [73, "gone"]]');
DO $$ DECLARE v text[] := chosen(); BEGIN
  ASSERT v = (SELECT array_agg(x ORDER BY x) FROM unnest('{new 4.1,new 9.9,up 24.1,up 72.5,up 100,up 721,gone 25,"gone, up","up, gone","gone, up, gone"}'::text[]) x), 'who is due: ' || v::text;
  ASSERT (SELECT array_agg(facebook_id) FROM marketplace_revisit_due(3)) <@ v AND cardinality(chosen(3)) = 3, 'at most as many as asked for';
END $$;
-- The rung an ad missed does not hold it back: the next one counts.
SELECT clear();
SELECT ad('missed 72, now 80', 80, '[[30, "alive"]]'), ad('missed 72, now 170', 170, '[[30, "alive"]]'), ad('now 75', 75, '[[30, "alive"]]');
DO $$ BEGIN
  ASSERT chosen(2) = '{"missed 72, now 170","now 75"}', 'who reached an age in the last six hours goes first: ' || chosen(2)::text;
  ASSERT cardinality(chosen()) = 3, 'the other is still due';
END $$;

-- The shares: a fifth starts new ads, at most a fifth checks the missing, the rest follows, and nothing is left unused.
SELECT clear();
SELECT count(ad('n' || i, 5)) + count(ad('u' || i, 25, '[[5, "alive"]]')) FROM generate_series(1, 200) i;
SELECT count(ad('g' || i, 55, '[[30, "gone"]]')) FROM generate_series(1, 40) i;
CREATE FUNCTION shares(p_limit int DEFAULT 48) RETURNS text LANGUAGE sql AS $$ SELECT string_agg(k || ' ' || n, ', ' ORDER BY k) FROM (SELECT left(facebook_id, 1) k, count(*) n FROM marketplace_revisit_due(p_limit) GROUP BY 1) x $$;
DO $$ BEGIN ASSERT shares() = 'g 10, n 10, u 28', shares(); ASSERT shares(24) = 'g 5, n 5, u 14', shares(24); ASSERT shares(1) IN ('g 1', 'n 1'), shares(1); END $$;
-- The followed ones are the ones that keep winning the draw: after a look, the same ads lead at the next age.
CREATE TABLE first_round AS SELECT facebook_id FROM marketplace_revisit_due(48) WHERE facebook_id ~ '^n';
SELECT count(marketplace_revisit_record(facebook_id, now(), 'alive')) FROM first_round;
UPDATE marketplace_listings SET first_seen_at = first_seen_at - interval '20 hours' WHERE facebook_id ~ '^n';
UPDATE fb_listing_sightings s SET seen_at = s.seen_at - interval '20 hours' FROM marketplace_listings m WHERE m.id = s.listing_id AND m.facebook_id ~ '^n';
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM first_round) = 10, 'ten started';
  ASSERT (SELECT count(*) FROM marketplace_revisit_due(100) d JOIN first_round USING (facebook_id)) = 10, 'and all ten are followed among 210 that are due';
END $$;
DELETE FROM fb_listing_sightings s USING marketplace_listings m WHERE m.id = s.listing_id AND m.facebook_id ~ '^[ug]'; DELETE FROM marketplace_listings WHERE facebook_id ~ '^[ug]';
DO $$ BEGIN ASSERT shares() = 'n 10', 'ten followed and no new ones old enough: ' || shares(); END $$;
SELECT count(ad('m' || i, 5, '[]', '{"year": 2004}')) + count(ad('o' || i, 5, '[]', '{"year": 1969}')) FROM generate_series(1, 60) i;
DO $$ BEGIN
  ASSERT shares() = 'n 10, o 38', 'the looks left over start new ones, 1960-1991 first: ' || shares();
  ASSERT (SELECT bool_and(tier = CASE WHEN parsed_year BETWEEN 1960 AND 1991 THEN 1 ELSE 2 END) FROM marketplace_revisit_due(100)), 'and the tiers say which';
  ASSERT marketplace_revisit_queue_refresh(48) = 48, 'the queue takes them';
  ASSERT (SELECT count(*) = 48 FROM marketplace_revisit_queue), 'and holds them';
END $$;

-- 4. How long ads stay up. 100 ads looked at after a day and after three: 10 had sold and 5 were not there by the first look.
SELECT clear();
SELECT count(ad('s' || i, 80, CASE WHEN i <= 10 THEN '[[24, "sold"]]'::jsonb WHEN i <= 15 THEN '[[24, "gone"]]' ELSE '[[24, "alive"], [72, "alive"]]' END)) FROM generate_series(1, 100) i;
CREATE FUNCTION survival() RETURNS TABLE (from_hours int, to_hours int, past bigint, sold numeric, gone numeric, hours numeric, up numeric, sold_by numeric) LANGUAGE sql AS $$
  SELECT s.from_hours, s.to_hours, s.seen_up_after, s.marked_sold, s.not_there, s.hours_watched, round(s.still_up::numeric, 3), round(s.sold_by::numeric, 3) FROM marketplace_ad_survival() s $$;
DO $$ DECLARE r record; a record; BEGIN
  SELECT * INTO r FROM survival() WHERE to_hours = 24;
  ASSERT (r.past, r.up, r.sold_by) = (85, 0.850, 0.100), 'after a day 85 of 100 are up and 10 were marked sold: ' || r::text;
  ASSERT (SELECT (sum(sold), sum(gone)) = (10.0, 5.0) FROM survival()), 'every ending counts once';
  SELECT * INTO r FROM survival() WHERE to_hours = 72;
  ASSERT (r.past, r.sold, r.gone, r.hours, r.up) = (85, 0, 0, 4080, 0.850), 'none ended by the third day: ' || r::text;
  ASSERT (SELECT past = 0 AND hours = 0 FROM survival() WHERE to_hours = 168), 'and nothing is known after it';
  -- An ad that is up at its only look counts for the time it was up, and says nothing of the days after.
  PERFORM ad('once more ' || i, 80, '[[24, "alive"]]') FROM generate_series(1, 900) i;
  PERFORM ad('later ' || i, 80, '[[24, "alive"], [72, "sold"]]') FROM generate_series(1, 20) i;
  SELECT * INTO a FROM survival() WHERE to_hours = 24; SELECT * INTO r FROM survival() WHERE to_hours = 72;
  ASSERT a.up = 0.985 AND r.past = 85 AND r.sold = 20 AND r.hours = 4560 AND round(r.up / a.up, 2) = 0.81, 'those still up count: ' || a::text || r::text;
  -- Saved ads, a sighting in a list of results, and an ad that came back change nothing or are up.
  PERFORM ad('chosen ' || i, 80, '[[24, "sold"]]', '{"saved": true}') FROM generate_series(1, 50) i;
  INSERT INTO fb_listing_sightings (listing_id, seen_at, source) SELECT id, now(), 'browser_capture' FROM marketplace_listings LIMIT 50;
  ASSERT (SELECT to_jsonb(s) = to_jsonb(a) FROM survival() s WHERE to_hours = 24), 'an ad a person chose is not in it';
  PERFORM ad('back', 80, '[[24, "gone"], [72, "alive"]]');
  ASSERT (SELECT past = a.past + 1 AND sold = a.sold AND gone = a.gone FROM survival() WHERE to_hours = 24), 'an ad that came back was up';
END $$;

-- Ads that end at a steady rate, three in four of them within 300 hours, each looked at up to six hours after every age until it is over.
CREATE FUNCTION steady(p_left numeric, p_by numeric, p_age numeric, p_n int DEFAULT 1000) RETURNS void LANGUAGE plpgsql AS $$
DECLARE i int; h numeric; at numeric; fin numeric; looks jsonb; BEGIN
  PERFORM clear();
  FOR i IN 1..p_n LOOP
    fin := -ln(1 - (i - 0.5) / p_n) / (-ln(p_left) / p_by); looks := '[]';
    FOREACH h IN ARRAY '{4,24,72,168,336,720}'::numeric[] LOOP
      at := h + (i * 7) % 60 / 10.0; CONTINUE WHEN at > p_age;
      looks := looks || jsonb_build_array(jsonb_build_array(at, CASE WHEN at < fin THEN 'alive' WHEN i % 3 = 0 THEN 'sold' ELSE 'gone' END));
      EXIT WHEN at >= fin;
    END LOOP;
    PERFORM ad('steady ' || i, p_age, looks);
  END LOOP;
END $$;
SELECT steady(0.25, 300, 740);
DO $$ DECLARE r record; BEGIN
  ASSERT (SELECT bool_and(abs(up - round(power(0.25, to_hours / 300.0), 3)) < 0.02) FROM survival()), (SELECT string_agg(s::text, ' ') FROM survival() s);
  ASSERT (SELECT abs(sold_by - (1 - up) / 3) < 0.02 FROM survival() WHERE to_hours = 720), 'a third of the endings are sales';
  PERFORM classified_ask_sources_measure('facebook_marketplace');
  SELECT * INTO r FROM classified_ask_sources WHERE source_platform = 'facebook_marketplace';
  ASSERT r.live_hours BETWEEN 285 AND 315 AND r.measured_endings > 900 AND r.swept_at IS NULL, 'three in four have ended by hour 300: ' || r::text;
  ASSERT (SELECT array_agg(round(extract(epoch FROM live_until - seen_at) / 3600)::int = r.live_hours ORDER BY vehicle_id = md5('car 1')::uuid DESC, vehicle_id = md5('car 2')::uuid DESC, vehicle_id = md5('car 3')::uuid DESC,
    vehicle_id = md5('car 4')::uuid DESC) FROM classified_asks_live) = '{t,t,f,f,f}', 'and the feed''s rows follow it';
END $$;
-- Six in ten still up at the end of what we have seen: they last at least that long. Too few seen that far: no answer.
SELECT steady(0.6, 336, 350);
DO $$ BEGIN PERFORM classified_ask_sources_measure('facebook_marketplace');
  ASSERT (SELECT live_hours = 336 FROM classified_ask_sources WHERE source_platform = 'facebook_marketplace'), 'at least 336 hours'; END $$;
SELECT steady(0.6, 336, 350, 70);
DO $$ DECLARE v jsonb := classified_ask_sources_measure('facebook_marketplace'); BEGIN
  ASSERT (v->>'live_hours')::int = 168 AND v->'hours' = 'null' AND (v->>'restated')::int = 2, 'the fallback, given to the two rows: ' || v::text; END $$;
-- A source whose endings are all recorded is measured as before, and a small move leaves the feed's rows alone.
DO $$ DECLARE v jsonb; BEGIN
  v := classified_ask_sources_measure('craigslist'); ASSERT (v->>'hours')::int = old_measure('craigslist') AND (v->>'restated')::int = 0, v::text;
  UPDATE vehicle_events SET ended_at = ended_at + interval '30 hours' WHERE source_platform = 'craigslist';
  v := classified_ask_sources_measure('craigslist'); ASSERT (v->>'hours')::int = 780 AND old_measure('craigslist') = 780 AND (v->>'restated')::int = 0, v::text;
  UPDATE vehicle_events SET ended_at = ended_at - interval '400 hours' WHERE source_platform = 'craigslist' AND ended_at - created_at > interval '500 hours';
  v := classified_ask_sources_measure('craigslist'); ASSERT (v->>'hours')::int = old_measure('craigslist') AND (v->>'live_hours')::int < 700 AND (v->>'restated')::int = 1, v::text;
END $$;

-- The daily count: half of the looks have to be later looks.
SELECT clear();
DO $$ DECLARE q text; r record; BEGIN
  SELECT count_sql INTO STRICT q FROM done_checks WHERE key = 'facebook-ads-are-followed' AND closed_at IS NULL;
  PERFORM ad('one ' || i, 30, '[[5, "alive"]]') FROM generate_series(1, 6) i; PERFORM ad('two', 30, '[[5, "alive"], [25, "alive"]]'); PERFORM ad('again', 30, '[[5, "gone"], [5.1, "alive"]]');
  PERFORM ad('chosen', 30, '[[5, "alive"]]', '{"saved": true}'); PERFORM ad('long ago', 100, '[[5, "alive"]]');
  EXECUTE q INTO r; ASSERT (r.left_n, r.of_n) = (4, 10), 'ten looks, one of them a later one: ' || r::text;
  PERFORM marketplace_revisit_record('one ' || i, now(), 'alive') FROM generate_series(1, 6) i; PERFORM marketplace_revisit_record('long ago', now(), 'alive'); PERFORM marketplace_revisit_record('two', now(), 'alive');
  EXECUTE q INTO r; ASSERT (r.left_n, r.of_n) = (0, 18), 'nine of eighteen: ' || r::text;
END $$;

-- Rights: the service's alone, and the three texts keep theirs.
DO $$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY '{marketplace_revisit_due(int\, timestamptz),marketplace_ad_survival(interval),classified_ask_sources_measure(text)}'::text[] LOOP
    ASSERT has_function_privilege('service_role', f, 'EXECUTE') AND NOT has_function_privilege('anon', f, 'EXECUTE') AND NOT has_function_privilege('authenticated', f, 'EXECUTE'), f;
  END LOOP;
  ASSERT (SELECT count(*) = 3 AND bool_and(p.proacl::text = t.acl AND p.proconfig::text = t.cfg AND p.prosrc <> t.prosrc) FROM texts t JOIN pg_proc p ON p.oid = to_regprocedure(t.name)), 'rights and settings stay';
END $$;

\ir ../rollbacks/20270101010000_facebook_ads_are_followed_down.sql
\ir ../rollbacks/20270101010000_facebook_ads_are_followed_down.sql
DO $$ BEGIN
  ASSERT (SELECT count(*) = 3 AND bool_and(p.prosrc = t.prosrc AND p.proacl::text = t.acl AND p.proconfig::text = t.cfg) FROM texts t JOIN pg_proc p ON p.oid = to_regprocedure(t.name)), 'the undo restores the three texts';
  ASSERT to_regprocedure('marketplace_ad_survival(interval)') IS NULL AND (SELECT closed_at IS NOT NULL FROM done_checks WHERE key = 'facebook-ads-are-followed'), 'undone';
END $$;
SELECT 'Facebook ads are followed: the log, 21 ads at every age, the shares, the curve, the lifetime, the daily count and the undo' AS result;

-- Disposable PG17: scripts/ci/run-db-contracts.sh test_listing_read.sql
-- Proves 20270101184203 and 20270101190517 on the real layer and rules: an ad's facts come worth most first, from the text by the rules in force, from the stored rows once the text is gone;
-- what it leaves out; the fault that decides the model's price; no phone number or address; nothing for a car that is not public.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.marketplace_listings') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement_* database';
  END IF;
END $$;
DO $$ DECLARE r text; BEGIN FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I NOLOGIN', r); END IF; END LOOP; END $$;
GRANT USAGE ON SCHEMA public TO anon;
CREATE TABLE public.condition_taxonomy (descriptor_id uuid PRIMARY KEY);
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, year int, make text, model text, is_public boolean DEFAULT true, deleted_at timestamptz, merged_into_vehicle_id uuid REFERENCES public.vehicles(id));
CREATE TABLE public.auction_events (id uuid PRIMARY KEY);
CREATE TABLE public.marketplace_listings (id uuid PRIMARY KEY, title text, description text, vehicle_id uuid REFERENCES public.vehicles(id), all_images text[], mileage integer, created_at timestamptz DEFAULT now(),
  first_seen_at timestamptz DEFAULT now(), last_seen_at timestamptz DEFAULT now(), removed_at timestamptz, seller_name text);
CREATE TABLE public.done_checks (key text PRIMARY KEY, expectation text NOT NULL, said_done_in text NOT NULL, stall_days integer NOT NULL, count_sql text NOT NULL, closed_at timestamptz, closed_reason text);
CREATE TABLE public.model_killers (model_key text, killer text, title_re text, year_from int, year_to int, killer_mid int, killer_n int, clean_mid int, clean_n int, basis text, measured_at timestamptz, retired_at timestamptz);
\set layer `sed -n '/^CREATE TABLE IF NOT EXISTS public.listing_observation_types /,/^);/p; /^CREATE TABLE IF NOT EXISTS public.listing_observation_rules /,/^);/p; /^CREATE TABLE IF NOT EXISTS public.listing_snapshots /,/^);/p; /^CREATE TABLE IF NOT EXISTS public.listing_reads /,/^);/p; /^CREATE TABLE IF NOT EXISTS public.listing_observations /,/^CREATE INDEX IF NOT EXISTS idx_listing_obs_read /p; /^CREATE TABLE IF NOT EXISTS public.listing_obs_cursors /,/ON CONFLICT DO NOTHING;/p; /^CREATE OR REPLACE FUNCTION public.listing_bucket(/,/^[$]fn[$];/p' supabase/migrations/20261209280000_listing_observation_layer.sql`
:layer
ALTER TABLE public.listing_observation_rules ADD COLUMN IF NOT EXISTS citation text;
\set rows `sed -n '/^INSERT INTO public.listing_observation_types /,/;$/p; /^INSERT INTO public.listing_observation_rules /,/;$/p; /^CREATE OR REPLACE FUNCTION public.listing_text_observe(/,/^[$]fn[$];/p' supabase/migrations/20261209280000_listing_observation_layer.sql`
:rows
\ir ../migrations/20270101175619_new_ads_are_read_for_facts.sql
\ir ../migrations/20270101184203_the_orb_reads_the_listing.sql
\ir ../migrations/20270101184203_the_orb_reads_the_listing.sql
\ir ../migrations/20270101190517_the_orb_does_not_contradict_itself.sql

CREATE FUNCTION pg_temp.id(n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('00000000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid $$;
INSERT INTO public.vehicles (id, year, make, model, is_public, deleted_at) VALUES
  (pg_temp.id(1), 1969, 'Pontiac', 'GTO', true, NULL), (pg_temp.id(2), 1975, 'International', 'Scout II', true, NULL),
  (pg_temp.id(3), 1990, 'Ford', 'Mustang', false, NULL), (pg_temp.id(4), 1990, 'Ford', 'Mustang', true, now()), (pg_temp.id(5), 1999, 'Toyota', 'Camry', true, NULL), (pg_temp.id(6), 2000, 'BMW', '323Ci', true, NULL), (pg_temp.id(7), 1976, 'International', 'Scout II', true, NULL);
INSERT INTO public.marketplace_listings (id, title, description, vehicle_id, seller_name) VALUES
  (pg_temp.id(1), '1969 Pontiac GTO', 'LeMans GTO Tribute, clean title, runs and drives. Call (702) 555-0142 or joe@example.com, rust on the door', pg_temp.id(1), 'Joe Seller'),
  (pg_temp.id(2), '1975 Scout II', 'Good tires, clean title', pg_temp.id(2), NULL),
  (pg_temp.id(3), 'Mustang', 'No title', pg_temp.id(3), NULL), (pg_temp.id(4), 'Mustang', 'No title', pg_temp.id(4), NULL),
  (pg_temp.id(5), 'Camry', NULL, pg_temp.id(5), NULL), (pg_temp.id(6), '323Ci', 'Engine runs good. Title in my name. No rot', pg_temp.id(6), NULL),
  (pg_temp.id(7), 'Scout', 'Blown motor, bill of sale only', pg_temp.id(7), NULL);
INSERT INTO public.model_killers VALUES ('Scout II', 'rust', '\mscout\M', 1971, 1980, 14650, 4, 26514, 12, 'sales', now(), NULL), ('Scout II', 'rust', '\mscout\M', 1971, 1980, 1, 1, 2, 1, 'old', now(), now());

SET ROLE anon;
SELECT public.listing_read('00000000-0000-0000-0000-000000000001')::text AS unread, public.listing_read('00000000-0000-0000-0000-000000000002')::text AS scout \gset
SELECT (public.listing_read('00000000-0000-0000-0000-000000000003') IS NULL AND public.listing_read('00000000-0000-0000-0000-000000000004') IS NULL AND public.listing_read(gen_random_uuid()) IS NULL
  AND public.listing_read('00000000-0000-0000-0000-000000000005')->'facts' = '[]') AS closed \gset
RESET ROLE;
SELECT set_config('test.unread', :'unread', false), set_config('test.scout', :'scout', false), set_config('test.closed', :'closed', false);
DO $$ DECLARE a jsonb := current_setting('test.unread')::jsonb; s jsonb := current_setting('test.scout')::jsonb; n int; BEGIN
  ASSERT current_setting('test.closed')::boolean, 'a car that is not public, a deleted one and no ad give nothing; an ad without a text gives no facts';
  ASSERT a #>> '{facts,0,key}' = 'orig.tribute' AND a #>> '{facts,1,key}' = 'cond.rust' AND (a ->> 'of')::int = 4, a::text;
  ASSERT a::text !~ '555|example|Seller' AND a::text LIKE '%***%', 'no number, address or seller: ' || a::text;
  ASSERT a -> 'not_said' = '[]', 'it speaks of all three';
  ASSERT s #>> '{facts,0,key}' = 'model.killer' AND s #>> '{facts,0,says}' LIKE '%$14,650 with it (4 sales), $26,514 without (12 sales). This ad does not mention rust.' AND s #>> '{facts,0,word_of}' = 'past sales', s::text;
  ASSERT s -> 'not_said' = '["rust", "whether it runs"]' AND (s ->> 'of')::int = 2, s::text;
  ASSERT public.listing_read(pg_temp.id(6)) -> 'not_said' = '[]', 'a word no rule reads is still a mention: ' || public.listing_read(pg_temp.id(6))::text;
  ASSERT public.listing_read(pg_temp.id(7)) -> 'not_said' = '["rust"]' AND (SELECT count(*) = 2 FROM jsonb_array_elements(public.listing_read(pg_temp.id(7)) -> 'facts') f WHERE f ->> 'key' IN ('cond.running', 'doc.title')), 'said and left out at once: ' || public.listing_read(pg_temp.id(7))::text;
  ASSERT jsonb_array_length(public.listing_read(pg_temp.id(1), 2) -> 'facts') = 2, 'the limit';
  n := public.listing_obs_read_new_ads(50);
  ASSERT n = 6, n::text;
  ASSERT (SELECT count(*) = 4 FROM public.listing_observations WHERE marketplace_listing_id = pg_temp.id(1) AND extractor = 'txt-v1'), 'the rows are there';
END $$;
DO $$ DECLARE a jsonb; BEGIN
  ASSERT public.listing_read(pg_temp.id(1)) = current_setting('test.unread')::jsonb, 'stored rows do not double a fact';
  -- The text is gone: the rows answer, and nothing is said to be missing from a text nobody has.
  UPDATE public.marketplace_listings SET description = NULL, title = 'Pontiac', first_seen_at = now() - interval '45 days' WHERE id = pg_temp.id(1);
  a := public.listing_read(pg_temp.id(1));
  ASSERT (a ->> 'of')::int = 5 AND a #>> '{facts,0,key}' = 'orig.tribute' AND a -> 'not_said' = '[]' AND a::text LIKE '%Nuke first saw this ad 6 weeks ago.%', a::text;
  -- A row read by a rule since switched off is not repeated.
  UPDATE public.listing_observation_rules SET active = false WHERE type_key = 'cond.rust' AND value_text = 'present';
  ASSERT public.listing_read(pg_temp.id(1))::text NOT LIKE '%mentions rust%', 'an old rule''s reading';
  UPDATE public.marketplace_listings SET removed_at = now() WHERE id = pg_temp.id(1);
END $$;
DO $$ BEGIN
  ASSERT public.listing_read(pg_temp.id(1)) IS NULL, 'an ad that is gone';
  ASSERT NOT has_table_privilege('anon', 'public.listing_fact_words', 'SELECT'), 'only through the read';
END $$;
\ir ../rollbacks/20270101190517_the_orb_does_not_contradict_itself_down.sql
\ir ../rollbacks/20270101184203_the_orb_reads_the_listing_down.sql
DO $$ BEGIN ASSERT to_regclass('public.listing_fact_words') IS NULL AND to_regprocedure('public.listing_read(uuid,integer)') IS NULL, 'the undo'; END $$;

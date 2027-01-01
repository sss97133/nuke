-- Disposable PG17: scripts/ci/run-db-contracts.sh test_listing_obs_new_ads.sql
-- Proves 20270101175619 on the real layer of 20261209280000: new ads are read newest first and once, a text that comes late is read, an ad
-- without one waits a day, a gone car does not stop the lane, the lane takes every second run and leaves the others theirs, the tribute rule
-- on wording of real ads, the alarm, and the undo.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.marketplace_listings') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement_* database';
  END IF;
END $$;
DO $$ DECLARE r text; BEGIN FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I NOLOGIN', r); END IF; END LOOP; END $$;
CREATE TABLE public.condition_taxonomy (descriptor_id uuid PRIMARY KEY);
CREATE TABLE public.vehicles (id uuid PRIMARY KEY);
CREATE TABLE public.auction_events (id uuid PRIMARY KEY);
CREATE TABLE public.marketplace_listings (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), title text, description text, vehicle_id uuid, all_images text[], mileage integer, created_at timestamptz DEFAULT now());
CREATE TABLE public.done_checks (key text PRIMARY KEY, expectation text NOT NULL, said_done_in text NOT NULL, stall_days integer NOT NULL, count_sql text NOT NULL, closed_at timestamptz, closed_reason text);
\set layer `sed -n '/^CREATE TABLE IF NOT EXISTS public.listing_observation_types /,/^);/p; /^CREATE TABLE IF NOT EXISTS public.listing_observation_rules /,/^);/p; /^CREATE TABLE IF NOT EXISTS public.listing_snapshots /,/^);/p; /^CREATE TABLE IF NOT EXISTS public.listing_reads /,/^);/p; /^CREATE TABLE IF NOT EXISTS public.listing_observations /,/^CREATE INDEX IF NOT EXISTS idx_listing_obs_read /p; /^CREATE TABLE IF NOT EXISTS public.listing_obs_cursors /,/ON CONFLICT DO NOTHING;/p; /^CREATE OR REPLACE FUNCTION public.listing_bucket(/,/^[$]fn[$];/p' supabase/migrations/20261209280000_listing_observation_layer.sql`
:layer
ALTER TABLE public.listing_observation_rules ADD COLUMN IF NOT EXISTS citation text;
\set rows `sed -n '/^INSERT INTO public.listing_observation_types /,/;$/p; /^INSERT INTO public.listing_observation_rules /,/;$/p; /^CREATE OR REPLACE FUNCTION public.listing_text_observe(/,/^[$]fn[$];/p' supabase/migrations/20261209280000_listing_observation_layer.sql`
:rows
CREATE FUNCTION public.listing_obs_read_held(p_limit int) RETURNS int LANGUAGE sql AS $$ SELECT 7 $$;
INSERT INTO public.listing_obs_cursors (source, last_key, done) VALUES ('held', '', false) ON CONFLICT DO NOTHING;
UPDATE public.listing_obs_cursors SET done = (source <> 'held');
\set entry `sed -n '/^CREATE OR REPLACE FUNCTION public.listing_obs_backfill_next(/,/^END [$][a-z]*[$];/p' supabase/migrations/20261231051500_listing_seller_held.sql`
:entry
SELECT md5(prosrc) AS before_md5 FROM pg_proc WHERE proname = 'listing_obs_backfill_next' \gset

\ir ../migrations/20270101175619_new_ads_are_read_for_facts.sql
\ir ../migrations/20270101175619_new_ads_are_read_for_facts.sql
UPDATE public.listing_obs_cursors SET last_key = (now() - interval '20 days')::text WHERE source = 'new_ads';

CREATE FUNCTION pg_temp.said(p_title text, p_type text) RETURNS text LANGUAGE sql AS $$
  SELECT o.value_text FROM public.listing_observations o JOIN public.marketplace_listings m ON m.id = o.marketplace_listing_id WHERE m.title = p_title AND o.type_key = p_type $$;
INSERT INTO public.vehicles VALUES ('00000000-0000-0000-0000-000000000001');
INSERT INTO public.marketplace_listings (title, description, vehicle_id, mileage, created_at) VALUES
  ('newest', '1969 Pontiac LeMans GTO Tribute Convertible. Frame rust. Clean title.', '00000000-0000-0000-0000-000000000001', 52000, now() - interval '1 hour'),
  ('gone car', 'Runs and drives great', '00000000-0000-0000-0000-00000000dead', 999999, now() - interval '2 hours'),
  ('no text yet', NULL, NULL, NULL, now() - interval '3 hours'),
  ('never a text', NULL, NULL, NULL, now() - interval '2 days'),
  ('before the start', 'Rusty', NULL, NULL, now() - interval '30 days');
-- As live: the key came after some ads had lost their car (2,430 of them on 2027-01-01), so it was never validated.
ALTER TABLE public.marketplace_listings ADD CONSTRAINT marketplace_listings_vehicle_id_fkey FOREIGN KEY (vehicle_id) REFERENCES public.vehicles(id) ON DELETE SET NULL NOT VALID;
DO $$ BEGIN
  ASSERT public.listing_obs_read_new_ads(0) = 0, 'a limit of 0 reads nothing';
  ASSERT (SELECT last_key::timestamptz < now() - interval '19 days' FROM public.listing_obs_cursors WHERE source = 'new_ads'), 'and moves nothing';
  ASSERT public.listing_obs_read_new_ads(1) = 1 AND pg_temp.said('newest', 'orig.tribute') = 'stated' AND pg_temp.said('gone car', 'cond.running') IS NULL, 'newest first';
  ASSERT pg_temp.said('newest', 'doc.title') = 'clean' AND pg_temp.said('newest', 'cond.rust') = 'present' AND pg_temp.said('newest', 'data.mileage') = 'known', 'the same rules and field facts';
  ASSERT (SELECT excerpt LIKE '%GTO Tribute%' AND vehicle_id IS NOT NULL FROM public.listing_observations WHERE type_key = 'orig.tribute'), 'with its words and its car';
  ASSERT public.listing_obs_read_new_ads(10) = 2, 'the gone car and the one that never had a text; not the one that may still get one, nor the one before the start';
  ASSERT pg_temp.said('gone car', 'cond.running') = 'runs_drives' AND pg_temp.said('gone car', 'data.mileage') = 'unknown', 'a gone car''s ad is read';
  ASSERT public.listing_obs_read_new_ads(10) = 0, 'read once';
  ASSERT (SELECT last_key::timestamptz BETWEEN now() - interval '73 hours' AND now() - interval '71 hours' FROM public.listing_obs_cursors WHERE source = 'new_ads'), 'the day moves up';
  UPDATE public.marketplace_listings SET description = 'Salvage title' WHERE title = 'no text yet';
  ASSERT public.listing_obs_read_new_ads(10) = 1 AND pg_temp.said('no text yet', 'doc.title') = 'branded', 'a late text';
END $$;

-- The tribute rule, on wording of real ads.
DO $$ DECLARE r record; BEGIN
  FOR r IN SELECT * FROM (VALUES
      (true, '1967 chevy chevelle ss tribute. the car has a four-speed'), (true, '1972 Z/28 clone very nice'), (true, '1969 Kelison GT kit car title in my name'),
      (true, '1970 Camaro Z28 replica/copy'), (true, '1964 Shelby Cobra · replica 351 Windsor'),
      (false, 'Real SS not a clone. 350'), (false, 'this car is not a clone or tribute car'), (false, 'would make a great bandit clone'), (false, 'the car has gt350 replica wheels'),
      (false, 'Indy pace car replica 1 of 527 made'), (false, 'super sprint clone headers'), (false, 'perfect for restoration, GTO tribute, restomod, or patina cruiser'),
      (false, '(easy Boss 302 or Mach 1 clone)'), (false, 'selling to get a Olds Cutlass 442 clone car')) x(is_one, txt) LOOP
    ASSERT r.is_one = EXISTS (SELECT FROM public.listing_text_observe(NULL, r.txt) o WHERE o.type_key = 'orig.tribute'), r.txt;
  END LOOP;
END $$;

-- The second versions: what the ad says, not its opposite.
DO $$ DECLARE r record; BEGIN
  ASSERT (SELECT count(*) = 7 FROM public.listing_observation_rules WHERE version = 'txt-v1' AND NOT active) AND
         NOT EXISTS (SELECT FROM public.listing_observation_rules WHERE active GROUP BY type_key, value_text HAVING count(*) > 1), 'one version of a rule at a time';
  FOR r IN SELECT * FROM (VALUES
      ('cond.frame', true, 'frame is rotted through on the drivers front'), ('cond.frame', true, 'floor pans and rocker panels are rusted out'), ('cond.frame', false, 'tires are severely dry rotted'),
      ('cond.frame', false, 'no body or frame rust'), ('cond.frame', false, 'has no frame damage whatsoever'), ('cond.frame', false, 'before the brake lines rusted through'),
      ('orig.numbers_matching', true, 'Numbers-matching 396'), ('orig.numbers_matching', false, '454 big block (non matching numbers)'),
      ('doc.title', true, 'No title, bill of sale only'), ('doc.title', false, 'Carfax: no title brands or salvage'),
      ('mod.engine_swap', true, '1983 Porsche 944 ls swapped 5.3'), ('mod.engine_swap', true, 'engine was swapped to a 305'), ('mod.engine_swap', false, 'Manual swapped getrag 5 speed'), ('mod.engine_swap', false, 'good candidate for engine swap or repair'),
      ('cond.rust', true, 'has rust on driver side floor'), ('cond.rust', false, 'No issues with rust'), ('cond.running', true, 'cranks but won''t start'), ('cond.running', false, 'it has a 350 that is not seized')) x(k, is_one, txt) LOOP
    ASSERT r.is_one = EXISTS (SELECT FROM public.listing_text_observe(NULL, r.txt) o WHERE o.type_key = r.k), r.k || ': ' || r.txt;
  END LOOP;
END $$;

-- The entry: an ad waits, and the lane gets it in its own half of the clock only; the held lane gets the other half.
INSERT INTO public.marketplace_listings (title, description) VALUES ('waiting', 'Barn find');
SELECT public.listing_obs_backfill_next(5) = CASE WHEN mod(floor(extract(epoch FROM statement_timestamp()) / 300), 2) = 1 THEN 'new_ads:1' ELSE 'held:7' END AS lane \gset
SELECT public.listing_obs_read_new_ads(5) AS rest \gset
SELECT public.listing_obs_backfill_next(5) = 'held:7' AS idle \gset
\if :lane
\else
  SELECT 1/0 AS "the wrong lane ran";
\endif
\if :idle
\else
  SELECT 1/0 AS "with no ad waiting the other lane did not run";
\endif

-- The alarm counts an unread ad of two days and not one of an hour.
INSERT INTO public.marketplace_listings (title, description, created_at) VALUES ('missed', 'x', now() - interval '2 days'), ('fresh', 'x', now() - interval '1 hour');
DO $$ DECLARE l bigint; n bigint; BEGIN
  EXECUTE (SELECT count_sql FROM public.done_checks) INTO l, n;
  ASSERT l = 1 AND n = 2, format('alarm %s of %s', l, n);
  ASSERT NOT has_function_privilege('anon', 'public.listing_obs_read_new_ads(integer)', 'EXECUTE'), 'not for visitors';
END $$;

\ir ../rollbacks/20270101175619_new_ads_are_read_for_facts_down.sql
SELECT md5(prosrc) = :'before_md5' AND to_regprocedure('public.listing_obs_read_new_ads(integer)') IS NULL AND (SELECT count(*) > 0 FROM public.listing_observations) AS undone
  FROM pg_proc WHERE proname = 'listing_obs_backfill_next' \gset
\if :undone
\else
  SELECT 1/0 AS "the undo";
\endif

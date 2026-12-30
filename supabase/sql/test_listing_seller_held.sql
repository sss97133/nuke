-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_listing_held -f this-file.sql
-- Contract for 20261231051500_listing_seller_held.sql, on top of the contracts of the owner periods and the real layer of 20261209280000. Synthetic rows only.
--   * the rule reads every way a listing says when the seller got the car, and refuses family, earlier owners, engines, services, days after the sale;
--   * a month stays a month and a year a year; "years ago" is counted back from the sale; bought new needs the model year;
--   * the lane reads a lot by its own text only: page, restored text, or the car's description when it has one lot;
--   * read and silent is a row, not known is none; a lot is read once; what ended lately comes first; the walk starts over and finds the text that came later;
--   * the job reaches it when the other lanes are done, and it is never done;
--   * v_vehicle_owner_periods says it beside an unknown start and never beside a known one;
--   * service_role only; applying twice changes nothing; the undo gives back what it changed word for word.
\ir test_ownership_periods_job.sql

-- the layer as it stands: its own tables, buckets and cursors, and the job's entry as it was last changed
CREATE TABLE public.condition_taxonomy (descriptor_id uuid PRIMARY KEY);
CREATE TABLE public.marketplace_listings (id uuid PRIMARY KEY);
ALTER TABLE public.vehicles ADD COLUMN description text, ADD COLUMN description_source text, ADD COLUMN listing_url text, ADD COLUMN discovery_url text, ADD COLUMN deleted_at timestamptz;
\set layer `sed -n '/^CREATE TABLE IF NOT EXISTS public.listing_observation_types /,/^);/p; /^CREATE TABLE IF NOT EXISTS public.listing_observation_rules /,/^);/p; /^CREATE TABLE IF NOT EXISTS public.listing_snapshots /,/^);/p; /^CREATE TABLE IF NOT EXISTS public.listing_reads /,/^);/p; /^CREATE TABLE IF NOT EXISTS public.listing_observations /,/^CREATE INDEX IF NOT EXISTS idx_listing_obs_read /p; /^CREATE TABLE IF NOT EXISTS public.listing_obs_cursors /,/ON CONFLICT DO NOTHING;/p; /^CREATE OR REPLACE FUNCTION public.listing_bucket(/,/^[$]fn[$];/p' supabase/migrations/20261209280000_listing_observation_layer.sql`
:layer
CREATE FUNCTION public.listing_obs_backfill_fb(p_limit int) RETURNS int LANGUAGE sql AS $$ SELECT 1 $$;
CREATE FUNCTION public.listing_obs_backfill_lots(p_source text, p_limit int) RETURNS int LANGUAGE sql AS $$ SELECT 2 $$;
\set entry `sed -n '/^CREATE OR REPLACE FUNCTION public.listing_obs_backfill_next(/,/^END [$]fn[$];/p' supabase/migrations/20261213030445_listing_backfill_missing_parent.sql`
:entry
REVOKE ALL ON FUNCTION public.listing_obs_backfill_next(int) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.listing_obs_backfill_next(int) TO service_role;
ALTER TABLE public.listing_observations ENABLE ROW LEVEL SECURITY;

-- what the lane reads besides, with its live shape
CREATE FUNCTION public.canonical_listing_url(u text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  select case when u is null or btrim(u) = '' then null
    else regexp_replace(regexp_replace(lower(split_part(split_part(btrim(u), '#', 1), '?', 1)), '^https?://(www\.)?', 'https://'), '/+$', '') end $$;
ALTER TABLE public.auction_events ADD COLUMN duplicate_of uuid, ADD COLUMN canonical_listing_url text GENERATED ALWAYS AS (public.canonical_listing_url(source_url)) STORED;
CREATE TABLE public.vehicle_listing_description (vehicle_id uuid REFERENCES public.vehicles(id), run_id text, description text, source_url text, retired_at timestamptz, PRIMARY KEY (vehicle_id, run_id));
CREATE TABLE public.vehicle_description_restorations (id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), full_text text, source_url text, retired_at timestamptz);
CREATE TABLE public.done_checks (key text PRIMARY KEY, expectation text NOT NULL, said_done_in text NOT NULL, stall_days integer NOT NULL, count_sql text NOT NULL, closed_at timestamptz, closed_reason text);
ALTER TABLE public.job_registry ADD COLUMN purpose_source text;
INSERT INTO public.job_registry (jobname, purpose, purpose_source) VALUES ('listing-obs-backfill', 'Runs SELECT public.listing_obs_backfill_next(800)', 'derived_from_command');

CREATE TEMP TABLE _held_before AS SELECT p.proname, pg_get_functiondef(p.oid) AS def, p.proacl::text AS acl FROM pg_proc p WHERE p.proname IN ('listing_bucket', 'listing_obs_backfill_next');
CREATE TEMP TABLE _held_view AS SELECT pg_get_viewdef('public.v_vehicle_owner_periods'::regclass) AS def, (SELECT relacl::text FROM pg_class WHERE oid = 'public.v_vehicle_owner_periods'::regclass) AS acl,
  obj_description('public.v_vehicle_owner_periods'::regclass) AS said;
CREATE FUNCTION pg_temp.shape() RETURNS text LANGUAGE sql AS $$
  SELECT md5(string_agg(x, '|' ORDER BY x)) FROM (
    SELECT p.proname || pg_get_functiondef(p.oid) || p.proacl::text AS x FROM pg_proc p WHERE p.proname LIKE 'listing\_%' AND p.pronamespace = 'public'::regnamespace
    UNION ALL SELECT pg_get_viewdef('public.v_vehicle_owner_periods'::regclass)
    UNION ALL SELECT a.attname || format_type(a.atttypid, a.atttypmod) FROM pg_attribute a WHERE a.attrelid IN ('public.listing_observations'::regclass, 'public.listing_obs_cursors'::regclass) AND a.attnum > 0 AND NOT a.attisdropped
    UNION ALL SELECT conname || pg_get_constraintdef(oid) FROM pg_constraint WHERE conrelid = 'public.listing_observations'::regclass
    UNION ALL SELECT t::text FROM (SELECT type_key, allowed_values, unit, description FROM public.listing_observation_types) t
    UNION ALL SELECT c.source || c.done::text FROM public.listing_obs_cursors c
    UNION ALL SELECT d.key || d.count_sql FROM public.done_checks d) z $$;

\ir ../migrations/20261231051500_listing_seller_held.sql
SELECT pg_temp.shape() AS once \gset
\ir ../migrations/20261231051500_listing_seller_held.sql
SELECT pg_temp.ok('applying it twice changes nothing', pg_temp.shape() = :'once');
SELECT pg_temp.ok('and it reads nothing by itself', NOT EXISTS (SELECT 1 FROM public.listing_observations) AND (SELECT last_key = '' AND pass = 0 AND NOT done FROM public.listing_obs_cursors WHERE source = 'held'));

-- 1. The rule. Every sentence is a way of saying it that was found in real listings, with the names changed. -----------
CREATE TEMP TABLE _said (n int PRIMARY KEY, txt text, sold date, my int, a date, b date, how text);
INSERT INTO _said VALUES
  (1, 'This 1967 coupe was acquired by the seller in June 2015 and is finished in red. It now shows 52k miles.', '2021-08-10', 1967, '2015-06-01', '2015-06-30', 'month'),
  (2, 'The car was purchased by its current owner in 2010. A tune-up was done in 2019.', '2021-08-10', 1967, '2010-01-01', '2010-12-31', 'year'),
  (3, 'It was acquired by the selling dealer out of Nevada on BaT in May 2021.', '2021-08-10', 1967, '2021-05-01', '2021-05-31', 'month'),
  (4, 'The seller purchased the car in 2010 from its second owner.', '2021-08-10', 1967, '2010-01-01', '2010-12-31', 'year'),
  (5, '**Ownership History:** The seller reports that they purchased this RS5 in December 2022 and have added 400 miles since.', '2023-03-09', 2014, '2022-12-01', '2022-12-31', 'month'),
  (6, 'This roadster was purchased in 2011 by the seller, who has since added 52k miles.', '2021-08-10', 2006, '2011-01-01', '2011-12-31', 'year'),
  (7, 'It remained with its original owner until July 2020, when it was acquired by the seller.', '2021-08-10', 1985, '2020-07-01', '2020-07-31', 'month'),
  (8, 'The truck stayed in Oregon until the seller''s acquisition in 2018, and it shows 81k miles.', '2021-08-10', 1985, '2018-01-01', '2018-12-31', 'year'),
  (9, 'The car was acquired by the seller’s grandfather in 1993 and was passed on to the seller in 2012.', '2021-08-10', 1969, '2012-01-01', '2012-12-31', 'year'),
  (10, 'Owned by the seller since 2009 and shown twice.', '2021-08-10', 1969, '2009-01-01', '2009-12-31', 'year'),
  (11, 'The seller has owned this Disco II since July 2017.', '2021-08-10', 2004, '2017-07-01', '2017-07-31', 'month'),
  (12, 'The seller has added roughly 26,000 miles since purchasing this M5 in 2015.', '2021-08-10', 2000, '2015-01-01', '2015-12-31', 'year'),
  (13, 'This wagon was purchased new by the seller in California and now has 77k miles.', '2022-10-23', 2016, '2015-07-01', '2017-12-31', 'bought_new'),
  (14, 'The current owner purchased the truck new and it now has 607 miles.', '2023-03-25', 2022, '2021-07-01', '2023-03-25', 'bought_new'),
  (15, 'The car was acquired by the seller three years ago in New York.', '2021-08-10', 1995, '2017-08-10', '2019-08-10', 'relative'),
  (16, 'Acquired by the current vendor circa 2004, it has been little used.', '2021-08-10', 1965, '2003-01-01', '2005-12-31', 'circa'),
  (17, 'The seller is representing this car on behalf of the owner, who purchased it in March 2023.', '2025-01-02', 1999, '2023-03-01', '2023-03-31', 'month'),
  (18, 'The car was acquired by the seller in 2005. It was sold, then purchased by the seller in May 2016.', '2021-08-10', 1967, '2016-05-01', '2016-05-31', 'month'),
  (19, 'Other Items Included in Sale 2 keys Window sticker Ownership History The seller reportedly purchased this Wrangler new in June 2016.', '2026-11-06', 2016, '2016-06-01', '2016-06-30', 'month'),
  (20, 'This M3 was acquired by the seller in a 2021 BaT auction.', '2021-08-10', 1995, '2021-01-01', '2021-08-10', 'year'),
  (21, 'The car was gifted to its current owner in 1984.', '2021-08-10', 1979, '1984-01-01', '1984-12-31', 'year'),
  -- not the seller, not the car, not that day
  (40, 'The car was acquired by the previous owner in 2005 and refurbished.', '2021-08-10', 1967, NULL, NULL, NULL),
  (41, 'The seller''s father acquired this car in September 2021.', '2025-08-10', 1967, NULL, NULL, NULL),
  (42, 'It was purchased new in 1990 by a friend of the vendor.', '2021-08-10', 1990, NULL, NULL, NULL),
  (43, 'The seller acquired a replacement engine in 2019 and had it installed.', '2021-08-10', 1967, NULL, NULL, NULL),
  (44, 'The seller reports that the car was driven 500 miles since its last oil change in February 2023.', '2025-08-10', 1967, NULL, NULL, NULL),
  (45, 'It was acquired by the seller and refurbished in 2019.', '2021-08-10', 1967, NULL, NULL, NULL),
  (46, 'It was acquired by the seller in 2022.', '2020-08-10', 1967, NULL, NULL, NULL),
  (47, 'It was acquired by the seller in 1999.', '2021-08-10', 2010, NULL, NULL, NULL),
  (48, 'The car was purchased new by the seller.', '2021-08-10', NULL, NULL, NULL, NULL),
  (49, 'The seller purchased the car with new tires and a new battery.', '2021-08-10', 2015, NULL, NULL, NULL),
  (50, 'It was acquired by the seller in the 1990s.', '2021-08-10', 1967, NULL, NULL, NULL),
  (51, 'The seller purchased this 911, which was refinished in 2014.', '2021-08-10', 1987, NULL, NULL, NULL),
  (52, 'Power comes from a 302ci V8.', '2021-08-10', 1967, NULL, NULL, NULL),
  (53, '', '2021-08-10', 1967, NULL, NULL, NULL),
  (54, NULL, '2021-08-10', 1967, NULL, NULL, NULL);
SELECT pg_temp.ok('the rule: ' || s.n || ' ' || left(coalesce(s.txt, 'no text'), 90), (h.from_day, h.to_day, h.how) IS NOT DISTINCT FROM (s.a, s.b, s.how) AND (h.how IS NULL) = (h.quote IS NULL))
  FROM _said s LEFT JOIN LATERAL public.listing_stated_start(s.txt, s.sold, s.my) h ON true ORDER BY s.n;
SELECT pg_temp.ok('one answer a text, the sentence that says it and nothing before it',
  (SELECT max(c) = 1 FROM (SELECT count(*) c FROM _said s, public.listing_stated_start(s.txt, s.sold, s.my) GROUP BY s.n) z)
  AND (SELECT quote LIKE 'The seller reports%' FROM _said s, public.listing_stated_start(s.txt, s.sold, s.my) WHERE s.n = 5)
  AND (SELECT quote LIKE 'The seller reportedly%' FROM _said s, public.listing_stated_start(s.txt, s.sold, s.my) WHERE s.n = 19)
  AND (SELECT quote LIKE 'It was sold, then%' FROM _said s, public.listing_stated_start(s.txt, s.sold, s.my) WHERE s.n = 18));
SELECT pg_temp.ok('the buckets meet without a gap', (SELECT array_agg(public.listing_bucket('seller.held', y) ORDER BY o) FROM unnest(ARRAY[0, 0.9, 1, 2.9, 3, 9.9, 10, 24.9, 25, NULL]::numeric[]) WITH ORDINALITY u (y, o))
  = '{under_1y,under_1y,y1_3,y1_3,y3_10,y3_10,y10_25,y10_25,y25_plus,not_stated}'::text[]
  AND NOT EXISTS (SELECT 1 FROM unnest(ARRAY[0, 1, 3, 10, 25, NULL]::numeric[]) y WHERE NOT public.listing_bucket('seller.held', y) = ANY ((SELECT allowed_values FROM public.listing_observation_types WHERE type_key = 'seller.held')::text[])));

-- 2. The lane ---------------------------------------------------------------------------------------------------------
TRUNCATE public.auction_events CASCADE;
CREATE FUNCTION pg_temp.long(t text) RETURNS text LANGUAGE sql AS $$ SELECT t || repeat(' It is offered with service records and a clean title.', 8) $$;
INSERT INTO public.vehicles (id, is_public, year) SELECT pg_temp.u(1, n), true, 1967 FROM generate_series(201, 215) n;
INSERT INTO public.external_identities (id, platform, handle) SELECT pg_temp.u(2, n), 'bat', 'held_' || n FROM generate_series(201, 215) n;
-- V201 by its page, V202 by the restored text, V203 by the car's own description, V204 silent
SELECT pg_temp.lot(201, 201, 'v201', 'sold', '2021-08-10 20:00+00', 201, 202);
INSERT INTO public.vehicle_listing_description VALUES (pg_temp.u(1, 201), 'r1', pg_temp.long('It was acquired by the seller in June 2015.'), 'https://www.bringatrailer.com/listing/v201/?utm=1');
UPDATE public.vehicles SET description = pg_temp.long('It was acquired by the seller in May 2001.'), listing_url = 'https://bringatrailer.com/listing/v201/' WHERE id = pg_temp.u(1, 201);
SELECT pg_temp.lot(202, 202, 'v202', 'sold', '2021-08-10 20:00+00', 203, 204);
INSERT INTO public.vehicle_description_restorations (vehicle_id, full_text, source_url, retired_at) VALUES
  (pg_temp.u(1, 202), pg_temp.long('It was acquired by the seller in 2010.'), 'https://bringatrailer.com/listing/v202', NULL),
  (pg_temp.u(1, 202), pg_temp.long('It was acquired by the seller in 1980.'), 'https://bringatrailer.com/listing/v202', now());
INSERT INTO public.auction_events (id, vehicle_id, source, source_url, outcome, auction_end_date) VALUES
  (pg_temp.u(3, 203), pg_temp.u(1, 203), 'cars_and_bids', 'https://carsandbids.com/auctions/v203', 'reserve_not_met', '2021-08-10 20:00+00');
UPDATE public.vehicles SET description = pg_temp.long('The seller purchased this GT-R in 1990.'), discovery_url = 'https://carsandbids.com/auctions/v203/' WHERE id = pg_temp.u(1, 203);
SELECT pg_temp.lot(204, 204, 'v204', 'sold', '2021-08-10 20:00+00', 205, 206);
UPDATE public.vehicles SET description = pg_temp.long('It is finished in red.'), listing_url = 'https://bringatrailer.com/listing/v204/' WHERE id = pg_temp.u(1, 204);
-- V205 has two lots and one description, V206 two lots and the page of the second
SELECT pg_temp.lot(205, 205, 'v205-a', 'sold', '2015-08-10 20:00+00', 207, 208), pg_temp.lot(206, 205, 'v205-b', 'sold', '2021-08-10 20:00+00', 209, 210);
UPDATE public.vehicles SET description = pg_temp.long('It was acquired by the seller in 2009.'), listing_url = 'https://bringatrailer.com/listing/v205-b/' WHERE id = pg_temp.u(1, 205);
SELECT pg_temp.lot(207, 206, 'v206-a', 'sold', '2015-08-10 20:00+00', 211, 212), pg_temp.lot(208, 206, 'v206-b', 'sold', '2021-08-10 20:00+00', 212, 213);
INSERT INTO public.vehicle_listing_description VALUES (pg_temp.u(1, 206), 'r1', pg_temp.long('It was acquired by the seller on BaT in August 2015.'), 'https://bringatrailer.com/listing/v206-b/');
-- nobody's text: cut short, written by us, another address, a second row of the same lot, not over yet, a car that is gone, a lot without a day
SELECT pg_temp.lot(200 + n, 200 + n - 2, 'v' || (200 + n - 2), 'sold', CASE n WHEN 13 THEN (now() + interval '2 days')::text WHEN 15 THEN NULL ELSE '2021-08-10 20:00+00' END, 214, 215) FROM generate_series(9, 15) n;
UPDATE public.vehicles SET description = pg_temp.long('It was acquired by the seller in 2009.'), listing_url = 'https://bringatrailer.com/listing/v' || right(id::text, 3) || '/' WHERE id IN (SELECT pg_temp.u(1, n) FROM generate_series(207, 213) n);
UPDATE public.vehicles SET description = 'It was acquired by the seller in 2009.' WHERE id = pg_temp.u(1, 207);
UPDATE public.vehicles SET description_source = 'composed_from_record' WHERE id = pg_temp.u(1, 208);
UPDATE public.vehicles SET listing_url = 'https://example.invalid/ad/9' WHERE id = pg_temp.u(1, 209);
UPDATE public.auction_events SET duplicate_of = pg_temp.u(3, 201) WHERE id = pg_temp.u(3, 212);
UPDATE public.vehicles SET deleted_at = now() WHERE id = pg_temp.u(1, 212);
-- and one that ended yesterday, last of all by its key
INSERT INTO public.auction_events (id, vehicle_id, source, source_url, outcome, auction_end_date) VALUES
  ('ffffffff-0000-0000-0000-000000000001', pg_temp.u(1, 214), 'pcarmarket', 'https://pcarmarket.com/auction/v214', 'sold', now() - interval '20 hours');
UPDATE public.vehicles SET description = pg_temp.long('Owned by the seller since 1998.'), listing_url = 'https://pcarmarket.com/auction/v214' WHERE id = pg_temp.u(1, 214);

CREATE FUNCTION pg_temp.held(n int) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(o.value_text || ' ' || coalesce(o.value_num::text, '-') || ' ' || coalesce(o.value_from::text, '-') || ' ' || coalesce(o.value_to::text, '-') || ' ' || o.source_field, ' / ')
    FROM public.listing_observations o JOIN public.auction_events a ON a.id = o.auction_event_id WHERE a.vehicle_id = pg_temp.u(1, n) $$;
SELECT public.listing_obs_read_held(2) AS r1 \gset
SELECT pg_temp.ok('the first run takes two lots of the walk and the one that ended yesterday', :r1 = 3 AND pg_temp.held(214) LIKE 'y25_plus%' AND pg_temp.held(201) IS NOT NULL AND pg_temp.held(202) IS NOT NULL AND pg_temp.held(203) IS NULL
  AND (SELECT last_key = pg_temp.u(3, 202)::text AND pass = 0 FROM public.listing_obs_cursors WHERE source = 'held'));
SELECT pg_temp.ok('the check counts what the walk has not come to', (SELECT count(*) FROM public.auction_events) = 16);
SELECT count_sql AS left_sql FROM public.done_checks WHERE key = 'listings-read-for-how-long-the-seller-held' \gset
:left_sql \gset
SELECT pg_temp.ok('fourteen left', :left_n = 14);
SELECT public.listing_obs_read_held(100) AS r2 \gset
SELECT pg_temp.ok('the page goes before the car''s description, and a month stays a month', pg_temp.held(201) = 'y3_10 6.2 2015-06-01 2015-06-30 vehicle_listing_description.description');
SELECT pg_temp.ok('the restored text that stands, by the year', pg_temp.held(202) = 'y10_25 11.1 2010-01-01 2010-12-31 vehicle_description_restorations.full_text');
SELECT pg_temp.ok('a lot of another house, unsold, by the car''s only description', pg_temp.held(203) = 'y25_plus 31.1 1990-01-01 1990-12-31 vehicles.description');
SELECT pg_temp.ok('read and silent is a row', pg_temp.held(204) = 'not_stated - - - vehicles.description');
SELECT pg_temp.ok('two lots and one description: neither is read', pg_temp.held(205) IS NULL);
SELECT pg_temp.ok('two lots and the page of one: that one', pg_temp.held(206) = 'y3_10 6.0 2015-08-01 2015-08-31 vehicle_listing_description.description'
  AND (SELECT auction_event_id = pg_temp.u(3, 208) FROM public.listing_observations WHERE vehicle_id = pg_temp.u(1, 206)));
SELECT pg_temp.ok('no text of its own, no row: ' || n, pg_temp.held(n) IS NULL) FROM generate_series(207, 213) n;
SELECT pg_temp.ok('three more read in the second run', :r2 = 3 AND (SELECT count(*) = 6 FROM public.listing_observations));
SELECT pg_temp.ok('each with the sentence, where it stands, how sure, and who read it', (SELECT count(*) = 5 AND bool_and(o.evidence_kind = 'text_span' AND o.excerpt ~ 'seller' AND o.span_start = 1 AND o.confidence::numeric BETWEEN 0.6 AND 0.98
    AND o.extractor = 'held-v1' AND o.vehicle_id IS NOT NULL) FROM public.listing_observations o WHERE o.value_text <> 'not_stated')
  AND (SELECT evidence_kind = 'derived' AND excerpt IS NULL FROM public.listing_observations WHERE value_text = 'not_stated'));

-- The walk starts over, reads nothing twice, and finds the text that came later.
CREATE TEMP TABLE _held_rows AS SELECT o.*, o.xmin AS x, o.ctid AS c FROM public.listing_observations o;
SELECT public.listing_obs_read_held(100) AS r3 \gset
SELECT pg_temp.ok('past the last lot: nothing read, the walk is through once', :r3 = 0 AND (SELECT last_key = '' AND pass = 1 AND NOT done FROM public.listing_obs_cursors WHERE source = 'held'));
:left_sql \gset
SELECT pg_temp.ok('nothing left', :left_n = 0);
INSERT INTO public.vehicle_listing_description VALUES (pg_temp.u(1, 205), 'r1', pg_temp.long('It was acquired by the seller in 2009.'), 'https://bringatrailer.com/listing/v205-b/');
SELECT public.listing_obs_read_held(100) AS r4 \gset
SELECT pg_temp.ok('the second walk reads the page that came later, and only that', :r4 = 1 AND pg_temp.held(205) LIKE 'y10_25 12.1 2009-01-01%'
  AND NOT EXISTS (SELECT 1 FROM _held_rows b LEFT JOIN public.listing_observations o ON o.id = b.id AND o.xmin = b.x AND o.ctid = b.c WHERE o.id IS NULL));
:left_sql \gset
SELECT pg_temp.ok('and the check stays at nothing', :left_n = 0);

-- The job gets to it when the others are done, and it is never done.
SELECT pg_temp.ok('the other lanes go first', public.listing_obs_backfill_next(5) = 'sales:2' OR public.listing_obs_backfill_next(5) LIKE 'v3bt:%');
UPDATE public.listing_obs_cursors SET done = true WHERE source <> 'held';
SELECT public.listing_obs_backfill_next(100) AS j1 \gset
SELECT public.listing_obs_backfill_next(100) AS j2 \gset
SELECT pg_temp.ok('then this one, run after run', :'j1' = 'held:0' AND :'j2' = 'held:0' AND (SELECT NOT done FROM public.listing_obs_cursors WHERE source = 'held'));

SELECT pg_temp.fails('a first day without a last one is refused', $s$INSERT INTO public.listing_observations (auction_event_id, type_key, value_text, evidence_kind, confidence, extractor, value_from) VALUES (gen_random_uuid(), 'seller.held', 'y1_3', 'text_span', 1, 'x', '2020-01-01')$s$);
SELECT pg_temp.fails('and so is a window that ends before it begins', $s$INSERT INTO public.listing_observations (auction_event_id, type_key, value_text, evidence_kind, confidence, extractor, value_from, value_to) VALUES (gen_random_uuid(), 'seller.held', 'y1_3', 'text_span', 1, 'x', '2020-02-01', '2020-01-01')$s$);

-- 3. Beside the owner -------------------------------------------------------------------------------------------------
SELECT public.fold_vehicle_ownership_periods(p_apply => true, p_ids => ARRAY[pg_temp.u(1, 201), pg_temp.u(1, 204), pg_temp.u(1, 206)]) \gset f_
CREATE FUNCTION pg_temp.beside(n int) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(v.owner_handle || ' ' || coalesce(v.start_at::date::text, '?') || ' ' || coalesce(v.start_stated_from::text || '..' || v.start_stated_to::text, '-') || ' ' || coalesce(v.end_at::date::text, 'now'), ', ' ORDER BY v.end_at NULLS LAST)
    FROM public.v_vehicle_owner_periods v WHERE v.vehicle_id = pg_temp.u(1, n) AND v.basis = 'auction_sale' $$;
SELECT pg_temp.ok('an owner whose start no sale shows has it in the words of the listing', pg_temp.beside(201) = 'held_201 ? 2015-06-01..2015-06-30 2021-08-10, held_202 2021-08-10 - now');
SELECT pg_temp.ok('a silent listing says nothing beside its seller', pg_temp.beside(204) = 'held_205 ? - 2021-08-10, held_206 2021-08-10 - now');
SELECT pg_temp.ok('a start that a sale shows stands alone', pg_temp.beside(206) = 'held_211 ? - 2015-08-10, held_212 2015-08-10 - 2021-08-10, held_213 2021-08-10 - now');
SELECT pg_temp.ok('with the sentence', (SELECT start_stated_quote = 'It was acquired by the seller in June 2015.' FROM public.v_vehicle_owner_periods WHERE vehicle_id = pg_temp.u(1, 201) AND start_unknown AND basis = 'auction_sale'));

SELECT pg_temp.ok('service_role only: the rule, the lane, the view', (SELECT count(*) = 2 AND bool_and(has_function_privilege('service_role', p.oid, 'EXECUTE') AND NOT has_function_privilege('anon', p.oid, 'EXECUTE') AND NOT has_function_privilege('authenticated', p.oid, 'EXECUTE'))
    FROM pg_proc p WHERE p.proname IN ('listing_stated_start', 'listing_obs_read_held'))
  AND NOT has_table_privilege('anon', 'public.v_vehicle_owner_periods', 'SELECT') AND NOT has_table_privilege('authenticated', 'public.v_vehicle_owner_periods', 'SELECT')
  AND (SELECT reloptions @> '{security_invoker=true}' FROM pg_class WHERE oid = 'public.v_vehicle_owner_periods'::regclass)
  AND (SELECT p.proacl::text = b.acl FROM pg_proc p JOIN _held_before b USING (proname) WHERE p.proname = 'listing_obs_backfill_next'));
SELECT pg_temp.ok('the job waits while auctions close: its name is on the list that answers, once', (SELECT count(*) = 1 FROM public.platform_config c, jsonb_array_elements_text(c.config_value -> 'jobs') j WHERE c.config_key = 'auction_close_yield' AND j = 'listing-obs-backfill')
  AND NOT public.auction_close_yield('listing-obs-backfill'));
INSERT INTO public.closing_now VALUES (1);
SELECT pg_temp.ok('and with a lot about to close the answer is yes', public.auction_close_yield('listing-obs-backfill'));
TRUNCATE public.closing_now;
SELECT pg_temp.ok('the job says what it is for', (SELECT purpose_source = 'stated' AND purpose ~ 'held' FROM public.job_registry WHERE jobname = 'listing-obs-backfill'));

\ir ../rollbacks/20261231051500_listing_seller_held_down.sql
SELECT pg_temp.ok('the undo gives back both functions and the view word for word', (SELECT count(*) = 2 AND bool_and(pg_get_functiondef(p.oid) = b.def AND p.proacl::text IS NOT DISTINCT FROM b.acl) FROM pg_proc p JOIN _held_before b USING (proname))
  AND (SELECT pg_get_viewdef('public.v_vehicle_owner_periods'::regclass) = def AND obj_description('public.v_vehicle_owner_periods'::regclass) = said
         AND (SELECT relacl::text FROM pg_class WHERE oid = 'public.v_vehicle_owner_periods'::regclass) = acl FROM _held_view));
SELECT pg_temp.ok('and leaves no reading, no lane and no word of it', to_regprocedure('public.listing_stated_start(text,date,integer)') IS NULL AND to_regprocedure('public.listing_obs_read_held(integer)') IS NULL
  AND NOT EXISTS (SELECT 1 FROM public.listing_observations) AND NOT EXISTS (SELECT 1 FROM public.listing_obs_cursors WHERE source = 'held')
  AND NOT EXISTS (SELECT 1 FROM public.listing_observation_types WHERE type_key = 'seller.held') AND (SELECT closed_at IS NOT NULL FROM public.done_checks)
  AND (SELECT NOT (config_value -> 'jobs') ? 'listing-obs-backfill' AND (config_value -> 'jobs') ? 'fold-ownership-periods' FROM public.platform_config));
\ir ../rollbacks/20261231051500_listing_seller_held_down.sql
\ir ../migrations/20261231051500_listing_seller_held.sql
SELECT pg_temp.ok('and the migration applies again after it', pg_temp.shape() IS NOT NULL AND (SELECT closed_at IS NULL FROM public.done_checks) AND public.listing_obs_read_held(100) = 7);
SELECT pg_temp.ok('done: how long the seller held it', true);

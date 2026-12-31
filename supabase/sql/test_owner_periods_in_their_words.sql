-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_owner_words -f this-file.sql
-- Contract for 20261231103500_owner_periods_in_their_words.sql, on top of the contracts of the owner periods, the job and the listing lane. Synthetic rows only.
--   * a car nobody spoke of folds exactly as before: the same rows, the same hashes, nothing written again;
--   * a seller no sale shows buying the car gets the days the listing and their own comment both allow; either alone is enough; when they do not fit, the
--     listing's and a flag; a start before a recorded sale to someone else is not written and is flagged; a start is never after the sale it ends with;
--   * a past owner, a family, a shop no sale names get a period of their own: words, not a sale. Its days are the tightest that person gives, over by
--     the day they spoke of it as past, still theirs on the day they spoke of it as theirs;
--   * someone the sales name on days that fit gets no second row, someone they name on other days does; one row a person however often they say it;
--   * a sale between two others inside the stated days marks the row and flags the car, and that row is not on the list of people to ask;
--   * a stated period is never current, never a sale, and private as every fold row; the count of records on the car page does not move, the stated ones
--     are counted beside it;
--   * a claim taken back, or a listing read otherwise, changes the row and keeps the old one; the same inputs write nothing;
--   * the ten-minute run takes a car somebody just spoke of, once; the walk comes to every car a sale or a period names, so one whose claim is taken
--     back or gone lets go of its row, and the car the claim went to has it from the same step; until then no reader counts it and nobody is asked;
--   * who to ask: first the families of that person's own cars, then the most years nobody else covers; public cars only;
--   * applying twice changes nothing; the undo gives back every body, the view and the notes word for word, and supersedes the stated rows, not deletes.
\ir test_listing_seller_held.sql
\ir ../migrations/20261231053500_ownership_fold_quiet_minute.sql

-- what the change reads besides, with its live shape
CREATE TYPE public.observation_kind AS ENUM ('listing', 'comment', 'ownership');
CREATE TABLE public.observation_properties (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), property_key text UNIQUE NOT NULL);
INSERT INTO public.observation_properties (property_key) VALUES ('ownership_relation'), ('odometer');
CREATE TABLE public.vehicle_observations (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), kind public.observation_kind NOT NULL, observed_at timestamptz NOT NULL,
  ingested_at timestamptz NOT NULL DEFAULT now(), observer_id uuid REFERENCES public.external_identities(id), property_id uuid REFERENCES public.observation_properties(id),
  is_superseded boolean DEFAULT false, structured_data jsonb NOT NULL DEFAULT '{}', content_text text, source_url text);
CREATE INDEX idx_vehicle_observations_property ON public.vehicle_observations (vehicle_id, property_id) WHERE property_id IS NOT NULL AND is_superseded = false;
CREATE TABLE public.comment_walks (reader text PRIMARY KEY, pass_began timestamptz NOT NULL);
INSERT INTO public.comment_walks VALUES ('ownership', now() - interval '3 hours');
CREATE TABLE public.stack_substrates (substrate text PRIMARY KEY, declared_table text, nearest_table text, nearest_lacks text, nearest_checked_on date);
INSERT INTO public.stack_substrates VALUES
  ('claims table', NULL, 'evidence_claims', '758,642 attributed claims with author, quote and speech act, from BaT only. mine_bat_text_claims() writes them in batches by hand; the newest is of 2026-10-24.', '2026-12-30'),
  ('text fold', NULL, 'evidence_claims', 'Attributed claims from BaT comments, mined in batches by hand up to 2026-10-24. No descriptions and no other house.', '2026-12-30');
SELECT md5(string_agg(x::text, '|' ORDER BY x.substrate)) AS agenda_before FROM public.stack_substrates x \gset
ALTER TABLE public.external_identities ADD COLUMN profile_url text, ADD COLUMN last_seen_at timestamptz DEFAULT now();
CREATE TABLE public.mv_model_family_names (make_l text, model_l text, family_id uuid, family text, PRIMARY KEY (make_l, model_l));
CREATE TABLE public.t_own (person uuid, vehicle_id uuid REFERENCES public.vehicles(id));
CREATE FUNCTION public.account_own_cars(p_user uuid) RETURNS TABLE (vehicle_id uuid, since timestamptz) LANGUAGE sql STABLE AS $$ SELECT o.vehicle_id, now() FROM public.t_own o WHERE o.person = p_user $$;
-- the car page's reader, as it is live, with the tables it counts
CREATE TABLE public.observation_sources (id uuid PRIMARY KEY, slug text, display_name text);
ALTER TABLE public.vehicle_observations ADD COLUMN source_id uuid;
CREATE TABLE public.vehicle_timeline_events (vehicle_id uuid REFERENCES public.vehicles(id), user_id uuid, source text, event_type text, event_date date);
CREATE SCHEMA IF NOT EXISTS viewer_text;
CREATE OR REPLACE FUNCTION viewer_text.timeline_row_open(p_vehicle_id uuid, p_author uuid, p_source text, p_type text, p_holds_back boolean) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT true $$;
GRANT USAGE ON SCHEMA viewer_text TO PUBLIC;
CREATE TABLE public.organizations (id uuid PRIMARY KEY, business_name text, name text, logo_url text, slug text, is_public boolean);
CREATE TABLE public.organization_vehicles (vehicle_id uuid REFERENCES public.vehicles(id), organization_id uuid, hidden_from_public boolean, relationship_type text, status text, sale_date date, sale_price numeric);
CREATE TABLE public.auction_comments (vehicle_id uuid REFERENCES public.vehicles(id), author_username text, posted_at timestamptz);
\set graph `sed -n '/^CREATE OR REPLACE FUNCTION public.vehicle_graph_edges(/,/^[$]function[$];/p' supabase/rollbacks/20261231103500_owner_periods_in_their_words_down.sql`
:graph
REVOKE ALL ON FUNCTION public.vehicle_graph_edges(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.vehicle_graph_edges(uuid) TO PUBLIC, anon, authenticated, service_role;
\set notes `sed -n '/^COMMENT ON /,/;$/p' supabase/rollbacks/20261231103500_owner_periods_in_their_words_down.sql`
:notes

TRUNCATE public.auction_events, public.vehicle_ownerships, public.ownership_fold_flags, public.listing_observations CASCADE;
DELETE FROM public.listing_place_writer_cursors WHERE writer = 'fold_vehicle_ownership_periods';
INSERT INTO public.vehicles (id, is_public, year, make, model) SELECT pg_temp.u(1, n), n <> 313, 1967, 'Ford', CASE WHEN n >= 310 THEN 'Bronco' ELSE 'Mustang' END FROM generate_series(301, 330) n;
INSERT INTO public.external_identities (id, platform, handle) SELECT pg_temp.u(2, n), 'bat', 'words_' || n FROM generate_series(301, 370) n;

-- who said what of which car, in a comment on which lot
CREATE FUNCTION pg_temp.say(n int, veh int, who int, relation text, said text, se date DEFAULT NULL, sl date DEFAULT NULL, ee date DEFAULT NULL, el date DEFAULT NULL, lot int DEFAULT NULL, len int DEFAULT NULL, detail text DEFAULT NULL) RETURNS uuid LANGUAGE sql AS $$
  INSERT INTO public.vehicle_observations (id, vehicle_id, kind, observed_at, ingested_at, observer_id, property_id, structured_data, content_text, source_url)
  VALUES (pg_temp.u(5, n), pg_temp.u(1, veh), 'comment', said::timestamptz, now() - interval '2 minutes', pg_temp.u(2, who), (SELECT id FROM public.observation_properties WHERE property_key = 'ownership_relation'),
    jsonb_strip_nulls(jsonb_build_object('claim_contract', 'ownership_claim_v1', 'ownership_relation', relation, 'relation_detail', detail, 'source_lot_id', pg_temp.u(3, coalesce(lot, veh)),
      'window_start_earliest', se, 'window_start_latest', sl, 'window_end_earliest', ee, 'window_end_latest', el, 'window_length_days_min', len, 'window_quote', 'days ' || n)),
    'words ' || n, 'https://bringatrailer.com/listing/' || veh || '/#comment-' || n)
  RETURNING id $$;
CREATE FUNCTION pg_temp.listed(n int, lot int, a date, b date) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.listing_observations (auction_event_id, vehicle_id, type_key, value_text, value_from, value_to, evidence_kind, source_field, excerpt, confidence, extractor)
  SELECT pg_temp.u(3, lot), e.vehicle_id, 'seller.held', 'y3_10', a, b, 'text_span', 'description', 'listing says ' || n, 0.9, 'held-v1' FROM public.auction_events e WHERE e.id = pg_temp.u(3, lot) $$;
CREATE FUNCTION pg_temp.flags(veh int) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(f.reason, ',' ORDER BY f.reason) FROM public.ownership_fold_flags f WHERE f.vehicle_id = pg_temp.u(1, veh) AND f.resolved_at IS NULL $$;
CREATE FUNCTION pg_temp.fold(VARIADIC veh int[]) RETURNS jsonb LANGUAGE sql AS $$ SELECT public.fold_vehicle_ownership_periods(p_apply => true, p_ids => ARRAY(SELECT pg_temp.u(1, v) FROM unnest(veh) v)) $$;
CREATE FUNCTION pg_temp.is(label text, got text, want text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF got IS DISTINCT FROM want THEN RAISE EXCEPTION E'Contract failed: %\n  got  %\n  want %', label, got, want; END IF; RAISE NOTICE 'PASS %', label; END $$;

-- 0. Before: one car with a chain of sales, folded by the live bodies, and everything the undo has to give back ----------------------------------------
SELECT pg_temp.lot(301, 301, 'w301-a', 'sold', '2016-05-10 20:00+00', 301, 302);
SELECT pg_temp.lot(361, 301, 'w301-b', 'sold', '2019-05-10 20:00+00', 302, 303);
SELECT pg_temp.fold(301);
CREATE TEMP TABLE _car_before AS SELECT * FROM public.vehicle_ownerships WHERE vehicle_id = pg_temp.u(1, 301);
CREATE FUNCTION pg_temp.bodies() RETURNS text LANGUAGE sql AS $$
  SELECT md5(string_agg(x, '|' ORDER BY x)) FROM (
    SELECT p.proname || pg_get_functiondef(p.oid) || p.proacl::text || coalesce(obj_description(p.oid, 'pg_proc'), '') AS x FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace
       AND (p.proname LIKE 'fold\_vehicle%' OR p.proname LIKE 'ownership\_fold%' OR p.proname IN ('vehicle_graph_edges', 'past_owners_to_ask'))
    UNION ALL SELECT pg_get_viewdef('public.v_vehicle_owner_periods'::regclass) || (SELECT relacl::text FROM pg_class WHERE oid = 'public.v_vehicle_owner_periods'::regclass) || obj_description('public.v_vehicle_owner_periods'::regclass)
    UNION ALL SELECT a.attname || coalesce(col_description(a.attrelid, a.attnum), '') FROM pg_attribute a WHERE a.attrelid = 'public.vehicle_ownerships'::regclass AND a.attnum > 0 AND a.attname IN ('basis', 'fold_key', 'chain_flag', 'chain_peer_lot_id', 'owner_identity_id', 'start_unknown')
    UNION ALL SELECT obj_description('public.ownership_fold_flags'::regclass) || col_description('public.ownership_fold_flags'::regclass, 4)) z $$;
SELECT pg_temp.bodies() AS bodies_before \gset

\ir ../migrations/20261231103500_owner_periods_in_their_words.sql
SELECT pg_temp.bodies() AS bodies_once \gset
-- the live rows of a car, one line each: who, as what, the sale days, the stated days, the flag
CREATE FUNCTION pg_temp.rows(veh int) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(concat_ws(' ', replace(i.handle, 'words_', ''), o.role, o.basis,
           coalesce(o.start_date::text, '?') || '..' || coalesce(o.end_date::text, CASE WHEN o.is_current THEN 'now' ELSE '?' END),
           CASE WHEN num_nonnulls(o.start_earliest, o.end_earliest, o.end_latest) > 0 THEN '[' || concat_ws(' ', coalesce(o.start_earliest || '~' || o.start_latest, '-'),
             CASE WHEN num_nonnulls(o.end_earliest, o.end_latest) > 0 THEN 'to ' || coalesce(o.end_earliest::text, '') || '~' || coalesce(o.end_latest::text, '') END) || ']' END, o.chain_flag), '; ' ORDER BY o.basis, o.fold_key)
    FROM public.vehicle_ownerships o JOIN public.external_identities i ON i.id = o.owner_identity_id WHERE o.vehicle_id = pg_temp.u(1, veh) AND o.superseded_at IS NULL $$;
\ir ../migrations/20261231103500_owner_periods_in_their_words.sql
SELECT pg_temp.ok('applying it twice changes nothing', pg_temp.bodies() = :'bodies_once');
SELECT pg_temp.ok('a car nobody spoke of: the same rows, not one written again', (pg_temp.fold(301) ->> 'would_insert')::int = 0
  AND (SELECT count(*) = 3 AND bool_and(o.id = b.id AND o.fold_hash = b.fold_hash AND o.updated_at = b.updated_at) FROM public.vehicle_ownerships o JOIN _car_before b USING (id)));

-- 1. When the seller got it ---------------------------------------------------------------------------------------------------------------------------
SELECT pg_temp.lot(302, 302, 'w302', 'sold', '2021-08-10 20:00+00', 304, 305); SELECT pg_temp.listed(1, 302, '2015-01-01', '2015-12-31');
SELECT pg_temp.lot(303, 303, 'w303', 'sold', '2021-08-10 20:00+00', 306, 307); SELECT pg_temp.say(3, 303, 306, 'owner_current', '2021-08-05', '2015-06-01', '2015-06-30');
SELECT pg_temp.lot(304, 304, 'w304', 'sold', '2021-08-10 20:00+00', 308, 309); SELECT pg_temp.listed(4, 304, '2015-01-01', '2015-12-31'); SELECT pg_temp.say(4, 304, 308, 'owner_current', '2021-08-05', '2015-10-01', '2016-03-31');
SELECT pg_temp.lot(305, 305, 'w305', 'sold', '2021-08-10 20:00+00', 310, 311); SELECT pg_temp.listed(5, 305, '2015-01-01', '2015-12-31'); SELECT pg_temp.say(5, 305, 310, 'owner_current', '2021-08-05', '2009-01-01', '2009-12-31');
-- sold in 2018 to 313, sold in 2021 by 314 who says they have had it since 2012; and 316, who says some time in 2018 or 2019
SELECT pg_temp.lot(306, 306, 'w306-a', 'sold', '2018-03-10 20:00+00', 312, 313); SELECT pg_temp.lot(366, 306, 'w306-b', 'sold', '2021-08-10 20:00+00', 314, 315); SELECT pg_temp.listed(6, 366, '2012-01-01', '2012-12-31');
SELECT pg_temp.lot(307, 307, 'w307-a', 'sold', '2018-03-10 20:00+00', 312, 313); SELECT pg_temp.lot(367, 307, 'w307-b', 'sold', '2021-08-10 20:00+00', 316, 315); SELECT pg_temp.listed(7, 367, '2018-01-01', '2019-12-31');
-- "I had it in 2021", says the one who sold it that year
SELECT pg_temp.lot(322, 322, 'w322', 'sold', '2021-08-10 20:00+00', 328, 329); SELECT pg_temp.say(8, 322, 328, 'owner_past', '2021-08-20', '1966-01-01', '2021-12-31', '2021-01-01', '2021-08-20');
SELECT pg_temp.fold(302, 303, 304, 305, 306, 307, 322);
SELECT pg_temp.is('the listing alone', pg_temp.rows(302), '305 owner auction_sale 2021-08-10..now; 304 owner auction_sale ?..2021-08-10 [2015-01-01~2015-12-31]');
SELECT pg_temp.is('the comment alone', pg_temp.rows(303), '307 owner auction_sale 2021-08-10..now; 306 owner auction_sale ?..2021-08-10 [2015-06-01~2015-06-30]');
SELECT pg_temp.is('both, and they fit: the days both allow', pg_temp.rows(304), '309 owner auction_sale 2021-08-10..now; 308 owner auction_sale ?..2021-08-10 [2015-10-01~2015-12-31]');
SELECT pg_temp.is('both, and they do not: the listing''s', pg_temp.rows(305) || ' / ' || pg_temp.flags(305), '311 owner auction_sale 2021-08-10..now; 310 owner auction_sale ?..2021-08-10 [2015-01-01~2015-12-31] / stated_starts_differ');
SELECT pg_temp.ok('the flag names both, by key and by days', (SELECT f.auction_event_id = pg_temp.u(3, 305) AND f.detail ->> 'claim' = pg_temp.u(5, 5)::text AND f.detail -> 'comment' = '["2009-01-01", "2009-12-31"]' AND f.detail ? 'listing_observation'
  FROM public.ownership_fold_flags f WHERE f.vehicle_id = pg_temp.u(1, 305)) AND (SELECT stated_by_claim_id IS NULL AND stated_by_listing_id IS NOT NULL FROM public.vehicle_ownerships WHERE vehicle_id = pg_temp.u(1, 305) AND start_latest IS NOT NULL AND superseded_at IS NULL));
SELECT pg_temp.ok('a start before a sale to someone else is not written, and flagged', pg_temp.rows(306) !~ '\[' AND pg_temp.flags(306) = 'stated_start_before_sale'
  AND (SELECT detail ->> 'sold_before' = '2018-03-10' AND detail ->> 'by_lot' = pg_temp.u(3, 306)::text FROM public.ownership_fold_flags WHERE vehicle_id = pg_temp.u(1, 306)));
SELECT pg_temp.ok('one that can lie after that sale is cut at it', pg_temp.rows(307) ~ '316 owner auction_sale \?\.\.2021-08-10 \[2018-03-10~2019-12-31\]' AND pg_temp.flags(307) IS NULL);
SELECT pg_temp.is('words that say no more of the start than the sale does give none', pg_temp.rows(322), '329 owner auction_sale 2021-08-10..now; 328 owner auction_sale ?..2021-08-10');
SELECT pg_temp.ok('start_at says nothing of it, and still says that no sale shows it', NOT EXISTS (SELECT 1 FROM public.vehicle_ownerships WHERE start_latest IS NOT NULL AND (start_at IS NOT NULL OR start_date IS NOT NULL OR NOT start_unknown)));

-- 2. The people no sale names -------------------------------------------------------------------------------------------------------------------------
SELECT pg_temp.lot(310, 310, 'w310', 'sold', '2021-08-10 20:00+00', 320, 321);
SELECT pg_temp.say(10, 310, 322, 'owner_past', '2021-08-06', '1982-01-01', '1982-12-31', '2017-01-01', '2017-12-31');   -- from 1982 to 2017
SELECT pg_temp.say(11, 310, 323, 'owner_past', '2021-08-07');                                                            -- I used to own this car
SELECT pg_temp.say(12, 310, 324, 'family', '2021-08-07', '1970-01-01', '1970-12-31', detail => 'parent');                -- my father bought it in 1970
SELECT pg_temp.say(13, 310, 325, 'shop', '2021-08-07', '2018-01-01', '2018-12-31', '2018-01-01', '2018-12-31');          -- we restored it in 2018
SELECT pg_temp.say(14, 310, 322, 'owner_past', '2021-08-08');                                                            -- and says it again
SELECT pg_temp.say(15, 310, 326, 'shop', '2021-08-08', detail => 'inspector');                                           -- we inspected it: did not have it
SELECT pg_temp.fold(310);
SELECT pg_temp.is('a past owner with both years, one with none, a family, a shop, each a row of its own and none a sale', pg_temp.rows(310),
  '321 owner auction_sale 2021-08-10..now; 320 owner auction_sale ?..2021-08-10; 324 family stated ?..? [1970-01-01~1970-12-31]; 322 owner stated ?..? [1982-01-01~1982-12-31 to 2017-01-01~2017-12-31]; 323 owner stated ?..? [- to ~2021-08-07]; '
  || '325 shop stated ?..? [2018-01-01~2018-12-31 to 2018-01-01~2018-12-31]');
SELECT pg_temp.ok('they weigh less than a sale, the shop as custody', (SELECT bool_and(authority_score = 10 AND NOT is_current AND ownership_type = CASE role WHEN 'shop' THEN 'operational_custody' ELSE 'claimed_unverified' END AND stated_by_claim_id IS NOT NULL)
  FROM public.vehicle_ownerships WHERE vehicle_id = pg_temp.u(1, 310) AND basis = 'stated'));
SELECT pg_temp.ok('the view says the words, where they stand and when they were said', (SELECT stated_words = 'words 10' AND stated_days_quote = 'days 10' AND stated_where LIKE '%#comment-10' AND stated_at::date = '2021-08-06' AND owner_handle = 'words_322'
  FROM public.v_vehicle_owner_periods WHERE vehicle_id = pg_temp.u(1, 310) AND start_latest = '1982-12-31')
  AND (SELECT stated_detail = 'parent' FROM public.v_vehicle_owner_periods WHERE vehicle_id = pg_temp.u(1, 310) AND role = 'family'));

-- one person in several comments: the tightest of each side
SELECT pg_temp.lot(311, 311, 'w311', 'reserve_not_met', '2021-08-10 20:00+00', 330, NULL);
SELECT pg_temp.say(20, 311, 331, 'owner_past', '2021-08-06', '1989-07-01', '1996-06-30');
SELECT pg_temp.say(21, 311, 331, 'owner_past', '2021-08-07', NULL, NULL, '2003-05-01', '2003-05-31');
SELECT pg_temp.say(22, 311, 331, 'owner_past', '2021-08-08', '1994-01-01', '1994-12-31');
-- the seller of a lot that did not sell: theirs on the day they spoke
SELECT pg_temp.say(23, 311, 330, 'owner_current', '2021-08-09', '2010-01-01', '2010-12-31', NULL, NULL, 311);
SELECT pg_temp.fold(311);
SELECT pg_temp.is('three comments, one row; the seller of a lot that did not sell has one too', pg_temp.rows(311),
  '330 owner stated ?..? [2010-01-01~2010-12-31 to 2021-08-09~]; 331 owner stated ?..? [1994-01-01~1994-12-31 to 2003-05-01~2003-05-31]');

-- the ones the sales name already: 340 sold it in 2021 and says so later; 341 bought it here and had it once before
SELECT pg_temp.lot(312, 312, 'w312', 'sold', '2021-08-10 20:00+00', 340, 341);
SELECT pg_temp.say(30, 312, 340, 'owner_past', '2022-02-01', '2011-01-01', '2011-12-31', '2021-01-01', '2021-12-31');
SELECT pg_temp.say(31, 312, 340, 'owner_past', '2022-02-02');
SELECT pg_temp.say(32, 312, 341, 'owner_past', '2021-08-06', '1999-01-01', '1999-12-31', '2004-01-01', '2004-12-31');
SELECT pg_temp.say(33, 312, 342, 'family', '2021-08-06', '1967-01-01', '1967-12-31');
SELECT pg_temp.say(34, 312, 340, 'family', '2021-08-06', '1990-01-01', '1990-12-31');
SELECT pg_temp.fold(312);
SELECT pg_temp.is('no second row for the seller, whose start it gives; one for the buyer''s years before; a family''s years end when the speaker got it', pg_temp.rows(312),
  '341 owner auction_sale 2021-08-10..now; 340 owner auction_sale ?..2021-08-10 [2011-01-01~2011-12-31]; 340 family stated ?..? [1990-01-01~1990-12-31 to 2011-01-01~2011-12-31]; 342 family stated ?..? [1967-01-01~1967-12-31]; '
  || '341 owner stated ?..? [1999-01-01~1999-12-31 to 2004-01-01~2004-12-31]');

-- a family's years: to the sale by the one who speaks when they do not say when they got it; a spouse's with them; a start only the listing gives
SELECT pg_temp.lot(320, 320, 'w320', 'sold', '2021-08-10 20:00+00', 361, 362);
SELECT pg_temp.say(35, 320, 361, 'family', '2021-08-06', '1990-01-01', '1990-12-31', detail => 'parent');
SELECT pg_temp.say(36, 320, 363, 'family', '2021-08-06', '2010-01-01', '2010-12-31', detail => 'spouse');
SELECT pg_temp.say(37, 320, 363, 'owner_past', '2021-08-07', '2012-01-01', '2012-12-31');
SELECT pg_temp.say(38, 320, 364, 'family', '2021-08-06', detail => 'parent');
SELECT pg_temp.say(39, 320, 364, 'owner_past', '2021-08-07', '2005-01-01', '2005-12-31');
SELECT pg_temp.fold(320);
SELECT pg_temp.is('a family that sold it ends with the sale; a spouse''s years do not end when the other got it; a parent''s of unknown start do', pg_temp.rows(320),
  '362 owner auction_sale 2021-08-10..now; 361 owner auction_sale ?..2021-08-10; 361 family stated ?..? [1990-01-01~1990-12-31 to 2021-08-10~2021-08-10]; 363 family stated ?..? [2010-01-01~2010-12-31]; '
  || '364 family stated ?..? [- to 2005-01-01~2005-12-31]; 363 owner stated ?..? [2012-01-01~2012-12-31 to ~2021-08-07]; 364 owner stated ?..? [2005-01-01~2005-12-31 to ~2021-08-07]');
SELECT pg_temp.listed(16, 320, '1999-01-01', '1999-12-31');
SELECT pg_temp.fold(320);
SELECT pg_temp.ok('... and when the listing says since when the seller has had it, the family ends then', pg_temp.rows(320) LIKE '%361 family stated ?..? [1990-01-01~1990-12-31 to 1999-01-01~1999-12-31]%');

-- two others sold it in the middle of the stated days
SELECT pg_temp.lot(314, 314, 'w314', 'sold', '2015-08-10 20:00+00', 343, 344);
SELECT pg_temp.say(40, 314, 345, 'owner_past', '2021-08-06', '2008-01-01', '2008-12-31', '2019-01-01', '2019-12-31');
SELECT pg_temp.say(41, 314, 346, 'owner_past', '2021-08-06', '2015-01-01', '2015-12-31', '2019-01-01', '2019-12-31');  -- can have come after it
SELECT pg_temp.fold(314);
SELECT pg_temp.ok('a sale between two others inside the stated days marks the row and flags the car, not one it can have come after',
  (SELECT array_agg(chain_flag IS NOT DISTINCT FROM 'sold_within' AND chain_peer_lot_id = pg_temp.u(3, 314) ORDER BY owner_identity_id) = ARRAY[true, false] FROM public.vehicle_ownerships WHERE vehicle_id = pg_temp.u(1, 314) AND basis = 'stated')
  AND pg_temp.flags(314) = 'sold_within_stated');

-- a claim that contradicts itself across comments keeps to the one that says most
SELECT pg_temp.lot(315, 315, 'w315', 'sold', '2021-08-10 20:00+00', 347, 348);
SELECT pg_temp.say(50, 315, 349, 'owner_past', '2015-01-10', NULL, NULL, '2012-01-01', '2012-12-31');
SELECT pg_temp.say(51, 315, 349, 'owner_past', '2021-08-06', '2014-01-01', '2014-12-31', '2016-01-01', '2016-12-31');
SELECT pg_temp.say(52, 315, 326, 'shop', '2015-01-10'); SELECT pg_temp.say(53, 315, 326, 'shop', '2021-08-06', '2018-01-01', '2018-12-31');   -- we serviced it, and years later: we had it from 2018
SELECT pg_temp.say(54, 315, 327, 'owner_past', '2015-01-10'); SELECT pg_temp.say(55, 315, 327, 'owner_current', '2021-08-06', '2019-01-01', '2019-12-31', NULL, NULL, 366);   -- had it once, has it again
SELECT pg_temp.fold(315);
SELECT pg_temp.is('and never ends before it began, nor by a day they spoke of another time', substring(pg_temp.rows(315) FROM '327 owner.*'),
  '327 owner stated ?..? [2019-01-01~2019-12-31 to 2021-08-06~]; 349 owner stated ?..? [2014-01-01~2014-12-31 to 2016-01-01~2016-12-31]; 326 shop stated ?..? [2018-01-01~2018-12-31 to ~2021-08-06]');

-- 3. It changes with its words, and only then ---------------------------------------------------------------------------------------------------------
SELECT pg_temp.ok('the same inputs write nothing', (SELECT (r ->> 'would_insert')::int = 0 AND (r ->> 'would_supersede')::int = 0 FROM pg_temp.fold(301, 302, 303, 304, 305, 306, 307, 310, 311, 312, 314, 315) r));
UPDATE public.vehicle_observations SET is_superseded = true WHERE id IN (pg_temp.u(5, 11), pg_temp.u(5, 3));
SELECT pg_temp.fold(303, 310);
SELECT pg_temp.ok('a claim taken back takes its row and its start with it, and both stay on file', pg_temp.rows(303) !~ '\[' AND pg_temp.rows(310) !~ '323 owner'
  AND (SELECT count(*) = 1 AND bool_and(superseded_reason = 'no_longer_derived') FROM public.vehicle_ownerships WHERE vehicle_id = pg_temp.u(1, 310) AND superseded_at IS NOT NULL)
  AND (SELECT count(*) = 1 AND bool_and(superseded_reason = 'inputs_changed' AND superseded_by IS NOT NULL) FROM public.vehicle_ownerships WHERE vehicle_id = pg_temp.u(1, 303) AND superseded_at IS NOT NULL));

-- 4. Private, and never counted as a record -----------------------------------------------------------------------------------------------------------
INSERT INTO public.vehicle_ownerships (vehicle_id, owner_profile_id, role) VALUES (pg_temp.u(1, 310), pg_temp.u(4, 1), 'owner');
SELECT pg_temp.ok('the car page: three records as before, the three who say so beside them', (SELECT e -> 'owners' = '{"n": 3, "stated_n": 3, "current_n": 2, "verified_n": 0}' FROM public.vehicle_graph_edges(pg_temp.u(1, 310)) e));
SET ROLE anon;
SELECT pg_temp.ok('a visitor reads the account''s row and no stated one', (SELECT count(*) = 1 AND bool_and(basis IS NULL) FROM public.vehicle_ownerships WHERE vehicle_id = pg_temp.u(1, 310)));
RESET ROLE;
SELECT pg_temp.ok('service_role only: the plan, the list, the view', (SELECT count(*) = 2 AND bool_and(has_function_privilege('service_role', p.oid, 'EXECUTE') AND NOT has_function_privilege('anon', p.oid, 'EXECUTE') AND NOT has_function_privilege('authenticated', p.oid, 'EXECUTE'))
  FROM pg_proc p WHERE p.proname IN ('ownership_fold_plan_with_words', 'past_owners_to_ask')) AND NOT has_table_privilege('anon', 'public.v_vehicle_owner_periods', 'SELECT') AND NOT has_table_privilege('authenticated', 'public.v_vehicle_owner_periods', 'SELECT'));
SELECT pg_temp.fails('a stated period cannot be the current one', format('UPDATE public.vehicle_ownerships SET is_current = true WHERE vehicle_id = %L AND basis = ''stated''', pg_temp.u(1, 312)));
SELECT pg_temp.fails('nor carry a sale day', format('UPDATE public.vehicle_ownerships SET start_at = now(), start_date = now(), start_unknown = false WHERE vehicle_id = %L AND basis = ''stated''', pg_temp.u(1, 312)));
SELECT pg_temp.fails('nor stand without its claim', format('UPDATE public.vehicle_ownerships SET stated_by_claim_id = NULL WHERE vehicle_id = %L AND basis = ''stated''', pg_temp.u(1, 312)));
SELECT pg_temp.fails('an account''s row has no stated days', format('UPDATE public.vehicle_ownerships SET start_earliest = ''2010-01-01'', start_latest = ''2010-12-31'', stated_by_claim_id = %L WHERE vehicle_id = %L AND basis IS NULL', pg_temp.u(5, 10), pg_temp.u(1, 310)));

-- 5. The ten-minute run and the walk ------------------------------------------------------------------------------------------------------------------
SELECT pg_temp.ok('the run begins with the first claim of the walk that files them', (SELECT updated_at = (SELECT pass_began FROM public.comment_walks) AND after_id IS NULL
  FROM public.listing_place_writer_cursors WHERE writer = 'fold_vehicle_ownership_periods/said'));
-- everything so far was filed an hour ago and the place is ten minutes ago; the walk stands past every car
UPDATE public.vehicle_observations SET ingested_at = now() - interval '1 hour';
UPDATE public.listing_place_writer_cursors SET updated_at = now() - interval '10 minutes' WHERE writer = 'fold_vehicle_ownership_periods/said';
INSERT INTO public.listing_place_writer_cursors (writer, pass, after_id) VALUES ('fold_vehicle_ownership_periods', 1, pg_temp.u(1, 990)) ON CONFLICT (writer) DO UPDATE SET pass = 1, after_id = excluded.after_id;
-- 316 has a lot that did not sell, 317 no lot at all, both spoken of two minutes ago; 318 is being spoken of now
SELECT pg_temp.lot(316, 316, 'w316', 'reserve_not_met', '2019-08-10 20:00+00', 350, NULL);
SELECT pg_temp.say(60, 316, 351, 'owner_past', '2019-08-06', '1990-01-01', '1990-12-31'); SELECT pg_temp.say(61, 317, 352, 'owner_past', '2019-08-06', '1990-01-01', '1990-12-31');
SELECT pg_temp.say(62, 318, 353, 'owner_past', '2019-08-06', '1990-01-01', '1990-12-31'); UPDATE public.vehicle_observations SET ingested_at = now() WHERE id = pg_temp.u(5, 62);
SELECT public.fold_vehicle_ownership_periods_tick(0, 1) AS t1 \gset
SELECT pg_temp.ok('a car somebody just spoke of comes at once, with a lot that did not sell or with none; one of this minute waits', (:'t1'::jsonb ->> 'said')::int = 2
  AND pg_temp.rows(316) ~ '351 owner stated' AND pg_temp.rows(317) ~ '352 owner stated' AND pg_temp.rows(318) IS NULL);
-- it is a minute old now, and three hundred and four more were filed in the same instant
SELECT count(pg_temp.say(n, 319, 353, 'owner_past', '2019-08-06')) FROM generate_series(1001, 1304) n;
UPDATE public.vehicle_observations SET ingested_at = '2026-01-01' WHERE vehicle_id IN (pg_temp.u(1, 318), pg_temp.u(1, 319));
UPDATE public.listing_place_writer_cursors SET updated_at = '2025-12-31', after_id = pg_temp.u(5, 999) WHERE writer = 'fold_vehicle_ownership_periods/said';
UPDATE public.vehicle_observations SET ingested_at = '2025-12-01' WHERE vehicle_id NOT IN (pg_temp.u(1, 318), pg_temp.u(1, 319));
CREATE TEMP TABLE _runs (n int, said int, taken int);
SELECT public.fold_vehicle_ownership_periods_tick(0, 1) ->> 'said' AS s \gset
INSERT INTO _runs SELECT 1, :s, last_seen FROM public.listing_place_writer_cursors WHERE writer = 'fold_vehicle_ownership_periods/said';
SELECT public.fold_vehicle_ownership_periods_tick(0, 1) ->> 'said' AS s \gset
INSERT INTO _runs SELECT 2, :s, last_seen FROM public.listing_place_writer_cursors WHERE writer = 'fold_vehicle_ownership_periods/said';
SELECT public.fold_vehicle_ownership_periods_tick(0, 1) ->> 'said' AS s \gset
INSERT INTO _runs SELECT 3, :s, last_seen FROM public.listing_place_writer_cursors WHERE writer = 'fold_vehicle_ownership_periods/said';
SELECT pg_temp.is('three hundred claims at a time, none twice and none passed over, though one instant has more', (SELECT string_agg(said || ' ' || taken, ', ' ORDER BY n) FROM _runs), '2 300, 1 5, 0 0');
SELECT pg_temp.ok('and with all of them taken, the place moves on to a minute ago, found or not', (SELECT updated_at BETWEEN now() - interval '70 seconds' AND now() - interval '59 seconds' AND after_id IS NULL
  FROM public.listing_place_writer_cursors WHERE writer = 'fold_vehicle_ownership_periods/said'));
SELECT pg_temp.ok('and both cars have their rows', pg_temp.rows(318) ~ '353 owner stated' AND pg_temp.rows(319) ~ '353 owner stated');
-- One claim goes to a car nobody sold or spoke of, as when two are found to be one, and one is taken back: neither leaves the ten-minute run anything new
-- to see. What a visitor counts and who is asked follow the claim at once, the rows when the walk comes by.
UPDATE public.vehicle_observations SET vehicle_id = pg_temp.u(1, 321) WHERE id = pg_temp.u(5, 61);
UPDATE public.vehicle_observations SET is_superseded = true WHERE id = pg_temp.u(5, 60);
SELECT public.fold_vehicle_ownership_periods_tick(0, 1);
SELECT pg_temp.ok('until the walk comes by both rows stand, count for nobody and ask nobody', pg_temp.rows(317) ~ '352 owner stated' AND pg_temp.rows(316) ~ '351 owner stated'
  AND (SELECT count(*) = 2 AND bool_and(public.vehicle_graph_edges(v) -> 'owners' ->> 'stated_n' = '0') FROM unnest(ARRAY[pg_temp.u(1, 316), pg_temp.u(1, 317)]) v)
  AND public.vehicle_graph_edges(pg_temp.u(1, 318)) -> 'owners' ->> 'stated_n' = '1'
  AND (SELECT array_agg(DISTINCT handle ORDER BY handle) = ARRAY['words_353'] FROM public.past_owners_to_ask(NULL, 1000) WHERE handle IN ('words_351', 'words_352', 'words_353')));
CREATE TEMP TABLE _to_walk AS SELECT count(*) AS n FROM (SELECT vehicle_id FROM public.auction_events WHERE outcome = 'sold'
  UNION SELECT vehicle_id FROM public.vehicle_ownerships WHERE basis IS NOT NULL AND superseded_at IS NULL) z;
UPDATE public.listing_place_writer_cursors SET after_id = NULL, pass = 0 WHERE writer = 'fold_vehicle_ownership_periods';
SELECT public.fold_vehicle_ownership_periods_tick(60000, 7) AS t2 \gset
SELECT pg_temp.ok('the walk comes to every car a sale or a period names, and may meet the one that gets a period on the way', (:'t2'::jsonb ->> 'pass')::int = 1
  AND (SELECT (:'t2'::jsonb ->> 'walked')::int BETWEEN n AND n + 1 FROM _to_walk));
SELECT pg_temp.ok('a car whose claim went to another lets go of its row, and the other has it from the same step', pg_temp.rows(317) IS NULL AND pg_temp.rows(321) ~ '352 owner stated'
  AND (SELECT count(*) = 1 AND bool_and(superseded_reason = 'no_longer_derived') FROM public.vehicle_ownerships WHERE vehicle_id = pg_temp.u(1, 317))
  AND (SELECT max(superseded_at) FROM public.vehicle_ownerships WHERE vehicle_id = pg_temp.u(1, 317)) = (SELECT min(fold_run_at) FROM public.vehicle_ownerships WHERE vehicle_id = pg_temp.u(1, 321)));
SELECT pg_temp.ok('so does one with no sale whose only claim is taken back', pg_temp.rows(316) IS NULL);
SELECT public.fold_vehicle_ownership_periods_tick(0, 7) ->> 'walked' AS one_page \gset
UPDATE public.listing_place_writer_cursors SET after_id = NULL WHERE writer = 'fold_vehicle_ownership_periods';
SELECT public.fold_vehicle_ownership_periods_tick(60000, 7) AS t3 \gset
SELECT pg_temp.ok('the second walk takes one page when there is no time, goes on while a third of the time lasts, and finds nothing to write', :one_page = 7
  AND (:'t3'::jsonb ->> 'pass')::int = 2 AND (:'t3'::jsonb ->> 'walked')::int > 7 AND (:'t3'::jsonb ->> 'rows')::int = 0);
SELECT pg_temp.ok('from then on it is one page a run, however much time there is', (public.fold_vehicle_ownership_periods_tick(60000, 7) ->> 'walked')::int = 7);
SELECT after_id AS place FROM public.listing_place_writer_cursors WHERE writer = 'fold_vehicle_ownership_periods' \gset
-- a lot that ends now, on a car that takes its time
BEGIN;
SELECT pg_temp.lot(329, 329, 'w329', 'sold', (now() - interval '1 hour')::text, 369, 370);
CREATE FUNCTION pg_temp.slow() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN PERFORM pg_sleep(0.05); RETURN NULL; END $$;
CREATE TRIGGER t_slow AFTER INSERT ON public.vehicle_ownerships FOR EACH STATEMENT EXECUTE FUNCTION pg_temp.slow();
SELECT public.fold_vehicle_ownership_periods_tick(40, 7) AS t4 \gset
SELECT pg_temp.ok('and none when what comes first has used up the time: that is kept, and the walk stays where it was', (:'t4'::jsonb ->> 'ended')::int = 1 AND (:'t4'::jsonb ->> 'rows')::int > 0
  AND (:'t4'::jsonb ->> 'walked')::int = 0 AND (SELECT after_id = :'place'::uuid FROM public.listing_place_writer_cursors WHERE writer = 'fold_vehicle_ownership_periods'));
ROLLBACK;

-- 6. Who to ask ---------------------------------------------------------------------------------------------------------------------------------------
INSERT INTO public.mv_model_family_names VALUES ('ford', 'mustang', pg_temp.u(6, 1), 'Mustang'), ('ford', 'bronco', pg_temp.u(6, 2), 'Bronco');
SELECT pg_temp.lot(308, 308, 'w308', 'sold', '2021-08-10 20:00+00', 354, 355); SELECT pg_temp.say(70, 308, 356, 'owner_past', '2021-08-06', '2001-01-01', '2001-12-31', '2003-01-01', '2003-12-31');
SELECT pg_temp.lot(313, 313, 'w313', 'sold', '2021-08-10 20:00+00', 354, 355); SELECT pg_temp.say(71, 313, 357, 'owner_past', '2021-08-06', '1971-01-01', '1971-12-31', '2003-01-01', '2003-12-31');
SELECT pg_temp.fold(308, 313);
INSERT INTO public.t_own VALUES (pg_temp.u(4, 1), pg_temp.u(1, 301));
-- seventeen years, nobody knows which; from the end of 2014 on others had it
SELECT pg_temp.lot(309, 309, 'w309', 'sold', '2016-05-10 20:00+00', 359, 360); SELECT pg_temp.listed(9, 309, '2014-01-01', '2014-12-31'); SELECT pg_temp.say(72, 309, 358, 'owner_past', '2021-08-06', len => 6205);
SELECT pg_temp.fold(309);
SELECT pg_temp.is('first the families of their own cars, then the most years nobody else covers; a length without years counts for what must be left of it',
  (SELECT string_agg(replace(a.handle, 'words_', '') || ' ' || a.sure_days || ' ' || a.open_days, ', ' ORDER BY a.ord) FROM (SELECT p.*, row_number() OVER () AS ord FROM public.past_owners_to_ask(pg_temp.u(4, 1), 6) p) a),
  '358 6205 3795, 356 366 366, 322 12420 12420, 340 7306 5844, 330 3874 3874, 331 3043 3043');
SELECT pg_temp.ok('without a person the years alone decide', (SELECT handle = 'words_322' FROM public.past_owners_to_ask(NULL, 1)));
SELECT pg_temp.ok('no car that is not public, and none two others sold inside its days', NOT EXISTS (SELECT 1 FROM public.past_owners_to_ask(NULL, 1000) WHERE handle IN ('words_357', 'words_345')) AND EXISTS (SELECT 1 FROM public.past_owners_to_ask(NULL, 1000) WHERE handle = 'words_346'));

-- 7. The undo -----------------------------------------------------------------------------------------------------------------------------------------
SELECT count(*) AS rows_before, count(*) FILTER (WHERE basis = 'stated' AND superseded_at IS NULL) AS stated_live FROM public.vehicle_ownerships \gset
\ir ../rollbacks/20261231103500_owner_periods_in_their_words_down.sql
SELECT pg_temp.ok('the undo gives back every body, the view and the notes word for word', pg_temp.bodies() = :'bodies_before');
SELECT pg_temp.ok('and the agenda''s two notes', (SELECT md5(string_agg(x::text, '|' ORDER BY x.substrate)) FROM public.stack_substrates x) = :'agenda_before');
SELECT pg_temp.ok('no row deleted, no stated one live', (SELECT count(*) = :rows_before AND count(*) FILTER (WHERE basis = 'stated' AND superseded_at IS NULL) = 0 FROM public.vehicle_ownerships) AND :stated_live > 5
  AND NOT EXISTS (SELECT 1 FROM public.ownership_fold_flags WHERE resolved_at IS NULL AND (reason LIKE 'stated%' OR reason LIKE 'sold_within%')));
SELECT pg_temp.fold(302, 304, 310);
SELECT pg_temp.ok('and the fold reads the sales alone again', pg_temp.rows(302) !~ '\[' AND pg_temp.rows(310) !~ 'stated');
\ir ../rollbacks/20261231103500_owner_periods_in_their_words_down.sql
\ir ../migrations/20261231103500_owner_periods_in_their_words.sql
SELECT pg_temp.fold(302, 310);
SELECT pg_temp.ok('and the migration applies again after it', pg_temp.bodies() = :'bodies_once' AND pg_temp.rows(302) ~ '\[2015' AND pg_temp.rows(310) ~ '322 owner stated');
SELECT pg_temp.ok('the agenda says how near these claims come to its two needs, and declares neither',
  (SELECT bool_and(declared_table IS NULL AND nearest_checked_on = '2026-12-31') AND count(DISTINCT nearest_lacks) = 2 FROM public.stack_substrates));
SELECT pg_temp.ok('the counter for the listing rules is open again after the undo', (SELECT closed_at IS NULL FROM public.done_checks WHERE key = 'listing-rules-read-new-lots'));
-- three lots that just ended, one of them read by a December rule; what was read for how long the seller had the car does not count
SELECT pg_temp.lot(380 + n, 323, 'w-new-' || n, 'sold', to_char(now() - interval '1 day', 'YYYY-MM-DD HH24:MIOF'), 304, 305) FROM generate_series(1, 3) n;
SELECT pg_temp.listed(80, 382, '2015-01-01', '2015-12-31');
INSERT INTO public.listing_observations (auction_event_id, vehicle_id, type_key, value_text, evidence_kind, source_field, confidence, extractor)
  VALUES (pg_temp.u(3, 381), pg_temp.u(1, 323), 'seller.held', 'y0_1', 'text_span', 'body', 0.9, 'txt-v1');
SELECT count_sql AS new_lots_sql FROM public.done_checks WHERE key = 'listing-rules-read-new-lots' \gset
SELECT left_n, of_n FROM (:new_lots_sql) z \gset
SELECT pg_temp.ok('it counts the lots none of those rules has read', :left_n = 2 AND :of_n = 3);
SELECT pg_temp.ok('done: owner periods in their words', true);

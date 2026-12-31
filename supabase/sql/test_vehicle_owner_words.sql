-- Disposable PG17: 20261231141500_vehicle_owner_words gives a car's page what the people who had the car say, one line a person.
-- Every sentence and name below is made up. The two functions a page's words go through are stand-ins that mark what they were given.
-- Checked: who and when in words, as exactly as the bounds allow; the sentence that gives the date comes along; one line a person and
-- relation, the one that says most; the order; a claim taken back, a bystander and another property stay out; the words pass the contact
-- label; what a visitor may not read of the rows is not in the answer; who may call it; the file twice; the undo.
\set ON_ERROR_STOP on
SET timezone = 'UTC';
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
CREATE SCHEMA viewer_text;
CREATE TABLE public.observation_properties (id uuid PRIMARY KEY, property_key text UNIQUE, deprecated_at timestamptz);
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, is_public boolean NOT NULL);
CREATE TABLE public.external_identities (id uuid PRIMARY KEY, handle text);
CREATE TABLE public.auction_comments (id uuid PRIMARY KEY, comment_text text, author_username text);
CREATE TABLE public.vehicle_observations (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), property_id uuid, source_comment_id uuid, observer_id uuid, observed_at timestamptz,
  source_url text, content_text text, structured_data jsonb, is_superseded boolean NOT NULL DEFAULT false);
CREATE FUNCTION viewer_text.observation_text(p uuid) RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS 'SELECT content_text FROM public.vehicle_observations WHERE id = p';
CREATE FUNCTION viewer_text.public_words(w text, r text, i uuid) RETURNS text LANGUAGE sql STABLE SET search_path TO '' AS
  $f$SELECT CASE WHEN r = 'auction_comments' AND i IS NOT NULL THEN regexp_replace(w, '\d{3}-\d{4}', '[contact through Nuke]', 'g') ELSE 'wrong row' END$f$;
CREATE FUNCTION pg_temp.u(k int, n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $f$SELECT (lpad(k::text, 8, '0') || '-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid$f$;
CREATE FUNCTION pg_temp.is(what text, got text, want text) RETURNS void LANGUAGE plpgsql AS $f$
BEGIN IF got IS DISTINCT FROM want THEN RAISE EXCEPTION E'%\n  got  %\n  want %', what, got, want; END IF; END $f$;
INSERT INTO public.observation_properties VALUES (pg_temp.u(9, 1), 'ownership_relation', NULL), (pg_temp.u(9, 2), 'engine_size', NULL);
INSERT INTO public.vehicles VALUES (pg_temp.u(1, 1), true), (pg_temp.u(1, 2), false), (pg_temp.u(1, 3), true);
INSERT INTO public.external_identities SELECT pg_temp.u(3, n), 'person' || n FROM generate_series(1, 30) n;
-- one statement: number, car, speaker, relation, detail, said on, the four bounds, sentence, the rest of the comment, more keys, property, taken back
CREATE FUNCTION pg_temp.say(n int, car int, who int, rel text, det text, said date, s1 text, s2 text, e1 text, e2 text, sentence text, rest text DEFAULT '', extra jsonb DEFAULT '{}',
  prop int DEFAULT 1, gone boolean DEFAULT false) RETURNS void LANGUAGE sql AS $f$
  INSERT INTO public.auction_comments VALUES (pg_temp.u(4, n), sentence || rest, 'writer' || who);
  INSERT INTO public.vehicle_observations (id, vehicle_id, property_id, source_comment_id, observer_id, observed_at, source_url, content_text, structured_data, is_superseded)
  VALUES (pg_temp.u(5, n), pg_temp.u(1, car), pg_temp.u(9, prop), pg_temp.u(4, n), pg_temp.u(3, who), said + time '18:00', 'https://example.org/lot/' || n, sentence,
    jsonb_strip_nulls(jsonb_build_object('ownership_relation', rel, 'relation_detail', det, 'window_start_earliest', s1, 'window_start_latest', s2, 'window_end_earliest', e1, 'window_end_latest', e2)) || extra, gone);
$f$;
ALTER TABLE public.vehicle_observations ENABLE ROW LEVEL SECURITY;
CREATE POLICY read_public ON public.vehicle_observations FOR SELECT TO anon, authenticated USING (EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = vehicle_id AND v.is_public));
GRANT USAGE ON SCHEMA public, viewer_text TO anon, authenticated, service_role;
GRANT SELECT ON public.observation_properties, public.vehicles, public.external_identities, public.auction_comments TO anon, authenticated, service_role;
-- as live: a visitor has every column it needs but the sentence, which comes from viewer_text.observation_text
GRANT SELECT (id, vehicle_id, property_id, source_comment_id, observer_id, observed_at, source_url, structured_data, is_superseded) ON public.vehicle_observations TO anon, authenticated;
GRANT SELECT ON public.vehicle_observations TO service_role;

SELECT pg_temp.say(1, 1, 1, 'owner_past', NULL, '2026-12-21', '2015-01-01', '2015-12-31', '2024-01-01', '2024-12-31', 'I owned it from 2015 to 2024.');
SELECT pg_temp.say(2, 1, 2, 'owner_past', 'original_owner', '2026-12-20', '1998-03-01', '1998-03-31', NULL, NULL, 'I took delivery in March of 1998.');
SELECT pg_temp.say(3, 1, 3, 'owner_past', NULL, '2026-12-19', NULL, NULL, '2005-01-01', '2005-12-31', 'Sold it in 2005.', ' Call 555-0100.');
SELECT pg_temp.say(4, 1, 4, 'owner_past', NULL, '2026-12-18', '2007-06-01', '2009-05-31', '2011-01-01', '2011-01-31', 'Mine for a while.', ' Bought it eighteen years ago, sold in January 2011.',
  '{"window_quote": "Bought it eighteen years ago, sold in January 2011"}');
SELECT pg_temp.say(5, 1, 5, 'owner_past', NULL, '2026-12-17', '1990-01-01', '2020-12-31', NULL, NULL, 'I used to own this one.');
SELECT pg_temp.say(6, 1, 6, 'family', 'parent', '2026-12-16', '2001-01-01', '2001-12-31', NULL, NULL, 'My mother bought it new in 2001.');
SELECT pg_temp.say(7, 1, 7, 'family', 'heir', '2026-12-15', NULL, NULL, NULL, NULL, 'It came to us with the estate.');
SELECT pg_temp.say(8, 1, 8, 'owner_current', 'seller', '2019-05-02', '2016-01-01', '2016-12-31', NULL, NULL, 'I have had it since 2016.');
SELECT pg_temp.say(9, 1, 9, 'owner_current', NULL, '2026-05-02', '2018-01-01', '2023-12-31', NULL, NULL, 'Mine for a good few years now.', '', '{"window_length_days_min": 900}');
SELECT pg_temp.say(10, 1, 10, 'shop', 'painter', '2026-05-03', NULL, NULL, NULL, NULL, 'We painted it.');
SELECT pg_temp.say(11, 1, 11, 'dealer', NULL, '2026-05-04', '2018-04-02', '2018-04-02', '2018-04-20', '2018-04-20', 'We had it in stock that April.');
SELECT pg_temp.say(19, 1, 12, 'shop', 'inspector', '2026-05-01', NULL, NULL, NULL, NULL, 'I inspected this car for a friend.');
SELECT pg_temp.say(20, 1, 13, 'shop', NULL, '2026-04-30', NULL, NULL, NULL, NULL, 'I worked on this truck!');
-- the same person twice: the statement with the years stands for both; as a seller they have a line of their own
SELECT pg_temp.say(12, 1, 1, 'owner_past', NULL, '2026-12-22', NULL, NULL, NULL, NULL, 'Good to see my old car.');
SELECT pg_temp.say(13, 1, 1, 'owner_current', 'seller', '2020-02-02', NULL, NULL, NULL, NULL, 'I bought it a while ago.');
-- none of these belongs on the page: taken back, a bystander, another property, a private car
SELECT pg_temp.say(14, 1, 14, 'owner_past', NULL, '2026-12-22', NULL, NULL, NULL, NULL, 'Taken back.', gone => true);
SELECT pg_temp.say(15, 1, 15, 'bystander', NULL, '2026-12-22', NULL, NULL, NULL, NULL, 'Saw it once.');
SELECT pg_temp.say(16, 1, 16, 'owner_past', NULL, '2026-12-22', NULL, NULL, NULL, NULL, 'Not this property.', prop => 2);
SELECT pg_temp.say(17, 2, 17, 'owner_past', NULL, '2026-12-22', NULL, NULL, NULL, NULL, 'A private car.');
-- a writer without a stored identity still has a name
SELECT pg_temp.say(18, 3, 99, 'owner_past', NULL, '2026-12-22', NULL, NULL, NULL, NULL, 'Mine once.');
SELECT pg_temp.say(100 + n, 3, n, 'owner_past', NULL, '2026-01-01', NULL, NULL, NULL, NULL, 'One of many.') FROM generate_series(1, 30) n;

\ir ../migrations/20261231141500_vehicle_owner_words.sql
\ir ../migrations/20261231141500_vehicle_owner_words.sql
\ir ../migrations/20261231224500_owner_words_say_what_they_did.sql
\ir ../migrations/20261231224500_owner_words_say_what_they_did.sql

SET ROLE anon;
SELECT pg_temp.is('who and when: past owners first, in each group the latest they can have had it first',
  (SELECT string_agg(concat_ws(' | ', x.who, x.years, x.author), E'\n' ORDER BY x.ord) FROM public.vehicle_owner_words(pg_temp.u(1, 1)) WITH ORDINALITY x (claim_id, who, years, words, author, said_at, url, comment_text, ord)),
  E'Past owner | 2015–2024 | person1\nPast owner | person5\nPast owner | about 2008–Jan 2011 | person4\nPast owner | until 2005 | person3\nFirst owner | from Mar 1998 | person2'
  || E'\nCommenter''s parent | from 2001 | person6\nCommenter''s family | person7\nOwner in 2026 | person9\nSeller in 2019 | since 2016 | person8\nSeller in 2020 | person1'
  || E'\nDealer that had it | Apr 2018 | person11\nPainted it | person10\nInspected it | person12\nWorked on it | person13');
SELECT pg_temp.is('the sentence, with the one that gives the date when that is another', (SELECT string_agg(words, E'\n' ORDER BY author) FROM public.vehicle_owner_words(pg_temp.u(1, 1))
  WHERE author IN ('person1', 'person4') AND who = 'Past owner'), E'I owned it from 2015 to 2024.\nMine for a while. … Bought it eighteen years ago, sold in January 2011');
SELECT pg_temp.is('the whole comment as the contact label has it, its day, its page and its key', (SELECT concat_ws(' | ', comment_text, said_at::date, url, claim_id) FROM public.vehicle_owner_words(pg_temp.u(1, 1))
  WHERE author = 'person3'), 'Sold it in 2005. Call [contact through Nuke]. | 2026-12-19 | https://example.org/lot/3 | ' || pg_temp.u(5, 3));
SELECT pg_temp.is('a private car says nothing to a visitor', (SELECT count(*)::text FROM public.vehicle_owner_words(pg_temp.u(1, 2))), '0');
SELECT pg_temp.is('a car nobody spoke of has no lines', (SELECT count(*)::text FROM public.vehicle_owner_words(pg_temp.u(1, 9))), '0');
SELECT pg_temp.is('twenty at most, and a writer without a stored identity has the name on the comment',
  (SELECT count(*) || ' ' || count(*) FILTER (WHERE author = 'writer99') FROM public.vehicle_owner_words(pg_temp.u(1, 3))), '20 1');
RESET ROLE;
SELECT pg_temp.is('who may call it, and that it reads as the caller', (SELECT string_agg(r || ' ' || has_function_privilege(r, 'public.vehicle_owner_words(uuid)', 'EXECUTE'), ', ' ORDER BY r)
  FROM unnest(ARRAY['anon', 'authenticated', 'service_role']) r) || ', as its owner ' || (SELECT prosecdef FROM pg_proc WHERE oid = 'public.vehicle_owner_words(uuid)'::regprocedure),
  'anon true, authenticated true, service_role true, as its owner false');
\ir ../rollbacks/20261231224500_owner_words_say_what_they_did_down.sql
SELECT pg_temp.is('the undo of the labels brings the one label back', (SELECT string_agg(DISTINCT who, ', ') FROM public.vehicle_owner_words(pg_temp.u(1, 1)) WHERE author IN ('person10', 'person12', 'person13')),
  'Shop that worked on it');
\ir ../rollbacks/20261231141500_vehicle_owner_words_down.sql
SELECT pg_temp.is('the undo takes it away', to_regprocedure('public.vehicle_owner_words(uuid)')::text, NULL);

-- Disposable PG17: 20261231081500_comment_ownership_reader reads who says under a listing that they had the car, and when.
-- Chains the key gate's test (live-shaped schema_proposals, observation_properties and the gate), adds the live columns
-- 20261007020000 reads, then applies that contract and this reader. Every sentence below is made up; nobody is quoted.
-- Checked: the key goes in through the gate, by citations, and October's proposal is superseded; the older claim miner
-- keeps its own rules; a second run changes nothing; made-up sentences give exactly the claims, windows and quotes listed,
-- and the ones about another car give none; every claim read is admitted by validate_ownership_claim, and one with a bound
-- moved past the day it was said is not; nobody but service_role runs it; the undo takes it away, closes the gate, and the
-- migration goes on again after it. 20261231093500 (the same reader with less work) goes on once the sentences are read: the
-- old bodies and the new ones say the same of them and of 108 more, and every check after that runs on the new ones.
\set ON_ERROR_STOP on
\ir test_schema_proposal_key_gate.sql

-- the live columns that 20261007020000 and the reader's test touch, on top of the tables that test left
CREATE TYPE public.transfer_status AS ENUM ('pending', 'in_progress', 'completed', 'cancelled', 'disputed', 'stalled');
CREATE TABLE public.external_identities (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), platform text NOT NULL, handle text NOT NULL, UNIQUE (platform, handle));
ALTER TABLE public.vehicles ADD COLUMN IF NOT EXISTS year integer, ADD COLUMN IF NOT EXISTS make text, ADD COLUMN IF NOT EXISTS model text,
  ADD COLUMN IF NOT EXISTS vin text, ADD COLUMN IF NOT EXISTS is_public boolean DEFAULT true;
CREATE TABLE public.auction_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles(id), source text, source_url text,
  outcome text, auction_end_date timestamptz, seller_external_identity_id uuid REFERENCES public.external_identities(id),
  winning_bidder_external_identity_id uuid REFERENCES public.external_identities(id), created_at timestamptz DEFAULT now());
ALTER TABLE public.auction_comments ADD COLUMN IF NOT EXISTS auction_event_id uuid REFERENCES public.auction_events(id),
  ADD COLUMN IF NOT EXISTS vehicle_id uuid REFERENCES public.vehicles(id), ADD COLUMN IF NOT EXISTS platform text DEFAULT 'bat',
  ADD COLUMN IF NOT EXISTS comment_type text, ADD COLUMN IF NOT EXISTS bid_amount numeric, ADD COLUMN IF NOT EXISTS is_seller boolean DEFAULT false,
  ADD COLUMN IF NOT EXISTS posted_at timestamptz, ADD COLUMN IF NOT EXISTS external_identity_id uuid REFERENCES public.external_identities(id);
CREATE TABLE public.ownership_transfers (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles(id),
  from_identity_id uuid REFERENCES public.external_identities(id), to_identity_id uuid REFERENCES public.external_identities(id),
  trigger_table text, trigger_id uuid, status public.transfer_status DEFAULT 'in_progress', sale_date timestamptz, created_at timestamptz DEFAULT now());
CREATE TABLE public.vehicle_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles(id), source_platform text,
  seller_external_identity_id uuid, sold_at timestamptz, ended_at timestamptz, created_at timestamptz DEFAULT now());
CREATE TABLE public.vehicle_observations (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles(id),
  observed_at timestamptz NOT NULL, ingested_at timestamptz DEFAULT now(), source_id uuid REFERENCES public.observation_sources(id), source_url text,
  source_identifier text, observer_id uuid REFERENCES public.external_identities(id), observer_raw jsonb, kind public.observation_kind NOT NULL,
  content_text text, content_hash text, structured_data jsonb NOT NULL DEFAULT '{}'::jsonb, confidence_score numeric(3,2), is_processed boolean DEFAULT false,
  processing_metadata jsonb, is_superseded boolean DEFAULT false, superseded_by uuid REFERENCES public.vehicle_observations(id), superseded_at timestamptz,
  extraction_method text, merged_from_vehicle_id uuid REFERENCES public.vehicles(id), rank text NOT NULL DEFAULT 'normal', property_id uuid REFERENCES public.observation_properties(id),
  subject_type text NOT NULL DEFAULT 'vehicle', subject_id uuid, source_comment_id uuid REFERENCES public.auction_comments(id),
  source_vehicle_event_id uuid, source_snapshot_id uuid);
CREATE INDEX idx_vehicle_observations_property ON public.vehicle_observations (vehicle_id, property_id) WHERE property_id IS NOT NULL AND is_superseded = false;
\ir ../migrations/20261007020000_ownership_claim_contract.sql

-- the older claim miner's two tables, as 20261024040000 made them
CREATE TABLE public.evidence_trust_registry (id bigserial PRIMARY KEY, source_slug text NOT NULL, author_role text NOT NULL, claim_kind text NOT NULL, base_trust numeric);
CREATE TABLE public.evidence_claim_patterns (id serial PRIMARY KEY, claim_kind text NOT NULL, field_hint text NOT NULL, pattern text NOT NULL,
  active boolean NOT NULL DEFAULT true, created_at timestamptz NOT NULL DEFAULT now(), UNIQUE (claim_kind, field_hint, pattern));
INSERT INTO public.evidence_trust_registry (source_slug, author_role, claim_kind, base_trust) VALUES ('bat', 'seller', 'ownership', 0.6), ('bat', 'commenter', 'ownership', 0.4);
INSERT INTO public.evidence_claim_patterns (claim_kind, field_hint, pattern) VALUES ('ownership', 'ownership_history', '\moriginal owner\M'), ('condition', 'condition_issue', '\mrust\M');
CREATE TEMP TABLE old_rules AS SELECT id, claim_kind, field_hint, pattern, active FROM public.evidence_claim_patterns;

-- 1. Refused while its rules could be run by the older miner; nothing of it stays.
INSERT INTO public.evidence_trust_registry (source_slug, author_role, claim_kind, base_trust) VALUES ('bat', 'seller', 'ownership_relation', 0.5);
\set ON_ERROR_STOP off
\ir ../migrations/20261231081500_comment_ownership_reader.sql
\set ON_ERROR_STOP on
DO $$ BEGIN
  PERFORM pg_temp.ok('refused while the trust registry names its kind', NOT EXISTS (SELECT 1 FROM public.observation_properties WHERE property_key = 'ownership_relation')
    AND to_regprocedure('public.stated_ownership_claims(text, date, boolean, integer)') IS NULL);
END $$;
DELETE FROM public.evidence_trust_registry WHERE claim_kind = 'ownership_relation';

-- 2. Refused while a cited comment does not hold its quote: the gate decides, and its refusal stops the file.
INSERT INTO public.auction_comments (id, comment_text) VALUES
  ('c607486f-787f-4a3c-8eeb-0f9386405186', 'before. I owned this car from 1982 to 2017 after.'),
  ('a2c745fd-6276-48a3-afbb-00a9d49f04bf', 'before. purchased by my dad in 2009 after.'),
  ('72a11d7a-1bc2-4f9b-8594-bf433cfe7dee', 'something else');
\set ON_ERROR_STOP off
\ir ../migrations/20261231081500_comment_ownership_reader.sql
\set ON_ERROR_STOP on
DO $$ BEGIN
  PERFORM pg_temp.ok('refused while a cited comment lacks its quote', NOT EXISTS (SELECT 1 FROM public.observation_properties WHERE property_key = 'ownership_relation')
    AND NOT EXISTS (SELECT 1 FROM public.schema_proposals WHERE proposed_by_agent_key = 'claude-comment-ownership-20261230'));
END $$;
UPDATE public.auction_comments SET comment_text = 'before. I bought it in Aug 2020 after.' WHERE id = '72a11d7a-1bc2-4f9b-8594-bf433cfe7dee';

-- 3. Applied, then applied again.
CREATE TEMP TABLE reviews_before AS SELECT count(*) AS n FROM public.schema_proposal_reviews;
\ir ../migrations/20261231081500_comment_ownership_reader.sql
CREATE TEMP TABLE first_run AS
  SELECT (SELECT md5(string_agg(to_jsonb(r)::text, '|' ORDER BY r.id)) FROM public.evidence_claim_patterns r) AS rules,
         (SELECT md5(string_agg(to_jsonb(p)::text, '|' ORDER BY p.id)) FROM public.schema_proposals p) AS proposals,
         (SELECT md5(string_agg(to_jsonb(p)::text, '|' ORDER BY p.id)) FROM public.observation_properties p) AS keys;
\ir ../migrations/20261231081500_comment_ownership_reader.sql
DO $$ BEGIN
  PERFORM pg_temp.ok('the key is core, an enum on comments, one value a speaker', (
    SELECT p.namespace = 'core' AND p.ratified_at IS NOT NULL AND p.deprecated_at IS NULL AND p.data_type = 'enum' AND p.cardinality = 'multi'
           AND p.applies_to_kinds = ARRAY['comment']::public.observation_kind[] AND p.discriminator_key = 'speaker_identity_id'
      FROM public.observation_properties p WHERE p.property_key = 'ownership_relation'));
  PERFORM pg_temp.ok('ratified by the gate, not by a person', (
    SELECT p.status = 'approved' AND p.gate_measure ->> 'decision' = 'ratified' FROM public.schema_proposals p WHERE p.proposed_by_agent_key = 'claude-comment-ownership-20261230')
    AND (SELECT count(*) FROM public.schema_proposal_reviews) = (SELECT n FROM reviews_before));
  PERFORM pg_temp.ok('the proposal of October is superseded by it', (
    SELECT o.status = 'superseded' AND n.id = o.superseded_by AND n.supersedes_proposal_id = o.id
      FROM public.schema_proposals o, public.schema_proposals n
     WHERE o.proposed_by_agent_key = 'claude-opus-5-5-ownership-claims' AND n.proposed_by_agent_key = 'claude-comment-ownership-20261230'));
  PERFORM pg_temp.ok('nine rules, one row each, every piece filled in', (
    SELECT count(*) = 9 AND count(DISTINCT rule_key) = 9 AND bool_and(active) AND bool_and(pattern !~ '\{[a-z]+\}' AND coalesce(refuse_pattern, '') !~ '\{[a-z]+\}')
      FROM public.evidence_claim_patterns WHERE claim_kind = 'ownership_relation'));
  PERFORM pg_temp.ok('the older miner keeps its rules and gets none of these', NOT EXISTS (
    (SELECT * FROM old_rules) EXCEPT (SELECT id, claim_kind, field_hint, pattern, active FROM public.evidence_claim_patterns))
    AND NOT EXISTS (SELECT 1 FROM public.evidence_claim_patterns p JOIN public.evidence_trust_registry t USING (claim_kind) WHERE p.claim_kind = 'ownership_relation'));
  PERFORM pg_temp.ok('a second run changes nothing', (
    SELECT f.rules = (SELECT md5(string_agg(to_jsonb(r)::text, '|' ORDER BY r.id)) FROM public.evidence_claim_patterns r)
       AND f.proposals = (SELECT md5(string_agg(to_jsonb(p)::text, '|' ORDER BY p.id)) FROM public.schema_proposals p)
       AND f.keys = (SELECT md5(string_agg(to_jsonb(p)::text, '|' ORDER BY p.id)) FROM public.observation_properties p) FROM first_run f));
END $$;

-- 4. What a rule row must carry.
SELECT pg_temp.refused('a rule without a name', $q$INSERT INTO public.evidence_claim_patterns (claim_kind, field_hint, pattern, speaker, rank) VALUES ('ownership_relation', 'owner_past', 'x', 'seller', 1)$q$, 'evidence_claim_patterns_ownership_rule_check');
SELECT pg_temp.refused('a rule for a relation the contract does not know', $q$INSERT INTO public.evidence_claim_patterns (claim_kind, field_hint, pattern, rule_key, speaker, rank) VALUES ('ownership_relation', 'admirer', 'x', 'x', 'seller', 1)$q$, 'evidence_claim_patterns_ownership_rule_check');
SELECT pg_temp.refused('a rule without a speaker', $q$INSERT INTO public.evidence_claim_patterns (claim_kind, field_hint, pattern, rule_key, rank) VALUES ('ownership_relation', 'owner_past', 'x', 'x', 1)$q$, 'evidence_claim_patterns_ownership_rule_check');
SELECT pg_temp.refused('two active rules of one name', $q$INSERT INTO public.evidence_claim_patterns (claim_kind, field_hint, pattern, rule_key, speaker, rank) VALUES ('ownership_relation', 'owner_past', 'x', 'owned-this', 'not_seller', 3)$q$, 'evidence_claim_patterns_rule_key_active');

-- 5. Made-up sentences and exactly what each one says. said_on 2024-06-10 unless given; rel null: no claim.
CREATE TEMP TABLE phrase (n integer PRIMARY KEY, seller boolean, my integer, t text, rel text, detail text, rule text, says text, prec text, basis text, quote text,
  s text, e text, said_on date NOT NULL DEFAULT '2024-06-10');
INSERT INTO phrase (n, seller, my, t, rel, detail, rule, says, prec, basis, quote, s, e) VALUES
  -- anybody but the seller
  (1, false, 1972, 'Hi all. I owned this car from 1985 to 1990 and it never let me down.', 'owner_past', NULL, 'owned-this', 'span', 'year', 'source_explicit', 'I owned this car from 1985 to 1990', '1985-01-01..1985-12-31', '1990-01-01..1990-12-31'),
  (2, false, 1972, 'I am the previous owner of this car. Bought it in March 2011, sold it in the fall of 2019.', 'owner_past', NULL, 'past-owner-of-this', 'span', 'month', 'source_explicit', 'Bought it in March 2011, sold it in the fall of 2019', '2011-03-01..2011-03-31', '2019-08-01..2019-12-31'),
  (3, false, 1972, 'Previous owner here, happy to answer questions.', 'owner_past', NULL, 'previous-owner', NULL, 'none', 'none', NULL, '', ''),
  (4, false, 1972, 'I sold this car to the seller about ten years ago.', 'owner_past', NULL, 'sold-this', 'end', 'relative', 'relative_to_posted_at', 'I sold this car to the seller about ten years ago', '', '2012-06-13..2016-06-12'),
  (5, false, 1972, 'This was my car back in the early 90s!', 'owner_past', NULL, 'this-was-my-car', 'during', 'decade', 'source_explicit', 'This was my car back in the early 90s', '1971-01-01..1993-12-31', '1990-01-01..2024-06-10'),
  (6, false, 1972, 'My dad bought this car new and drove it until 1988.', 'family', 'parent', 'family-had-this', 'span', 'year', 'source_explicit', 'My dad bought this car new and drove it until 1988', '1971-07-01..1973-12-31', '1988-01-01..1988-12-31'),
  (7, false, 1972, 'I personally serviced this car in 2015.', 'shop', 'mechanic', 'worked-on-this', 'at', 'year', 'source_explicit', 'I personally serviced this car in 2015', '2015-01-01..2015-12-31', '2015-01-01..2015-12-31'),
  (8, false, 1972, 'I was the second owner of this car and sold it in 1997.', 'owner_past', NULL, 'past-owner-of-this', 'end', 'year', 'source_explicit', 'I was the second owner of this car and sold it in 1997', '', '1997-01-01..1997-12-31'),
  (9, false, 1972, 'I owned this car for 17 years.', 'owner_past', NULL, 'owned-this', 'length', 'duration', 'source_explicit', 'I owned this car for 17 years', '', ''),
  (10, false, 1972, 'I bought this car in June 1993. I owned this car for 17 years.', 'owner_past', NULL, 'owned-this', 'span', 'month', 'source_explicit', 'I bought this car in June 1993. I owned this car for 17 years', '1993-06-01..1993-06-30', '2008-05-28..2012-06-25'),
  (11, false, 1972, 'I owned this car in the late ‘70’s.', 'owner_past', NULL, 'owned-this', 'during', 'decade', 'source_explicit', 'I owned this car in the late ‘70’s', '1971-01-01..1979-12-31', '1976-01-01..2024-06-10'),
  (12, false, 1972, 'I once owned this very car. Sold it a couple of years ago.', 'owner_past', NULL, 'owned-this', 'end', 'relative', 'relative_to_posted_at', 'Sold it a couple of years ago', '', '2020-06-11..2023-06-11'),
  (13, false, 1972, 'I was the original owner of this car, sold it in ''84.', 'owner_past', 'original_owner', 'past-owner-of-this', 'span', 'year', 'source_explicit', 'I was the original owner of this car, sold it in ''84', '1971-07-01..1973-12-31', '1984-01-01..1984-12-31'),
  (14, false, 1972, 'This truck was in my family for 11 years before the seller bought it.', 'family', NULL, 'family-had-this', NULL, 'none', 'none', NULL, '', ''),
  -- not about having had this car
  (20, false, 1972, 'I owned one just like this from 1985 to 1990.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL),
  (21, false, 1972, 'I wish I owned this car.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL),
  (22, false, 1972, 'I owned this same model in 1990.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL),
  (23, false, 1972, 'I bought mine in 1990 and still have it.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL),
  (24, false, 1972, 'I sold this car for a customer in 2012.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL),
  (25, false, 1972, 'I never knew how good it was until I owned this.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL),
  (26, false, 1972, 'A friend of my dad bought this car in 1980.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL),
  (27, false, 1972, 'Beautiful. Good luck with the sale.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL),
  -- the seller
  (40, true, 1972, 'Thanks for asking. I bought it from a friend in Aug. 2020 and have put 900 miles on it.', 'owner_current', 'seller', 'seller-states-a-date', 'start', 'month', 'source_explicit', 'I bought it from a friend in Aug. 2020', '2020-08-01..2020-08-31', ''),
  (41, true, 1972, 'I have owned this car for about ten years.', 'owner_current', 'seller', 'seller-states-a-date', 'start', 'duration', 'duration_to_posted_at', 'I have owned this car for about ten years', '2012-06-13..2016-06-12', ''),
  (42, true, 2015, 'I''ve owned it since new.', 'owner_current', 'seller', 'seller-states-a-date', 'new', 'year', 'source_explicit', 'I''ve owned it since new', '2014-07-01..2016-12-31', ''),
  (43, true, 1972, 'I purchased the car 2 1/2 years ago.', 'owner_current', 'seller', 'seller-states-a-date', 'start', 'relative', 'relative_to_posted_at', 'I purchased the car 2 1/2 years ago', '2020-12-10..2022-12-10', ''),
  (44, true, 1972, 'We acquired it last year.', 'owner_current', 'seller', 'seller-states-a-date', 'start', 'relative', 'relative_to_posted_at', 'We acquired it last year', '2023-01-01..2023-12-31', ''),
  (45, true, 1972, E'I\u00A0bought  it\nin May 2003.', 'owner_current', 'seller', 'seller-states-a-date', 'start', 'month', 'source_explicit', E'I\u00A0bought  it\nin May 2003', '2003-05-01..2003-05-31', ''),
  (46, true, 1972, 'I bought it on 7/2/21 from the estate.', 'owner_current', 'seller', 'seller-states-a-date', 'start', 'day', 'source_explicit', 'I bought it on 7/2/21', '2021-07-02..2021-07-02', ''),
  (47, true, 1972, 'I got it in June of last year.', 'owner_current', 'seller', 'seller-states-a-date', 'start', 'month', 'relative_to_posted_at', 'I got it in June of last year', '2023-06-01..2023-06-30', ''),
  (48, true, 1972, 'I have had it over a decade.', 'owner_current', 'seller', 'seller-states-a-date', 'start', 'duration', 'duration_to_posted_at', 'I have had it over a decade', '2004-06-15..2014-12-12', ''),
  (49, true, 1972, 'I picked it up last week.', 'owner_current', 'seller', 'seller-states-a-date', 'start', 'relative', 'relative_to_posted_at', 'I picked it up last week', '2024-05-27..2024-06-10', ''),
  (50, true, 1972, 'My mother bought it new. It has been in our family since 1972.', 'family', 'parent', 'sellers-family-had-it', 'start', 'year', 'source_explicit', 'in our family since 1972', '1972-01-01..1972-12-31', ''),
  -- a seller who says no date, a wish, another thing, a date before the car or after the day
  (60, true, 1972, 'I own it and it is for sale.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL),
  (61, true, 1972, 'If I had bought it in 2010 I would have kept it.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL),
  (62, true, 1972, 'I bought the wheels in 2019.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL),
  (63, true, 1972, 'I got the car running again two years ago.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL),
  (64, true, 1972, 'The seller of my other car bought it in 2010.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL),
  (65, true, 1972, 'I have owned it since 1960.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL),
  (66, true, 1972, 'I bought it in 2030.', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL);
CREATE TEMP TABLE reading AS
  SELECT p.n, r.* FROM phrase p CROSS JOIN LATERAL public.stated_ownership_claims(p.t, p.said_on, p.seller, p.my) r;
DO $$
DECLARE p phrase; r reading; k integer;
BEGIN
  FOR p IN SELECT * FROM phrase ORDER BY n LOOP
    SELECT count(*) INTO k FROM reading x WHERE x.n = p.n;
    IF p.rel IS NULL THEN PERFORM pg_temp.ok(format('%s no claim: %s', p.n, p.t), k = 0); CONTINUE; END IF;
    SELECT * INTO r FROM reading x WHERE x.n = p.n;
    PERFORM pg_temp.ok(format('%s one claim, as listed: %s (read: %s)', p.n, p.t, to_jsonb(r)), k = 1
      AND (r.relation, r.relation_detail, r.rule_key, r.says, r.window_precision, r.window_basis, r.window_quote) IS NOT DISTINCT FROM (p.rel, p.detail, p.rule, p.says, p.prec, p.basis, p.quote)
      AND concat_ws('..', r.start_earliest, r.start_latest) = p.s AND concat_ws('..', r.end_earliest, r.end_latest) = p.e);
    PERFORM pg_temp.ok(format('%s its words and its quote stand in the text', p.n), strpos(p.t, r.words) > 0 AND (r.window_quote IS NULL OR strpos(p.t, r.window_quote) > 0));
  END LOOP;
END $$;
-- 5b. The same answers with less work (20261231093500). Made-up sentences for each word test its patterns wait behind, read with the bodies of 20261231081500 first.
CREATE TEMP TABLE mixed AS SELECT row_number() OVER () AS n, a || ' ' || b AS t
  FROM unnest(ARRAY['I bought it', 'I''ve owned this car', 'I was the second owner,', 'My dad had it', 'Sold it', 'In March 1990 I bought it, but not', 'It has been in our family', 'After buying the car', 'Our shop painted it']) a,
       unnest(ARRAY['from a friend in the spring of ''98 or ''99.', 'since back in the 80s.', 'since new.', 'from sometime in 1979.', 'from 1979 to 1985.', 'for over 2 1/2 years until last summer.',
                    'brand new, and sold it in June of last year.', 'on 7/2/21.', 'for about ten years now, two owners later.', 'and traded it about twenty years ago.', 'until 2009.', 'in 2010.']) b;
CREATE TEMP TABLE before_it AS
  SELECT m.n, k.rel, (SELECT row(w.*)::text FROM public.stated_tenure(m.t, '2024-06-10', k.rel, 1972) w) AS says FROM mixed m CROSS JOIN unnest(ARRAY['owner_past', 'owner_current', 'family', 'shop']) k(rel);
CREATE TEMP TABLE bodies_before AS SELECT p.oid::regprocedure::text AS f, md5(p.prosrc) AS body FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace
   AND p.proname IN ('squeeze_blanks', 'exact_source_words', 'stated_length', 'stated_days', 'stated_tenure', 'may_state_ownership', 'stated_ownership_claims');
\ir ../migrations/20261231093500_comment_ownership_reader_fast.sql
\ir ../migrations/20261231093500_comment_ownership_reader_fast.sql
DO $$ BEGIN
  PERFORM pg_temp.ok('the made-up sentences say something of every relation: ' || (SELECT jsonb_object_agg(rel, k)::text FROM (SELECT rel, count(says) k FROM before_it GROUP BY rel) x),
    (SELECT count(*) = 4 FROM (SELECT rel FROM before_it WHERE says IS NOT NULL GROUP BY rel) x) AND (SELECT count(says) > 100 FROM before_it));
  PERFORM pg_temp.ok('five bodies changed, two did not', (SELECT count(*) = 5 FROM bodies_before b JOIN pg_proc p ON p.oid = b.f::regprocedure WHERE md5(p.prosrc) <> b.body));
  PERFORM pg_temp.ok('stated_tenure says the same of all of them', NOT EXISTS (
    SELECT 1 FROM before_it b JOIN mixed m USING (n) WHERE b.says IS DISTINCT FROM (SELECT row(w.*)::text FROM public.stated_tenure(m.t, '2024-06-10', b.rel, 1972) w)));
  PERFORM pg_temp.ok('the reader says the same of the listed sentences', NOT EXISTS (
    (SELECT * FROM reading) EXCEPT (SELECT p.n, r.* FROM phrase p CROSS JOIN LATERAL public.stated_ownership_claims(p.t, p.said_on, p.seller, p.my) r))
    AND (SELECT count(*) FROM reading) = (SELECT count(*) FROM phrase p CROSS JOIN LATERAL public.stated_ownership_claims(p.t, p.said_on, p.seller, p.my) r));
  PERFORM pg_temp.ok('stray blanks: the quote is the comment''s own stretch, the first that fits', public.exact_source_words(E'So I  bought\u00a0it. I bought it.', 'I bought it') = E'I  bought\u00a0it'
    AND public.exact_source_words('So I bought it. I bought it.', 'I bought it') = 'I bought it' AND public.exact_source_words('So I bought it.', 'I sold it') IS NULL);
  -- the words on a rule's row are words its pattern cannot match without: no text here fits the pattern and lacks them
  PERFORM pg_temp.ok('eight rules wait for a word, the ninth is tried on every text', (SELECT count(needs_any) = 8 AND count(*) = 9 FROM public.evidence_claim_patterns WHERE claim_kind = 'ownership_relation'));
  PERFORM pg_temp.ok('no rule waits for a word its pattern can match without', NOT EXISTS (
    SELECT 1 FROM (SELECT t FROM phrase UNION ALL SELECT t FROM mixed UNION ALL SELECT a || ' ' || b || ' this car.' FROM unnest(ARRAY['I', 'We', 'My brother-in-law', 'My stepson', 'Our shop']) a,
        unnest(ARRAY['previously owned', 'used to own', 'sold', 'worked on', 'repainted', 'wrenched on', 'inherited']) b) x
      JOIN public.evidence_claim_patterns r ON r.claim_kind = 'ownership_relation' AND public.squeeze_blanks(x.t) ~* r.pattern
     WHERE r.needs_any IS NOT NULL AND NOT lower(public.squeeze_blanks(x.t)) LIKE ANY (r.needs_any)));
  UPDATE public.evidence_claim_patterns SET needs_any = ARRAY['%a word that is not there%'] WHERE rule_key = 'sold-this';
  PERFORM pg_temp.ok('a rule whose word is missing is not tried', NOT EXISTS (SELECT 1 FROM public.stated_ownership_claims('I sold this car in 2012.', '2024-06-10', false, 1972)));
END $$;
\ir ../migrations/20261231093500_comment_ownership_reader_fast.sql
DO $$ BEGIN
  PERFORM pg_temp.ok('no text, no claim', NOT EXISTS (SELECT 1 FROM public.stated_ownership_claims(NULL, '2024-06-10', true, 1972)) AND NOT EXISTS (SELECT 1 FROM public.stated_ownership_claims('', '2024-06-10', false, NULL)));
  PERFORM pg_temp.ok('without a model year "since new" says no date', NOT EXISTS (SELECT 1 FROM public.stated_ownership_claims('I''ve owned it since new.', '2024-06-10', true, NULL)));
  PERFORM pg_temp.ok('a switched-off rule finds nothing', (SELECT count(*) = 1 FROM public.stated_ownership_claims('I sold this car in 2012.', '2024-06-10', false, 1972)));
  UPDATE public.evidence_claim_patterns SET active = false WHERE rule_key = 'sold-this';
  PERFORM pg_temp.ok('... once it is off', NOT EXISTS (SELECT 1 FROM public.stated_ownership_claims('I sold this car in 2012.', '2024-06-10', false, 1972)));
  UPDATE public.evidence_claim_patterns SET active = true WHERE rule_key = 'sold-this';
END $$;

-- 6. What the reader says is what the contract of October admits: each reading goes in as a claim on its own comment.
INSERT INTO public.vehicles (id, year, make, model) VALUES ('00000000-0000-0000-0000-0000000000a1', 1972, 'Datsun', '240Z');
INSERT INTO public.external_identities (id, platform, handle) VALUES ('00000000-0000-0000-0000-0000000000f1', 'bat', 'a_commenter'), ('00000000-0000-0000-0000-0000000000f2', 'bat', 'the_seller');
INSERT INTO public.auction_events (id, vehicle_id, source, outcome, seller_external_identity_id)
VALUES ('00000000-0000-0000-0000-0000000000e1', '00000000-0000-0000-0000-0000000000a1', 'bat', 'sold', '00000000-0000-0000-0000-0000000000f2');
INSERT INTO public.auction_comments (id, auction_event_id, vehicle_id, is_seller, posted_at, comment_text, external_identity_id)
  SELECT ('00000000-0000-0000-0001-' || lpad(p.n::text, 12, '0'))::uuid, '00000000-0000-0000-0000-0000000000e1', '00000000-0000-0000-0000-0000000000a1', p.seller,
         p.said_on + time '15:00' AT TIME ZONE 'UTC', p.t, CASE WHEN p.seller THEN '00000000-0000-0000-0000-0000000000f2' ELSE '00000000-0000-0000-0000-0000000000f1' END::uuid
    FROM phrase p;
CREATE FUNCTION pg_temp.claim_stmt(p_n integer, p_extra jsonb DEFAULT '{}') RETURNS text LANGUAGE sql AS $$
  SELECT format($f$INSERT INTO public.vehicle_observations (vehicle_id, observed_at, kind, content_text, structured_data, confidence_score, observer_id, source_comment_id, property_id, extraction_method)
    VALUES (%L, %L, 'comment', %L, %L::jsonb, 0.60, %L, %L, %L, 'contract_test')$f$, c.vehicle_id, c.posted_at, r.words,
    jsonb_strip_nulls(jsonb_build_object('analysis_kind', 'comment_atom', 'is_inferred', true, 'claim_type', 'ownership_claim', 'claim_contract', 'ownership_claim_v1',
      'statement_kind', 'assertion', 'subject_scope', 'vehicle', 'trust_tier', 'T3', 'detector', 'stated_ownership_claims:' || r.rule_key, 'ownership_relation', r.relation,
      'relation_detail', r.relation_detail, 'speaker_identity_id', c.external_identity_id, 'source_comment_id', c.id, 'source_lot_id', c.auction_event_id,
      'window_precision', r.window_precision, 'window_basis', r.window_basis, 'window_quote', r.window_quote, 'window_start_earliest', r.start_earliest, 'window_start_latest', r.start_latest,
      'window_end_earliest', r.end_earliest, 'window_end_latest', r.end_latest, 'window_length_days_min', r.days_min, 'window_length_days_max', r.days_max)) || p_extra,
    c.external_identity_id, c.id, (SELECT p.id FROM public.observation_properties p WHERE p.property_key = 'ownership_relation'))
  FROM reading r JOIN public.auction_comments c ON c.id = ('00000000-0000-0000-0001-' || lpad(r.n::text, 12, '0'))::uuid WHERE r.n = p_n
$$;
DO $$
DECLARE r reading;
BEGIN
  FOR r IN SELECT * FROM reading ORDER BY n LOOP EXECUTE pg_temp.claim_stmt(r.n); END LOOP;
  PERFORM pg_temp.ok('every reading is admitted as a claim', (SELECT count(*) FROM public.vehicle_observations o JOIN public.observation_properties p ON p.id = o.property_id
    WHERE p.property_key = 'ownership_relation') = (SELECT count(*) FROM phrase WHERE rel IS NOT NULL));
END $$;
SELECT pg_temp.refused('the same claim with an end after the day it was said', pg_temp.claim_stmt(1, '{"window_end_latest": "2024-06-11"}'), 'window');
SELECT pg_temp.refused('the same claim with other words as its quote', pg_temp.claim_stmt(1, '{"window_quote": "I owned this car for ever"}'), 'exact source words');

-- 7. Who may run it.
DO $$
DECLARE f text;
BEGIN
  FOREACH f IN ARRAY ARRAY['public.squeeze_blanks(text)', 'public.exact_source_words(text, text)', 'public.stated_length(text)', 'public.stated_days(text, date)',
    'public.stated_tenure(text, date, text, integer)', 'public.may_state_ownership(text)', 'public.stated_ownership_claims(text, date, boolean, integer)'] LOOP
    PERFORM pg_temp.ok(f || ': service_role only', has_function_privilege('service_role', f, 'EXECUTE') AND NOT has_function_privilege('anon', f, 'EXECUTE')
      AND NOT has_function_privilege('authenticated', f, 'EXECUTE'));
  END LOOP;
END $$;

-- 8. The undos, the later one first, then both migrations once more.
\ir ../rollbacks/20261231093500_comment_ownership_reader_fast_down.sql
DO $$ BEGIN
  PERFORM pg_temp.ok('undone: the seven bodies are the ones 20261231081500 wrote, and the column is gone', (SELECT count(*) = 7 AND bool_and(md5(p.prosrc) = b.body) FROM bodies_before b JOIN pg_proc p ON p.oid = b.f::regprocedure)
    AND NOT EXISTS (SELECT 1 FROM pg_attribute WHERE attrelid = 'public.evidence_claim_patterns'::regclass AND attname = 'needs_any' AND NOT attisdropped));
END $$;
\ir ../rollbacks/20261231081500_comment_ownership_reader_down.sql
DO $$ BEGIN
  PERFORM pg_temp.ok('undone: no function, no rule, no column of it', to_regprocedure('public.stated_ownership_claims(text, date, boolean, integer)') IS NULL
    AND to_regprocedure('public.squeeze_blanks(text)') IS NULL AND NOT EXISTS (SELECT 1 FROM public.evidence_claim_patterns WHERE claim_kind = 'ownership_relation')
    AND NOT EXISTS (SELECT 1 FROM pg_attribute WHERE attrelid = 'public.evidence_claim_patterns'::regclass AND attname = 'rule_key' AND NOT attisdropped));
  PERFORM pg_temp.ok('undone: the older rules are as they were', NOT EXISTS ((SELECT * FROM old_rules) EXCEPT (SELECT id, claim_kind, field_hint, pattern, active FROM public.evidence_claim_patterns))
    AND (SELECT count(*) FROM public.evidence_claim_patterns) = (SELECT count(*) FROM old_rules));
  PERFORM pg_temp.ok('undone: the key is deprecated and the claims stand', (SELECT p.namespace = 'deprecated' FROM public.observation_properties p WHERE p.property_key = 'ownership_relation')
    AND (SELECT count(*) FROM public.vehicle_observations) = (SELECT count(*) FROM phrase WHERE rel IS NOT NULL));
END $$;
SELECT pg_temp.refused('undone: the gate is shut again', (SELECT pg_temp.claim_stmt(1)), 'ownership_relation');
\ir ../migrations/20261231081500_comment_ownership_reader.sql
\ir ../migrations/20261231093500_comment_ownership_reader_fast.sql
DO $$ BEGIN
  PERFORM pg_temp.ok('applied again after the undo: the key is core, the nine rules are back', (SELECT p.namespace = 'core' AND p.deprecated_at IS NULL FROM public.observation_properties p WHERE p.property_key = 'ownership_relation')
    AND (SELECT count(*) = 9 FROM public.evidence_claim_patterns WHERE claim_kind = 'ownership_relation' AND active));
  PERFORM pg_temp.ok('... and it reads the same', (SELECT r.relation = 'owner_past' AND r.start_earliest = '1985-01-01' FROM public.stated_ownership_claims('I owned this car from 1985 to 1990.', '2024-06-10', false, 1972) r));
END $$;
\echo comment_ownership_reader: ok

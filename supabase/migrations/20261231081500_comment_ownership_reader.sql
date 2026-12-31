-- Who says under a listing that they had this car, and when: the key, the rules and the reader.
--
-- Asked for on 2026-10-07: find the comments in which people say they owned a car at a certain date, block that time out on the car, and pursue it.
-- What stands since that day (20261007020000): the shape of such a claim (ownership_claim_v1), its gate, and the functions that weigh it. No row. The gate stays shut until
-- the registry holds the key ownership_relation, and nothing reads the comments.
--
-- This file lands nothing. It brings:
--   observation_properties     the key ownership_relation, filed through schema_proposals and its gate, each value cited from a comment. The proposal of October named no row
--                              to cite, which the gate asks for since 2026-11-25: it is superseded by one that does.
--   evidence_claim_patterns    nine rules of kind ownership_relation: the words, who may say them (the lot's seller or anybody else), what they make of the speaker, and the words
--                              around them that mean another car. mine_bat_text_claims does not run them: evidence_trust_registry has no row of that kind.
--   stated_tenure              when it began, when it ended, how long it was, from the words. A year stays a year and "about ten years ago" a stretch of years. Built on
--                              stated_days (a date in words, seen from the day it was said) and stated_length.
--   stated_ownership_claims    one comment in, the claims it makes out, each with the exact words. Built on the four above.
--
-- Measured before this was written, on 1,017,672 random comments of 15.2 million with text (2026-12-30, 86 stretches of the table). The rules were made on 45 of the
-- stretches, run on 41 they had never seen, and mended once more after those were read:
--   * 608 say it outright (379 a past owner, 211 a relative, 18 a shop), 261 of them with a date or a length of time. All were read. The wrong ones are what the refusals
--     are for; of the 273 in the last 41 stretches four still stand that are about another car.
--   * 1,846 sellers give a date for their own start. Set beside what the text of the same listing says (listing_stated_start), 1,129 can be compared: 982 agree (87 in 100,
--     and as many in the 41 stretches at first sight), 79 more are within thirteen months, 68 differ, and some of those are both right (the car was bought twice).
-- Text is read with every run of white space as one blank, and the blanks beyond ASCII are named: the server's locale does not count a no-break space as white space.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '120s';

DO $guard$
BEGIN
  IF to_regprocedure('public.validate_ownership_claim()') IS NULL OR to_regprocedure('public.schema_proposal_key_gate(uuid[])') IS NULL
     OR to_regclass('public.evidence_claim_patterns') IS NULL THEN
    RAISE EXCEPTION 'comment ownership reader: 20261007020000, 20261126092812 and 20261024040000 must be live first';
  END IF;
  IF EXISTS (SELECT 1 FROM public.evidence_trust_registry t WHERE t.claim_kind = 'ownership_relation') THEN
    RAISE EXCEPTION 'comment ownership reader: evidence_trust_registry has a row of kind ownership_relation, so mine_bat_text_claims would run these rules too';
  END IF;
END $guard$;

-- 1. The key ------------------------------------------------------------------------------------------------------------
INSERT INTO public.schema_proposal_quote_rules (category, term_pattern, figure_required, min_quote_chars, basis) VALUES
  ('provenance', '\m(?:own(?:ed|er|ers|ership)?|bought|purchased|acquired|inherited|sold)\M', false, 12,
   'The words that say who had a thing or how it changed hands. No figure is asked for: many say it without a date. 12 characters: shorter than any such sentence on file.')
ON CONFLICT (category) DO NOTHING;

DO $key$
DECLARE
  v_id constant uuid := 'c0a1e5ce-1230-4a11-8c01-0e5a7ed0c1a1';
  v_october constant uuid := (SELECT p.id FROM public.schema_proposals p WHERE p.proposal_type = 'add_property' AND p.payload ->> 'property_key' = 'ownership_relation'
                                AND p.status = 'open' AND p.id <> v_id ORDER BY p.proposed_at LIMIT 1);
  v_measure jsonb;
BEGIN
  IF EXISTS (SELECT 1 FROM public.observation_properties p WHERE p.property_key = 'ownership_relation') THEN RETURN; END IF;
  INSERT INTO public.schema_proposals (id, proposed_by_agent_key, proposal_type, supersedes_proposal_id, payload, evidence, estimated_scope)
  VALUES (v_id, 'claude-comment-ownership-20261230', 'add_property', v_october,
    '{"property_key": "ownership_relation", "label": "Ownership relation stated in testimony", "data_type": "enum", "namespace_request": "core", "category": "provenance",
      "applies_to_kinds": ["comment"], "cardinality": "multi", "discriminator_key": "speaker_identity_id", "verification_scope": "instance",
      "values": ["owner_current", "owner_past", "family", "shop", "dealer", "bystander"], "contract": "ownership_claim_v1",
      "description": "What a speaker says they were to this car during a stated window, read from their own words: owner_current, owner_past, family, shop, dealer or bystander. Testimony (T3), provisional until a keyed lot or transfer agrees; never a title or a transfer. Keys and rules: validate_ownership_claim."}',
    '[{"role": "owner_request", "said_on": "2026-10-07", "quote": "find those examples, block that time out, and pursue it"},
      {"role": "prototype_row", "source_table": "auction_comments", "row_id": "c607486f-787f-4a3c-8eeb-0f9386405186", "quote": "I owned this car from 1982 to 2017", "reads": "owner_past, with both years"},
      {"role": "prototype_row", "source_table": "auction_comments", "row_id": "a2c745fd-6276-48a3-afbb-00a9d49f04bf", "quote": "purchased by my dad in 2009", "reads": "family, with the year it began"},
      {"role": "prototype_row", "source_table": "auction_comments", "row_id": "72a11d7a-1bc2-4f9b-8594-bf433cfe7dee", "quote": "I bought it in Aug 2020", "reads": "owner_current, the seller, with the month it began"}]',
    '{"values": "vehicle_observations, kind comment", "reader": "stated_ownership_claims"}');
  v_measure := public.schema_proposal_key_gate(ARRAY[v_id]);
  IF v_measure ->> 'decision' IS DISTINCT FROM 'ratified' THEN
    RAISE EXCEPTION 'comment ownership reader: the registry did not take the key: %', v_measure -> 'reasons';
  END IF;
  UPDATE public.schema_proposals SET status = 'superseded', superseded_by = v_id, resolved_at = now() WHERE id = v_october;
END $key$;
UPDATE public.observation_properties SET namespace = 'core', deprecated_at = NULL
 WHERE property_key = 'ownership_relation' AND (namespace <> 'core' OR deprecated_at IS NOT NULL);  -- the undo leaves the key, marked deprecated

-- 2. The rules ----------------------------------------------------------------------------------------------------------
ALTER TABLE public.evidence_claim_patterns
  ADD COLUMN IF NOT EXISTS rule_key text,
  ADD COLUMN IF NOT EXISTS speaker text,
  ADD COLUMN IF NOT EXISTS rank integer,
  ADD COLUMN IF NOT EXISTS refuse_pattern text,
  ADD COLUMN IF NOT EXISTS refuse_within integer,
  ADD COLUMN IF NOT EXISTS needs_window boolean NOT NULL DEFAULT false;
ALTER TABLE public.evidence_claim_patterns DROP CONSTRAINT IF EXISTS evidence_claim_patterns_ownership_rule_check;
ALTER TABLE public.evidence_claim_patterns ADD CONSTRAINT evidence_claim_patterns_ownership_rule_check CHECK (claim_kind <> 'ownership_relation' OR (
  rule_key IS NOT NULL AND rank IS NOT NULL AND speaker IS NOT NULL AND speaker IN ('seller', 'not_seller') AND (refuse_pattern IS NULL) = (refuse_within IS NULL)
  AND field_hint IN ('owner_current', 'owner_past', 'family', 'shop', 'dealer', 'bystander')));
CREATE UNIQUE INDEX IF NOT EXISTS evidence_claim_patterns_rule_key_active ON public.evidence_claim_patterns (rule_key) WHERE active;
COMMENT ON TABLE public.evidence_claim_patterns IS
  'The words by which a text makes a claim, one rule a row. claim_kind work_record, provenance, ownership, specification and condition: run by mine_bat_text_claims over sentences, into evidence_claims. claim_kind ownership_relation: run by stated_ownership_claims over whole comments; field_hint is what the words make of the speaker (the vocabulary of ownership_claim_v1). A rule is changed by a new row; the old one stays with active = false.';
COMMENT ON COLUMN public.evidence_claim_patterns.rule_key IS 'ownership_relation: the name of the rule, which every claim it finds carries. One active row a name.';
COMMENT ON COLUMN public.evidence_claim_patterns.speaker IS 'ownership_relation: whose words the rule reads: seller (the comment carries the platform''s seller flag) or not_seller.';
COMMENT ON COLUMN public.evidence_claim_patterns.rank IS 'ownership_relation: which rule speaks when several fit one comment and make the same thing of the speaker. Lowest first.';
COMMENT ON COLUMN public.evidence_claim_patterns.refuse_pattern IS 'ownership_relation: words near the match that mean another car, another person or a wish. They refuse it.';
COMMENT ON COLUMN public.evidence_claim_patterns.refuse_within IS 'ownership_relation: how many characters before and after the match refuse_pattern looks at; for a rule that needs a date, before and after the words with the date.';
COMMENT ON COLUMN public.evidence_claim_patterns.needs_window IS 'ownership_relation: the words count only when they come with a date or a length of time. A seller who says no more than "I own it" adds nothing.';

DO $rules$
DECLARE
  -- pieces the rules share; {name} in a rule or in a later piece stands for one
  piece constant text[] := ARRAY[
    'own', $re$(?:original|first|second|third|fourth|fifth|1st|2nd|3rd|4th|5th|previous|prior|former|past|last|most recent|one[ -]?time)$re$,
    'adv', $re$(?:(?:had|have|previously|once|originally|actually|formerly|personally|recently|eventually|then|first|just|both|(?:ordered|bought|purchased|restored|built) and) )*$re$,
    'this', $re$this\M(?! (?:same|exact|identical|almost|form|type|kind|model|generation|gen|era|style|version|combo|combination|colou?r|spec|year|body|series|make|brand|engine|motor|transmission|setup|site|company|business|shop|dealership|book|sort|spring|summer|fall|autumn|winter|month|week|past|last|morning|was|is|and|along|in|at|but|for|or|cat|back|one,? (?:for|in|because|which))\M)(?!(?: [a-z0-9-]+){1,3}(?:[’']s?|s)? (?:(?:virtual|identical|exact|younger|older|little|big) )*(?:twin|cousin|sibling|brother|sister)\M)(?!(?: [a-z0-9-]+){1,2}[’']s )(?! [a-z]+ in (?:a different|the (?:two|2|four|4)|(?:dark |light )?(?:black|white|red|blue|silver|gr[ae]y|green|yellow|orange|brown|gold|tan|beige))\M)$re$,
    'rel', $re$(?:dad|daddy|father|pop|pops|mom|mother|grandfather|grandpa|granddad|grandad|grandmother|grandma|uncle|aunt|brother|sister|wife|husband|son|daughter|cousin|parents|grandparents|step-?dad|step-?father|step-?mother|(?:father|mother|brother|sister)[ -]?in[ -]?law|nephew|niece)$re$,
    'thing', $re$(?:car|truck|ride|baby|wagon|coupe|convertible|roadster|jeep|bike|motorcycle|van|bus|bronco|blazer|vehicle|pickup|project|build|toy)$re$,
    'car', $re$(?:it|her|him|the (?:car|truck|bike|vehicle|van|wagon|coupe|jeep|motorcycle))$re$,
    'ofmy', $re$\m(?:friend|friends|buddy|neighbou?r|colleague|coworker|partner|client|customer|boss) of my\M$re$,
    'other', $re$\mmine\M(?! (?:for|from|until|since|before))|\mnot this (?:car|one|exact)|\msame (?:colou?r|year|model|spec)|\mjust like\M|\mmy (?:[’']?[0-9]{2}(?![0-9]|th|st|nd|rd)|(?:19|20)[0-9]{2}\M|white|black|red|blue|silver|green|e[0-9][0-9])$re$,
    'kin', $re$my (?:(?:late|dear|great|own|step|older|younger|big)[ -]?)*{rel}$re$];
  r record;
  v_pat text;
  v_ref text;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    (1, 'past-owner-of-this', 'owner_past', 'not_seller', false, 60,
     $re$\m(?:i|i[’']m|i[’']ve|as|we|we[’']re) (?:am |was |were |been )?(?:also |actually )?(?:the|a|an|its|one of the) (?:proud |very |happy )?{own} (?:and [a-z]+ )?(?:owners?|seller) of (?:this very |{this})$re$,
     $re${other}$re$),
    (2, 'previous-owner', 'owner_past', 'not_seller', false, 110,
     $re$\mi(?:[’']m| am| was) (?:the|a|its|one of the) (?:previous|prior|former|past|one[ -]?time) owners?\M(?! of (?!(?:this|it|the (?:car|truck|bike|vehicle))\M))|(?:^|[^a-z ] *|\m(?:all|everyone|guys|folks|hi|hello) )(?:previous|prior|former|past) owner here\M(?= *(?:$|[.,:;!–—-]))$re$,
     $re$\mof (?:a|an|one|two|another)\M|\manother (?:one|car|[a-z]+ [0-9])|\m(?:another|for|to|from|by|of|with|fellow) (?:the )?{own} owner here$re$),
    (3, 'owned-this', 'owner_past', 'not_seller', false, 70,
     $re$\m(?:i|we) (?:(?:had|previously|once|originally|actually|formerly|personally|only|also|(?:bought|purchased|restored) and) )*(?:owned|used to own) (?:this very |{this})$re$,
     $re$\m(?:if|wish|wished|wishing|unless|imagine|as though|dream) (?:only )?(?:i|we)\M|\muntil (?:i|we) owned\M|\mbe wishing\M|\mbrand new\M|{other}$re$),
    (4, 'sold-this', 'owner_past', 'not_seller', false, 70,
     $re$\m(?:i|we)(?:[’']d|[’']ve)? {adv}sold (?:this very |{this})|\m(?:i|we) {adv}sold {car} to (?:the )?(?:current|present|previous|last)? *(?:owner|seller|consignor)\M$re$,
     $re$\m(?:if|wish|wished|unless) (?:i|we)\M|\mwould\M[^.!?]{0,60} before (?:i|we)\M|\msold (?:this|it)(?: [a-z]+)? (?:brand )?new\M|\mfor (?:the|a|our|my) (?:[a-z]+ )?(?:owners?|customer|client|friend|estate)\M|\mreplaced it\M|\mfor an?\M|{other}$re$),
    (5, 'this-was-my-car', 'owner_past', 'not_seller', false, 100,
     $re$\mthis (?:was|used to be) my (?:(?:old|former|previous|beloved|own|personal|very own|dear) )*{thing}\M(?![’']s)|\m(?:that|this|it)(?:[’']s| is| was) my old {thing}\M|(?:^|[.!?] ?)(?:hey|wow|omg)[,!.]* my old {thing}\M(?![’']s)$re$,
     $re$\m(?:if|wish|wished|since|wonder|when|think|thought|imagine|like|though|hope|hoping|because|numbers) (?:if |that )?(?:this|it|that)(?:[’']s| was| used| is)|\min (?:hs|high school|college)\M|{other}$re$),
    (6, 'family-had-this', 'family', 'not_seller', false, 90,
     $re$\m{kin} {adv}(?:owned|bought|sold|ordered|purchased|acquired|inherited|restored) {this}|\mthis (?:was|is|used to be) (?:actually |originally |once )?{kin}(?:[’']?s|s[’']) (?:(?:old|second|former|beloved|pride|personal|daily|own|very) )*{thing}\M|\mthis (?:very )?{thing} (?:was|has been|had been) in (?:my|our) family\M$re$,
     $re$\m(?:if|wish|like|think|though|remember) (?:that |when )?(?:this|my)\M|\m(?:he|she|guy|man) said\M|\msold (?:this|it)(?: [a-z]+)? (?:brand )?new\M|{ofmy}|{other}$re$),
    (6, 'sellers-family-had-it', 'family', 'seller', false, 30,
     $re$\m{kin} {adv}(?:owned|bought|ordered|purchased|acquired|inherited|restored) (?:it|this|the (?:car|truck|bike|vehicle|van|wagon|coupe|jeep|motorcycle))\M|\m(?:bought|purchased|ordered|acquired|owned)(?: brand)?(?: new)? by {kin}\M|\mthis (?:was|is|used to be) (?:actually |originally |once )?{kin}(?:[’']?s|s[’']) (?:(?:old|second|former|beloved|pride|personal|daily|dream|own|very) )*{thing}\M|\min (?:my|our) family,? (?:ever )?(?:since|for|from)\M$re$,
     $re$\m(?:if|wish) (?:this|my)\M|{ofmy}$re$),
    (7, 'worked-on-this', 'shop', 'not_seller', false, 60,
     $re$\m(?:i|we|our shop|my shop) (?:(?:personally|actually|originally|previously|also|had) )*(?:worked on|serviced|painted|repainted|maintained|repaired|inspected|wrenched on) (?:this very |{this})$re$,
     $re$\m(?:if|wish) (?:i|we) |{other}$re$),
    (8, 'seller-states-a-date', 'owner_current', 'seller', true, 12,
     $re$\m(?:i|we)(?:['’]ve|['’]d)? (?:[a-z]+ )?(?:[a-z]+ )?(?:owned|had|bought|purchased|acquired|inherited|got|picked|ordered|obtained|took|found|won)\M|\m(?:ownership|owner)\M|(?:^|[.!?]) *(?:bought|purchased|acquired|owned)\M|\msince\M$re$,
     $re$^.{0,10}\m(?:if|wish|wished|unless|imagine|as though) (?:only )?(?:i|we)\M$re$)
  ) v (rank, rule_key, relation, speaker, needs_window, refuse_within, pattern, refuse_pattern) LOOP
    v_pat := r.pattern;
    v_ref := r.refuse_pattern;
    FOR pass IN 1..2 LOOP
      FOR i IN 1 .. cardinality(piece) / 2 LOOP
        v_pat := replace(v_pat, '{' || piece[2 * i - 1] || '}', piece[2 * i]);
        v_ref := replace(v_ref, '{' || piece[2 * i - 1] || '}', piece[2 * i]);
      END LOOP;
    END LOOP;
    INSERT INTO public.evidence_claim_patterns (claim_kind, field_hint, pattern, rule_key, speaker, rank, refuse_pattern, refuse_within, needs_window)
    VALUES ('ownership_relation', r.relation, v_pat, r.rule_key, r.speaker, r.rank, v_ref, r.refuse_within, r.needs_window)
    ON CONFLICT (rule_key) WHERE active DO NOTHING;
  END LOOP;
END $rules$;

-- 3. The reader ---------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.squeeze_blanks(p_text text) RETURNS text
LANGUAGE sql IMMUTABLE PARALLEL SAFE SET search_path = pg_catalog, public AS $fn$
  SELECT btrim(regexp_replace(p_text, '[\s\u00A0\u202F\u200B\uFEFF]+', ' ', 'g'))
$fn$;
COMMENT ON FUNCTION public.squeeze_blanks(text) IS
  'The text with every run of white space as one blank, and none at the ends. The no-break, narrow no-break and zero-width blanks are named, because the server''s locale does not count them as white space.';

CREATE OR REPLACE FUNCTION public.exact_source_words(p_source text, p_words text) RETURNS text
LANGUAGE sql IMMUTABLE PARALLEL SAFE SET search_path = pg_catalog, public AS $fn$
  SELECT regexp_substr(p_source, replace(regexp_replace(btrim(p_words), '([^[:alnum:] ])', '\\\1', 'g'), ' ', '[\s\u00A0\u202F\u200B\uFEFF]+'))
$fn$;
COMMENT ON FUNCTION public.exact_source_words(text, text) IS
  'The stretch of the source that reads like these words, with the source''s own white space: the exact quote for words that were found in squeeze_blanks(source). Null when it is not there.';

-- stated_length: how many days a length of time in words can mean. A round number is a round number: one year either way up to four, two from five, five from twenty.
CREATE OR REPLACE FUNCTION public.stated_length(p_words text)
RETURNS TABLE (dmin integer, dmax integer)
LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE SET search_path = pg_catalog, public AS $fn$
DECLARE
  w constant text := lower(public.squeeze_blanks(p_words)); m text[]; a numeric; b numeric; pad numeric; u integer; far boolean := false;
  names constant text[] := ARRAY['one','two','three','four','five','six','seven','eight','nine','ten','eleven','twelve','thirteen','fourteen','fifteen','sixteen','seventeen','eighteen','nineteen','twenty'];
  num constant text := '(a couple(?: of)?|a few|several|an?|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|twenty|thirty|forty|fifty|[0-9]{1,2}(?:\.[0-9]| ?½| 1/2)?)';
BEGIN
  m := regexp_match(w, '\m' || num || ' ?\+?(?: ?(?:-|–|to|or) ?' || num || ')?(?: and a half| or so| or more| plus| ?\+|-ish)?[ -]+(years?|yrs?|months?|weeks?|decades?)\M');
  IF m IS NULL THEN RETURN; END IF;
  u := CASE left(m[3], 1) WHEN 'y' THEN 365 WHEN 'm' THEN 30 WHEN 'w' THEN 7 ELSE 3652 END;
  IF m[1] LIKE 'a couple%' OR m[1] IN ('a few', 'several') THEN
    IF m[2] IS NOT NULL THEN RETURN; END IF;
    dmin := CASE WHEN m[1] LIKE 'a couple%' THEN u ELSE 2 * u END; dmax := CASE WHEN m[1] LIKE 'a couple%' THEN 4 * u WHEN m[1] = 'a few' THEN 6 * u ELSE 10 * u END; RETURN NEXT; RETURN;
  END IF;
  a := CASE WHEN m[1] IN ('a', 'an') THEN 1 WHEN m[1] = 'thirty' THEN 30 WHEN m[1] = 'forty' THEN 40 WHEN m[1] = 'fifty' THEN 50 WHEN m[1] ~ '^[0-9]' THEN regexp_replace(m[1], ' ?(?:½|1/2)$', '.5')::numeric ELSE array_position(names, m[1]) END;
  b := CASE WHEN m[2] IS NULL THEN a WHEN m[2] ~ '^[0-9]' THEN regexp_replace(m[2], ' ?(?:½|1/2)$', '.5')::numeric ELSE array_position(names, m[2]) END;
  IF a IS NULL OR a = 0 OR b IS NULL OR b < a THEN RETURN; END IF;
  IF u = 3652 THEN a := a * 10; b := b * 10; u := 365; far := true; END IF;      -- a decade is about ten years, not one of something
  pad := CASE WHEN u IN (30, 7) THEN greatest(1, round(a / 3)) WHEN a >= 20 THEN 5 WHEN a >= 5 THEN 2 ELSE 1 END;
  dmin := greatest(0, round((a - pad) * u))::integer; dmax := round((b + pad) * u)::integer;
  IF w ~ '\m(?:over|more than|at least|plus)\M|\+' THEN dmin := round(a * u * 0.95)::integer; IF far THEN dmax := round((b + 10) * u)::integer; END IF; END IF;
  IF w ~ '\m(?:almost|nearly|under|less than|close to)\M' THEN dmax := round(b * u * 1.05)::integer; END IF;
  RETURN NEXT;
END $fn$;

-- stated_days: the days a date in words can mean, seen from the day it was said
CREATE OR REPLACE FUNCTION public.stated_days(p_words text, p_said_on date)
RETURNS TABLE (lo date, hi date, prec text, basis text)
LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE SET search_path = pg_catalog, public AS $fn$
DECLARE
  w constant text := lower(public.squeeze_blanks(p_words)); m text[]; y integer; mo integer; dd integer; l record; part text;
  now_y constant integer := extract(year FROM p_said_on)::integer;
  mons constant text[] := ARRAY['jan','feb','mar','apr','may','jun','jul','aug','sep','oct','nov','dec'];
  near constant boolean := lower(p_words) ~ '\m(?:around|about|circa|approximately|roughly|or so)\M|ish\M';
BEGIN
  basis := 'source_explicit';
  -- 10/21/20, 9/3/2026
  m := regexp_match(w, '(?<![0-9/])([0-9]{1,2})[/-]([0-9]{1,2})[/-]((?:19|20)?[0-9]{2})(?![0-9/])');
  IF m IS NOT NULL THEN
    y := m[3]::integer; IF y < 100 THEN y := y + CASE WHEN y <= now_y - 2000 THEN 2000 ELSE 1900 END; END IF;
    IF m[1]::integer BETWEEN 1 AND 12 AND m[2]::integer BETWEEN 1 AND 31 THEN mo := m[1]; dd := m[2];
    ELSIF m[2]::integer BETWEEN 1 AND 12 AND m[1]::integer BETWEEN 13 AND 31 THEN mo := m[2]; dd := m[1]; ELSE RETURN; END IF;
    lo := make_date(y, mo, 1); lo := lo + least(dd, extract(day FROM lo + interval '1 month - 1 day')::integer) - 1; hi := lo; prec := 'day'; RETURN NEXT; RETURN;
  END IF;
  -- 6/2015
  m := regexp_match(w, '(?<![0-9/])(1[0-2]|0?[1-9])/((?:19|20)[0-9]{2})(?![0-9/])');
  IF m IS NOT NULL THEN
    lo := make_date(m[2]::integer, m[1]::integer, 1); hi := (lo + interval '1 month - 1 day')::date; prec := 'month'; RETURN NEXT; RETURN;
  END IF;
  -- the 80s, the late 1990's, mid-90s
  m := regexp_match(w, '((?:19|20)?)[''’]?([0-9])0[''’]?s\M');
  IF m IS NOT NULL THEN
    y := CASE WHEN m[1] <> '' THEN m[1]::integer * 100 WHEN m[2]::integer <= 2 THEN 2000 ELSE 1900 END + m[2]::integer * 10; part := coalesce(substring(w FROM '\m(early|mid|late)\M'), '');
    lo := make_date(y + CASE part WHEN 'mid' THEN 3 WHEN 'late' THEN 6 ELSE 0 END, 1, 1); hi := make_date(y + CASE part WHEN 'early' THEN 3 WHEN 'mid' THEN 6 ELSE 9 END, 12, 31);
    prec := 'decade'; RETURN NEXT; RETURN;
  END IF;
  -- March of this year
  m := regexp_match(w, '\m(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?,? ?(?:[0-9]{1,2}(?:st|nd|rd|th)? ?)?(?:of )?(this|last) year');
  IF m IS NOT NULL THEN
    lo := make_date(now_y - CASE WHEN m[2] = 'last' THEN 1 ELSE 0 END, array_position(mons, m[1]), 1); hi := (lo + interval '1 month - 1 day')::date;
    prec := 'month'; basis := 'relative_to_posted_at'; RETURN NEXT; RETURN;
  END IF;
  -- June 2015, Aug. 14th, 2020, May 4,1993, the early spring of 1998, late 2018, 2003, Oct '88
  m := regexp_match(w, '(?:\m(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?,? *(?:of )?(?:([0-9]{1,2})(?:st|nd|rd|th)?,? *)?(?:of )?)?(?:(?<![0-9.$])((?:19|20)[0-9]{2})|[''’`‘]([0-9]{2}))(?![0-9])');
  IF m IS NOT NULL THEN
    y := coalesce(m[3]::integer, m[4]::integer + CASE WHEN m[4]::integer <= now_y - 2000 THEN 2000 ELSE 1900 END);
    IF m[1] IS NOT NULL THEN
      mo := array_position(mons, m[1]); lo := make_date(y, mo, 1); hi := (lo + interval '1 month - 1 day')::date; prec := 'month';
      IF NOT near AND m[2]::integer BETWEEN 1 AND extract(day FROM hi)::integer THEN lo := make_date(y, mo, m[2]::integer); hi := lo; prec := 'day'; END IF;
    ELSE
      part := coalesce(substring(w FROM '\m(spring|summer|fall|autumn|winter)\M'), substring(w FROM '\m(early|mid|middle|late|end|beginning|start)r?\M'), '');
      lo := make_date(y, CASE part WHEN 'mid' THEN 4 WHEN 'middle' THEN 4 WHEN 'late' THEN 8 WHEN 'end' THEN 9 WHEN 'spring' THEN 3 WHEN 'summer' THEN 5 WHEN 'fall' THEN 8 WHEN 'autumn' THEN 8 ELSE 1 END, 1);
      hi := CASE part WHEN 'early' THEN make_date(y, 5, 31) WHEN 'beginning' THEN make_date(y, 4, 30) WHEN 'start' THEN make_date(y, 4, 30) WHEN 'mid' THEN make_date(y, 9, 30) WHEN 'middle' THEN make_date(y, 9, 30)
                      WHEN 'spring' THEN make_date(y, 6, 30) WHEN 'summer' THEN make_date(y, 9, 30) ELSE make_date(y, 12, 31) END;
      prec := 'year';
    END IF;
    IF near THEN lo := (lo - interval '1 year')::date; hi := (hi + interval '1 year')::date; prec := 'year'; END IF;
    RETURN NEXT; RETURN;
  END IF;
  -- last year, earlier this year, two years ago
  basis := 'relative_to_posted_at'; prec := 'relative';
  m := regexp_match(w, '\m(last|this past|earlier this|this) (year|month|week|spring|summer|fall|autumn|winter)\M');
  IF m IS NOT NULL THEN
    lo := CASE WHEN m[2] = 'year' THEN make_date(now_y - CASE WHEN m[1] = 'last' THEN 1 ELSE 0 END, 1, 1) WHEN m[2] = 'month' THEN p_said_on - 62 WHEN m[2] = 'week' THEN p_said_on - 14 WHEN m[1] = 'last' THEN p_said_on - 480 ELSE p_said_on - 365 END;
    hi := CASE WHEN m[1] = 'last' AND m[2] = 'year' THEN make_date(now_y - 1, 12, 31) ELSE p_said_on END; RETURN NEXT; RETURN;
  END IF;
  SELECT * INTO l FROM public.stated_length(w);
  IF l.dmin IS NOT NULL AND w ~ '\m(?:ago|back|prior)\M' THEN lo := p_said_on - l.dmax; hi := p_said_on - l.dmin; RETURN NEXT; END IF;
END $fn$;

-- stated_tenure: the words are known to be about the speaker's own time with this car (for a family claim, the relative's; for a shop, the day of the work).
-- When it began, when it ended, how long it was, and the exact words that say so.
CREATE OR REPLACE FUNCTION public.stated_tenure(p_text text, p_said_on date, p_relation text, p_model_year integer DEFAULT NULL)
RETURNS TABLE (says text, prec text, basis text, quote text, se date, sl date, ee date, el date, dmin integer, dmax integer)
LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE SET search_path = pg_catalog, public AS $fn$
#variable_conflict use_column
DECLARE
  -- the text with every run of white space as one blank, and the pieces the grammar is made of
  u    constant text := left(public.squeeze_blanks(p_text), 4000);
  mon  constant text := '(?:jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec|january|february|march|april|june|july|august|september|october|november|december)\M\.?,?';
  yr   constant text := '(?<![0-9.,$#])(?:19[0-9]{2}|20[0-2][0-9])(?<!\m(?:a|an|my|the|this|his|her|our|that|your|another|vin) [0-9]{4})(?![0-9]| *(?:miles|mi\M|km|rpm|hp|lbs|psi|cc|usd|dollars|bucks|[a-z]*(?:ford|porsche|chevy|chevrolet|mercedes|bmw|dodge|corvette|mustang|toyota|jeep)))|[''’`‘][0-9]{2}(?![0-9]|[''’]?s\M)';
  part constant text := '(?:(?:the )?(?:very )?(?:early|mid|middle|later?|spring|summer|fall|autumn|winter|end|beginning|start)(?: (?:part )?of| in)?(?: the)?[ ,-]+)';
  num  constant text := '(?:a couple(?: of)?|a few|several|an?|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|twenty|thirty|forty|fifty|[0-9]{1,2}(?:\.[0-9]| ?½| 1/2)?)';
  -- a date, a time ago, a length of time
  dated constant text := '(?:\m(?:around|about|circa|approximately|roughly) (?:the )?)?(?:' || part || '{0,2}(?:' || mon || ' ?(?:of )?(?:[0-9]{1,2}(?:st|nd|rd|th)?,? ?)?(?:of )?)(?:' || replace(yr, '.,$#', '.$#') || ')'
                      || '|' || part || '{0,2}(?:' || yr || ')(?:-?ish\M| or so\M)?|(?<![0-9/])[0-9]{1,2}[/-][0-9]{1,2}[/-](?:[0-9]{4}|[0-9]{2})(?![0-9/])|(?<![0-9/])[0-9]{1,2}/(?:19|20)[0-9]{2}(?![0-9])'
                      || '|(?:the )?(?:(?:early|mid|late)[ -]*(?:to[ -](?:mid|late)[ -]*)?)?(?:the )?(?<![0-9])(?:19|20)?[''’`‘]?[0-9]0[''’]?s\M|' || mon || ' ?(?:[0-9]{1,2}(?:st|nd|rd|th)? ?)?(?:of )?(?:this|last) year\M)';
  long  constant text := '(?:\m(?:about|around|roughly|approximately|over|just|a little|a bit|more than|less than|under|almost|nearly|close to|only|some|maybe|probably|the (?:last|past)|at least) )*\m' || num || ' ?\+?(?: (?:to|or) ' || num || '| ?[-–] ?[0-9]{1,2})?(?: and a half| or so| plus| or more| ?\+|-ish)?[ -]+(?:years?|yrs?|months?|weeks?|decades?)\M(?: and a half)?';
  token constant text := '(' || dated || '|' || long || '(?: (?:ago|back)\M)?|\m(?:last|earlier this|this past|this) (?:year|month|week|spring|summer|fall|autumn|winter)\M)';
  -- the person, and the words that put the car in their hands
  adv  constant text := '(?:(?:have|had|has|originally|first|then|actually|personally|finally|recently|also|just|only|initially|myself|later|eventually|subsequently|previously|once|ordered and|restored and|(?:went|flew|drove|came)(?: out| down| up| over)? and) )*';
  rel  constant text := '(?:dad|daddy|father|pop|pops|mom|mother|grandfather|grandpa|granddad|grandad|grandmother|grandma|uncle|aunt|brother|sister|wife|husband|son|daughter|cousin|parents|grandparents|step-?dad|step-?father|step-?mother|(?:father|mother|brother|sister)[ -]?in[ -]?law|nephew|niece)';
  kin  constant boolean := p_relation = 'family';
  who  constant text := CASE WHEN p_relation = 'family' THEN '\m(?:(?:my|our)(?: (?:late|dear|great|own|step|older|younger|big))* ' || rel || '(?: and (?:mom|dad|mother|father))?|he|she|they) ' ELSE '\m(?:i|we)(?<!\m(?:that|which) (?:i|we))(?:[''’]ve|[''’]d)? ' END || adv;
  got  constant text := '(?:bought|purchased|acquired|obtained|inherited|got|found|ordered|won|took (?:delivery|ownership|possession) of|picked up)';
  got0 constant text := '(?:bought|purchased|acquired|obtained|inherited|took (?:delivery|ownership|possession))';   -- also without an object: I acquired in 1980
  bare constant text := '(?:just |originally |recently |initially )?(?:bought|purchased|acquired|inherited|purchasing)';
  noun constant text := '(?:car|truck|vehicle|bike|motorcycle|wagon|coupe|jeep|bus|van|boat|trailer|camper|tractor|project|pickup|suv|convertible|roadster|sedan|cab|vette|corvette|porsche|mustang|bronco|scooter|chassis)';
  -- it, this car, the old truck; not the engine, not another one
  car  constant text := '(?!(?:the|this|that|these|those|a|an|another|some|new|my|his|her) (?:(?!(?:with|w|from|for|in|at|on|and|but|as|after)\M)[a-z0-9''’-]+ ){0,3}?(?:engine|motor|transmission|trans|gearbox|wheels?|tires?|tyres?|rims?|top|hardtop|seats?|parts?|radio|stereo|battery|carbs?|carburetors?|exhaust|heads?|block|intake|manifold|hood|bumpers?|fenders?|dash|gauges?|shifter|clutch|differential|axle|supercharger|lights?|headlights?|mirrors?|springs?|shocks?|brakes?|kit|set|title|tool|manual|book|house|home|property|shop|business|company|paint|cover|other|same|(?:second|first|next|new|third|other) (?:one|car))\M)'
                      || '(?:it|her|him|(?:this|the|my(?! (?:first|last|other|second|next|previous|old|current)\M)) (?:[a-z0-9''’/-]+ ){0,3}?' || noun || '(?! (?:business|company|collection|dealership|shop|show|club|hobby|lot|wash|parts|guy|world|deal|loan|cover|trailer))|my [a-z]*[0-9][a-z0-9-]*|this(?: [a-z0-9''’/-]+)?)\M';
  -- words that may stand between the verb and its date
  gap  constant text := '(?:(?!\m(?:and|but|then|who|which|when|where|while|after|before|until|till|since|because|so|as if|if|has|had|have|was|were|is|are|sold|bought|purchased|acquired|obtained|inherited|got|found|restored|rebuilt|replaced|installed|painted|repainted|serviced|he|she|they|i|we)\M)(?:[^.!?;:(⟦]|(?:\mmrs?|\mms|\mdr|\mst|\mjr|\msr|\m[a-z])\.|\.(?=[0-9])))';
  prep constant text := '\m(?:in or around|in|on|during|around|about|circa|approximately|at|new in|as of|from|or) (?:or (?:around|about) )?(?:the )?(?:year )?(?:like )?';
  -- D a year or a decade (it needs its "in"), M a month or a day, A a time ago, N a length
  at_  constant text := '(?:' || prep || '⟦[DM]([0-9]+)⟧|⟦[MA]([0-9]+)⟧)';
  -- having it: "I owned this car", "we had it", "I have had since"; and, unless the speaker is selling, "a previous owner", "this was my car", "during my ownership"
  held constant text := '(?:' || who || '(?:(?:owned|used to own)(?: ' || car || ')?|(?:had|kept|enjoyed) ' || car || '|(?:had|kept)(?= (?:since|for|from)\M))|'
                      || CASE WHEN kin THEN '\mthis (?:was|used to be) my (?:[a-z]+ ){0,2}' || rel || '(?:[''’]?s|s[''’]) (?:[a-z]+ ){0,2}[a-z]+\M'
                              WHEN p_relation = 'owner_current' THEN '\m(?:i|we)(?:[''’]m| am|[''’]re| are|[''’]ve been| have been) (?:the|its|an original|a second) (?:[a-z0-9]+ )?owners?\M|\m(?:my|our) (?:ownership|stewardship|care)(?: of ' || car || ')?\M'
                              ELSE '\m(?:i|we)(?:[''’]m| was| am| were) (?:the|a|an|its|one of the) (?:[a-z0-9]+ ){0,2}owners?\M|\m(?:as (?:the |a )?)?(?:previous|former|prior|past) owners?\M|\mthis (?:was|used to be) my (?:[a-z]+ ){0,2}[a-z]+\M|\mmy (?:[a-z]+ )?(?:ownership|stewardship|care)(?: of ' || car || ')?\M' END
                      || '|(?:^|[.!?] )owned (?:' || car || '(?= )|(?=(?:for|from|since)\M|⟦))'
                      || CASE WHEN p_relation = 'owner_past' THEN '|(?:^|[.!?] )had (?:' || car || '(?= )|(?=(?:for|from|since)\M))|\m(?:i[''’]?m|i am|i was|as) (?:the |a )?(?:[a-z0-9]+ ){0,2}owner,? (?:and )?(?:owned|had) (?:' || car || '(?= )|(?=(?:for|from|since)\M|⟦))' ELSE '' END || ')';
  until constant text := '(?:-?ish)?,? ?(?:-|–|—|\mto\M|\muntil\M|\mtill?\M|\mthru\M|\mthrough\M|\mand\M) ?(?:(?:when )?(?:i|we|he|she|they) (?:finally |eventually )?)?(?:(?:sold|selling|traded) (?:' || car || ' )?(?:back )?)?(?:in |on |sometime in )?(?:the )?';
  shut constant boolean := p_relation = 'owner_current';   -- whoever is selling still has it
  -- where it has been all that time: in my garage, with us; for a relative in the family
  hands constant text := CASE WHEN kin THEN '\m(?:in|under) (?:(?:my|our) (?:family|household)|the (?:same )?family)\M' ELSE '(?:\m(?:in|under) (?:my|our) (?:own |personal |private |[a-z]*heated |[a-z]+ car )?(?:garage|collection|possession|care|ownership|stable|hands|barn|shop|fleet|name' || CASE WHEN shut THEN '' ELSE '|family|household' END || ')\M|\mbeen (?:mine|ours|with (?:me|us))\M)' END;
  oldest constant date := CASE WHEN p_model_year BETWEEN 1880 AND 2100 THEN make_date(p_model_year - 1, 1, 1) ELSE p_said_on - 36525 END;
  my constant integer := CASE WHEN p_model_year BETWEEN 1880 AND 2100 THEN p_model_year END;
  t text := ''; a integer; b integer; n integer := 0; re text; m text[]; i integer; j integer; w text; d record;
  words text[] := '{}'; los date[] := '{}'; his date[] := '{}'; precs text[] := '{}'; bases text[] := '{}'; mins integer[] := '{}'; maxs integer[] := '{}';
  s_a integer; s_b integer; e_a integer; e_b integer; s_i integer; e_i integer; l_i integer; s_lo date; s_hi date; e_lo date; e_hi date; s_prec text; s_basis text; v_new boolean := false; still boolean := shut; q text;
BEGIN
  -- 0. Every date, every "ago" and every length becomes one mark, so that the grammar below reads "I bought it from a friend in ⟦D1⟧"
  FOREACH w IN ARRAY string_to_array(regexp_replace(translate(u, '⟦⟧' || chr(1) || chr(2), ''), token, chr(1) || '\&' || chr(2), 'gi'), chr(1)) LOOP
    IF strpos(w, chr(2)) = 0 THEN t := t || w; CONTINUE; END IF;      -- the words before the first date
    n := n + 1; EXIT WHEN n > 60; words := words || split_part(w, chr(2), 1);
    IF words[n] = my::text AND t !~* '(?:\m(?:in|on|since|from|until|till?|to|of|around|about|circa|year|by|during|between|and|or|after|before)|[(,/–—-]) ?$' THEN
      t := t || words[n] || split_part(w, chr(2), 2); los := los || NULL::date; his := his || NULL::date; precs := precs || NULL::text; bases := bases || NULL::text; mins := mins || NULL::integer; maxs := maxs || NULL::integer; CONTINUE;  -- "this brown 1981 928": the model year
    END IF;
    SELECT * INTO d FROM public.stated_days(words[n], p_said_on);
    los := los || d.lo; his := his || d.hi; precs := precs || d.prec; bases := bases || d.basis;
    IF d.lo IS NULL THEN SELECT * INTO d FROM public.stated_length(words[n]); mins := mins || d.dmin; maxs := maxs || d.dmax; t := t || '⟦N' || n || '⟧';
    ELSE mins := mins || NULL::integer; maxs := maxs || NULL::integer;
      t := t || '⟦' || CASE WHEN d.basis = 'relative_to_posted_at' THEN 'A' WHEN d.prec IN ('day', 'month') OR words[n] ~* '^(?:around|about|circa|approximately|roughly)' THEN 'M' ELSE 'D' END || n || '⟧'; END IF;
    t := t || split_part(w, chr(2), 2);
  END LOOP;
  IF n = 0 AND (my IS NULL OR p_relation = 'shop') THEN RETURN; END IF;

  -- a shop: the day of the work
  IF p_relation = 'shop' THEN
    re := '\m(?:i|we|our shop|my shop) (?:(?:personally|actually|originally|previously|also|had) )*(?:worked on|serviced|painted|repainted|maintained|repaired|inspected) ' || car || ' ' || gap || '*?' || at_;
    m := regexp_match(t, re, 'i'); IF m IS NULL THEN RETURN; END IF; i := coalesce(m[1], m[2])::integer;
    IF los[i] > p_said_on OR his[i] < oldest THEN RETURN; END IF;
    s_a := regexp_instr(t, re, 1, 1, 0, 'i'); s_b := regexp_instr(t, re, 1, 1, 1, 'i');
    says := 'at'; prec := precs[i]; basis := bases[i]; se := los[i]; sl := least(his[i], p_said_on); ee := se; el := sl;
  ELSE
    -- 1. from 1985 to 1990
    IF NOT shut AND n > 0 THEN
      re := held || '[^.!?;⟦]*?(?:⟦N[0-9]+⟧)?(?:[.!,]? (?=(?:from|between)\M|⟦))?(?:\m(?:from|between|in|for) |\( ?| )*⟦[DM]([0-9]+)⟧(?:' || until || '⟦[DM]([0-9]+)⟧|(?:-|–)([0-9]{2})(?![0-9/]))';
      m := regexp_match(t, re, 'i');
      IF m IS NOT NULL THEN
        i := m[1]::integer; e_lo := NULL;
        IF m[2] IS NOT NULL THEN j := m[2]::integer; e_lo := los[j]; e_hi := his[j]; q := precs[j];
        ELSIF extract(year FROM los[i])::integer % 100 < m[3]::integer THEN e_lo := make_date(extract(year FROM los[i])::integer / 100 * 100 + m[3]::integer, 1, 1); e_hi := (e_lo + interval '1 year - 1 day')::date; q := 'year'; END IF;
        IF los[i] <= e_hi AND los[i] <= p_said_on AND e_lo <= p_said_on AND e_hi >= oldest THEN
          s_a := regexp_instr(t, re, 1, 1, 0, 'i'); s_b := regexp_instr(t, re, 1, 1, 1, 'i'); says := 'span'; basis := bases[i];
          prec := CASE WHEN 'decade' IN (precs[i], q) THEN 'decade' WHEN 'year' IN (precs[i], q) THEN 'year' WHEN 'month' IN (precs[i], q) THEN 'month' ELSE precs[i] END;
          se := los[i]; el := least(e_hi, p_said_on); sl := least(his[i], el); ee := greatest(e_lo, se);
        END IF;
      END IF;
    END IF;

    IF says IS NULL THEN
      -- 2. when they got it
      FOREACH re IN ARRAY ARRAY[
        who || '(?:(?:' || got || '|picked(?= (?:it|her|him|this|the) [a-z0-9 ]{0,24}\mup\M)) ' || car || '(?! (?:running|started|ready|fixed|painted|registered|inspected|smogged|titled|restored|going|done|tuned|serviced|detailed|aligned|appraised|to (?:run|start))\M)(?: |, ?| ?(?=\())\(?' || gap || '*?|'
          || got0 || ' (?:(?=(?:from|at|on|off|through|via|here|back|directly) |(?:brand )?(?:new|used),? (?:from|at|in|on|by|here|back) )' || gap || '*?|))' || at_,                                        -- I bought it from a friend in 2016, two years ago
        '(?:(?:^|[.!?,;(] |\m(?:and|then|but|back|so) )(?:' || at_ || '),? |' || at_ || ',? when )' || who || got || ' ' || car,                                                                                    -- in 2016 I bought it
        '(?:(?:' || held || '|' || hands || '),?|(?:' || who || '|(?:^|[.!?] ))(?:owned|had|kept|enjoyed) ' || car || ' ' || gap || '*?) ?(?:ever )?since (?:(?:the|back in|(?:brand )?new in) )*⟦[DM]([0-9]+)⟧',   -- I have owned this car since 2003
        held || '(?:,? ?\(?|(?:,| for)* ⟦N[0-9]+⟧ )\m(?:from|beginning|starting)(?: (?:in|on|approximately|approx\.?|sometime))* ?⟦[DM]([0-9]+)⟧(?! ?(?:-|–|—|(?:to|until|till?|thru|through)\M))',                                                                -- I owned it from 1979; for a few years beginning about 1990
        CASE WHEN kin THEN '\m(?:bought|purchased|ordered|acquired|owned)(?: brand)?(?: new)? by (?:my|our) (?:[a-z]+ )?' || rel || ' ' || gap || '*?' || at_                        -- purchased by my father brand new in 1965
             ELSE '(?:^|[.!?] )(?:' || bare || ')(?! by\M) (?:' || car || ' )?' || gap || '*?' || at_ END,                                                          -- Bought it in 2016.
        CASE WHEN kin THEN NULL ELSE '\m(?:i|we)(?:[''’]m|[''’]re|[''’]ve| am| are| was| were| have| owned| bought)\M(?:(?!\m(?:he|she|they|who|his|her|their|previous|prior|former|last|client|customer|current|father|dad|husband|wife|wheels?|tires?|engine)\M)[^.!?;⟦])*?[,(–—-] ?(?:having )?(?:'
                     || bare || ')(?! by\M) (?:' || car || ' )?' || gap || '*?' || at_ END,                                                                    -- I'm the second owner, having purchased it in 2016
        CASE WHEN kin THEN NULL ELSE '\m(?:after|since|upon|when) (?:first |originally )?(?:purchasing|buying|acquiring|inheriting) ' || car || ' ' || gap || '*?' || at_ END] -- after purchasing the car in 1988
      LOOP
        EXIT WHEN n = 0; CONTINUE WHEN re IS NULL;                        -- without a date only "bought it new" is left
        m := regexp_match(t, re, 'i'); CONTINUE WHEN m IS NULL OR regexp_instr(t, re, 1, 1, 1, 'i') - regexp_instr(t, re, 1, 1, 0, 'i') > 220; i := coalesce(m[1], m[2], m[3], m[4])::integer;
        CONTINUE WHEN los[i] > p_said_on OR his[i] < oldest;
        s_a := regexp_instr(t, re, 1, 1, 0, 'i'); s_b := regexp_instr(t, re, 1, 1, 1, 'i'); s_lo := greatest(los[i], oldest); s_hi := his[i]; s_prec := precs[i]; s_basis := bases[i];
        m := regexp_match(substring(t FROM s_b FOR 14), '^ ?(?:or|/|-|–) ?⟦[DM]([0-9]+)⟧'); j := m[1]::integer;
        IF his[j] > s_hi AND los[j] - s_lo < 1500 THEN s_hi := his[j]; s_b := s_b + strpos(substring(t FROM s_b), '⟧'); END IF;
        s_hi := least(s_hi, p_said_on); EXIT;
      END LOOP;
      -- bought it new: about the model year
      IF s_lo IS NULL AND my IS NOT NULL AND make_date(my - 1, 7, 1) <= p_said_on THEN
        re := who || '(?:bought|purchased|ordered|acquired) (?:it|this|her|him|(?:this|the)(?: (?!(?:used|instead|of|from|with|and|but|by|at|in|for|as|to|a|an|the|its?)\M)[a-z0-9''’-]+){1,4}?) (?:brand )?new\M(?! (?:york|jersey|mexico|hampshire|england|orleans|zealand|haven|tires?|wheels?|top|battery|parts?|engine|cars?|trucks?|vehicles?|dealer|owner|to (?:me|him|her)))|'
                      || '(?:' || held || '|' || hands || ')(?: ' || car || ')?,? (?:ever )?since (?:(?:it|she|he) was )?(?:brand )?new\M(?! (?:york|jersey|mexico|hampshire|england|orleans|zealand|haven|tires?|wheels?|top|battery|parts?|engine|paint|owner|dealer))|'
                      || CASE WHEN kin THEN who || 'was the original (?:owner|buyer|purchaser)\M' ELSE '\m(?:(?:i|we)(?:[’'']m| am| was| were)? (?:actually )?' || CASE WHEN shut THEN '' ELSE '|as ' END || ')the original (?:owners?|buyers?|purchasers?)\M|(?:^|[.!?] ?)original owner here\M' END;
        a := regexp_instr(t, re, 1, 1, 0, 'i');
        IF a > 0 THEN s_a := a; s_b := regexp_instr(t, re, 1, 1, 1, 'i'); s_lo := make_date(my - 1, 7, 1); s_hi := least(make_date(my + 1, 12, 31), p_said_on); s_prec := 'year'; s_basis := 'source_explicit'; v_new := true; END IF;
      END IF;

      -- 3. when they let it go
      IF NOT shut AND n > 0 THEN
        FOREACH re IN ARRAY ARRAY[
          who || '(?:sold|traded) (?:' || car || '(?: |, ?)' || gap || '*?|(?=(?:back|to|on|at|here|through) )' || gap || '*?|)' || at_,                                                               -- I sold it to a dealer in 2004
          '(?:(?:^|[.!?,;(] |\m(?:and|then|but|back|so) )(?:' || at_ || '),? |' || at_ || ',? when )' || who || 'sold (?:it|her|him|this|the)\M',
          '(?:' || held || '|' || who || '[^.!?;⟦]{0,60}?\m(?:drove|kept|enjoyed) ' || car || ')[^.!?;⟦]*?\m(?:until|till?|til) (?:(?:the|in) )*⟦[DMA]([0-9]+)⟧',                                                              -- owned it until 2009
          who || '(?:owned|had|bought|purchased|drove|kept)\M[^.!?;]*?\mand (?:then |eventually |finally )?sold (?:' || car || ' )?' || gap || '*?' || at_, -- owned it for 15 years and sold it last year
          held || '[^.!?;⟦]*?\mand (?:then |eventually |finally |later |just )?sold (?:' || car || ' )?' || gap || '*?' || at_,                                       -- I was the second owner and sold it in 1997
          '(?:^|[.!?] |, (?:and |then )?)sold (?:' || car || ' )?' || gap || '*?' || at_]                                                                         -- Sold it in the fall of '15.
        LOOP
          m := regexp_match(t, re, 'i'); CONTINUE WHEN m IS NULL OR regexp_instr(t, re, 1, 1, 1, 'i') - regexp_instr(t, re, 1, 1, 0, 'i') > 220; i := coalesce(m[1], m[2], m[3], m[4])::integer;
          CONTINUE WHEN los[i] > p_said_on OR his[i] < oldest OR his[i] < s_lo;
          e_a := regexp_instr(t, re, 1, 1, 0, 'i'); e_b := regexp_instr(t, re, 1, 1, 1, 'i'); e_lo := los[i]; e_hi := his[i];
          m := regexp_match(substring(t FROM e_b FOR 14), '^ ?(?:or|/|-|–) ?⟦[DM]([0-9]+)⟧'); j := m[1]::integer;
          IF his[j] > e_hi AND los[j] - e_lo < 1500 THEN e_hi := his[j]; e_b := e_b + strpos(substring(t FROM e_b), '⟧'); END IF;
          e_hi := least(e_hi, p_said_on);
          IF s_prec IS NULL THEN s_prec := precs[i]; s_basis := bases[i]; END IF; EXIT;
        END LOOP;
        IF e_a IS NULL THEN e_lo := NULL; e_hi := NULL; END IF;
      END IF;

      -- 4. how long: it dates the start for whoever still has it, and for anybody else once the end is known
      re := '(?:' || held || '|\m(?:has|have|had|(?:it|she|he|car|that|this|we|i)[''’](?:s|ve|d)) (?:now |also |only |always )?(?:been )?' || hands || '|(?:' || who || '|(?:^|[.!?] ))(?:owned|kept|enjoyed) ' || car || ' ' || gap || '*?(?= for ))(?:,? ?(?:(?:now|also|just|only|previously|personally|together|proudly|for|over|the|my|approx\.?|~) ?)*)⟦N([0-9]+)⟧(?! (?:old|later|earlier|before|prior|after)\M)|\m(?:my|our) (?:[a-z]+ ){0,2}⟦N([0-9]+)⟧ of (?:ownership|owning)\M|⟦N([0-9]+)⟧ of (?:my|our) (?:ownership|owning)\M';
      IF n > 0 THEN m := regexp_match(t, re, 'i'); l_i := coalesce(m[1], m[2], m[3])::integer; END IF;
      IF shut AND coalesce(maxs[l_i] < 700, false) AND substring(t FROM regexp_instr(t, re, 1, 1, 0, 'i') FOR 12) ~* '^\W*(?:i|we) (?:only )?(?:had|owned|kept|enjoyed)' THEN l_i := NULL; END IF;
      IF mins[l_i] IS NOT NULL THEN
        a := regexp_instr(t, re, 1, 1, 0, 'i'); b := regexp_instr(t, re, 1, 1, 1, 'i'); dmin := mins[l_i]; dmax := maxs[l_i];
        still := shut OR kin AND substring(t FROM a FOR b - a) ~* '^\W*(?:has|have|[a-z]+[''’](?:s|ve)) (?:now |also |only |always )?been\M';   -- it has been in the family for thirty years, so it still is
        IF s_lo IS NULL AND (still OR e_lo IS NOT NULL) THEN
          s_lo := greatest(coalesce(e_lo, p_said_on) - dmax, oldest); s_hi := coalesce(e_hi, p_said_on) - dmin;
          IF s_lo > s_hi THEN s_lo := NULL; s_hi := NULL; dmin := NULL; dmax := NULL; ELSE s_a := a; s_b := b; s_prec := 'duration'; s_basis := CASE WHEN still THEN 'duration_to_posted_at' ELSE s_basis END; END IF;
        ELSIF s_lo IS NULL THEN e_a := a; e_b := b; s_prec := 'duration'; s_basis := 'source_explicit';
        ELSIF NOT still AND e_lo IS NULL AND NOT v_new AND s_lo + dmin <= p_said_on AND greatest(s_b, b) - least(s_a, a) <= 300 THEN e_a := a; e_b := b; e_lo := s_lo + dmin; e_hi := least(s_hi + dmax, p_said_on);
        ELSE dmin := NULL; dmax := NULL; END IF;
      END IF;

      IF s_lo IS NOT NULL OR e_lo IS NOT NULL THEN
        says := CASE WHEN s_lo IS NOT NULL AND e_lo IS NOT NULL THEN 'span' WHEN v_new THEN 'new' WHEN s_lo IS NOT NULL THEN 'start' ELSE 'end' END;
        prec := s_prec; basis := s_basis; se := s_lo; sl := CASE WHEN s_lo IS NOT NULL THEN least(s_hi, e_hi) END; ee := CASE WHEN e_lo IS NOT NULL THEN greatest(e_lo, s_lo) END; el := e_hi;
        s_a := least(s_a, e_a); s_b := greatest(s_b, e_b);
      ELSE
        -- 5. owned it back in the 80s: had it at some time in it, so got it before its end and let it go after its beginning
        IF NOT shut AND n > 0 THEN
          re := held || '[^.!?;⟦]*?' || at_; m := regexp_match(t, re, 'i');
          IF m IS NOT NULL THEN
            i := coalesce(m[1], m[2])::integer;
            IF los[i] <= p_said_on AND his[i] >= oldest THEN
              s_a := regexp_instr(t, re, 1, 1, 0, 'i'); s_b := regexp_instr(t, re, 1, 1, 1, 'i'); says := 'during'; prec := precs[i]; basis := bases[i]; dmin := NULL; dmax := NULL;
              sl := least(his[i], p_said_on); se := least(oldest, sl); ee := los[i]; el := p_said_on;
            END IF;
          END IF;
        END IF;
        IF says IS NULL AND dmin IS NOT NULL THEN says := 'length'; prec := s_prec; basis := s_basis; s_a := e_a; s_b := e_b; END IF;
      END IF;
    END IF;
  END IF;
  IF says IS NULL THEN RETURN; END IF;
  -- the marks turn back into the words that were there, and the words into the exact stretch of the source, its white space included
  q := substring(t FROM s_a FOR s_b - s_a);
  FOR i IN 1..n LOOP q := regexp_replace(q, '⟦[DMAN]' || i || '⟧', replace(words[i], '\', '\\')); END LOOP;
  q := regexp_replace(q, '^(?:owner |[ .,;!?)(–—-]+)', '');
  quote := public.exact_source_words(p_text, q);
  IF quote IS NULL THEN RETURN; END IF;
  RETURN NEXT;
END $fn$;

COMMENT ON FUNCTION public.stated_length(text) IS
  'How many days a length of time in words can mean ("about ten years", "a couple of months"). A round number is read as a round number: a year either way up to four, two from five, five from twenty.';
COMMENT ON FUNCTION public.stated_days(text, date) IS
  'The first and last day a date in words can mean, seen from the day it was said ("Oct ''88", "the early 90s", "two years ago"). prec and basis are those of ownership_claim_v1.';
COMMENT ON FUNCTION public.stated_tenure(text, date, text, integer) IS
  'When somebody had a car, from words that are known to be about their own time with it: for family the relative''s time, for a shop the day of the work. says: start, new (bought it new: about the model year), end, span, during (had it at some time in it), length (how long, not when) or at. Bounds are pairs of days, never later than the day it was said; the quote is exact. No row when the text does not say.';

-- Most comments end at this test. The words are those the rules were measured behind. Whose hands a car is in (in my garage, in our name, been with us) was tried as well: 142 more
-- texts in 97,302, and none of them says since when for this car.
CREATE OR REPLACE FUNCTION public.may_state_ownership(p_text text) RETURNS boolean
LANGUAGE sql IMMUTABLE PARALLEL SAFE SET search_path = pg_catalog, public AS $fn$
  SELECT coalesce(p_text ~* '\y(own|owned|owner|owners|ownership|bought|buyer|purchased|acquired|inherited|sold|selling|seller|consign|had (it|this|her|him)|got (it|this|her|him)|picked (it|this|her|him) up|my old|my (late |grand)?(dad|father|mom|mother|grandpa|granddad|grandma|uncle|aunt|brother|sister|wife|husband|son|daughter|cousin|parents|family|friend|buddy|neighbou?r|boss|shop|car|truck|daily)|remember|recall|(seen|saw) (this|it)|knew|worked on|restored|serviced|rebuilt|painted|maintained|won this|new owner|winner|winning bidder|years with)\y', false)
$fn$;
COMMENT ON FUNCTION public.may_state_ownership(text) IS 'Whether a text has any word stated_ownership_claims could start from. False for about three comments in four.';

CREATE OR REPLACE FUNCTION public.stated_ownership_claims(p_text text, p_said_on date, p_is_seller boolean, p_model_year integer DEFAULT NULL)
RETURNS TABLE (relation text, relation_detail text, rule_key text, pattern_id integer, words text, says text, window_precision text, window_basis text, window_quote text,
  start_earliest date, start_latest date, end_earliest date, end_latest date, days_min integer, days_max integer)
LANGUAGE sql STABLE PARALLEL SAFE SET search_path = pg_catalog, public AS $fn$
  WITH squeezed AS MATERIALIZED (
    SELECT public.squeeze_blanks(p_text) AS u WHERE public.may_state_ownership(p_text)
  ), hit AS MATERIALIZED (
    -- for each thing the words can make of the speaker, one rule: one that is not refused before one that is, then by rank
    SELECT DISTINCT ON (r.field_hint) r.field_hint AS relation, r.rule_key, r.id AS pattern_id, r.needs_window, t.u, p.pos, p.stop - p.pos AS len,
           r.refuse_pattern, r.refuse_within,
           r.refuse_pattern IS NOT NULL AND NOT r.needs_window AND substring(t.u FROM greatest(1, p.pos - r.refuse_within) FOR r.refuse_within * 2 + p.stop - p.pos) ~* r.refuse_pattern AS refused
      FROM squeezed t
      JOIN public.evidence_claim_patterns r ON r.claim_kind = 'ownership_relation' AND r.active AND r.speaker = CASE WHEN p_is_seller THEN 'seller' ELSE 'not_seller' END AND t.u ~* r.pattern
     CROSS JOIN LATERAL (SELECT regexp_instr(t.u, r.pattern, 1, 1, 0, 'i') AS pos, regexp_instr(t.u, r.pattern, 1, 1, 1, 'i') AS stop) p
     ORDER BY r.field_hint, refused, r.rank
  )
  SELECT h.relation, d.detail, h.rule_key, h.pattern_id, x.words, w.says, coalesce(w.prec, 'none'), coalesce(w.basis, 'none'), w.quote, w.se, w.sl, w.ee, w.el, w.dmin, w.dmax
    FROM hit h
    LEFT JOIN LATERAL public.stated_tenure(p_text, p_said_on, h.relation, p_model_year) w ON true
    -- where the claim stands: the rule's own words, or for a rule that needs a date the words with the date
   CROSS JOIN LATERAL (SELECT CASE WHEN h.needs_window THEN strpos(h.u, public.squeeze_blanks(w.quote)) ELSE h.pos END AS pos,
                              CASE WHEN h.needs_window THEN length(public.squeeze_blanks(w.quote)) ELSE h.len END AS len) c
    -- and its whole sentence, 240 characters each way at most
   CROSS JOIN LATERAL (SELECT right(left(h.u, c.pos - 1), 240) AS before, substring(h.u FROM c.pos FOR c.len) AS said, substring(h.u FROM c.pos + c.len FOR 240) AS after) s
   CROSS JOIN LATERAL (SELECT public.exact_source_words(p_text,
       CASE WHEN s.before ~ '[.!?]["”’)]? ' THEN regexp_replace(s.before, '^.*[.!?]["”’)]? ', '') WHEN c.pos > 241 THEN regexp_replace(s.before, '^[^ ]* ', '') ELSE s.before END
       || s.said
       || coalesce(regexp_substr(s.after, '^.*?[.!?]+["”’)]?(?= |$)'), CASE WHEN length(s.after) = 240 THEN regexp_replace(s.after, ' [^ ]*$', '') ELSE s.after END)) AS words) x
   CROSS JOIN LATERAL (SELECT CASE h.relation
       WHEN 'owner_current' THEN CASE WHEN p_is_seller THEN 'seller' END
       WHEN 'owner_past' THEN CASE WHEN w.says = 'new' OR s.said ~* '\moriginal owner' THEN 'original_owner' END
       WHEN 'family' THEN CASE WHEN s.said ~* '\min[ -]?laws?\M' OR s.after ~* '^[’'']s ' THEN NULL WHEN s.said ~* '\mgrand' THEN 'grandparent' WHEN s.said ~* '\m(?:step[ -]?)?(?:dad|daddy|father|pop|mom|mother|parent)s?\M' THEN 'parent'
                               WHEN s.said ~* '\m(?:brother|sister)' THEN 'sibling' WHEN s.said ~* '\m(?:wife|husband)' THEN 'spouse' WHEN s.said ~* '\m(?:son|daughter)' THEN 'child' END
       WHEN 'shop' THEN CASE WHEN s.said ~* 'paint' THEN 'painter' WHEN s.said ~* 'inspected' THEN 'inspector' WHEN s.said ~* 'serviced|maintained|repaired|wrenched' THEN 'mechanic' END END AS detail) d
   WHERE NOT h.refused AND x.words IS NOT NULL
     AND (NOT h.needs_window OR w.says IS NOT NULL AND (h.refuse_pattern IS NULL OR substring(h.u FROM greatest(1, c.pos - h.refuse_within) FOR h.refuse_within * 2 + c.len) !~* h.refuse_pattern))
$fn$;
COMMENT ON FUNCTION public.stated_ownership_claims(text, date, boolean, integer) IS
  'The ownership claims one comment makes about the car it stands under: at most one for each relation of ownership_claim_v1. words is the sentence, exact. The window is in the terms of that contract (precision none and no bounds when the words carry no date). The rules are the active rows of evidence_claim_patterns of kind ownership_relation. Reads only what it is given; lands nothing.';

DO $acl$
DECLARE f text;
BEGIN
  FOREACH f IN ARRAY ARRAY['public.squeeze_blanks(text)', 'public.exact_source_words(text, text)', 'public.stated_length(text)', 'public.stated_days(text, date)',
    'public.stated_tenure(text, date, text, integer)', 'public.may_state_ownership(text)', 'public.stated_ownership_claims(text, date, boolean, integer)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role', f);
  END LOOP;
END $acl$;
COMMIT;

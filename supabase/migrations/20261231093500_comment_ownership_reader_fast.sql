-- The reader of ownership claims in comments does the same with a quarter of the work.
--
-- Before it is run over every comment there is (25.6 million rows, 15.2 million with words of their own), its cost was measured by function and by pattern. The words were
-- not what took the time: preparing the patterns was. A session of the server keeps 32 prepared patterns. The reader used more than forty, some of them 7,000 to 10,000
-- characters long, and preparing one of those takes 10 to 20 ms on a laptop. So the long ones fell out and were prepared again, for one comment in four.
--
-- What changes, and no answer does:
--   * a long pattern is tried only on a text that holds the few words the pattern cannot do without: "since" and a date, "sold", "until", a length of time
--   * a match is found and placed with one prepared pattern, not two
--   * a year alone, which most dates are, is read without a pattern, and the other forms of a date only where their signs stand
--   * the quote is cut out without a pattern made of its own words, unless the comment has stray blanks (119 of 246,625 had)
--   * evidence_claim_patterns.needs_any: the words a rule cannot do without stand on its row, and the rule is tried only where one of them is
--
-- Measured on 2026-12-31 on one machine, one process, on the comments that pass the first test (may_state_ownership), one in twenty of the random sample the rules were made
-- on: 2,754 by sellers 12.6 s before, 2.9 s now; 8,561 by others 6.7 s before, 1.3 s now.
-- The same answers, old beside new: 2,454 claims from 246,625 comments, every column; stated_tenure on 20,761 comments for each of the four relations, whatever the rules
-- say of them; 58,322 made-up dates and lengths, on two days; 88,740 quotes from texts with and without stray blanks. Not one differs.
--
-- Contract: supabase/sql/test_comment_ownership_reader.sql. Undo: supabase/rollbacks/20261231093500_comment_ownership_reader_fast_down.sql (the five bodies of 20261231081500 and the column).
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

DO $guard$
DECLARE
  -- each body as 20261231081500 left it, and as this file leaves it
  v_known constant jsonb := '{
    "exact_source_words": ["ea98056909b7bc58e319df8490ef287c", "9842ff4ce3747700907c2f674b9042b1"],
    "stated_length": ["b931cc646e677bb101f84ed30fc008de", "c1d0e9edcd11cd5547775aad4a87a1d8"],
    "stated_days": ["ae0bca525e9ac8fad6d4e7b5cca96368", "1199b9e960fb79b5ef2c05a1064204aa"],
    "stated_tenure": ["1be9126c8111db569637f143140ec8a4", "74d277101971966ffdd9fdd590d8ca92"],
    "stated_ownership_claims": ["6ce1f6403f273ea4f6954754e5b55f08", "ce2a2d6fd2cc0808aef991249ea4eabf"]
  }';
  r record;
BEGIN
  FOR r IN SELECT k.key AS name, k.value AS hashes, (SELECT md5(p.prosrc) FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = k.key) AS live FROM jsonb_each(v_known) k LOOP
    IF r.live IS NULL OR NOT r.hashes ? r.live THEN
      RAISE EXCEPTION '% is not the function this file was measured against (md5 %): measure again on the live one', r.name, r.live;
    END IF;
  END LOOP;
END $guard$;

-- 1. The words a rule cannot do without ---------------------------------------------------------------------------------
ALTER TABLE public.evidence_claim_patterns ADD COLUMN IF NOT EXISTS needs_any text[];
COMMENT ON COLUMN public.evidence_claim_patterns.needs_any IS
  'ownership_relation: the rule is tried only on a text that holds one of these, in small letters and written as for LIKE. They must be words the pattern cannot match without: a rule whose pattern changes gets them looked at again. Null: the rule is tried on every text.';
UPDATE public.evidence_claim_patterns p SET needs_any = n.needs_any FROM (VALUES
  ('past-owner-of-this', ARRAY['%owner of this%', '%owners of this%', '%seller of this%']),
  ('previous-owner', ARRAY['%previous owner%', '%prior owner%', '%former owner%', '%past owner%', '%time owner%']),
  ('owned-this', ARRAY['%owned this%', '%to own this%']),
  ('sold-this', ARRAY['%sold this%', '%sold it to %', '%sold her to %', '%sold him to %', '%sold the % to %']),
  ('this-was-my-car', ARRAY['%this was my %', '%this used to be my %', '%my old %']),
  ('family-had-this', ARRAY['%my % owned this%', '%my % bought this%', '%my % sold this%', '%my % ordered this%', '%my % purchased this%', '%my % acquired this%', '%my % inherited this%', '%my % restored this%', '%this was my %', '%this is my %', '%this used to be my %', '%actually my %', '%originally my %', '%once my %', '%in my family%', '%in our family%']),
  ('worked-on-this', ARRAY['%worked on this%', '%serviced this%', '%painted this%', '%maintained this%', '%repaired this%', '%inspected this%', '%wrenched on this%']),
  ('sellers-family-had-it', ARRAY['%my %dad%', '%my %father%', '%my %pop%', '%my %mom%', '%my %mother%', '%my %grand%', '%my %uncle%', '%my %aunt%', '%my %brother%', '%my %sister%', '%my %wife%', '%my %husband%', '%my %son%', '%my %daughter%', '%my %cousin%', '%my %parents%', '%my %nephew%', '%my %niece%', '%my family%', '%our family%'])
) n(rule_key, needs_any) WHERE p.claim_kind = 'ownership_relation' AND p.rule_key = n.rule_key AND p.active;

-- 2. The quote -------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.exact_source_words(p_source text, p_words text) RETURNS text
LANGUAGE sql IMMUTABLE PARALLEL SAFE SET search_path = pg_catalog, public AS $fn$
  -- a source without a stray blank has the words as they are; only another one needs a pattern made of them
  SELECT CASE WHEN btrim(p_source) = public.squeeze_blanks(p_source) THEN CASE WHEN strpos(p_source, btrim(p_words)) > 0 THEN btrim(p_words) END ELSE regexp_substr(p_source, replace(regexp_replace(btrim(p_words), '([^[:alnum:] ])', '\\\1', 'g'), ' ', '[\s\u00A0\u202F\u200B\uFEFF]+')) END
$fn$;

-- 3. A length of time, a date, and when it began and ended ------------------------------------------------------------------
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
  a := CASE WHEN m[1] IN ('a', 'an') THEN 1 WHEN m[1] = 'thirty' THEN 30 WHEN m[1] = 'forty' THEN 40 WHEN m[1] = 'fifty' THEN 50 WHEN m[1] LIKE ANY (ARRAY['%½', '%1/2']) THEN regexp_replace(m[1], ' ?(?:½|1/2)$', '.5')::numeric WHEN strpos('0123456789', left(m[1], 1)) > 0 THEN m[1]::numeric ELSE array_position(names, m[1]) END;
  b := CASE WHEN m[2] IS NULL THEN a WHEN m[2] LIKE ANY (ARRAY['%½', '%1/2']) THEN regexp_replace(m[2], ' ?(?:½|1/2)$', '.5')::numeric WHEN strpos('0123456789', left(m[2], 1)) > 0 THEN m[2]::numeric ELSE array_position(names, m[2]) END;
  IF a IS NULL OR a = 0 OR b IS NULL OR b < a THEN RETURN; END IF;
  IF u = 3652 THEN a := a * 10; b := b * 10; u := 365; far := true; END IF;      -- a decade is about ten years, not one of something
  pad := CASE WHEN u IN (30, 7) THEN greatest(1, round(a / 3)) WHEN a >= 20 THEN 5 WHEN a >= 5 THEN 2 ELSE 1 END;
  dmin := greatest(0, round((a - pad) * u))::integer; dmax := round((b + pad) * u)::integer;
  IF w LIKE ANY (ARRAY['%over%', '%more than%', '%at least%', '%plus%', '%+%']) AND w ~ '\m(?:over|more than|at least|plus)\M|\+' THEN dmin := round(a * u * 0.95)::integer; IF far THEN dmax := round((b + 10) * u)::integer; END IF; END IF;
  IF w LIKE ANY (ARRAY['%almost%', '%nearly%', '%under%', '%less than%', '%close to%']) AND w ~ '\m(?:almost|nearly|under|less than|close to)\M' THEN dmax := round(b * u * 1.05)::integer; END IF;
  RETURN NEXT;
END $fn$;

CREATE OR REPLACE FUNCTION public.stated_days(p_words text, p_said_on date)
RETURNS TABLE (lo date, hi date, prec text, basis text)
LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE SET search_path = pg_catalog, public AS $fn$
DECLARE
  w constant text := lower(public.squeeze_blanks(p_words)); m text[]; y integer; mo integer; dd integer; l record; part text;
  now_y constant integer := extract(year FROM p_said_on)::integer;
  mons constant text[] := ARRAY['jan','feb','mar','apr','may','jun','jul','aug','sep','oct','nov','dec'];
  near boolean;
BEGIN
  basis := 'source_explicit';
  -- a year alone, which most dates are
  IF length(w) = 4 AND left(w, 2) IN ('19', '20') AND translate(right(w, 2), '0123456789', '') = '' THEN
    lo := make_date(w::integer, 1, 1); hi := make_date(w::integer, 12, 31); prec := 'year'; RETURN NEXT; RETURN;
  END IF;
  -- 10/21/20, 9/3/2026
  IF w LIKE ANY (ARRAY['%/%', '%-%']) THEN m := regexp_match(w, '(?<![0-9/])([0-9]{1,2})[/-]([0-9]{1,2})[/-]((?:19|20)?[0-9]{2})(?![0-9/])'); END IF;
  IF m IS NOT NULL THEN
    y := m[3]::integer; IF y < 100 THEN y := y + CASE WHEN y <= now_y - 2000 THEN 2000 ELSE 1900 END; END IF;
    IF m[1]::integer BETWEEN 1 AND 12 AND m[2]::integer BETWEEN 1 AND 31 THEN mo := m[1]; dd := m[2];
    ELSIF m[2]::integer BETWEEN 1 AND 12 AND m[1]::integer BETWEEN 13 AND 31 THEN mo := m[2]; dd := m[1]; ELSE RETURN; END IF;
    lo := make_date(y, mo, 1); lo := lo + least(dd, extract(day FROM lo + interval '1 month - 1 day')::integer) - 1; hi := lo; prec := 'day'; RETURN NEXT; RETURN;
  END IF;
  -- 6/2015
  IF w LIKE '%/%' THEN m := regexp_match(w, '(?<![0-9/])(1[0-2]|0?[1-9])/((?:19|20)[0-9]{2})(?![0-9/])'); END IF;
  IF m IS NOT NULL THEN
    lo := make_date(m[2]::integer, m[1]::integer, 1); hi := (lo + interval '1 month - 1 day')::date; prec := 'month'; RETURN NEXT; RETURN;
  END IF;
  -- the 80s, the late 1990's, mid-90s
  IF w LIKE '%0%s%' THEN m := regexp_match(w, '((?:19|20)?)[''’]?([0-9])0[''’]?s\M'); END IF;
  IF m IS NOT NULL THEN
    y := CASE WHEN m[1] <> '' THEN m[1]::integer * 100 WHEN m[2]::integer <= 2 THEN 2000 ELSE 1900 END + m[2]::integer * 10; part := coalesce(substring(w FROM '\m(early|mid|late)\M'), '');
    lo := make_date(y + CASE part WHEN 'mid' THEN 3 WHEN 'late' THEN 6 ELSE 0 END, 1, 1); hi := make_date(y + CASE part WHEN 'early' THEN 3 WHEN 'mid' THEN 6 ELSE 9 END, 12, 31);
    prec := 'decade'; RETURN NEXT; RETURN;
  END IF;
  -- March of this year
  IF w LIKE ANY (ARRAY['%this year%', '%last year%']) THEN m := regexp_match(w, '\m(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?,? ?(?:[0-9]{1,2}(?:st|nd|rd|th)? ?)?(?:of )?(this|last) year'); END IF;
  IF m IS NOT NULL THEN
    lo := make_date(now_y - CASE WHEN m[2] = 'last' THEN 1 ELSE 0 END, array_position(mons, m[1]), 1); hi := (lo + interval '1 month - 1 day')::date;
    prec := 'month'; basis := 'relative_to_posted_at'; RETURN NEXT; RETURN;
  END IF;
  -- June 2015, Aug. 14th, 2020, May 4,1993, the early spring of 1998, late 2018, 2003, Oct '88
  IF translate(w, '0123456789', '') <> w THEN m := regexp_match(w, '(?:\m(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?,? *(?:of )?(?:([0-9]{1,2})(?:st|nd|rd|th)?,? *)?(?:of )?)?(?:(?<![0-9.$])((?:19|20)[0-9]{2})|[''’`‘]([0-9]{2}))(?![0-9])'); END IF;
  IF m IS NOT NULL THEN
    near := lower(p_words) ~ '\m(?:around|about|circa|approximately|roughly|or so)\M|ish\M';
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
  IF w LIKE ANY (ARRAY['%last %', '%this %']) THEN m := regexp_match(w, '\m(last|this past|earlier this|this) (year|month|week|spring|summer|fall|autumn|winter)\M'); END IF;
  IF m IS NOT NULL THEN
    lo := CASE WHEN m[2] = 'year' THEN make_date(now_y - CASE WHEN m[1] = 'last' THEN 1 ELSE 0 END, 1, 1) WHEN m[2] = 'month' THEN p_said_on - 62 WHEN m[2] = 'week' THEN p_said_on - 14 WHEN m[1] = 'last' THEN p_said_on - 480 ELSE p_said_on - 365 END;
    hi := CASE WHEN m[1] = 'last' AND m[2] = 'year' THEN make_date(now_y - 1, 12, 31) ELSE p_said_on END; RETURN NEXT; RETURN;
  END IF;
  IF w NOT LIKE ALL (ARRAY['%ago%', '%back%', '%prior%']) THEN RETURN; END IF;
  SELECT * INTO l FROM public.stated_length(w);
  IF l.dmin IS NOT NULL AND w ~ '\m(?:ago|back|prior)\M' THEN lo := p_said_on - l.dmax; hi := p_said_on - l.dmin; RETURN NEXT; END IF;
END $fn$;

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
  then_who constant text := '⟦[DMA][0-9]+⟧,? (?:when )?(?:i|we|my|our|he|she|they)\M';   -- a date and then the person
  shut constant boolean := p_relation = 'owner_current';   -- whoever is selling still has it
  -- where it has been all that time: in my garage, with us; for a relative in the family
  hands constant text := CASE WHEN kin THEN '\m(?:in|under) (?:(?:my|our) (?:family|household)|the (?:same )?family)\M' ELSE '(?:\m(?:in|under) (?:my|our) (?:own |personal |private |[a-z]*heated |[a-z]+ car )?(?:garage|collection|possession|care|ownership|stable|hands|barn|shop|fleet|name' || CASE WHEN shut THEN '' ELSE '|family|household' END || ')\M|\mbeen (?:mine|ours|with (?:me|us))\M)' END;
  oldest constant date := CASE WHEN p_model_year BETWEEN 1880 AND 2100 THEN make_date(p_model_year - 1, 1, 1) ELSE p_said_on - 36525 END;
  my constant integer := CASE WHEN p_model_year BETWEEN 1880 AND 2100 THEN p_model_year END;
  t0 text; low text; has_date boolean; k integer; t text := ''; a integer; b integer; n integer := 0; re text; m text[]; i integer; j integer; w text; d record;
  words text[] := '{}'; los date[] := '{}'; his date[] := '{}'; precs text[] := '{}'; bases text[] := '{}'; mins integer[] := '{}'; maxs integer[] := '{}';
  s_a integer; s_b integer; e_a integer; e_b integer; s_i integer; e_i integer; l_i integer; s_lo date; s_hi date; e_lo date; e_hi date; s_prec text; s_basis text; v_new boolean := false; still boolean := shut; q text;
BEGIN
  -- 0. Every date, every "ago" and every length becomes one mark, so that the grammar below reads "I bought it from a friend in ⟦D1⟧"
  t0 := translate(u, '⟦⟧' || chr(1) || chr(2), '');
  IF t0 ~* '(?:19|20)[0-9]{2}|[''’`‘][0-9]{2}|[0-9][/-][0-9]|[0-9]0[''’]?s|year|yr|month|week|decade|spring|summer|fall|autumn|winter' THEN t0 := regexp_replace(t0, token, chr(1) || '\&' || chr(2), 'gi'); END IF;
  FOREACH w IN ARRAY string_to_array(t0, chr(1)) LOOP
    IF strpos(w, chr(2)) = 0 THEN t := t || w; CONTINUE; END IF;      -- the words before the first date
    n := n + 1; EXIT WHEN n > 60; words := words || split_part(w, chr(2), 1);
    IF words[n] = my::text AND t !~* '(?:\m(?:in|on|since|from|until|till?|to|of|around|about|circa|year|by|during|between|and|or|after|before)|[(,/–—-]) ?$' THEN
      t := t || words[n] || split_part(w, chr(2), 2); los := los || NULL::date; his := his || NULL::date; precs := precs || NULL::text; bases := bases || NULL::text; mins := mins || NULL::integer; maxs := maxs || NULL::integer; CONTINUE;  -- "this brown 1981 928": the model year
    END IF;
    SELECT * INTO d FROM public.stated_days(words[n], p_said_on);
    los := los || d.lo; his := his || d.hi; precs := precs || d.prec; bases := bases || d.basis;
    IF d.lo IS NULL THEN SELECT * INTO d FROM public.stated_length(words[n]); mins := mins || d.dmin; maxs := maxs || d.dmax; t := t || '⟦N' || n || '⟧';
    ELSE mins := mins || NULL::integer; maxs := maxs || NULL::integer;
      t := t || '⟦' || CASE WHEN d.basis = 'relative_to_posted_at' THEN 'A' WHEN d.prec IN ('day', 'month') OR lower(words[n]) LIKE ANY (ARRAY['around%', 'about%', 'circa%', 'approximately%', 'roughly%']) THEN 'M' ELSE 'D' END || n || '⟧'; END IF;
    t := t || split_part(w, chr(2), 2);
  END LOOP;
  IF n = 0 AND (my IS NULL OR p_relation = 'shop') THEN RETURN; END IF;
  low := lower(t); has_date := strpos(t, '⟦D') + strpos(t, '⟦M') + strpos(t, '⟦A') > 0;

  -- a shop: the day of the work
  IF p_relation = 'shop' THEN
    IF NOT has_date THEN RETURN; END IF;
    re := '(\m(?:i|we|our shop|my shop) (?:(?:personally|actually|originally|previously|also|had) )*(?:worked on|serviced|painted|repainted|maintained|repaired|inspected) ' || car || ' ' || gap || '*?' || at_ || ')';
    m := regexp_match(t, re, 'i'); IF m IS NULL THEN RETURN; END IF; i := coalesce(m[2], m[3])::integer;
    IF los[i] > p_said_on OR his[i] < oldest THEN RETURN; END IF;
    s_a := regexp_instr(t, re, 1, 1, 0, 'i', 1); s_b := s_a + length(m[1]);
    says := 'at'; prec := precs[i]; basis := bases[i]; se := los[i]; sl := least(his[i], p_said_on); ee := se; el := sl;
  ELSE
    -- 1. from 1985 to 1990
    IF NOT shut AND has_date AND t ~* '⟦[DM][0-9]+⟧(?:-?ish)?,? ?(?:[-–—]|(?:to|until|till?|thru|through|and)\M)' THEN
      re := '(' || held || '[^.!?;⟦]*?(?:⟦N[0-9]+⟧)?(?:[.!,]? (?=(?:from|between)\M|⟦))?(?:\m(?:from|between|in|for) |\( ?| )*⟦[DM]([0-9]+)⟧(?:' || until || '⟦[DM]([0-9]+)⟧|(?:-|–)([0-9]{2})(?![0-9/])))';
      m := regexp_match(t, re, 'i');
      IF m IS NOT NULL THEN
        i := m[2]::integer; e_lo := NULL;
        IF m[3] IS NOT NULL THEN j := m[3]::integer; e_lo := los[j]; e_hi := his[j]; q := precs[j];
        ELSIF extract(year FROM los[i])::integer % 100 < m[4]::integer THEN e_lo := make_date(extract(year FROM los[i])::integer / 100 * 100 + m[4]::integer, 1, 1); e_hi := (e_lo + interval '1 year - 1 day')::date; q := 'year'; END IF;
        IF los[i] <= e_hi AND los[i] <= p_said_on AND e_lo <= p_said_on AND e_hi >= oldest THEN
          s_a := regexp_instr(t, re, 1, 1, 0, 'i', 1); s_b := s_a + length(m[1]); says := 'span'; basis := bases[i];
          prec := CASE WHEN 'decade' IN (precs[i], q) THEN 'decade' WHEN 'year' IN (precs[i], q) THEN 'year' WHEN 'month' IN (precs[i], q) THEN 'month' ELSE precs[i] END;
          se := los[i]; el := least(e_hi, p_said_on); sl := least(his[i], el); ee := greatest(e_lo, se);
        END IF;
      END IF;
    END IF;

    IF says IS NULL THEN
      -- 2. when they got it. Each pattern waits for the few words it cannot do without.
      k := 0;
      FOREACH re IN ARRAY CASE WHEN has_date THEN ARRAY[
        who || '(?:(?:' || got || '|picked(?= (?:it|her|him|this|the) [a-z0-9 ]{0,24}\mup\M)) ' || car || '(?! (?:running|started|ready|fixed|painted|registered|inspected|smogged|titled|restored|going|done|tuned|serviced|detailed|aligned|appraised|to (?:run|start))\M)(?: |, ?| ?(?=\())\(?' || gap || '*?|'
          || got0 || ' (?:(?=(?:from|at|on|off|through|via|here|back|directly) |(?:brand )?(?:new|used),? (?:from|at|in|on|by|here|back) )' || gap || '*?|))' || at_,                                        -- I bought it from a friend in 2016, two years ago
        '(?:(?:^|[.!?,;(] |\m(?:and|then|but|back|so) )(?:' || at_ || '),? |' || at_ || ',? when )' || who || got || ' ' || car,                                                                                    -- in 2016 I bought it
        '(?:(?:' || held || '|' || hands || '),?|(?:' || who || '|(?:^|[.!?] ))(?:owned|had|kept|enjoyed) ' || car || ' ' || gap || '*?) ?(?:ever )?since (?:(?:the|back in|(?:brand )?new in) )*⟦[DM]([0-9]+)⟧',   -- I have owned this car since 2003
        held || '(?:,? ?\(?|(?:,| for)* ⟦N[0-9]+⟧ )\m(?:from|beginning|starting)(?: (?:in|on|approximately|approx\.?|sometime))* ?⟦[DM]([0-9]+)⟧(?! ?(?:-|–|—|(?:to|until|till?|thru|through)\M))',                                                                -- I owned it from 1979; for a few years beginning about 1990
        CASE WHEN kin THEN '\m(?:bought|purchased|ordered|acquired|owned)(?: brand)?(?: new)? by (?:my|our) (?:[a-z]+ )?' || rel || ' ' || gap || '*?' || at_                        -- purchased by my father brand new in 1965
             ELSE '(?:^|[.!?] )(?:' || bare || ')(?! by\M) (?:' || car || ' )?' || gap || '*?' || at_ END,                                                          -- Bought it in 2016.
        CASE WHEN kin THEN NULL ELSE '\m(?:i|we)(?:[''’]m|[''’]re|[''’]ve| am| are| was| were| have| owned| bought)\M(?:(?!\m(?:he|she|they|who|his|her|their|previous|prior|former|last|client|customer|current|father|dad|husband|wife|wheels?|tires?|engine)\M)[^.!?;⟦])*?[,(–—-] ?(?:having )?(?:'
                     || bare || ')(?! by\M) (?:' || car || ' )?' || gap || '*?' || at_ END,                                                                    -- I'm the second owner, having purchased it in 2016
        CASE WHEN kin THEN NULL ELSE '\m(?:after|since|upon|when) (?:first |originally )?(?:purchasing|buying|acquiring|inheriting) ' || car || ' ' || gap || '*?' || at_ END] ELSE '{}'::text[] END -- after purchasing the car in 1988
      LOOP                                                                -- without a date only "bought it new" is left
        k := k + 1;
        CONTINUE WHEN re IS NULL OR NOT CASE k WHEN 2 THEN t ~* then_who WHEN 3 THEN low LIKE '%since %⟦%' AND t ~* 'since (?:(?:the|back in|(?:brand )?new in) )*⟦[DM]'
          WHEN 4 THEN low LIKE ANY (ARRAY['%from%⟦%', '%beginning%⟦%', '%starting%⟦%']) AND t ~* '(?:from|beginning|starting)(?: (?:in|on|approximately|approx\.?|sometime))* ?⟦[DM]' WHEN 7 THEN low LIKE ANY (ARRAY['%purchasing %', '%buying %', '%acquiring %', '%inheriting %']) ELSE true END;
        re := '(' || re || ')'; m := regexp_match(t, re, 'i'); CONTINUE WHEN m IS NULL OR length(m[1]) > 220; i := coalesce(m[2], m[3], m[4], m[5])::integer;
        CONTINUE WHEN los[i] > p_said_on OR his[i] < oldest;
        s_a := regexp_instr(t, re, 1, 1, 0, 'i', 1); s_b := s_a + length(m[1]); s_lo := greatest(los[i], oldest); s_hi := his[i]; s_prec := precs[i]; s_basis := bases[i];
        m := regexp_match(substring(t FROM s_b FOR 14), '^ ?(?:or|/|-|–) ?⟦[DM]([0-9]+)⟧'); j := m[1]::integer;
        IF his[j] > s_hi AND los[j] - s_lo < 1500 THEN s_hi := his[j]; s_b := s_b + strpos(substring(t FROM s_b), '⟧'); END IF;
        s_hi := least(s_hi, p_said_on); EXIT;
      END LOOP;
      -- bought it new: about the model year
      IF s_lo IS NULL AND my IS NOT NULL AND make_date(my - 1, 7, 1) <= p_said_on
         AND t ~* '(?:bought|purchased|ordered|acquired) (?:it|this|her|him|the)\M[a-z0-9''’ -]* new\M|since (?:(?:it|she|he) was )?(?:brand )?new\M|original (?:owner|buyer|purchaser)' THEN
        re := who || '(?:bought|purchased|ordered|acquired) (?:it|this|her|him|(?:this|the)(?: (?!(?:used|instead|of|from|with|and|but|by|at|in|for|as|to|a|an|the|its?)\M)[a-z0-9''’-]+){1,4}?) (?:brand )?new\M(?! (?:york|jersey|mexico|hampshire|england|orleans|zealand|haven|tires?|wheels?|top|battery|parts?|engine|cars?|trucks?|vehicles?|dealer|owner|to (?:me|him|her)))|'
                      || '(?:' || held || '|' || hands || ')(?: ' || car || ')?,? (?:ever )?since (?:(?:it|she|he) was )?(?:brand )?new\M(?! (?:york|jersey|mexico|hampshire|england|orleans|zealand|haven|tires?|wheels?|top|battery|parts?|engine|paint|owner|dealer))|'
                      || CASE WHEN kin THEN who || 'was the original (?:owner|buyer|purchaser)\M' ELSE '\m(?:(?:i|we)(?:[’'']m| am| was| were)? (?:actually )?' || CASE WHEN shut THEN '' ELSE '|as ' END || ')the original (?:owners?|buyers?|purchasers?)\M|(?:^|[.!?] ?)original owner here\M' END;
        a := regexp_instr(t, re, 1, 1, 0, 'i');
        IF a > 0 THEN s_a := a; s_b := regexp_instr(t, re, 1, 1, 1, 'i'); s_lo := make_date(my - 1, 7, 1); s_hi := least(make_date(my + 1, 12, 31), p_said_on); s_prec := 'year'; s_basis := 'source_explicit'; v_new := true; END IF;
      END IF;

      -- 3. when they let it go
      IF NOT shut AND has_date THEN
        k := 0;
        FOREACH re IN ARRAY ARRAY[
          who || '(?:sold|traded) (?:' || car || '(?: |, ?)' || gap || '*?|(?=(?:back|to|on|at|here|through) )' || gap || '*?|)' || at_,                                                               -- I sold it to a dealer in 2004
          '(?:(?:^|[.!?,;(] |\m(?:and|then|but|back|so) )(?:' || at_ || '),? |' || at_ || ',? when )' || who || 'sold (?:it|her|him|this|the)\M',
          '(?:' || held || '|' || who || '[^.!?;⟦]{0,60}?\m(?:drove|kept|enjoyed) ' || car || ')[^.!?;⟦]*?\m(?:until|till?|til) (?:(?:the|in) )*⟦[DMA]([0-9]+)⟧',                                                              -- owned it until 2009
          who || '(?:owned|had|bought|purchased|drove|kept)\M[^.!?;]*?\mand (?:then |eventually |finally )?sold (?:' || car || ' )?' || gap || '*?' || at_, -- owned it for 15 years and sold it last year
          held || '[^.!?;⟦]*?\mand (?:then |eventually |finally |later |just )?sold (?:' || car || ' )?' || gap || '*?' || at_,                                       -- I was the second owner and sold it in 1997
          '(?:^|[.!?] |, (?:and |then )?)sold (?:' || car || ' )?' || gap || '*?' || at_]                                                                         -- Sold it in the fall of '15.
        LOOP
          k := k + 1;
          CONTINUE WHEN NOT CASE k WHEN 1 THEN low LIKE '%sold %' OR low LIKE '%traded %' WHEN 2 THEN low LIKE '%sold %' AND t ~* then_who WHEN 3 THEN t ~* '(?:until|till?|til) (?:(?:the|in) )*⟦[DMA]' WHEN 6 THEN low LIKE '%sold %'
            ELSE t ~* 'and (?:then |eventually |finally |later |just )?sold ' END;
          re := '(' || re || ')'; m := regexp_match(t, re, 'i'); CONTINUE WHEN m IS NULL OR length(m[1]) > 220; i := coalesce(m[2], m[3], m[4], m[5])::integer;
          CONTINUE WHEN los[i] > p_said_on OR his[i] < oldest OR his[i] < s_lo;
          e_a := regexp_instr(t, re, 1, 1, 0, 'i', 1); e_b := e_a + length(m[1]); e_lo := los[i]; e_hi := his[i];
          m := regexp_match(substring(t FROM e_b FOR 14), '^ ?(?:or|/|-|–) ?⟦[DM]([0-9]+)⟧'); j := m[1]::integer;
          IF his[j] > e_hi AND los[j] - e_lo < 1500 THEN e_hi := his[j]; e_b := e_b + strpos(substring(t FROM e_b), '⟧'); END IF;
          e_hi := least(e_hi, p_said_on);
          IF s_prec IS NULL THEN s_prec := precs[i]; s_basis := bases[i]; END IF; EXIT;
        END LOOP;
        IF e_a IS NULL THEN e_lo := NULL; e_hi := NULL; END IF;
      END IF;

      -- 4. how long: it dates the start for whoever still has it, and for anybody else once the end is known
      re := '((?:' || held || '|\m(?:has|have|had|(?:it|she|he|car|that|this|we|i)[''’](?:s|ve|d)) (?:now |also |only |always )?(?:been )?' || hands || '|(?:' || who || '|(?:^|[.!?] ))(?:owned|kept|enjoyed) ' || car || ' ' || gap || '*?(?= for ))(?:,? ?(?:(?:now|also|just|only|previously|personally|together|proudly|for|over|the|my|approx\.?|~) ?)*)⟦N([0-9]+)⟧(?! (?:old|later|earlier|before|prior|after)\M)|\m(?:my|our) (?:[a-z]+ ){0,2}⟦N([0-9]+)⟧ of (?:ownership|owning)\M|⟦N([0-9]+)⟧ of (?:my|our) (?:ownership|owning)\M)';
      IF t ~* '⟦N[0-9]+⟧(?! (?:old|later|earlier|before|prior|after)\M)' THEN m := regexp_match(t, re, 'i'); l_i := coalesce(m[2], m[3], m[4])::integer; w := m[1]; END IF;
      IF shut AND coalesce(maxs[l_i] < 700, false) AND left(w, 12) ~* '^\W*(?:i|we) (?:only )?(?:had|owned|kept|enjoyed)' THEN l_i := NULL; END IF;
      IF mins[l_i] IS NOT NULL THEN
        a := regexp_instr(t, re, 1, 1, 0, 'i', 1); b := a + length(w); dmin := mins[l_i]; dmax := maxs[l_i];
        still := shut OR kin AND w ~* '^\W*(?:has|have|[a-z]+[''’](?:s|ve)) (?:now |also |only |always )?been\M';   -- it has been in the family for thirty years, so it still is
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
        IF NOT shut AND has_date THEN
          re := '(' || held || '[^.!?;⟦]*?' || at_ || ')'; m := regexp_match(t, re, 'i');
          IF m IS NOT NULL THEN
            i := coalesce(m[2], m[3])::integer;
            IF los[i] <= p_said_on AND his[i] >= oldest THEN
              s_a := regexp_instr(t, re, 1, 1, 0, 'i', 1); s_b := s_a + length(m[1]); says := 'during'; prec := precs[i]; basis := bases[i]; dmin := NULL; dmax := NULL;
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
  FOR i IN 1..n LOOP EXIT WHEN strpos(q, '⟦') = 0; q := replace(replace(replace(replace(q, '⟦D' || i || '⟧', words[i]), '⟦M' || i || '⟧', words[i]), '⟦A' || i || '⟧', words[i]), '⟦N' || i || '⟧', words[i]); END LOOP;
  q := regexp_replace(q, '^(?:owner |[ .,;!?)(–—-]+)', '');
  quote := public.exact_source_words(p_text, q);
  IF quote IS NULL THEN RETURN; END IF;
  RETURN NEXT;
END $fn$;

-- 4. One comment in, its claims out -----------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.stated_ownership_claims(p_text text, p_said_on date, p_is_seller boolean, p_model_year integer DEFAULT NULL)
RETURNS TABLE (relation text, relation_detail text, rule_key text, pattern_id integer, words text, says text, window_precision text, window_basis text, window_quote text,
  start_earliest date, start_latest date, end_earliest date, end_latest date, days_min integer, days_max integer)
LANGUAGE sql STABLE PARALLEL SAFE SET search_path = pg_catalog, public AS $fn$
  WITH squeezed AS MATERIALIZED (
    SELECT q.u, lower(q.u) AS low FROM (SELECT public.squeeze_blanks(p_text) AS u WHERE public.may_state_ownership(p_text)) q
  ), hit AS MATERIALIZED (
    -- for each thing the words can make of the speaker, one rule: one that is not refused before one that is, then by rank
    SELECT DISTINCT ON (r.field_hint) r.field_hint AS relation, r.rule_key, r.id AS pattern_id, r.needs_window, t.u, p.pos, p.stop - p.pos AS len,
           r.refuse_pattern, r.refuse_within,
           r.refuse_pattern IS NOT NULL AND NOT r.needs_window AND substring(t.u FROM greatest(1, p.pos - r.refuse_within) FOR r.refuse_within * 2 + p.stop - p.pos) ~* r.refuse_pattern AS refused
      FROM squeezed t
      JOIN public.evidence_claim_patterns r ON r.claim_kind = 'ownership_relation' AND r.active AND r.speaker = CASE WHEN p_is_seller THEN 'seller' ELSE 'not_seller' END
       AND CASE WHEN r.needs_any IS NULL OR t.low LIKE ANY (r.needs_any) THEN t.u ~* r.pattern ELSE false END
     CROSS JOIN LATERAL (SELECT CASE WHEN NOT r.needs_window THEN regexp_instr(t.u, r.pattern, 1, 1, 0, 'i') END AS pos, CASE WHEN NOT r.needs_window THEN regexp_instr(t.u, r.pattern, 1, 1, 1, 'i') END AS stop) p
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

COMMIT;

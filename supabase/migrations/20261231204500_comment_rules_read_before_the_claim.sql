-- A statement about having had a car stands on that car's page. The rules that read one now also look at what stands before it.
--
-- Read by eye on 2026-12-31: 804 statements, a seller's "I own it" left out, among them all 357 that stood on a car at 12:34Z. 49 were about something
-- else. 20261231173500 had taken back 12 of those; the rules as they are still read 37. What the 37 say:
--   another car, brought in one or more sentences earlier ("I had a '67 in school ... I sold it to a friend"), by a link right behind the claim, by a colour
--     ("I owned this car in orange") or by a wish ("have another"); a relative's car of the same kind ("the only difference was");
--   another person: words in quotation marks ("you can say, 'this is my father's car'"), "your comments as the original owner of this", a salesman;
--   nobody: "I'm not saying this was my car", "certain this was my car until I saw", "maybe this is my old car";
--   the model and not the car: people who drew it, built its fixtures or sold it new.
-- With this file the rules read 2 of the 37, and all 744 that are right. That is the count on the statements the words were taken from, so it says nothing
-- about the next ones: on 61 that came in meanwhile, the first draft caught none of 6. Words alone do not bring the share down; what does divide them, on 437
-- no rule was written from: of the 274 that give a time or say "previous owner" or "original owner of this" outright 5 are wrong, of the other 163, 22.
--
-- 1. evidence_claim_patterns.refuse_before: words in the 400 characters before the match that refuse it; four of the seven rules get it. Six get more words near
--    the match (refuse_pattern).
-- 2. stated_ownership_claims() looks there. One line changes.
-- The changed rules make the comments behind all claims due again by themselves (trg_claims_follow_their_rules), some 700, read by the ten-minute job about 40
-- a run. Nothing is deleted: a claim the rules no longer read is superseded. No new table or job; no change to who may read what.
-- Contract: supabase/sql/test_comment_ownership_claims.sql, section 12d. Undo: supabase/rollbacks/20261231204500_comment_rules_read_before_the_claim_down.sql.

SET statement_timeout = '30s';
SET lock_timeout = '5s';

BEGIN;
DO $before$
BEGIN
  IF coalesce((SELECT md5(p.prosrc) FROM pg_proc p WHERE p.oid = to_regprocedure('public.stated_ownership_claims(text, date, boolean, integer)')), '') <> ALL (ARRAY['448b4b8dcccfe72c6d45c139577f2300', '3ff8114820f16e452acc8cc149c1322b']) THEN
    RAISE EXCEPTION 'stated_ownership_claims() is not the one this migration was written from' USING ERRCODE = '55000';
  END IF;
  IF EXISTS (SELECT 1 FROM (VALUES ('owned-this', ARRAY['cd3949b57df86b4ef6ef442d89dcc51f', '65be1720153f8fb5bd4fdf47b5613198']), ('sold-this', ARRAY['f08be5f13a8e12aef63e724f262aeb98', 'ec39e3cdcb9f3c6af9f2f9a20ed36d7a']), ('past-owner-of-this', ARRAY['3e1f9b510e27487cd7fd12044ccf70a8', '019d7586add1735f1fe2b383c897aa55']), ('this-was-my-car', ARRAY['f13dff266d3aa0092eb78216c7c87116', '184d9a4af439ae88fabc1f0ea1295a33']), ('family-had-this', ARRAY['fbe2c2cb6478e62bff215e4fca08625e', 'ed954f3b1c1ae19c2769822cba359cd2']), ('worked-on-this', ARRAY['53e91907115ab95b3e326442699f6a3d', '6ed4e74a04392c4ff4e5eea96ba5143c'])) AS r (rule_key, bodies)
              LEFT JOIN public.evidence_claim_patterns e ON e.claim_kind = 'ownership_relation' AND e.rule_key = r.rule_key AND md5(e.refuse_pattern) = ANY (r.bodies)
             WHERE e.id IS NULL) THEN
    RAISE EXCEPTION 'a rule is not the one this migration was written from' USING ERRCODE = '55000';
  END IF;
END $before$;

-- 1. What stands before the claim ----------------------------------------------------------------------------------------------------------
ALTER TABLE public.evidence_claim_patterns ADD COLUMN IF NOT EXISTS refuse_before text;
COMMENT ON COLUMN public.evidence_claim_patterns.refuse_before IS 'ownership_relation: words in the 400 characters before the match that bring in another car, or show that somebody else is being quoted. They refuse it. Not for a rule that needs a date.';
ALTER TABLE public.evidence_claim_patterns DROP CONSTRAINT IF EXISTS evidence_claim_patterns_refuse_before_check;
ALTER TABLE public.evidence_claim_patterns ADD CONSTRAINT evidence_claim_patterns_refuse_before_check
  CHECK (refuse_before IS NULL OR claim_kind = 'ownership_relation' AND needs_window IS FALSE);

UPDATE public.evidence_claim_patterns e SET refuse_pattern = e.refuse_pattern || r.refuse, refuse_before = CASE WHEN r.before THEN b.words END
  FROM (VALUES
    ('owned-this', 'cd3949b57df86b4ef6ef442d89dcc51f', '65be1720153f8fb5bd4fdf47b5613198', true, $re$|\mthis (?:[a-z0-9-]+ ){0,3}\(?in (?:[a-z]+ ){0,3}(?:white|black|red|blue|silver|green|yellow|gold|gr[ae]y|orange|brown|tan|beige|maroon|burgundy|bronze|purple)\M|\m(?:owned|own|sold|bought|had|restored) (?:this|it)(?: [a-z0-9-]+){0,5}[:.!]* ?https?:|\m(?:own|find|buy|get|had|found|been|dream|another|looking for) one (?:like (?:it|this)|again)\M|\mlonged for one\M|\mhave another\M|\mjf i\M$re$),
    ('sold-this', 'f08be5f13a8e12aef63e724f262aeb98', 'ec39e3cdcb9f3c6af9f2f9a20ed36d7a', true, $re$|\mthis (?:[a-z0-9-]+ ){0,3}\(?in (?:[a-z]+ ){0,3}(?:white|black|red|blue|silver|green|yellow|gold|gr[ae]y|orange|brown|tan|beige|maroon|burgundy|bronze|purple)\M|\m(?:owned|own|sold|bought|had|restored) (?:this|it)(?: [a-z0-9-]+){0,5}[:.!]* ?https?:|\m(?:own|find|buy|get|had|found|been|dream|another|looking for) one (?:like (?:it|this)|again)\M|\mlonged for one\M|\mhave another\M|\m(?:salesman|salesperson|sales ?(?:manager|rep)|lot (?:boy|attendant|porter)|on behalf of)\M|\msold (?:this|it)(?: [a-z0-9’'-]+){0,4} brand new\M|\msold this (?:[a-z]+ )?when it was new\M$re$),
    ('past-owner-of-this', '3e1f9b510e27487cd7fd12044ccf70a8', '019d7586add1735f1fe2b383c897aa55', false, $re$|\m(?:your|his|her|their|you|him|them|he|she|they)\M[^.!?,]{0,40} as (?:the|a|an|its|one of the) (?:[a-z]+ ){1,3}(?:owners?|seller) of this\M|\mon behalf of\M$re$),
    ('this-was-my-car', 'f13dff266d3aa0092eb78216c7c87116', '184d9a4af439ae88fabc1f0ea1295a33', true, $re$|\mif (?:anyone|anybody|someone|somebody|you) (?:sees?|finds?|spots?)\M|\mif i ever\M|\mwould be obvious\M|\mnot saying\M|\muntil i (?:saw|noticed|reali[sz]ed|read|looked|checked)\M|\m(?:who knows|maybe|perhaps)\M,? ?(?:this|it|that)\M$re$),
    ('family-had-this', 'fbe2c2cb6478e62bff215e4fca08625e', 'ed954f3b1c1ae19c2769822cba359cd2', true, $re$|\mthis (?:[a-z0-9-]+ ){0,3}\(?in (?:[a-z]+ ){0,3}(?:white|black|red|blue|silver|green|yellow|gold|gr[ae]y|orange|brown|tan|beige|maroon|burgundy|bronze|purple)\M|\monly difference\M|\m(?:his|hers?|theirs|ours|mine) was an?\M$re$),
    ('worked-on-this', '53e91907115ab95b3e326442699f6a3d', '6ed4e74a04392c4ff4e5eea96ba5143c', false, $re$|\mworked on this (?:program|design|model)\M|\m(?:design (?:studio|team|center)|gm design|designers?|engineering|assembly (?:line|fixtures?|plant)|ad agency|first assignments?)\M$re$)
  ) AS r (rule_key, body, after, before, refuse),
  (VALUES ($re$\m(?:had|bought|owned|got|purchased|found|drove|ordered|was) (?:an?|another|two|three) (?:(?!(?:in|since|until|from|for|about|around|of|at|on|to|and|when|that|who|year|by)\M)[a-z0-9’'./&-]+ ){0,6}(?:[’'][0-9]{2}|[4-9][0-9](?= [a-z])(?! (?:years?|yrs?|miles?|k|hours?|days?|weeks?|months?|minutes?|mins?|mph|hp|percent|inch|gallons?|speed|spd|tons?|feet|foot|ft|lbs?|degrees?|plus|or|to|and|something|some|odd|dollars|bucks|thousand|hundred)\M)|(?:19|20)[0-9]{2}(?:\.5)?)(?![0-9])|\mmy (?:[a-z]+ )?(?:[’'][0-9]{2}|[4-9][0-9](?= [a-z])(?! (?:years?|yrs?|miles?|k|hours?|days?|weeks?|months?|minutes?|mins?|mph|hp|percent|inch|gallons?|speed|spd|tons?|feet|foot|ft|lbs?|degrees?|plus|or|to|and|something|some|odd|dollars|bucks|thousand|hundred)\M)|(?:19|20)[0-9]{2}(?:\.5)?)(?![0-9]) [a-z]|\m(?:had|bought|owned|got|purchased|found) (?:an?|another|my) (?:[a-z’'-]+ ){0,3}(?:white|black|red|blue|silver|green|yellow|gold|gr[ae]y|orange|brown|tan|beige|maroon|burgundy|bronze|purple)\M|[\"“] ?$$re$)) AS b (words)
 WHERE e.claim_kind = 'ownership_relation' AND e.rule_key = r.rule_key AND md5(e.refuse_pattern) = r.body;

-- 2. The reader looks there ----------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.stated_ownership_claims(p_text text, p_said_on date, p_is_seller boolean, p_model_year integer DEFAULT NULL::integer)
 RETURNS TABLE(relation text, relation_detail text, rule_key text, pattern_id integer, words text, says text, window_precision text, window_basis text, window_quote text, start_earliest date, start_latest date, end_earliest date, end_latest date, days_min integer, days_max integer)
 LANGUAGE sql
 STABLE PARALLEL SAFE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  WITH squeezed AS MATERIALIZED (
    SELECT q.u, lower(q.u) AS low FROM (SELECT public.squeeze_blanks(p_text) AS u WHERE public.may_state_ownership(p_text)) q
  ), hit AS MATERIALIZED (
    -- for each thing the words can make of the speaker, one rule: one that is not refused before one that is, then by rank
    SELECT DISTINCT ON (r.field_hint) r.field_hint AS relation, r.rule_key, r.id AS pattern_id, r.needs_window, t.u, p.pos, p.stop - p.pos AS len,
           r.refuse_pattern, r.refuse_within,
           r.refuse_pattern IS NOT NULL AND NOT r.needs_window AND substring(t.u FROM greatest(1, p.pos - r.refuse_within) FOR r.refuse_within * 2 + p.stop - p.pos) ~* r.refuse_pattern
             OR r.refuse_before IS NOT NULL AND right(left(t.u, p.pos - 1), 400) ~* r.refuse_before AS refused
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
    -- and its whole sentence, 240 characters each way at most; the point in "Mr." ends none
   CROSS JOIN LATERAL (SELECT right(left(h.u, c.pos - 1), 240) AS before, substring(h.u FROM c.pos FOR c.len) AS said, substring(h.u FROM c.pos + c.len FOR 240) AS after) s
   CROSS JOIN LATERAL (SELECT public.exact_source_words(p_text,
       CASE WHEN s.before ~ '(?<!\m(?:Mr|Mrs|Ms|Dr|St|Jr|Sr|Capt|Sgt|Lt|Prof))[.!?]["”’)]? ' THEN regexp_replace(s.before, '^.*(?<!\m(?:Mr|Mrs|Ms|Dr|St|Jr|Sr|Capt|Sgt|Lt|Prof))[.!?]["”’)]? ', '') WHEN c.pos > 241 THEN regexp_replace(s.before, '^[^ ]* ', '') ELSE s.before END
       || s.said
       || coalesce(regexp_substr(s.after, '^.*?(?<!\m(?:Mr|Mrs|Ms|Dr|St|Jr|Sr|Capt|Sgt|Lt|Prof))[.!?]+["”’)]?(?= |$)'), CASE WHEN length(s.after) = 240 THEN regexp_replace(s.after, ' [^ ]*$', '') ELSE s.after END)) AS words) x
   CROSS JOIN LATERAL (SELECT CASE h.relation
       WHEN 'owner_current' THEN CASE WHEN p_is_seller THEN 'seller' END
       WHEN 'owner_past' THEN CASE WHEN w.says = 'new' OR s.said ~* '\moriginal owner' THEN 'original_owner' END
       WHEN 'family' THEN CASE WHEN s.said ~* '\min[ -]?laws?\M' OR s.after ~* '^[’'']s ' THEN NULL WHEN s.said ~* '\mgrand' THEN 'grandparent' WHEN s.said ~* '\m(?:step[ -]?)?(?:dad|daddy|father|pop|mom|mother|parent)s?\M' THEN 'parent'
                               WHEN s.said ~* '\m(?:brother|sister)' THEN 'sibling' WHEN s.said ~* '\m(?:wife|husband)' THEN 'spouse' WHEN s.said ~* '\m(?:son|daughter)' THEN 'child' END
       WHEN 'shop' THEN CASE WHEN s.said ~* 'paint' THEN 'painter' WHEN s.said ~* 'inspected' THEN 'inspector' WHEN s.said ~* 'serviced|maintained|repaired|wrenched' THEN 'mechanic' END END AS detail) d
   WHERE NOT h.refused AND x.words IS NOT NULL
     AND (NOT h.needs_window OR w.says IS NOT NULL AND (h.refuse_pattern IS NULL OR substring(h.u FROM greatest(1, c.pos - h.refuse_within) FOR h.refuse_within * 2 + c.len) !~* h.refuse_pattern))
$function$;

DO $after$
BEGIN
  IF (SELECT count(*) FROM public.evidence_claim_patterns e WHERE e.claim_kind = 'ownership_relation' AND md5(e.refuse_pattern) = ANY (ARRAY['65be1720153f8fb5bd4fdf47b5613198', 'ec39e3cdcb9f3c6af9f2f9a20ed36d7a', '019d7586add1735f1fe2b383c897aa55', '184d9a4af439ae88fabc1f0ea1295a33', 'ed954f3b1c1ae19c2769822cba359cd2', '6ed4e74a04392c4ff4e5eea96ba5143c'])) <> 6
     OR (SELECT count(*) FROM public.evidence_claim_patterns e WHERE e.refuse_before IS NOT NULL) <> 4
     OR (SELECT md5(p.prosrc) FROM pg_proc p WHERE p.oid = 'public.stated_ownership_claims(text, date, boolean, integer)'::regprocedure) <> '3ff8114820f16e452acc8cc149c1322b' THEN
    RAISE EXCEPTION 'the rules or their reader did not come out as written';
  END IF;
END $after$;
COMMIT;

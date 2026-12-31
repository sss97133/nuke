-- A statement about having had a car stands on that car's page. Twelve of the 185 by people who are not the seller were about something else.
--
-- Read by eye on 2026-12-31, 09:45Z: every claim standing then whose comment is not by the seller (185 of 517). What the twelve were about:
--   another car: a link right behind "this"; "this (almost) exact truck"; "my dad bought this 'exact' car"; "my old car he was racing against"; one the writer
--     took for this car at first ("thinking it was my old car"); a model rather than this car ("this special edition"); one who "would love to have one";
--   another person: "connect as the first owner of this", said to the first owner; "the same return as the first owner of this";
--   a part: "I sold this ... suspension"; a thing of another kind: "my wife bought this ... thing"; and one who looked the car over at an auction, filed as a shop.
-- Seven rules (evidence_claim_patterns) turn those away. The other 173 stand as they did, one of them quoted longer, see 2.
-- 2. The sentence a claim is quoted with no longer ends at "Mr." ("I sold this car to Mr.").
-- The changed rules make the comments behind all claims due again by themselves (trg_claims_follow_their_rules): some 520, read by the ten-minute job in
-- three or four runs. Nothing is deleted: a claim the rules no longer read is superseded. No new object, column or job; no change to who may read what.
-- Contract: supabase/sql/test_comment_ownership_claims.sql, section 12c. Undo: supabase/rollbacks/20261231173500_comment_rules_tell_other_cars_down.sql.

SET statement_timeout = '30s';
SET lock_timeout = '5s';

BEGIN;
DO $before$
BEGIN
  IF coalesce((SELECT md5(p.prosrc) FROM pg_proc p WHERE p.oid = to_regprocedure('public.stated_ownership_claims(text, date, boolean, integer)')), '') <> ALL (ARRAY['ce2a2d6fd2cc0808aef991249ea4eabf', '448b4b8dcccfe72c6d45c139577f2300']) THEN
    RAISE EXCEPTION 'stated_ownership_claims() is not the one this migration was written from' USING ERRCODE = '55000';
  END IF;
  IF EXISTS (SELECT 1 FROM (VALUES ('past-owner-of-this', ARRAY['d7bb5950214f73db33b4b3989735b8a2', '3e1f9b510e27487cd7fd12044ccf70a8']), ('previous-owner', ARRAY['83a13d0116ad8899e0c8fc95e05f0ace', '26ecb27acda03afae028a7eba5d6a56b']), ('owned-this', ARRAY['815fc85daba7bfdea4caaf2513fec966', 'cd3949b57df86b4ef6ef442d89dcc51f']), ('sold-this', ARRAY['6fe7cd049791fbd07ab0ba9a8f584bb6', 'f08be5f13a8e12aef63e724f262aeb98']), ('this-was-my-car', ARRAY['403018aa372660781b51b7c39af64b75', 'f13dff266d3aa0092eb78216c7c87116']), ('family-had-this', ARRAY['8893795c38ea7a25f9202ae33a0db610', 'fbe2c2cb6478e62bff215e4fca08625e']), ('worked-on-this', ARRAY['aaf3e04ec58766ee6b37661d5a900b41', '53e91907115ab95b3e326442699f6a3d'])) AS r (rule_key, bodies)
              LEFT JOIN public.evidence_claim_patterns e ON e.claim_kind = 'ownership_relation' AND e.rule_key = r.rule_key AND md5(e.refuse_pattern) = ANY (r.bodies)
             WHERE e.id IS NULL) THEN
    RAISE EXCEPTION 'a rule is not the one this migration was written from' USING ERRCODE = '55000';
  END IF;
END $before$;

-- 1. What a rule turns away ----------------------------------------------------------------------------------------------------------------
UPDATE public.evidence_claim_patterns e SET refuse_pattern = e.refuse_pattern || r.refuse
  FROM (VALUES
    ('past-owner-of-this', 'd7bb5950214f73db33b4b3989735b8a2', '3e1f9b510e27487cd7fd12044ccf70a8', $re$|\m(?:return|connect|you|him|her|them|listed|same|described|known|price|money|name) (?:up )?as (?:the|a|an|its|one of the)\M|\m(?:owned|sold|bought|had|restored) (?:this|it) (?:one )?https?:|\mthis [("“‘'*]+(?:almost|nearly|exact|same|very|identical)\M|\m(?:would|still) love to have (?:one|another)\M$re$),
    ('previous-owner', '83a13d0116ad8899e0c8fc95e05f0ace', '26ecb27acda03afae028a7eba5d6a56b', $re$|\m(?:return|connect|you|him|her|them|listed|same|described|known|price|money|name) (?:up )?as (?:the|a|an|its|one of the)\M|\m(?:would|still) love to have (?:one|another)\M$re$),
    ('owned-this', '815fc85daba7bfdea4caaf2513fec966', 'cd3949b57df86b4ef6ef442d89dcc51f', $re$|\m(?:owned|sold|bought|had|restored) (?:this|it) (?:one )?https?:|\mthis [("“‘'*]+(?:almost|nearly|exact|same|very|identical)\M|\m(?:would|still) love to have (?:one|another)\M|\mthis (?:special|limited|anniversary) edition\M$re$),
    ('sold-this', '6fe7cd049791fbd07ab0ba9a8f584bb6', 'f08be5f13a8e12aef63e724f262aeb98', $re$|\m(?:owned|sold|bought|had|restored) (?:this|it) (?:one )?https?:|\mthis [("“‘'*]+(?:almost|nearly|exact|same|very|identical)\M|\m(?:would|still) love to have (?:one|another)\M|\mthis (?:special|limited|anniversary) edition\M|\msold (?:this|it) (?:(?!(?:with|to|for|in|on|at|from|after|before|back|because|when|then|a|an|the|some|my|car|truck|vehicle|one|bike|coupe|wagon|van)\M)[a-z0-9&/-]+ ){0,8}(?:suspension|coil-?overs?|engine|motor|transmission|gearbox|wheels?|rims|tires|kit(?! car)|parts|hood|seats?|exhaust|hardtop|bumpers?|manifold|carb(?:uretor)?s?)\M$re$),
    ('this-was-my-car', '403018aa372660781b51b7c39af64b75', 'f13dff266d3aa0092eb78216c7c87116', $re$|\mthinking (?:this|it|that)\M|\mmy old [a-z]+ (?:that )?(?:he|she|they) (?:was|were)\M$re$),
    ('family-had-this', '8893795c38ea7a25f9202ae33a0db610', 'fbe2c2cb6478e62bff215e4fca08625e', $re$|\m(?:owned|sold|bought|had|restored) (?:this|it) (?:one )?https?:|\mthis [("“‘'*]+(?:almost|nearly|exact|same|very|identical)\M|\mthis(?: [a-z-]+){1,3} thing\M$re$),
    ('worked-on-this', 'aaf3e04ec58766ee6b37661d5a900b41', '53e91907115ab95b3e326442699f6a3d', $re$|\minspected this\M[^.!?]{0,80}\m(?:offered|for sale|auction|mecum|barrett|gooding|bonhams|sotheby)$re$)
  ) AS r (rule_key, body, after, refuse)
 WHERE e.claim_kind = 'ownership_relation' AND e.rule_key = r.rule_key AND md5(e.refuse_pattern) = r.body;

-- 2. The sentence a claim is quoted with ---------------------------------------------------------------------------------------------------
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
  IF (SELECT count(*) FROM public.evidence_claim_patterns e WHERE e.claim_kind = 'ownership_relation' AND md5(e.refuse_pattern) = ANY (ARRAY['3e1f9b510e27487cd7fd12044ccf70a8', '26ecb27acda03afae028a7eba5d6a56b', 'cd3949b57df86b4ef6ef442d89dcc51f', 'f08be5f13a8e12aef63e724f262aeb98', 'f13dff266d3aa0092eb78216c7c87116', 'fbe2c2cb6478e62bff215e4fca08625e', '53e91907115ab95b3e326442699f6a3d'])) <> 7
     OR (SELECT md5(p.prosrc) FROM pg_proc p WHERE p.oid = 'public.stated_ownership_claims(text, date, boolean, integer)'::regprocedure) <> '448b4b8dcccfe72c6d45c139577f2300' THEN
    RAISE EXCEPTION 'the rules or their reader did not come out as written';
  END IF;
END $after$;
COMMIT;

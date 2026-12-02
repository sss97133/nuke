-- vehicle_claim_verification_v1 (20261201120000): test a named build claim (first: Pontiac SD-455) against a vehicle's
-- origin records, per component, and say proven / likely / unknown / contradicts with the evidence ids and the cited
-- reference rows. Axiom: only the origin record (a photo of a stamping, a VIN plate, a document) is fact; every verdict
-- here is a confidence-scored inference that cites those origin rows. Unknown is an answer; nothing is guessed.
--
-- WHY. On the proof vehicle the text reader stored the scoop lettering 'SD-455' as engine_cid 455 (pattern
-- cid_sd_prefix), and a reviewer line saying 'this is not an SD block' was read as support. Lettering, decals and badges
-- are not evidence of factory equipment; a negated or tribute mention contradicts a claim rather than supporting it; a
-- sentence quoting a reference ('the SD-455 block is 490132') says nothing about this car. These are rules for every
-- vehicle, not a patch to one.
--
-- WHAT (reuses existing tables; adds no copy of the decode data).
-- 1. Reference identifiers stay in vehicle_decode_rules (already cited: url, title, locator). New view
--    spec_reference_identifiers lists every identifier-type decode rule with the claims it belongs to.
-- 2. vehicle_claim_definitions + vehicle_claim_components: a claim (make, years, alias pattern) and its components
--    (component = decode rule_key, scope factory_origin | installed_hardware, value_match_re picks the claim's rows,
--    set_closed says the cited rows are the whole set so another OEM identifier contradicts).
-- 3. claim_component_text_patterns: deterministic identifier spans in landed text per component (oem | aftermarket).
-- 4. code_reading_polarity_rules gains polarities lettering | reference | unestablished (plus a negation-after rule).
--    The existing code_reading_polarity_v1 reads the table, so data_set_code_candidates_v1 stops admitting lettering
--    and reference spans of exclusive kinds on the next fold (the cid_sd_prefix misread, for every vehicle).
--    model_fold_logic_key hashes this table (20261124195200), so applying re-folds the fold scopes once.
--    Tribute / replica words are claim-only (claim_mention_polarity_rules): 'Yenko Replica: 454 CI' is still a 454.
-- 5. evidence_origin_kind_rules + evidence_origin_kind_v1: stamped_cast | vin_plate | document | label | lettering |
--    reference | narrative for the sentence around a span, with a weight (lettering and reference weigh 0).
-- 6. claim_text_span_polarity_v1, code_reading_origin_text_v1, vehicle_claim_evidence_v1 (one row per evidence span),
--    verify_vehicle_claim(vehicle, claim) (one row per component + overall rows), verify_vehicle_claims_v1(vehicle).
-- 7. Versioned producer: vehicle_claim_verdict_runs / vehicle_claim_verdicts, vehicle_claim_verdicts_produce_v1
--    (p_dry_run defaults to true) and vehicle_claim_verdicts_revert_v1(run) (backs rows up, then deletes the run's rows).
--
-- This migration writes no vehicle data. Its only effect on existing behaviour is item 4 (new polarity rule rows).
-- REVERT: supabase/sql/revert_20261201120000_vehicle_claim_verification.sql.
-- Contract: supabase/sql/test_vehicle_claim_verification.sql.

begin;
set local lock_timeout = '5s';
set local statement_timeout = '120s';

-- 4. polarity rules: lettering / reference / unestablished spans are not assertions about this vehicle
ALTER TABLE public.code_reading_polarity_rules DROP CONSTRAINT IF EXISTS code_reading_polarity_rules_polarity_check;
ALTER TABLE public.code_reading_polarity_rules ADD CONSTRAINT code_reading_polarity_rules_polarity_check
  CHECK (polarity IN ('negated', 'changed_from', 'candidates', 'lettering', 'reference', 'unestablished'));
INSERT INTO public.code_reading_polarity_rules (rule_key, polarity, side, pattern, priority, note) VALUES
  ('unestablished_before', 'unestablished', 'before',
   '\y(not|never|cannot|can''t|doesn''t|don''t|does not|do not|did not|didn''t)\W+(establish|prove|confirm|verify|show|demonstrate)\w*\W+(\w+\W+){0,4}$|\y(no evidence of|unverified|unconfirmed)\W+(\w+\W+){0,3}$', 9,
   'this does not establish a Super Duty engine: absence of proof, not a negation of the claim (20261201120000)'),
  ('negation_after_real', 'negated', 'after',
   '^\W*(\w+\W+){0,3}(is not|isn''t|was not|wasn''t|are not|aren''t|not)\W+(an?\W+)?(real|true|genuine|factory|original|numbers[- ]matching)\y', 11,
   'SD-455 badge, but it is not a real one (20261201120000)'),
  ('lettering_before', 'lettering', 'before',
   '\y(lettering|lettered|decal|decals|decl|badge|badged|badging|emblem|emblems|sticker|stickers|inscription|inscribed|script)\W+(\w+\W+){0,2}$', 14,
   'scoop lettered SD-455; a decal: Super Duty (20261201120000)'),
  ('lettering_after', 'lettering', 'after',
   '^\W*(-?\w+\W+){0,3}-?(lettering|lettered|marked|marking|markings|decal|decals|decl|badge|badges|badging|emblem|emblems|sticker|stickers|inscription|graphic|graphics|script)\y', 15,
   'SD-455 scoop lettering; SD455 hood decal; SD-455-lettered shaker (20261201120000)'),
  ('reference_after', 'reference', 'after',
   '^\W*(\w+\W+){0,1}(block|engine|heads?|intake|carb\w*|manifolds?|code)\W+(is|are|was|were|carries|carried)\W+(casting\W+|code\W+|number\W+)?#?(?=[0-9A-Z]*[0-9])[0-9A-Z]{2,7}\y', 16,
   'the 1973-74 SD-455 block is 490132: a reference value, not this car (20261201120000)')
ON CONFLICT (rule_key) DO UPDATE SET polarity = excluded.polarity, side = excluded.side, pattern = excluded.pattern,
  priority = excluded.priority, note = excluded.note;

-- 2. claims and their components
CREATE TABLE IF NOT EXISTS public.vehicle_claim_definitions (
  claim_key text PRIMARY KEY,
  label text NOT NULL,
  make text,
  year_min integer,
  year_max integer,
  alias_pattern text NOT NULL,
  note text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS public.vehicle_claim_components (
  claim_key text NOT NULL REFERENCES public.vehicle_claim_definitions (claim_key) ON DELETE CASCADE,
  component text NOT NULL,
  scope text NOT NULL CHECK (scope IN ('factory_origin', 'installed_hardware')),
  value_match_re text NOT NULL,
  set_closed boolean NOT NULL DEFAULT false,
  closed_basis text,
  required boolean NOT NULL DEFAULT false,
  reading_kinds text[] NOT NULL DEFAULT '{}',
  ordinal integer NOT NULL,
  PRIMARY KEY (claim_key, component),
  CHECK (NOT set_closed OR closed_basis IS NOT NULL)
);
CREATE TABLE IF NOT EXISTS public.claim_component_text_patterns (
  pattern_key text PRIMARY KEY,
  component text NOT NULL,
  pattern text NOT NULL,
  flags text NOT NULL DEFAULT '',
  grp integer NOT NULL DEFAULT 1,
  namespace text NOT NULL CHECK (namespace IN ('oem', 'aftermarket')),
  note text NOT NULL
);
-- tribute / replica words negate a claim mention ('SD-455 tribute') but say nothing against the car's own facts
-- ('Yenko Replica Highlights: 454 CI' is still a 454), so they live here and are read only for claim mentions.
CREATE TABLE IF NOT EXISTS public.claim_mention_polarity_rules (
  rule_key text PRIMARY KEY,
  polarity text NOT NULL CHECK (polarity IN ('tribute')),
  side text NOT NULL CHECK (side IN ('before', 'after')),
  pattern text NOT NULL,
  priority integer NOT NULL,
  note text NOT NULL
);
CREATE TABLE IF NOT EXISTS public.evidence_origin_kind_rules (
  rule_key text PRIMARY KEY,
  origin_kind text NOT NULL CHECK (origin_kind IN ('stamped_cast', 'vin_plate', 'document', 'label', 'lettering', 'reference', 'narrative')),
  pattern text NOT NULL,
  priority integer NOT NULL,
  weight numeric NOT NULL CHECK (weight >= 0 AND weight <= 1),
  note text NOT NULL
);
DO $g$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['vehicle_claim_definitions','vehicle_claim_components','claim_component_text_patterns','claim_mention_polarity_rules','evidence_origin_kind_rules'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC, anon, authenticated', t);
    EXECUTE format('GRANT SELECT ON public.%I TO service_role', t);
  END LOOP;
END $g$;
COMMENT ON TABLE public.vehicle_claim_definitions IS
  'A named build claim (e.g. pontiac_sd455) tested by verify_vehicle_claim. alias_pattern finds mentions of the claim in landed text. 20261201120000.';
COMMENT ON TABLE public.vehicle_claim_components IS
  'Per-claim components. component = vehicle_decode_rules.rule_key; value_match_re over the rule value picks the claim''s cited identifiers; set_closed = the cited rows are the whole set, so another OEM identifier contradicts. 20261201120000.';
COMMENT ON TABLE public.claim_component_text_patterns IS
  'Deterministic identifier spans read from landed text per component (regex, capture group). aftermarket identifiers never test an OEM claim. 20261201120000.';
COMMENT ON TABLE public.evidence_origin_kind_rules IS
  'What physical origin the sentence around a span describes: stamped_cast, vin_plate, document, label, lettering, reference, narrative (default), with a weight. Lettering and reference weigh 0. 20261201120000.';

INSERT INTO public.vehicle_claim_definitions (claim_key, label, make, year_min, year_max, alias_pattern, note) VALUES
  ('pontiac_sd455', 'Pontiac SD-455 (Super Duty 455, RPO LS2)', 'Pontiac', 1973, 1974,
   '\m(S\.?\s?D\.?\s?-?\s?455|super[- ]?duty(\s*455)?|SD(?=\s+(block|engine|motor|heads?|intake|carb\w*|manifolds?|car|build|spec)\M))',
   'Factory Super Duty 455 of the 1973-74 Firebird Formula / Trans Am (and the few 1973 Grand Am / GTO). The reference identifiers are the cited vehicle_decode_rules rows (DeMauro, High Performance Pontiac 1994; Butler Performance; The Parts Place).')
ON CONFLICT (claim_key) DO UPDATE SET label = excluded.label, make = excluded.make, year_min = excluded.year_min,
  year_max = excluded.year_max, alias_pattern = excluded.alias_pattern, note = excluded.note;

INSERT INTO public.vehicle_claim_components (claim_key, component, scope, value_match_re, set_closed, closed_basis, required, reading_kinds, ordinal) VALUES
  ('pontiac_sd455', 'vin_engine_char', 'factory_origin', '"application": "Super Duty"', true,
   'DeMauro 1994 p.19 and the Drivin'' It Home VIN chart give X as the 1973 / 1974 Firebird Super Duty engine character', true, '{}', 1),
  ('pontiac_sd455', 'block_casting', 'installed_hardware', '\mSD\M|Super Duty', true,
   'Butler Performance lists 490132 as the 1973-74 SD 4-bolt block; The Parts Place lists block 490132 for every 1973-74 SD engine code', true, '{engine_block_casting}', 2),
  ('pontiac_sd455', 'engine_stamp_code', 'installed_hardware', 'Super Duty|"rpo": "LS-?2"', true,
   'The Parts Place and DeMauro engine code tables list the 1973-74 Super Duty (LS2) codes', false, '{}', 3),
  ('pontiac_sd455', 'head_code', 'installed_hardware', 'Super Duty', true,
   'DeMauro 1994 p.20 lists head 16 as the 1973 Super Duty head', true, '{}', 4),
  ('pontiac_sd455', 'intake_casting', 'installed_hardware', 'Super Duty', true,
   'DeMauro 1994 p.20 lists 494405-19 as the 1973 Super Duty intake', false, '{}', 5),
  ('pontiac_sd455', 'exhaust_manifold_casting', 'installed_hardware', 'Super Duty', true,
   'DeMauro 1994 p.20 lists 490802 / 490803 as the 1973 Super Duty exhaust manifolds', false, '{}', 6),
  ('pontiac_sd455', 'carburetor_part_number', 'installed_hardware', 'Super Duty', true,
   'DeMauro 1994 p.20 lists Rochester 7043273 / 7043270 as the 1973 Super Duty carburetors', false, '{}', 7)
ON CONFLICT (claim_key, component) DO UPDATE SET scope = excluded.scope, value_match_re = excluded.value_match_re,
  set_closed = excluded.set_closed, closed_basis = excluded.closed_basis, required = excluded.required,
  reading_kinds = excluded.reading_kinds, ordinal = excluded.ordinal;

INSERT INTO public.claim_component_text_patterns (pattern_key, component, pattern, flags, grp, namespace, note) VALUES
  ('block_casting_words', 'block_casting', '\mblock\s+casting\s*(number|no\.?|#)?\s*#?\s*([0-9]{6,7})\M', 'i', 2, 'oem', 'Block casting 9799140'),
  ('engine_code_stamped', 'engine_stamp_code', '\mstamp(ed)?(\s+as\s+read\s+on\s+this\s+photo)?:?\s+(?!(ID|IN|ON|NO|OF|TO|AN|AT|BY|OR|IS|IT|AS)\M)([A-Z]{2}|[A-Z][0-9])\M', '', 3, 'oem', 'pad is stamped YH; code stamp as read on this photo: YH'),
  ('engine_code_stamp_after', 'engine_stamp_code', '\m(?!(ID|IN|ON|NO|OF|TO|AN|AT|BY|OR|IS|IT|AS|VIN)\M)([A-Z]{2}|[A-Z][0-9])\s+stamp\M', '', 1, 'oem', 'a readable YH stamp'),
  ('head_code_words', 'head_code', '\mheads?\s+(casting\s+)?(code|casting|number|#)\s*(number|no\.?|#)?\s*:?\s*([0-9]{1,2}[A-Z]?|[0-9]{6,7})\M', 'i', 4, 'oem', 'head code 16; heads casting number 16'),
  ('head_code_before', 'head_code', '\m([0-9][0-9A-Z])\s+heads?\M', 'i', 1, 'oem', '16 heads; 4X heads'),
  ('intake_casting_words', 'intake_casting', '\mintake(\s+manifold)?\s+(casting\s*)?(number|no\.?|#)?\s*#?\s*([0-9]{6,7}(-[0-9]{1,2})?)\M', 'i', 4, 'oem', 'intake casting 494405-19'),
  ('exhaust_manifold_after', 'exhaust_manifold_casting', '\mexhaust\s+manifold\M[^.;]{0,60}?\m([0-9]{6,7})\M', 'i', 1, 'oem', 'exhaust manifold carries raised 9796992'),
  ('exhaust_manifold_before', 'exhaust_manifold_casting', '\m([0-9]{6,7})\M[^.;0-9]{0,20}\mexhaust\s+manifold', 'i', 1, 'oem', '490802 exhaust manifold'),
  ('carb_gm_number', 'carburetor_part_number', '\m(carb\w*|quadrajet|q-?jet|rochester)\M[^.;]{0,60}?\m(70[0-9]{5}|17[0-9]{6})\M', 'i', 2, 'oem', 'Quadrajet 7043273'),
  ('carb_reman_label', 'carburetor_part_number', '\m(uremco|cardone)\W+([0-9]{1,2}-[0-9]{3,4})\M', 'i', 2, 'aftermarket', 'UREMCO 14-4164 remanufactured label: a remanufacturer catalogue number, not the GM number')
ON CONFLICT (pattern_key) DO UPDATE SET component = excluded.component, pattern = excluded.pattern, flags = excluded.flags,
  grp = excluded.grp, namespace = excluded.namespace, note = excluded.note;

INSERT INTO public.claim_mention_polarity_rules (rule_key, polarity, side, pattern, priority, note) VALUES
  ('tribute_before', 'tribute', 'before',
   '\y(replica|tribute|clone|cloned|recreation|re-creation|homage|look-?alike|faux|fake|tribute to an?)\W+(\w+\W+){0,2}$', 12,
   'a tribute SD-455; clone Trans Am (20261201120000)'),
  ('tribute_after', 'tribute', 'after',
   '^\W*(-?\w+\W+){0,1}-?(replica|tribute|clone|recreation|re-creation|homage|look-?alike|style|styled)\y', 13,
   'SD-455 tribute; Trans Am-style (20261201120000)')
ON CONFLICT (rule_key) DO UPDATE SET polarity = excluded.polarity, side = excluded.side, pattern = excluded.pattern,
  priority = excluded.priority, note = excluded.note;

INSERT INTO public.evidence_origin_kind_rules (rule_key, origin_kind, pattern, priority, weight, note) VALUES
  ('reference_quote', 'reference', '\y(chart lists|is listed|are listed|lists? (it|this|the|them)|according to|catalog(ue)? lists|per the chart)\y', 5, 0,
   'the identifier is quoted from a reference, not read off this car'),
  ('vin_plate', 'vin_plate', '\y(vin plate|vin tag|dash plate|cowl tag|trim tag|body tag|data plate|fisher tag)\y', 10, 1.0, 'read off a factory plate'),
  ('document', 'document', '\y(invoice|receipt|work order|build sheet|phs|window sticker|protect-?o-?plate|billing history)\y', 20, 0.9, 'a document'),
  ('stamped_cast', 'stamped_cast', '\y(cast|casting|castings|stamp|stamped|stamping|raised|pad|forged)\y', 30, 1.0, 'cast or stamped into the part'),
  ('lettering', 'lettering', '\y(lettering|lettered|decal|decals|decl|badge|badging|emblem|inscription|graphic|script|stripe)\y', 35, 0,
   'lettering, decals and badges are not evidence of factory equipment'),
  ('label', 'label', '\y(label|sticker|tag|remanufactured|reman|box|packaging)\y', 40, 0.7, 'a printed label on the part')
ON CONFLICT (rule_key) DO UPDATE SET origin_kind = excluded.origin_kind, pattern = excluded.pattern, priority = excluded.priority,
  weight = excluded.weight, note = excluded.note;

-- 1. cited reference identifiers (a view over vehicle_decode_rules; no copy)
CREATE OR REPLACE VIEW public.spec_reference_identifiers WITH (security_invoker = true) AS
SELECT r.id AS decode_rule_id, r.rule_key AS component, r.make, r.model, r.year_min, r.year_max, r.code AS identifier,
       r.qualifiers, r.value AS meaning, r.citation_url, r.citation_title, r.citation_locator, r.cited_on,
       coalesce((SELECT array_agg(c.claim_key ORDER BY c.claim_key)
                   FROM public.vehicle_claim_components c
                   JOIN public.vehicle_claim_definitions d ON d.claim_key = c.claim_key
                  WHERE c.component = r.rule_key
                    AND (d.make IS NULL OR r.make IS NULL OR r.make ILIKE d.make)
                    AND r.year_min IS NOT NULL AND r.year_min <= coalesce(d.year_max, 9999)
                    AND coalesce(r.year_max, r.year_min) >= coalesce(d.year_min, 0)
                    AND r.value::text ~* c.value_match_re), '{}') AS claim_keys
  FROM public.vehicle_decode_rules r
 WHERE r.superseded_at IS NULL AND r.citation_url IS NOT NULL
   AND r.rule_key IN ('vin_engine_char', 'block_casting', 'engine_stamp_code', 'head_code', 'intake_casting',
                      'exhaust_manifold_casting', 'carburetor_part_number', 'transmission_case_casting',
                      'transmission_tailhousing_casting', 'axle_code');
REVOKE ALL ON public.spec_reference_identifiers FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.spec_reference_identifiers TO service_role;
COMMENT ON VIEW public.spec_reference_identifiers IS
  'Every cited identifier-type vehicle_decode_rules row (casting, code, part number, VIN character) with the claims whose cited set it belongs to. 20261201120000.';

-- 6a. polarity of a raw text span by code_reading_polarity_rules (same windows as code_reading_polarity_v1)
CREATE OR REPLACE FUNCTION public.claim_text_span_polarity_v1(p_text text, p_pos integer, p_len integer, p_claim_mention boolean DEFAULT false)
RETURNS text LANGUAGE sql STABLE SET search_path = public, pg_temp AS $$
  WITH w AS (
    SELECT regexp_replace(substring(p_text FROM greatest(1, p_pos - 80) FOR p_pos - greatest(1, p_pos - 80)), '^.*[.!?;\n]\s*', '') AS pre,
           regexp_replace(substring(p_text FROM p_pos + p_len FOR 40), '[.!?;\n].*$', '') AS post),
  k AS (SELECT polarity, side, pattern, priority FROM public.code_reading_polarity_rules
        UNION ALL
        SELECT polarity, side, pattern, priority FROM public.claim_mention_polarity_rules WHERE p_claim_mention)
  SELECT coalesce((SELECT k.polarity FROM k, w
                    WHERE (k.side = 'before' AND w.pre ~* k.pattern) OR (k.side = 'after' AND w.post ~* k.pattern)
                    ORDER BY k.priority LIMIT 1), 'asserted')
   WHERE p_text IS NOT NULL AND p_pos >= 1
$$;
COMMENT ON FUNCTION public.claim_text_span_polarity_v1(text, integer, integer, boolean) IS
  'asserted | negated | unestablished | changed_from | candidates | lettering | reference (| tribute for claim mentions) for a span (1-based position) of raw text, by code_reading_polarity_rules (+ claim_mention_polarity_rules). 20261201120000.';

-- 6b. origin kind of the sentence around a span
CREATE OR REPLACE FUNCTION public.evidence_origin_kind_v1(p_text text, p_pos integer, p_len integer)
RETURNS TABLE(origin_kind text, weight numeric, rule_key text) LANGUAGE sql STABLE SET search_path = public, pg_temp AS $$
  WITH s AS (
    SELECT regexp_replace(substring(p_text FROM greatest(1, p_pos - 160) FOR p_pos - greatest(1, p_pos - 160)), '^.*[.!?;\n]\s*', '')
           || substring(p_text FROM p_pos FOR p_len)
           || regexp_replace(substring(p_text FROM p_pos + p_len FOR 160), '[.!?;\n].*$', '') AS sentence)
  SELECT coalesce(k.origin_kind, 'narrative'), coalesce(k.weight, 0.5), coalesce(k.rule_key, 'default_narrative')
    FROM s LEFT JOIN LATERAL (SELECT e.* FROM public.evidence_origin_kind_rules e WHERE s.sentence ~* e.pattern
                               ORDER BY e.priority LIMIT 1) k ON true
$$;

-- 6c. origin text of a code reading (same columns as code_reading_polarity_v1) and the 1-based span position
CREATE OR REPLACE FUNCTION public.code_reading_origin_text_v1(p_reading_id uuid)
RETURNS TABLE(txt text, pos integer) LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE r record; t text; p int; len int;
BEGIN
  SELECT * INTO r FROM public.vehicle_code_readings WHERE id = p_reading_id;
  IF NOT FOUND THEN RETURN; END IF;
  t := CASE r.origin_table
    WHEN 'vehicle_observations' THEN (SELECT o.content_text FROM public.vehicle_observations o WHERE o.id = r.origin_id)
    WHEN 'auction_comments' THEN (SELECT c.comment_text FROM public.auction_comments c WHERE c.id = r.origin_id)
    WHEN 'field_evidence' THEN (SELECT f.proposed_value FROM public.field_evidence f WHERE f.id = r.origin_id)
    WHEN 'vehicles' THEN (SELECT CASE r.origin_column WHEN 'description' THEN v.description WHEN 'listing_title' THEN v.listing_title
                                   WHEN 'title' THEN v.title WHEN 'highlights' THEN v.highlights WHEN 'bat_listing_title' THEN v.bat_listing_title
                                   WHEN 'equipment' THEN v.equipment WHEN 'modifications' THEN v.modifications
                                   WHEN 'numbers_quote' THEN v.numbers_quote END
                            FROM public.vehicles v WHERE v.id = r.origin_id) END;
  IF t IS NULL OR r.match_text IS NULL OR r.match_offset IS NULL THEN txt := t; pos := NULL; RETURN NEXT; RETURN; END IF;
  len := length(r.match_text);
  p := r.match_offset + 1;
  IF substring(t FROM p FOR len) IS DISTINCT FROM r.match_text THEN
    p := r.match_offset;
    IF p < 1 OR substring(t FROM p FOR len) IS DISTINCT FROM r.match_text THEN p := NULL; END IF;
  END IF;
  txt := t; pos := p; RETURN NEXT;
END $$;

-- 6d. every evidence span for one vehicle and claim
CREATE OR REPLACE FUNCTION public.vehicle_claim_evidence_v1(p_vehicle_id uuid, p_claim_key text)
RETURNS TABLE(component text, evidence_table text, evidence_id uuid, reading_id uuid, image_id text, independence_key text,
              identifier text, span_text text, namespace text, polarity text, origin_kind text, base_confidence numeric,
              effective_confidence numeric, stance text, stance_reason text, decodes jsonb)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp SET jit = off AS $fn$
WITH d AS (SELECT * FROM public.vehicle_claim_definitions WHERE claim_key = p_claim_key),
v AS (SELECT id, year, make, model, vin FROM public.vehicles WHERE id = p_vehicle_id),
cc AS (SELECT c.* FROM public.vehicle_claim_components c JOIN d USING (claim_key)),
claim_ids AS (SELECT s.component, upper(s.identifier) AS ident FROM public.spec_reference_identifiers s
               WHERE p_claim_key = ANY (s.claim_keys)),
obs AS (SELECT o.id, o.content_text AS txt, coalesce(o.confidence_score, 0.5)::numeric AS conf,
               o.structured_data->>'image_id' AS image_id, o.structured_data->>'visual_relation' AS vr
          FROM public.vehicle_observations o
         WHERE o.vehicle_id = p_vehicle_id AND coalesce(o.is_superseded, false) = false AND o.content_text IS NOT NULL),
-- identifier spans from text patterns
tspan AS (
  SELECT cc.component, p.namespace, 'vehicle_observations'::text AS ev_table, obs.id AS ev_id, NULL::uuid AS reading_id,
         obs.image_id, obs.conf, obs.vr, obs.txt,
         regexp_substr(obs.txt, p.pattern, 1, n.i, p.flags, p.grp) AS ident,
         regexp_instr(obs.txt, p.pattern, 1, n.i, 0, p.flags, p.grp) AS pos
    FROM cc JOIN public.claim_component_text_patterns p ON p.component = cc.component
   CROSS JOIN obs
   CROSS JOIN LATERAL generate_series(1, regexp_count(obs.txt, p.pattern, 1, p.flags)) n(i)),
-- identifier spans the text reader already stored
rspan AS (
  SELECT cc.component, 'oem'::text AS namespace, r.origin_table AS ev_table, r.origin_id AS ev_id, r.id AS reading_id,
         o.structured_data->>'image_id' AS image_id, coalesce(o.confidence_score, r.confidence, 0.5)::numeric AS conf,
         o.structured_data->>'visual_relation' AS vr, ot.txt, r.code AS ident, ot.pos
    FROM cc JOIN public.vehicle_code_readings r
      ON r.vehicle_id = p_vehicle_id AND r.state = 'active' AND r.kind = ANY (cc.reading_kinds)
    LEFT JOIN public.vehicle_observations o ON r.origin_table = 'vehicle_observations' AND o.id = r.origin_id
    CROSS JOIN LATERAL public.code_reading_origin_text_v1(r.id) ot),
ispan AS (
  SELECT DISTINCT ON (s.component, s.ev_id, upper(s.ident)) s.*
    FROM (SELECT * FROM rspan UNION ALL SELECT * FROM tspan) s
   WHERE s.ident IS NOT NULL AND s.ident <> ''
   ORDER BY s.component, s.ev_id, upper(s.ident), (s.reading_id IS NULL)),
ident_ev AS (
  SELECT s.*, coalesce(public.claim_text_span_polarity_v1(s.txt, s.pos, length(s.ident)), 'asserted') AS pol,
         CASE WHEN s.vr = 'direct_code' AND ok.origin_kind IN ('narrative', 'reference', 'label') THEN 'stamped_cast' ELSE ok.origin_kind END AS okind,
         CASE WHEN s.vr = 'direct_code' AND ok.origin_kind IN ('narrative', 'reference', 'label') THEN 1.0 ELSE ok.weight END AS oweight,
         EXISTS (SELECT 1 FROM claim_ids ci WHERE ci.component = s.component AND ci.ident = upper(s.ident)) AS in_set,
         (SELECT jsonb_agg(jsonb_build_object('decode_rule_id', r.id, 'years', concat_ws('-', r.year_min, r.year_max),
                                              'meaning', r.value, 'citation_title', r.citation_title) ORDER BY r.year_min)
            FROM public.vehicle_decode_rules r, v
           WHERE r.rule_key = s.component AND upper(r.code) = upper(s.ident) AND r.superseded_at IS NULL
             AND (r.make IS NULL OR r.make ILIKE v.make)) AS dec
    FROM ispan s
    LEFT JOIN LATERAL (SELECT * FROM public.evidence_origin_kind_v1(s.txt, coalesce(s.pos, 1), length(s.ident))) ok ON s.txt IS NOT NULL),
ident_rows AS (
  SELECT e.component, e.ev_table, e.ev_id, e.reading_id, e.image_id, coalesce('image:' || e.image_id, e.ev_table || ':' || e.ev_id) AS ikey,
         upper(e.ident) AS identifier,
         substring(e.txt FROM greatest(1, coalesce(e.pos, 1) - 60) FOR length(e.ident) + 120) AS span_text,
         e.namespace, e.pol, coalesce(e.okind, 'narrative') AS okind, e.conf,
         x.stance, x.reason, x.factor, e.oweight, e.dec
    FROM ident_ev e
    JOIN cc ON cc.component = e.component
   CROSS JOIN LATERAL (SELECT * FROM (VALUES (
      CASE WHEN e.pol <> 'asserted' THEN 'excluded'
           WHEN coalesce(e.okind, 'narrative') IN ('lettering', 'reference') THEN 'excluded'
           WHEN e.namespace <> 'oem' THEN 'neutral'
           WHEN e.in_set THEN 'supports'
           WHEN cc.set_closed THEN 'contradicts'
           ELSE 'neutral' END,
      CASE WHEN e.pol <> 'asserted' THEN 'span is ' || e.pol || ', not an assertion about this vehicle'
           WHEN coalesce(e.okind, 'narrative') IN ('lettering', 'reference') THEN 'origin is ' || e.okind || ', not evidence of the part'
           WHEN e.namespace <> 'oem' THEN 'non-OEM identifier (remanufacturer / aftermarket number); does not test the factory identifier'
           WHEN e.in_set THEN 'identifier is in the claim''s cited set'
           WHEN cc.set_closed AND e.dec IS NOT NULL THEN 'identifier decodes to a different application (cited) and is not in the claim''s closed set'
           WHEN cc.set_closed THEN 'identifier is not in the claim''s closed cited set (no cited decode of its own)'
           ELSE 'identifier not in the claim''s set, and the set is not closed' END,
      CASE WHEN e.in_set OR e.dec IS NOT NULL THEN 1.0 ELSE 0.75 END)) t(stance, reason, factor)) x),
-- VIN: the origin record for factory configuration
vin_src AS (
  SELECT i.id AS ev_id, 'vehicle_identifiers'::text AS ev_table, upper(i.value) AS vin, coalesce(i.confidence, 0.8)::numeric AS conf,
         i.source_image_id::text AS image_id, CASE WHEN i.source_kind = 'photo' THEN 'vin_plate' ELSE 'record' END AS okind
    FROM public.vehicle_identifiers i WHERE i.vehicle_id = p_vehicle_id AND i.kind = 'vin' AND i.superseded_at IS NULL
  UNION ALL
  SELECT v.id, 'vehicles', upper(v.vin), 0.8, NULL, 'record' FROM v
   WHERE v.vin IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.vehicle_identifiers i WHERE i.vehicle_id = p_vehicle_id AND i.kind = 'vin' AND i.superseded_at IS NULL)),
vin_rows AS (
  SELECT 'vin_engine_char'::text AS component, s.ev_table, s.ev_id, NULL::uuid AS reading_id, s.image_id,
         coalesce('image:' || s.image_id, s.ev_table || ':' || s.ev_id) AS ikey, ch.c AS identifier,
         'VIN ' || s.vin || ' position ' || ch.p || ' = ' || coalesce(ch.c, '?') AS span_text, 'oem'::text AS namespace,
         'asserted'::text AS pol, s.okind, s.conf,
         CASE WHEN dec.j IS NULL THEN 'neutral' WHEN dec.in_set THEN 'supports' ELSE 'contradicts' END AS stance,
         CASE WHEN ch.c IS NULL THEN 'VIN format not recognised for this make and year'
              WHEN dec.j IS NULL THEN 'engine character has no cited decode for this make, model and year'
              WHEN dec.in_set THEN 'VIN engine character is the claim''s cited code'
              ELSE 'VIN engine character decodes (cited) to a different engine' END AS reason,
         1.0::numeric AS factor, CASE WHEN s.okind = 'vin_plate' THEN 1.0 ELSE 0.8 END::numeric AS oweight, dec.j AS dec
    FROM vin_src s CROSS JOIN v
    LEFT JOIN LATERAL (
      SELECT (f.value->'positions'->'engine'->>0)::int AS p, substr(s.vin, (f.value->'positions'->'engine'->>0)::int, 1) AS c
        FROM public.vehicle_decode_rules f
       WHERE f.rule_key = 'vin_format' AND f.superseded_at IS NULL AND (f.make IS NULL OR f.make ILIKE v.make)
         AND v.year BETWEEN f.year_min AND f.year_max AND s.vin ~ (f.value->>'regex') AND f.value->'positions' ? 'engine'
       LIMIT 1) ch ON true
    LEFT JOIN LATERAL (
      SELECT jsonb_agg(jsonb_build_object('decode_rule_id', r.id, 'meaning', r.value, 'citation_title', r.citation_title,
                                          'citation_locator', r.citation_locator)) AS j,
             bool_or(p_claim_key = ANY (sri.claim_keys)) AS in_set
        FROM public.vehicle_decode_rules r JOIN public.spec_reference_identifiers sri ON sri.decode_rule_id = r.id
       WHERE r.rule_key = 'vin_engine_char' AND r.superseded_at IS NULL AND upper(r.code) = ch.c
         AND (r.make IS NULL OR r.make ILIKE v.make) AND (r.model IS NULL OR v.model ILIKE r.model || '%')
         AND v.year BETWEEN r.year_min AND coalesce(r.year_max, r.year_min)) dec ON true
   WHERE EXISTS (SELECT 1 FROM cc WHERE cc.component = 'vin_engine_char')),
-- mentions of the claim itself (observations, receipt lines, and readings whose span is the claim text)
mtxt AS (
  SELECT 'vehicle_observations'::text AS ev_table, obs.id AS ev_id, obs.image_id, obs.conf, obs.txt, 'narrative'::text AS base_kind
    FROM obs, d WHERE obs.txt ~* d.alias_pattern
  UNION ALL
  SELECT 'receipt_items', ri.id, NULL, 0.9, ri.description, 'document'
    FROM public.receipt_items ri JOIN public.receipts r ON r.id = ri.receipt_id, d
   WHERE r.vehicle_id = p_vehicle_id AND ri.description ~* d.alias_pattern),
mspan AS (
  SELECT m.*, regexp_substr(m.txt, d.alias_pattern, 1, n.i, 'i') AS ident, regexp_instr(m.txt, d.alias_pattern, 1, n.i, 0, 'i') AS pos
    FROM mtxt m, d CROSS JOIN LATERAL generate_series(1, regexp_count(m.txt, d.alias_pattern, 1, 'i')) n(i)),
mention_rows AS (
  SELECT CASE
           WHEN w.nxt ~* '^block' THEN 'block_casting' WHEN w.nxt ~* '^heads?$' THEN 'head_code'
           WHEN w.nxt ~* '^intake' THEN 'intake_casting' WHEN w.nxt ~* '^carb' THEN 'carburetor_part_number'
           WHEN w.nxt ~* '^manifold' THEN 'exhaust_manifold_casting' ELSE 'claim_mention' END AS component,
         m.ev_table, m.ev_id, NULL::uuid AS reading_id, m.image_id,
         coalesce('image:' || m.image_id, m.ev_table || ':' || m.ev_id) AS ikey, upper(m.ident) AS identifier,
         substring(m.txt FROM greatest(1, m.pos - 60) FOR length(m.ident) + 120) AS span_text, 'oem'::text AS namespace,
         w.pol, CASE WHEN w.pol = 'lettering' THEN 'lettering' ELSE m.base_kind END AS okind, m.conf::numeric AS conf,
         CASE WHEN w.pol IN ('negated', 'tribute') THEN 'contradicts'
              WHEN w.pol = 'asserted' THEN 'supports' ELSE 'excluded' END AS stance,
         CASE WHEN w.pol IN ('negated', 'tribute') THEN 'the text ' || w.pol || ' the claim'
              WHEN w.pol = 'asserted' THEN 'the text asserts the claim (testimony, not proof)'
              ELSE 'mention is ' || w.pol || ', not an assertion about this vehicle' END AS reason,
         1.0::numeric AS factor,
         CASE WHEN w.pol = 'lettering' THEN 0 WHEN m.base_kind = 'document' THEN 0.5 ELSE 0.5 END::numeric AS oweight, NULL::jsonb AS dec
    FROM mspan m
   CROSS JOIN LATERAL (SELECT public.claim_text_span_polarity_v1(m.txt, m.pos, length(m.ident), true) AS pol,
                              lower(substring(substring(m.txt FROM m.pos + length(m.ident) FOR 30) FROM '^\W*(\w+)')) AS nxt) w
   WHERE m.ident IS NOT NULL),
-- readings the text reader stored from a claim mention (e.g. engine_cid 455 via cid_sd_prefix on 'SD-455')
reading_rows AS (
  SELECT 'claim_mention'::text AS component, 'vehicle_code_readings'::text AS ev_table, r.id AS ev_id, r.id AS reading_id,
         NULL::text AS image_id, 'reading:' || r.id AS ikey, r.kind || '=' || r.code AS identifier, r.match_text AS span_text,
         'oem'::text AS namespace, pol.p AS pol, 'narrative'::text AS okind, r.confidence AS conf,
         CASE WHEN pol.p = 'asserted' THEN 'neutral' ELSE 'excluded' END AS stance,
         'reading ' || r.kind || ' via ' || r.pattern_key || ' was taken from a claim mention (' || pol.p ||
           CASE WHEN pol.p = 'asserted' THEN '); duplicates the text mention' ELSE '); not engine evidence' END AS reason,
         0::numeric AS factor, 0::numeric AS oweight, NULL::jsonb AS dec
    FROM public.vehicle_code_readings r, d
   CROSS JOIN LATERAL (SELECT public.code_reading_polarity_v1(r.id) AS p) pol
   WHERE r.vehicle_id = p_vehicle_id AND r.state = 'active' AND r.match_text ~* d.alias_pattern),
allrows AS (
  SELECT component, ev_table, ev_id, reading_id, image_id, ikey, identifier, span_text, namespace, pol, okind, conf, stance, reason, factor, oweight, dec FROM ident_rows
  UNION ALL SELECT component, ev_table, ev_id, reading_id, image_id, ikey, identifier, span_text, namespace, pol, okind, conf, stance, reason, factor, oweight, dec FROM vin_rows
  UNION ALL SELECT component, ev_table, ev_id, reading_id, image_id, ikey, identifier, span_text, namespace, pol, okind, conf, stance, reason, factor, oweight, dec FROM mention_rows
  UNION ALL SELECT component, ev_table, ev_id, reading_id, image_id, ikey, identifier, span_text, namespace, pol, okind, conf, stance, reason, factor, oweight, dec FROM reading_rows)
SELECT a.component, a.ev_table, a.ev_id, a.reading_id, a.image_id, a.ikey, a.identifier, a.span_text, a.namespace, a.pol, a.okind,
       round(a.conf, 3), round(CASE WHEN a.stance IN ('supports', 'contradicts') THEN a.conf * a.oweight * a.factor ELSE 0 END, 3),
       a.stance, a.reason, a.dec
  FROM allrows a
$fn$;
COMMENT ON FUNCTION public.vehicle_claim_evidence_v1(uuid, text) IS
  'One row per evidence span for a vehicle and claim: identifier spans (text patterns + stored code readings), the VIN engine character, claim mentions and readings taken from claim mentions; stance supports / contradicts / excluded / neutral with the reason and an effective confidence = base x origin weight x set factor. 20261201120000.';

-- 6e. the verdict per component, plus overall rows per scope
CREATE OR REPLACE FUNCTION public.verify_vehicle_claim(p_vehicle_id uuid, p_claim text)
RETURNS TABLE(claim_key text, component text, scope text, verdict text, confidence numeric, support_score numeric,
              contradict_score numeric, supporting jsonb, contradicting jsonb, excluded jsonb, reference jsonb, note text,
              logic_version text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp SET jit = off AS $fn$
WITH d AS (
  SELECT x.* FROM public.vehicle_claim_definitions x
   WHERE x.claim_key = p_claim OR p_claim ~* x.alias_pattern OR x.label ILIKE '%' || p_claim || '%'
   ORDER BY (x.claim_key = p_claim) DESC, (x.make ILIKE (SELECT make FROM public.vehicles WHERE id = p_vehicle_id)) DESC NULLS LAST
   LIMIT 1),
comps AS (
  SELECT c.claim_key, c.component, c.scope, c.required, c.set_closed, c.closed_basis, c.ordinal FROM public.vehicle_claim_components c JOIN d USING (claim_key)
  UNION ALL SELECT d.claim_key, 'claim_mention', 'testimony', false, false, NULL, 99 FROM d),
ev AS (SELECT e.* FROM d CROSS JOIN LATERAL public.vehicle_claim_evidence_v1(p_vehicle_id, d.claim_key) e),
keyed AS (  -- one value per independent origin (an image, else the row), per stance
  SELECT e.component, e.stance, e.independence_key, max(e.effective_confidence) AS c,
         bool_or(e.origin_kind IN ('stamped_cast', 'vin_plate', 'record', 'document', 'label')) AS hard
    FROM ev e WHERE e.stance IN ('supports', 'contradicts') AND e.effective_confidence > 0
   GROUP BY 1, 2, 3),
agg AS (
  SELECT c.claim_key, c.component, c.scope, c.required, c.set_closed, c.closed_basis, c.ordinal,
         round(1 - coalesce(exp(sum(ln(1 - least(k.c, 0.999))) FILTER (WHERE k.stance = 'supports')), 1), 3) AS s,
         round(1 - coalesce(exp(sum(ln(1 - least(k.c, 0.999))) FILTER (WHERE k.stance = 'contradicts')), 1), 3) AS x,
         count(*) FILTER (WHERE k.stance = 'supports' AND k.hard) AS n_hard
    FROM comps c LEFT JOIN keyed k ON k.component = c.component
   GROUP BY 1, 2, 3, 4, 5, 6, 7),
comp_v AS (
  SELECT a.*,
         CASE WHEN a.s < 0.05 AND a.x < 0.05 THEN 'unknown'
              WHEN a.s < 0.05 AND a.x >= 0.3 THEN 'contradicts'
              WHEN a.s < 0.05 THEN 'unknown'
              WHEN a.x >= 0.05 THEN 'unknown'
              WHEN a.scope = 'testimony' THEN 'unknown'
              WHEN a.n_hard >= 2 AND a.s >= 0.8 THEN 'proven'
              WHEN a.n_hard >= 1 AND a.s >= 0.5 THEN 'likely'
              ELSE 'unknown' END AS verdict,
         CASE WHEN a.s < 0.05 AND a.x < 0.05 THEN 'no evidence for this component'
              WHEN a.s < 0.05 AND a.x >= 0.3 THEN 'contradicting evidence only'
              WHEN a.s < 0.05 THEN 'only weak contradicting evidence'
              WHEN a.x >= 0.05 THEN 'conflicting evidence'
              WHEN a.scope = 'testimony' THEN 'assertions in text are testimony, not proof'
              WHEN a.n_hard = 0 THEN 'support is narrative only; no stamped, plate, record, label or document origin'
              ELSE NULL END AS why
    FROM agg a),
comp_rows AS (
  SELECT cv.claim_key, cv.component, cv.scope, cv.verdict,
         CASE cv.verdict WHEN 'contradicts' THEN cv.x WHEN 'unknown' THEN greatest(cv.s, cv.x) ELSE cv.s END AS confidence,
         cv.s, cv.x,
         (SELECT jsonb_agg(jsonb_build_object('table', e.evidence_table, 'id', e.evidence_id, 'reading_id', e.reading_id, 'image_id', e.image_id,
                  'identifier', e.identifier, 'origin_kind', e.origin_kind, 'confidence', e.effective_confidence, 'reason', e.stance_reason,
                  'decodes', e.decodes) ORDER BY e.effective_confidence DESC)
            FROM ev e WHERE e.component = cv.component AND e.stance = 'supports') AS sup,
         (SELECT jsonb_agg(jsonb_build_object('table', e.evidence_table, 'id', e.evidence_id, 'reading_id', e.reading_id, 'image_id', e.image_id,
                  'identifier', e.identifier, 'origin_kind', e.origin_kind, 'confidence', e.effective_confidence, 'reason', e.stance_reason,
                  'decodes', e.decodes) ORDER BY e.effective_confidence DESC)
            FROM ev e WHERE e.component = cv.component AND e.stance = 'contradicts') AS con,
         (SELECT jsonb_agg(jsonb_build_object('table', e.evidence_table, 'id', e.evidence_id, 'reading_id', e.reading_id, 'image_id', e.image_id,
                  'identifier', e.identifier, 'polarity', e.polarity, 'origin_kind', e.origin_kind, 'stance', e.stance, 'reason', e.stance_reason))
            FROM ev e WHERE e.component = cv.component AND e.stance IN ('excluded', 'neutral')) AS exc,
         (SELECT jsonb_agg(jsonb_build_object('identifier', s.identifier, 'years', concat_ws('-', s.year_min, s.year_max), 'meaning', s.meaning,
                  'citation_url', s.citation_url, 'citation_title', s.citation_title, 'citation_locator', s.citation_locator,
                  'decode_rule_id', s.decode_rule_id) ORDER BY s.identifier, s.year_min)
            FROM public.spec_reference_identifiers s WHERE s.component = cv.component AND cv.claim_key = ANY (s.claim_keys)) AS ref,
         concat_ws('; ', cv.why, CASE WHEN cv.set_closed AND cv.verdict = 'contradicts' THEN 'closed set: ' || cv.closed_basis END) AS note,
         cv.ordinal, cv.required
    FROM comp_v cv),
overall AS (
  SELECT r.claim_key, 'overall:' || r.scope AS component, r.scope,
         CASE WHEN bool_or(r.verdict = 'contradicts') THEN 'contradicts'
              WHEN bool_and(r.verdict = 'proven') FILTER (WHERE r.required) THEN 'proven'
              WHEN bool_and(r.verdict IN ('proven', 'likely')) FILTER (WHERE r.required) THEN 'likely'
              ELSE 'unknown' END AS verdict,
         CASE WHEN bool_or(r.verdict = 'contradicts') THEN max(r.confidence) FILTER (WHERE r.verdict = 'contradicts')
              ELSE min(r.confidence) FILTER (WHERE r.required) END AS confidence,
         string_agg(r.component || '=' || r.verdict, ', ' ORDER BY r.ordinal) AS note
    FROM comp_rows r WHERE r.scope IN ('factory_origin', 'installed_hardware')
   GROUP BY r.claim_key, r.scope)
SELECT claim_key, component, scope, verdict, round(confidence, 3), s, x, sup, con, exc, ref, note, 'vehicle_claim_verification_v1'
  FROM (SELECT claim_key, component, scope, verdict, confidence, s, x, sup, con, exc, ref, note, ordinal AS o FROM comp_rows
        UNION ALL
        SELECT claim_key, component, scope, verdict, confidence, NULL, NULL, NULL, NULL, NULL, NULL,
               'components: ' || note, CASE scope WHEN 'factory_origin' THEN 100 ELSE 101 END FROM overall) z
 ORDER BY o
$fn$;
COMMENT ON FUNCTION public.verify_vehicle_claim(uuid, text) IS
  'Verdict per component of a named claim (claim_key, or text matching a claim alias, e.g. ''SD-455''): proven / likely / unknown / contradicts with supporting, contradicting and excluded evidence ids and the cited reference rows; overall rows per scope. Unknown means the origin records do not settle it. 20261201120000.';

CREATE OR REPLACE FUNCTION public.verify_vehicle_claims_v1(p_vehicle_id uuid)
RETURNS TABLE(claim_key text, component text, scope text, verdict text, confidence numeric, support_score numeric,
              contradict_score numeric, supporting jsonb, contradicting jsonb, excluded jsonb, reference jsonb, note text,
              logic_version text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp SET jit = off AS $fn$
  SELECT f.* FROM public.vehicles v
    JOIN public.vehicle_claim_definitions d ON d.make IS NULL OR v.make ILIKE d.make
   CROSS JOIN LATERAL public.verify_vehicle_claim(v.id, d.claim_key) f
   WHERE v.id = p_vehicle_id
$fn$;
COMMENT ON FUNCTION public.verify_vehicle_claims_v1(uuid) IS 'verify_vehicle_claim for every claim whose make matches the vehicle. 20261201120000.';

-- 7. versioned producer (stores verdicts; dry run by default) and revert-by-run (backup first)
CREATE TABLE IF NOT EXISTS public.vehicle_claim_verdict_runs (
  run_id text PRIMARY KEY,
  producer text NOT NULL,
  logic_version text NOT NULL,
  scope text NOT NULL,
  n_vehicles integer,
  status text NOT NULL DEFAULT 'applying' CHECK (status IN ('applying', 'applied', 'reverted')),
  summary jsonb NOT NULL DEFAULT '{}'::jsonb,
  started_at timestamptz NOT NULL DEFAULT now(),
  applied_at timestamptz,
  reverted_at timestamptz
);
CREATE TABLE IF NOT EXISTS public.vehicle_claim_verdicts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  run_id text NOT NULL REFERENCES public.vehicle_claim_verdict_runs (run_id),
  vehicle_id uuid NOT NULL REFERENCES public.vehicles (id),
  claim_key text NOT NULL,
  component text NOT NULL,
  scope text NOT NULL,
  verdict text NOT NULL CHECK (verdict IN ('proven', 'likely', 'unknown', 'contradicts')),
  confidence numeric,
  support_score numeric,
  contradict_score numeric,
  supporting jsonb,
  contradicting jsonb,
  excluded jsonb,
  reference jsonb,
  note text,
  logic_version text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS vehicle_claim_verdicts_vehicle_idx ON public.vehicle_claim_verdicts (vehicle_id, claim_key);
CREATE INDEX IF NOT EXISTS vehicle_claim_verdicts_run_idx ON public.vehicle_claim_verdicts (run_id);
CREATE TABLE IF NOT EXISTS public.vehicle_claim_verdicts_backup (LIKE public.vehicle_claim_verdicts);
ALTER TABLE public.vehicle_claim_verdicts_backup ADD COLUMN IF NOT EXISTS backed_up_at timestamptz NOT NULL DEFAULT now();
DO $g$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['vehicle_claim_verdict_runs','vehicle_claim_verdicts','vehicle_claim_verdicts_backup'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC, anon, authenticated', t);
    EXECUTE format('GRANT SELECT ON public.%I TO service_role', t);
  END LOOP;
END $g$;

CREATE OR REPLACE FUNCTION public.vehicle_claim_verdicts_produce_v1(p_vehicle_ids uuid[], p_claim text DEFAULT NULL,
                                                                    p_dry_run boolean DEFAULT true, p_run_id text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp SET jit = off AS $fn$
DECLARE rid text := coalesce(p_run_id, 'claim_verdicts_v1_' || to_char(clock_timestamp(), 'YYYYMMDDHH24MISS'));
        summ jsonb; n int;
BEGIN
  IF p_vehicle_ids IS NULL OR cardinality(p_vehicle_ids) = 0 THEN RAISE EXCEPTION 'p_vehicle_ids is required'; END IF;
  IF cardinality(p_vehicle_ids) > 500 THEN RAISE EXCEPTION 'at most 500 vehicles per run'; END IF;
  CREATE TEMP TABLE IF NOT EXISTS _cv_rows (LIKE public.vehicle_claim_verdicts) ON COMMIT DROP;
  TRUNCATE _cv_rows;
  INSERT INTO _cv_rows (id, run_id, vehicle_id, claim_key, component, scope, verdict, confidence, support_score, contradict_score,
                        supporting, contradicting, excluded, reference, note, logic_version, created_at)
  SELECT gen_random_uuid(), rid, v.id, f.claim_key, f.component, f.scope, f.verdict, f.confidence, f.support_score, f.contradict_score,
         f.supporting, f.contradicting, f.excluded, f.reference, f.note, f.logic_version, now()
    FROM unnest(p_vehicle_ids) v(id)
   CROSS JOIN LATERAL (SELECT * FROM public.verify_vehicle_claims_v1(v.id) g
                        WHERE p_claim IS NULL OR g.claim_key = p_claim) f;
  SELECT jsonb_build_object('run_id', rid, 'dry_run', p_dry_run, 'n_vehicles', cardinality(p_vehicle_ids), 'n_rows', count(*),
                            'by_verdict', (SELECT jsonb_object_agg(verdict, k) FROM (SELECT verdict, count(*) k FROM _cv_rows GROUP BY 1) q),
                            'overall', (SELECT jsonb_object_agg(component || ':' || verdict, k) FROM (SELECT component, verdict, count(*) k FROM _cv_rows WHERE component LIKE 'overall:%' GROUP BY 1, 2) q))
    INTO summ FROM _cv_rows;
  IF p_dry_run THEN RETURN summ; END IF;
  INSERT INTO public.vehicle_claim_verdict_runs (run_id, producer, logic_version, scope, n_vehicles, summary)
  VALUES (rid, 'vehicle_claim_verdicts_produce_v1', 'vehicle_claim_verification_v1', coalesce(p_claim, 'all_claims'), cardinality(p_vehicle_ids), summ);
  INSERT INTO public.vehicle_claim_verdicts SELECT * FROM _cv_rows;
  GET DIAGNOSTICS n = ROW_COUNT;
  UPDATE public.vehicle_claim_verdict_runs SET status = 'applied', applied_at = now(), summary = summ || jsonb_build_object('inserted', n)
   WHERE run_id = rid;
  RETURN summ || jsonb_build_object('inserted', n);
END $fn$;

CREATE OR REPLACE FUNCTION public.vehicle_claim_verdicts_revert_v1(p_run_id text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $fn$
DECLARE nb int; nd int;
BEGIN
  INSERT INTO public.vehicle_claim_verdicts_backup SELECT v.*, now() FROM public.vehicle_claim_verdicts v WHERE v.run_id = p_run_id;
  GET DIAGNOSTICS nb = ROW_COUNT;
  DELETE FROM public.vehicle_claim_verdicts WHERE run_id = p_run_id;
  GET DIAGNOSTICS nd = ROW_COUNT;
  IF nb <> nd THEN RAISE EXCEPTION 'backup % <> delete %', nb, nd; END IF;
  UPDATE public.vehicle_claim_verdict_runs SET status = 'reverted', reverted_at = now() WHERE run_id = p_run_id;
  RETURN jsonb_build_object('run_id', p_run_id, 'backed_up', nb, 'deleted', nd);
END $fn$;

DO $g$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY ARRAY['claim_text_span_polarity_v1(text,integer,integer,boolean)', 'evidence_origin_kind_v1(text,integer,integer)',
                           'code_reading_origin_text_v1(uuid)', 'vehicle_claim_evidence_v1(uuid,text)', 'verify_vehicle_claim(uuid,text)',
                           'verify_vehicle_claims_v1(uuid)', 'vehicle_claim_verdicts_produce_v1(uuid[],text,boolean,text)',
                           'vehicle_claim_verdicts_revert_v1(text)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon, authenticated', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO service_role', f);
  END LOOP;
END $g$;

commit;

-- Model-name fold key and one label per key (20261213010100). Extends 20261210093100 (model_text_token rules,
-- model_text_decode_v1, model_name_decodes, model_name_decode_tick_v1); no new object.
--
-- WHY. model_name_decodes.sub_model_key (what the family map groups on) is the decoded name lower-cased with other
-- characters as one space, so spacing, hyphens and the position of the family name split one car into several. Measured
-- 2026-12-12 (model_name_decodes x mv_family_market): 78,886 names -> 51,862 keys (55,310 spellings). Mercedes-Benz SL 453
-- names -> 266 keys ("280SL", "280 SL", "280sl"; "190 SL", "190SL"), Toyota Land Cruiser 531 -> 408 ("Land Cruiser FJ40",
-- "FJ-40 Land Cruiser", "FJ-40", "Land Cruiser Fj-40"), Ford F-150 489 -> 362 ("F-150", "F150", "F 150", "F-150 4×4").
--
-- ROWS.
--  1. model_name_decodes.fold_key: the decoded sub-model lower-cased, the family's own name taken out wherever it stands
--     (only when that name is four characters or more: "FJ-40 Land Cruiser" = "Land Cruiser FJ40" = "FJ-40"; a short
--     family such as SL stays in the key, so "500SL" and "SL500" stay two cars), "×" read as "x", "½ ¼ ¾" as "1/2 1/4 3/4"
--     ("4½ Litre" = "4 1/2 Litre", never "4¼ Litre"), every non-alphanumeric character removed. model_name_decodes.sub_model_decoded keeps the decoder's own spelling.
--  2. One label per (brand, family_key, fold_key), written to sub_model on every name of the key, with
--     sub_model_key = that label under the reader formula (lower case, other characters as one space), so the readers
--     and the drill-in (treemap_family_models / _sales, FamilySalesChart.subModelKey) are unchanged. The label is the
--     canonical_models spelling (canonical_model or canonical_series of the make) whose fold key is the group's, else
--     the group's spelling with the most sales (then dollars, then names, then text). A curated family's label is its
--     rule label; canonical_models is not consulted there.
--  3. model_name_decode_tick_v1 writes 1 and 2: after its upsert it re-labels every key of the families it touched.
--     It no longer skips family_key 'other' (17,940 of 96,763 mv_family_market names had no fold row for that reason):
--     a name with no family folds by its own text inside its brand's "other" bucket. Why those names have no family
--     is upstream (make text mis-parsed, no canonical_models family, families under 3 sales) and is not changed here.
--  4. model_text_decode_v1: qualifier label_whole (a trim rule whose label is the whole sub-model name, e.g. "300 SL",
--     not family + badge) and slot lot_text (sale-catalogue text that is not the car: "vin. wbs...", "for Charity",
--     "w/Trailer"), removed from the name like body and transmission tokens.
--  5. model_text_token rule rows, every make: drivetrain (4×4, 4WD, AWD, xDrive ...), pickup / SUV / saloon / cab / bed
--     body words, decimal "-litre" displacement, "Premium Plus", and the lot_text tokens.
--  6. model_text_rules_version_v1 carries a decoder version, so a decoder change re-folds every name (the tick takes
--     them 2,000 at a time; this migration also sets the key and label of the existing rows in place).
-- Tables written: vehicle_decode_rules (insert), model_name_decodes (derived fold; add columns, update). vehicles.model is
-- the witness and is not edited. Revert: supabase/sql/revert_20261213010100_model_name_fold_key.sql

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '120s';

-- ── 1. columns ───────────────────────────────────────────────────────────────────────────────────────────────────────
ALTER TABLE public.model_name_decodes ADD COLUMN IF NOT EXISTS sub_model_decoded text;
ALTER TABLE public.model_name_decodes ADD COLUMN IF NOT EXISTS fold_key text;
CREATE INDEX IF NOT EXISTS model_name_decodes_fold_key ON public.model_name_decodes (brand, family_key, fold_key);
COMMENT ON COLUMN public.model_name_decodes.sub_model_decoded IS
  'The decoder''s own spelling of the sub-model for this name (model_text_decode_v1.sub_model), before the label of its fold key is chosen.';
COMMENT ON COLUMN public.model_name_decodes.fold_key IS
  'What makes two names one sub-model inside a family: sub_model_decoded lower-cased, the family name removed (families of '
  'four characters or more), "×" as "x", "½ ¼ ¾" as "1/2 1/4 3/4", non-alphanumerics removed. sub_model is the one label of this key; sub_model_key '
  'is that label under the reader formula.';

-- ── 5. rule rows ─────────────────────────────────────────────────────────────────────────────────────────────────────
INSERT INTO public.vehicle_decode_rules (rule_key, make, model, code, qualifiers, value, citation_class, citation_url,
                                         citation_title, citation_locator, cited_on)
SELECT 'model_text_token', NULL, NULL, r.code,
       jsonb_build_object('slot', r.slot, 'pattern', r.pattern, 'priority', r.priority),
       jsonb_build_object('label', r.label),
       'web_reference', r.citation_url,
       'Wikipedia: ' || replace(substring(r.citation_url from '/wiki/(.*)$'), '_', ' '),
       'model-text token vocabulary (' || r.slot || ')', DATE '2026-12-12'
FROM (VALUES
-- slot, code, label, pattern (POSIX ARE over the lower-cased, space-collapsed model text), priority, citation
('option','DRIVETRAIN','Drivetrain','\m(?:4 ?[x×''’′] ?4|4 ?[x×] ?2|[24]wd|awd|rwd|fwd|(?:four|all|two|rear|front)[- ]wheel[- ]drive|xdrive|sdrive|4matic)(?![[:alnum:]])',10,'https://en.wikipedia.org/wiki/Drive_wheel'),
('body','PICKUP','Pickup','\mpick-?up(?: truck)?\M',10,'https://en.wikipedia.org/wiki/Pickup_truck'),
('body','SUV','SUV','\msuv\M|\msport[- ]utility(?: vehicle)?\M',10,'https://en.wikipedia.org/wiki/Sport_utility_vehicle'),
('body','SALOON','Sedan','\m(?:sports? |(?:four|two|[24])[- ]door )?saloon\M',10,'https://en.wikipedia.org/wiki/Sedan_(automobile)'),
('body','CAB','Cab','\m(?:crew|extended|regular|standard|single|double|quad|mega|club|king|super|access|xtra) ?cab\M|\msuper ?crew\M|\mcrew ?max\M',9,'https://en.wikipedia.org/wiki/Pickup_truck'),
('body','BED','Bed','\m(?:short|long)[- ]?(?:bed|box)\M|\m(?:step|flare|fleet|style)-?side\M|\mdually\M|\mflat-?bed\M',8,'https://en.wikipedia.org/wiki/Pickup_truck'),
('engine','LITRE_WORD','Displacement','\m[1-9]\.[0-9][- ]?lit(?:re|er)s?\M',11,'https://en.wikipedia.org/wiki/Engine_displacement'),
('edition','PREMIUM_PLUS','Premium Plus','\mpremium plus\M',5,'https://en.wikipedia.org/wiki/Trim_level_(automobile)'),
('lot_text','VIN','VIN in the name','\mvin\.? ?[a-z0-9]{5,17}\M',10,'https://en.wikipedia.org/wiki/Vehicle_identification_number'),
('lot_text','CHARITY','Charity lot','\mfor charity\M',10,'https://en.wikipedia.org/wiki/Charity_auction'),
('lot_text','WITH_TRAILER','Sold with a trailer','\m(?:w/ ?|with )trailer\M',10,'https://en.wikipedia.org/wiki/Trailer_(vehicle)')
) AS r(slot, code, label, pattern, priority, citation_url)
ON CONFLICT DO NOTHING;

-- ── 6. rules version carries the decoder version ─────────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.model_text_rules_version_v1()
 RETURNS text LANGUAGE sql STABLE SET search_path TO 'public', 'pg_temp' AS $function$
  -- 'd2': decoder 20261213010100 (fold key, label_whole, lot_text). Change it when the decoder or the fold changes.
  SELECT md5('d2:' || coalesce(string_agg(d.id::text || ':' || d.qualifiers::text || ':' || d.value::text || ':'
                                 || coalesce(d.make, '') || ':' || coalesce(d.model, ''), ',' ORDER BY d.id), ''))
    FROM public.vehicle_decode_rules d WHERE d.rule_key = 'model_text_token' AND d.superseded_at IS NULL
$function$;

-- ── 4. decoder: label_whole and lot_text ─────────────────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.model_text_decode_v1(p_brand text[], p_family text[], p_model text[])
 RETURNS TABLE(ord integer, sub_model text, sub_model_key text, curated boolean, badge_held_by text, residual text, slots jsonb)
 LANGUAGE sql STABLE SET search_path TO 'public', 'pg_temp' AS $function$
  WITH n AS MATERIALIZED (
    SELECT i AS ord, p_brand[i] AS brand, p_family[i] AS family,
           regexp_replace(btrim(coalesce(p_model[i], '')), '\s+', ' ', 'g') AS o
      FROM generate_subscripts(p_model, 1) i),
  n2 AS MATERIALIZED (SELECT n.*, lower(n.o) AS l, lower(coalesce(n.family, '')) AS fam_l FROM n),
  r AS MATERIALIZED (
    SELECT d.id, d.make, d.model AS fam, d.code, d.qualifiers ->> 'slot' AS slot, d.qualifiers ->> 'pattern' AS pattern,
           coalesce((d.qualifiers ->> 'priority')::int, 0) AS priority,
           coalesce((d.qualifiers ->> 'holds_badge')::boolean, false) AS holds_badge,
           coalesce((d.qualifiers ->> 'label_whole')::boolean, false) AS label_whole,
           d.qualifiers ->> 'label_case' AS label_case, d.value ->> 'label' AS label,
           CASE WHEN d.model IS NOT NULL THEN 2 WHEN d.make IS NOT NULL THEN 1 ELSE 0 END AS spec
      FROM public.vehicle_decode_rules d
     WHERE d.rule_key = 'model_text_token' AND d.superseded_at IS NULL),
  cur AS MATERIALIZED (
    SELECT DISTINCT lower(r.make) AS mk, lower(r.fam) AS fm FROM r WHERE r.slot = 'trim' AND r.fam IS NOT NULL AND r.make IS NOT NULL),
  -- rule-major: one compiled pattern runs over the whole batch before the next
  c AS MATERIALIZED (
    SELECT x.ord, r.id AS rule_id, r.slot, r.code, r.priority, r.spec, r.holds_badge, r.label_whole,
           CASE r.label_case WHEN 'upper' THEN upper(x.m) WHEN 'initcap' THEN initcap(x.m) ELSE r.label END AS label,
           x.m, x.pos, length(x.m) AS len
      FROM r CROSS JOIN LATERAL (
        SELECT n2.ord, regexp_substr(n2.l, r.pattern) AS m, regexp_instr(n2.l, r.pattern) AS pos
          FROM n2
         WHERE (r.make IS NULL OR lower(r.make) = lower(n2.brand)) AND (r.fam IS NULL OR lower(r.fam) = n2.fam_l)
           AND n2.l ~ r.pattern) x
     WHERE coalesce(x.m, '') <> ''),
  -- a match survives unless an overlapping match is longer, or as long and more specific, or of higher priority
  s AS MATERIALIZED (
    SELECT c.* FROM c
     WHERE NOT EXISTS (SELECT 1 FROM c c2 WHERE c2.ord = c.ord AND c2.rule_id <> c.rule_id
                         AND c2.pos < c.pos + c.len AND c.pos < c2.pos + c2.len
                         AND (c2.len, c2.spec, c2.priority, c2.rule_id::text) > (c.len, c.spec, c.priority, c.rule_id::text))),
  best AS MATERIALIZED (
    SELECT DISTINCT ON (s.ord, s.slot) s.* FROM s ORDER BY s.ord, s.slot, s.spec DESC, s.priority DESC, s.len DESC, s.rule_id),
  bagg AS (
    SELECT b.ord,
           max(b.label) FILTER (WHERE b.slot = 'trim') AS trim_label,
           coalesce(bool_or(b.label_whole) FILTER (WHERE b.slot = 'trim'), false) AS trim_whole,
           max(b.m) FILTER (WHERE b.slot = 'presentation' AND b.holds_badge) AS held,
           jsonb_object_agg(b.slot, jsonb_build_object('code', b.code, 'label', b.label, 'match', b.m, 'pos', b.pos,
                                                       'rule_id', b.rule_id)) AS slots
      FROM best b GROUP BY b.ord),
  sagg AS (
    SELECT s.ord,
           array_agg(s.pos ORDER BY s.pos DESC) FILTER (WHERE s.slot IN ('body','transmission','engine','presentation','edition','option','lot_text')
                                                          AND position(s.m IN n2.fam_l) = 0) AS strip_pos,
           array_agg(s.len ORDER BY s.pos DESC) FILTER (WHERE s.slot IN ('body','transmission','engine','presentation','edition','option','lot_text')
                                                          AND position(s.m IN n2.fam_l) = 0) AS strip_len,
           array_agg(s.pos ORDER BY s.pos DESC) AS all_pos,
           array_agg(s.len ORDER BY s.pos DESC) AS all_len
      FROM s JOIN n2 ON n2.ord = s.ord GROUP BY s.ord),
  per AS (
    SELECT n2.ord, n2.o, n2.l, n2.family, n2.fam_l,
           EXISTS (SELECT 1 FROM cur WHERE cur.mk = lower(n2.brand) AND cur.fm = n2.fam_l) AS curated,
           bagg.trim_label, coalesce(bagg.trim_whole, false) AS trim_whole, bagg.held, bagg.slots,
           sagg.strip_pos, sagg.strip_len, sagg.all_pos, sagg.all_len
      FROM n2 LEFT JOIN bagg ON bagg.ord = n2.ord LEFT JOIN sagg ON sagg.ord = n2.ord),
  shaped AS (
    SELECT per.*,
           CASE WHEN per.curated THEN
                  CASE WHEN per.held IS NOT NULL AND per.trim_label IS NOT NULL THEN per.family || ' · Tribute / clone'
                       WHEN per.trim_whole THEN per.trim_label
                       ELSE per.family || coalesce(' ' || per.trim_label, '') END
                ELSE coalesce(public.model_text_strip_spans_v1(per.o, per.strip_pos, per.strip_len), per.family, per.o) END AS sub_model,
           -- what no rule read: the text minus every accepted token and the family's own name
           public.model_text_strip_spans_v1(
             CASE WHEN per.fam_l <> '' AND position(per.fam_l IN per.l) > 0
                  THEN overlay(per.l PLACING repeat(' ', length(per.fam_l)) FROM position(per.fam_l IN per.l) FOR length(per.fam_l))
                  ELSE per.l END,
             per.all_pos, per.all_len) AS residual
      FROM per)
  SELECT shaped.ord, shaped.sub_model,
         btrim(regexp_replace(lower(shaped.sub_model), '[^[:alnum:]]+', ' ', 'g')) AS sub_model_key,
         shaped.curated,
         CASE WHEN shaped.trim_label IS NOT NULL THEN shaped.held END AS badge_held_by,
         shaped.residual, coalesce(shaped.slots, '{}'::jsonb)
    FROM shaped
$function$;

COMMENT ON FUNCTION public.model_text_decode_v1(text[], text[], text[]) IS
  'model_text_decode_v1 (20261210093100, 20261213010100): reads slot tokens out of model strings by vehicle_decode_rules '
  'rule_key model_text_token. One row per input position: sub_model (the keyed name), curated (the family has a trim '
  'vocabulary), badge_held_by (a tribute / clone word that keeps the badge from being keyed), residual (text no rule read) '
  'and slots (slot -> code, label, match, pos, rule_id). Qualifier label_whole: the trim label is the whole sub-model name. '
  'Slot lot_text: sale-catalogue text removed from the name. Read-only; model_name_decode_tick_v1 folds it.';

-- ── 3. the tick: fold key and label after the upsert ─────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.model_name_decode_tick_v1(p_limit integer DEFAULT 2000)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $function$
DECLARE v_ver text; v_n int := 0; v_l int := 0; v_t0 timestamptz := clock_timestamp();
        b text[]; fk text[]; mk text[]; fam text[]; mdl text[];
BEGIN
  IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 10000 THEN RAISE EXCEPTION 'model_name_decode_tick_v1: limit 1..10000'; END IF;
  IF NOT pg_try_advisory_xact_lock(hashtext('model_name_decode_tick_v1')) THEN
    RETURN jsonb_build_object('skipped', 'another tick holds the lock');
  END IF;
  v_ver := public.model_text_rules_version_v1();
  WITH cur AS (
    SELECT DISTINCT lower(d.make) AS mk, lower(d.model) AS fm FROM public.vehicle_decode_rules d
     WHERE d.rule_key = 'model_text_token' AND d.superseded_at IS NULL AND d.qualifiers ->> 'slot' = 'trim'
       AND d.make IS NOT NULL AND d.model IS NOT NULL),
  todo AS (
    SELECT m.brand, m.family_key, m.model_key, m.family, m.model
      FROM public.mv_family_market m
      LEFT JOIN public.model_name_decodes d ON d.brand = m.brand AND d.family_key = m.family_key AND d.model_key = m.model_key
     WHERE nullif(btrim(m.model), '') IS NOT NULL   -- names with no family (family_key 'other') fold too, by their own text
       AND (d.brand IS NULL OR d.rules_version <> v_ver OR d.model_text IS DISTINCT FROM m.model)
     ORDER BY (EXISTS (SELECT 1 FROM cur WHERE cur.mk = lower(m.brand) AND cur.fm = lower(m.family))) DESC,
              m.usd DESC NULLS LAST, m.brand, m.family_key, m.model_key
     LIMIT p_limit)
  SELECT array_agg(t.brand ORDER BY t.brand, t.family_key, t.model_key), array_agg(t.family_key ORDER BY t.brand, t.family_key, t.model_key),
         array_agg(t.model_key ORDER BY t.brand, t.family_key, t.model_key), array_agg(t.family ORDER BY t.brand, t.family_key, t.model_key),
         array_agg(t.model ORDER BY t.brand, t.family_key, t.model_key)
    INTO b, fk, mk, fam, mdl FROM todo t;
  IF b IS NOT NULL THEN

  INSERT INTO public.model_name_decodes AS t (brand, family_key, model_key, family, model_text, sub_model, sub_model_key, sub_model_decoded, curated,
    trim_code, trim_label, trim_match, trim_rule_id, badge_held_by,
    body_code, body_label, body_match, body_rule_id,
    transmission_code, transmission_label, transmission_match, transmission_rule_id,
    engine_code, engine_label, engine_match, engine_rule_id,
    edition_code, edition_label, edition_match, edition_rule_id,
    option_code, option_label, option_match, option_rule_id,
    generation_code, generation_label, generation_match, generation_rule_id,
    presentation_code, presentation_label, presentation_match, presentation_rule_id,
    residual, rules_version, decoded_at)
  SELECT b[x.ord], fk[x.ord], mk[x.ord], fam[x.ord], mdl[x.ord], x.sub_model, x.sub_model_key, x.sub_model, x.curated,
         CASE WHEN x.badge_held_by IS NULL THEN x.slots #>> '{trim,code}' END,
         CASE WHEN x.badge_held_by IS NULL THEN x.slots #>> '{trim,label}' END,
         x.slots #>> '{trim,match}',
         CASE WHEN x.badge_held_by IS NULL THEN (x.slots #>> '{trim,rule_id}')::uuid END,
         x.badge_held_by,
         x.slots #>> '{body,code}', x.slots #>> '{body,label}', x.slots #>> '{body,match}', (x.slots #>> '{body,rule_id}')::uuid,
         x.slots #>> '{transmission,code}', x.slots #>> '{transmission,label}', x.slots #>> '{transmission,match}',
         (x.slots #>> '{transmission,rule_id}')::uuid,
         x.slots #>> '{engine,code}', x.slots #>> '{engine,label}', x.slots #>> '{engine,match}', (x.slots #>> '{engine,rule_id}')::uuid,
         x.slots #>> '{edition,code}', x.slots #>> '{edition,label}', x.slots #>> '{edition,match}', (x.slots #>> '{edition,rule_id}')::uuid,
         x.slots #>> '{option,code}', x.slots #>> '{option,label}', x.slots #>> '{option,match}', (x.slots #>> '{option,rule_id}')::uuid,
         x.slots #>> '{generation,code}', x.slots #>> '{generation,label}', x.slots #>> '{generation,match}',
         (x.slots #>> '{generation,rule_id}')::uuid,
         x.slots #>> '{presentation,code}', x.slots #>> '{presentation,label}', x.slots #>> '{presentation,match}',
         (x.slots #>> '{presentation,rule_id}')::uuid,
         x.residual, v_ver, now()
    FROM public.model_text_decode_v1(b, fam, mdl) x
  ON CONFLICT (brand, family_key, model_key) DO UPDATE SET
    family = EXCLUDED.family, model_text = EXCLUDED.model_text, sub_model = EXCLUDED.sub_model,
    sub_model_key = EXCLUDED.sub_model_key, sub_model_decoded = EXCLUDED.sub_model_decoded, curated = EXCLUDED.curated,
    trim_code = EXCLUDED.trim_code, trim_label = EXCLUDED.trim_label, trim_match = EXCLUDED.trim_match,
    trim_rule_id = EXCLUDED.trim_rule_id, badge_held_by = EXCLUDED.badge_held_by,
    body_code = EXCLUDED.body_code, body_label = EXCLUDED.body_label, body_match = EXCLUDED.body_match,
    body_rule_id = EXCLUDED.body_rule_id,
    transmission_code = EXCLUDED.transmission_code, transmission_label = EXCLUDED.transmission_label,
    transmission_match = EXCLUDED.transmission_match, transmission_rule_id = EXCLUDED.transmission_rule_id,
    engine_code = EXCLUDED.engine_code, engine_label = EXCLUDED.engine_label, engine_match = EXCLUDED.engine_match,
    engine_rule_id = EXCLUDED.engine_rule_id,
    edition_code = EXCLUDED.edition_code, edition_label = EXCLUDED.edition_label, edition_match = EXCLUDED.edition_match,
    edition_rule_id = EXCLUDED.edition_rule_id,
    option_code = EXCLUDED.option_code, option_label = EXCLUDED.option_label, option_match = EXCLUDED.option_match,
    option_rule_id = EXCLUDED.option_rule_id,
    generation_code = EXCLUDED.generation_code, generation_label = EXCLUDED.generation_label,
    generation_match = EXCLUDED.generation_match, generation_rule_id = EXCLUDED.generation_rule_id,
    presentation_code = EXCLUDED.presentation_code, presentation_label = EXCLUDED.presentation_label,
    presentation_match = EXCLUDED.presentation_match, presentation_rule_id = EXCLUDED.presentation_rule_id,
    residual = EXCLUDED.residual, rules_version = EXCLUDED.rules_version, decoded_at = EXCLUDED.decoded_at;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  END IF;

  -- fold key and one label per key, for every family this tick touched and every row that has no key yet
  WITH fam AS (
    SELECT DISTINCT u.brand, u.family_key FROM unnest(b, fk) AS u(brand, family_key)
    UNION
    SELECT DISTINCT d.brand, d.family_key FROM public.model_name_decodes d WHERE d.fold_key IS NULL),
  famrx AS (  -- the family's own name as a pattern, any separator between its parts; only names of 4+ characters
    SELECT f.brand, f.family_key,
           CASE WHEN length(regexp_replace(lower(coalesce(max(d.family), '')), '[^[:alnum:]]+', '', 'g')) >= 4
                THEN '\m' || regexp_replace(btrim(regexp_replace(lower(max(d.family)), '[^[:alnum:]]+', ' ', 'g')), ' ', '[^[:alnum:]]*', 'g') || '\M' END AS rx
      FROM fam f JOIN public.model_name_decodes d ON d.brand = f.brand AND d.family_key = f.family_key
     GROUP BY f.brand, f.family_key),
  rws AS (
    SELECT d.brand, d.family_key, d.model_key, d.curated, coalesce(d.sub_model_decoded, d.sub_model) AS spelling,
           regexp_replace(replace(replace(replace(translate(CASE WHEN x.rx IS NULL THEN lower(coalesce(d.sub_model_decoded, d.sub_model))
                                         ELSE regexp_replace(lower(coalesce(d.sub_model_decoded, d.sub_model)), x.rx, ' ', 'g') END,
                                    '×', 'x'), '½', ' 1/2'), '¼', ' 1/4'), '¾', ' 3/4'), '[^[:alnum:]]+', '', 'g') AS k
      FROM public.model_name_decodes d JOIN famrx x ON x.brand = d.brand AND x.family_key = d.family_key),
  grp AS (
    SELECT r.brand, r.family_key, r.k, r.spelling, bool_or(r.curated) AS curated,
           coalesce(sum(m.sold), 0) AS sold, coalesce(sum(m.usd), 0) AS usd, count(*) AS n
      FROM rws r
      LEFT JOIN public.mv_family_market m ON m.brand = r.brand AND m.family_key = r.family_key AND m.model_key = r.model_key
     GROUP BY r.brand, r.family_key, r.k, r.spelling),
  canon AS (  -- canonical_models spellings of the make, keyed the same way inside each family
    SELECT x.brand, x.family_key,
           regexp_replace(replace(replace(replace(translate(CASE WHEN x.rx IS NULL THEN lower(cs.s) ELSE regexp_replace(lower(cs.s), x.rx, ' ', 'g') END,
                                    '×', 'x'), '½', ' 1/2'), '¼', ' 1/4'), '¾', ' 3/4'), '[^[:alnum:]]+', '', 'g') AS k,
           (array_agg(cs.s ORDER BY cs.pri, cs.s COLLATE "C"))[1] AS spelling
      FROM famrx x
      JOIN public.canonical_models cm ON lower(cm.make) = lower(x.brand)
      CROSS JOIN LATERAL (VALUES (1, btrim(cm.canonical_model)), (2, btrim(cm.canonical_series))) AS cs(pri, s)
     WHERE nullif(cs.s, '') IS NOT NULL
     GROUP BY 1, 2, 3),
  lab AS (
    SELECT DISTINCT ON (g.brand, g.family_key, g.k) g.brand, g.family_key, g.k,
           CASE WHEN g.curated THEN g.spelling ELSE coalesce(c.spelling, g.spelling) END AS label
      FROM grp g
      LEFT JOIN canon c ON c.brand = g.brand AND c.family_key = g.family_key AND c.k = g.k
     ORDER BY g.brand, g.family_key, g.k, g.sold DESC, g.usd DESC, g.n DESC, g.spelling COLLATE "C")
  UPDATE public.model_name_decodes d
     SET fold_key = r.k, sub_model = l.label,
         sub_model_key = btrim(regexp_replace(lower(l.label), '[^[:alnum:]]+', ' ', 'g'))
    FROM rws r JOIN lab l ON l.brand = r.brand AND l.family_key = r.family_key AND l.k = r.k
   WHERE d.brand = r.brand AND d.family_key = r.family_key AND d.model_key = r.model_key
     AND (d.fold_key IS DISTINCT FROM r.k OR d.sub_model IS DISTINCT FROM l.label
          OR d.sub_model_key IS DISTINCT FROM btrim(regexp_replace(lower(l.label), '[^[:alnum:]]+', ' ', 'g')));
  GET DIAGNOSTICS v_l = ROW_COUNT;
  RETURN jsonb_build_object('decoded', v_n, 'relabeled', v_l, 'rules_version', v_ver,
                            'ms', round(extract(epoch FROM clock_timestamp() - v_t0) * 1000));
END $function$;
REVOKE ALL ON FUNCTION public.model_name_decode_tick_v1(integer) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.model_text_decode_v1(text[], text[], text[]) FROM PUBLIC, anon, authenticated;

-- ── 2. existing rows take their key and label now; the tick re-decodes them under the new rules after ────────────────
UPDATE public.model_name_decodes SET sub_model_decoded = sub_model WHERE sub_model_decoded IS NULL;
COMMIT;

SET lock_timeout = '5s';
SET statement_timeout = '110s';
SELECT public.model_name_decode_tick_v1(1);

SELECT cron.schedule('model-name-decode', '*/3 * * * *',
  $c$SET client_min_messages = error; SET statement_timeout = '50s'; SET lock_timeout = '2s'; SELECT public.model_name_decode_tick_v1(4000);$c$);

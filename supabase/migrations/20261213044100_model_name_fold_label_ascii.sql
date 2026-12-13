-- Model-name fold: drop the fold-key index, spell labels so the reader key keeps fractions (20261213044100).
--
-- 1. DROP INDEX model_name_decodes_fold_key (added by 20261213010100). The planner took it for lookups by
--    (brand, family_key, model_key) in place of the primary key and read a whole family per probe:
--    vehicle_model_text_decode_tick_v1's selection went from ~2 s to 60-146 s (EXPLAIN ANALYZE 2026-12-13: Index Scan
--    using model_name_decodes_fold_key, 0.76 ms x 76,320 loops) and cron vehicle-model-text-decode has timed out at
--    50 s since 04:18 UTC. Nothing needs the index: the re-label step reads families by the primary key's prefix.
-- 2. model_name_decode_tick_v1: the label of a fold key is written with "×" as "x" and "½ ¼ ¾" as "1/2 1/4 3/4".
--    sub_model_key is the reader formula of the label, and that formula drops those characters, so two fold keys
--    ("3½ Litre Vanden Plas Tourer", "3 Litre Vanden Plas Tourer") shared one reader key and drew as one tile.
--    Measured live 2026-12-13: 89 (brand, family_key, sub_model_key) with more than one fold_key.
-- Tables written: model_name_decodes (derived fold; labels of the affected keys, by the tick's own re-label pass).
-- Revert: re-run the model_name_decode_tick_v1 body of 20261213030300; the index is not wanted back.

-- CONCURRENTLY: waits for the transactions reading the table (the vehicle tick holds it ~50 s of every 120 s) without
-- queueing every other reader behind an exclusive lock; so the wait may be long, and this statement runs on its own.
SET lock_timeout = '100s';
SET statement_timeout = '115s';
DROP INDEX CONCURRENTLY IF EXISTS public.model_name_decodes_fold_key;

SET lock_timeout = '5s';
SET statement_timeout = '60s';

CREATE OR REPLACE FUNCTION public.model_name_decode_tick_v1(p_limit integer DEFAULT 2000)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $function$
DECLARE v_ver text; v_n int := 0; v_l int := 0; v_c int; v_lo int := 1; v_total int; v_t0 timestamptz := clock_timestamp();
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
  -- 1,000 names a pass: the decoder's overlap step is superlinear in batch size (measured live 2026-12-13: 1,000 names
  -- 1.2 s, 4,000 names 14.8 s), and a tick that has spent 40 s keeps the rest for the next one
  v_total := array_length(b, 1);
  WHILE v_lo <= v_total LOOP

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
  SELECT b[v_lo + x.ord - 1], fk[v_lo + x.ord - 1], mk[v_lo + x.ord - 1], fam[v_lo + x.ord - 1], mdl[v_lo + x.ord - 1], x.sub_model, x.sub_model_key, x.sub_model, x.curated,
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
    FROM public.model_text_decode_v1(b[v_lo : v_lo + 999], fam[v_lo : v_lo + 999], mdl[v_lo : v_lo + 999]) x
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
  GET DIAGNOSTICS v_c = ROW_COUNT;
  v_n := v_n + v_c;
  v_lo := v_lo + 1000;
  EXIT WHEN clock_timestamp() - v_t0 > interval '40 seconds';
  END LOOP;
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
           -- the label is spelled so the reader key (lower case, other characters as one space) keeps what the fold key
           -- keeps: "×" as "x", "½ ¼ ¾" as "1/2 1/4 3/4" ("4½ Litre" and "4¼ Litre" must not both read "4 litre")
           btrim(regexp_replace(replace(replace(replace(translate(
             CASE WHEN g.curated THEN g.spelling ELSE coalesce(c.spelling, g.spelling) END,
             '×', 'x'), '½', ' 1/2'), '¼', ' 1/4'), '¾', ' 3/4'), '\s+', ' ', 'g')) AS label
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

-- the affected rows lose their key, so the next tick's re-label pass takes their families; done under the tick's own
-- advisory lock so it does not wait on a running tick's row locks
SET statement_timeout = '110s';
DO $relabel$
BEGIN
  FOR i IN 1 .. 60 LOOP
    EXIT WHEN pg_try_advisory_xact_lock(hashtext('model_name_decode_tick_v1'));
    PERFORM pg_sleep(1);
  END LOOP;
  UPDATE public.model_name_decodes SET fold_key = NULL
   WHERE sub_model ~ '[×½¼¾]' OR (brand, family_key, sub_model_key) IN (
     SELECT brand, family_key, sub_model_key FROM public.model_name_decodes GROUP BY 1, 2, 3 HAVING count(DISTINCT fold_key) > 1);
END $relabel$;

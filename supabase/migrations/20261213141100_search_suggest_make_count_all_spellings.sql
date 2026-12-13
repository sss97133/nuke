-- Search suggestions count a make across all of its spellings.
--
-- search_suggest_refresh() took a make's public-vehicle count from mv_vehicle_name_dictionary rows whose make text
-- equals the display name, so rows spelled another way were left out: mercedes benz 5,514, rolls royce 1,720,
-- international harvester 1,526, austin healey 588 (2026-12-13; all of them carry canonical_make_id). The count now
-- folds every dictionary spelling through canonical_make_labels (20261213133300) before the join.
-- Counting vehicles by canonical_make_id directly was measured first and rejected: the grouped read of public
-- vehicles through that column was cancelled at 240 s; the dictionary fold reads 194k stored rows.
-- mv_vehicle_name_dictionary itself is unchanged (mv_model_family_names is built on it).

BEGIN;

SET LOCAL lock_timeout = '10s';
SET LOCAL statement_timeout = '120s';

CREATE OR REPLACE FUNCTION public.search_suggest_refresh()
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE
  v_new integer; v_old integer; v_deleted integer; v_upserted integer;
BEGIN
  DROP TABLE IF EXISTS pg_temp.search_suggest_next;
  CREATE TEMP TABLE search_suggest_next ON COMMIT DROP AS
  WITH dict AS (
    -- Every spelling of a make counts under the make: "mercedes benz", "rolls royce", "austin healey" and
    -- "international harvester" are aliases in canonical_makes, so their rows join their make's count.
    SELECT coalesce(lower(l.display_name), d.make_l) AS make_l, sum(d.vehicles)::bigint AS n
      FROM public.mv_vehicle_name_dictionary d
      LEFT JOIN public.canonical_make_labels l ON l.make_l = d.make_l
     GROUP BY 1
  ), non_auto AS (
    -- The site's existing rule for makes that are not cars or trucks (motorcycles, farm, RV, marine, ...).
    SELECT DISTINCT lower(btrim(x.make)) AS make_l FROM public.non_auto_makes_excluded x WHERE x.make IS NOT NULL
  ), fk AS (
    -- A brand can hold one family label under two family keys (Willys Jeepster); suggestions are by label.
    SELECT m.brand, m.family_key, max(m.family) AS family
      FROM public.mv_family_market m
     WHERE m.family_key <> 'other' AND m.family IS NOT NULL AND m.brand IS NOT NULL
     GROUP BY m.brand, m.family_key
  ), fam AS (
    SELECT fk.brand, fk.family, sum(coalesce(m.sold, 0))::bigint AS sold
      FROM fk
      JOIN public.mv_family_market m USING (brand, family_key)
     GROUP BY fk.brand, fk.family
  ), sub AS (
    SELECT fk.brand, fk.family, d.sub_model_key, max(d.sub_model) AS sub_model, sum(coalesce(m.sold, 0))::bigint AS sold
      FROM public.model_name_decodes d
      JOIN fk USING (brand, family_key)
      JOIN public.mv_family_market m USING (brand, family_key, model_key)
     WHERE d.sub_model IS NOT NULL AND d.sub_model_key <> ''
     GROUP BY fk.brand, fk.family, d.sub_model_key
  ), ent AS (
    SELECT 'make'::text AS category, cm.display_name AS label, cm.display_name AS value, dict.n AS count,
           ARRAY[cm.display_name, cm.canonical_name] || coalesce(cm.aliases, '{}'::text[]) AS names
      FROM public.canonical_makes cm
      JOIN dict ON dict.make_l = lower(cm.display_name)
     WHERE cm.is_active IS NOT FALSE AND dict.n > 0
       AND NOT EXISTS (SELECT 1 FROM non_auto na WHERE na.make_l = lower(cm.display_name))
    UNION ALL
    SELECT 'model', fam.brand || ' ' || fam.family, fam.brand || E'\t' || fam.family, fam.sold,
           ARRAY[fam.family, fam.brand || ' ' || fam.family]
      FROM fam
     WHERE fam.sold > 0
       AND NOT EXISTS (SELECT 1 FROM non_auto na WHERE na.make_l = lower(fam.brand))
    UNION ALL
    SELECT 'model', sub.brand || ' ' || sub.sub_model, sub.brand || E'\t' || sub.family || E'\t' || sub.sub_model, sub.sold,
           ARRAY[sub.sub_model, sub.brand || ' ' || sub.sub_model]
      FROM sub
     WHERE sub.sold >= 3
       AND NOT EXISTS (SELECT 1 FROM non_auto na WHERE na.make_l = lower(sub.brand))
       AND sub.sub_model_key <> btrim(regexp_replace(lower(sub.family), '[^[:alnum:]]+', ' ', 'g'))
  )
  SELECT e.category, (k.key COLLATE "C") AS key, max(e.label) AS label, e.value, max(e.count)::bigint AS count
    FROM ent e
   CROSS JOIN LATERAL (
     SELECT lower(btrim(regexp_replace(n, '\s+', ' ', 'g'))) AS key FROM unnest(e.names) n
     UNION
     SELECT regexp_replace(lower(n), '[^a-z0-9]+', '', 'g') FROM unnest(e.names) n
   ) k
   WHERE k.key <> ''
   GROUP BY e.category, k.key, e.value;

  SELECT count(*) INTO v_new FROM search_suggest_next;
  SELECT count(*) INTO v_old FROM search_suggest;
  -- A source that was just recreated empty, or half built, must not wipe what the search bar shows.
  IF v_new = 0 OR v_new * 2 < v_old THEN
    RAISE EXCEPTION 'search_suggest_refresh: new set has % rows against % stored; sources look incomplete, nothing replaced', v_new, v_old;
  END IF;

  DELETE FROM search_suggest s
   WHERE NOT EXISTS (SELECT 1 FROM search_suggest_next n
                      WHERE n.category = s.category AND n.key = s.key AND n.value = s.value);
  GET DIAGNOSTICS v_deleted = ROW_COUNT;

  INSERT INTO search_suggest AS s (category, key, label, value, count)
  SELECT n.category, n.key, n.label, n.value, n.count FROM search_suggest_next n
  ON CONFLICT (category, key, value) DO UPDATE SET label = EXCLUDED.label, count = EXCLUDED.count
   WHERE s.label IS DISTINCT FROM EXCLUDED.label OR s.count IS DISTINCT FROM EXCLUDED.count;
  GET DIAGNOSTICS v_upserted = ROW_COUNT;

  RETURN jsonb_build_object('rows', v_new, 'before', v_old, 'deleted', v_deleted, 'inserted_or_changed', v_upserted);
END;
$function$;

SELECT public.search_suggest_refresh();
ANALYZE public.search_suggest;

COMMIT;

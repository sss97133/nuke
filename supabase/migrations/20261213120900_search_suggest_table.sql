-- Search suggestions move from a materialized view to a table with its own refresh function.
--
-- 20261213101100 built mv_search_suggest over mv_family_market, model_name_decodes and mv_vehicle_name_dictionary.
-- mv_family_market is dropped and recreated by its own migrations (six so far, the latest
-- 20261210203300_market_gate_bonhams_and_settling). A materialized view on top of it makes the next such migration
-- either fail on the dependency or, with CASCADE, drop the suggestions without a trace (search_autocomplete would then
-- error and the search bar would show nothing). A table has no such dependency: search_suggest_refresh() reads the
-- sources at run time and replaces the rows only when the new set is not empty and not under half the stored one.
--
-- search_suggest (category, key COLLATE "C", label, value, count), primary key (category, key, value): same rows as
-- the view (2026-12-13: 890 make keys for 499 makes, 34,621 model keys for 9,437 families and sub-models).
-- search_autocomplete keeps its body and reads the table. Cron refresh-search-suggest stays daily at 10:20Z and now
-- calls the function. No index is added to any existing relation.

BEGIN;

SET LOCAL lock_timeout = '10s';
SET LOCAL statement_timeout = '120s';

CREATE TABLE IF NOT EXISTS public.search_suggest (
  category text NOT NULL,
  key      text COLLATE "C" NOT NULL,
  label    text NOT NULL,
  value    text NOT NULL,
  count    bigint NOT NULL,
  PRIMARY KEY (category, key, value)
);
ALTER TABLE public.search_suggest ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.search_suggest FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.search_suggest TO service_role;

COMMENT ON TABLE public.search_suggest IS
  'Search-bar suggestions, one row per (category, key, value). make: canonical_makes names and aliases with the public-vehicle count of mv_vehicle_name_dictionary. model: mv_family_market families and model_name_decodes sub-models (3+ sales) with sales counts; value = brand TAB family [TAB sub-model]. key is lower-cased text and its letters-and-digits form, COLLATE "C" for prefix ranges. Written only by search_suggest_refresh() (cron refresh-search-suggest, daily). Read by search_autocomplete.';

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
    SELECT d.make_l, sum(d.vehicles)::bigint AS n FROM public.mv_vehicle_name_dictionary d GROUP BY d.make_l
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
    UNION ALL
    SELECT 'model', fam.brand || ' ' || fam.family, fam.brand || E'\t' || fam.family, fam.sold,
           ARRAY[fam.family, fam.brand || ' ' || fam.family]
      FROM fam
     WHERE fam.sold > 0
    UNION ALL
    SELECT 'model', sub.brand || ' ' || sub.sub_model, sub.brand || E'\t' || sub.family || E'\t' || sub.sub_model, sub.sold,
           ARRAY[sub.sub_model, sub.brand || ' ' || sub.sub_model]
      FROM sub
     WHERE sub.sold >= 3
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

REVOKE ALL ON FUNCTION public.search_suggest_refresh() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.search_suggest_refresh() TO service_role;

SELECT public.search_suggest_refresh();
ANALYZE public.search_suggest;

CREATE OR REPLACE FUNCTION public.search_autocomplete(p_prefix text, p_limit integer DEFAULT 10)
 RETURNS TABLE(category text, label text, value text, count bigint)
 LANGUAGE plpgsql
 STABLE
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_p   text COLLATE "C";
  v_q   text COLLATE "C";
  v_lim integer := least(greatest(coalesce(p_limit, 10), 1), 50);
BEGIN
  v_p := lower(btrim(regexp_replace(coalesce(p_prefix, ''), '\s+', ' ', 'g')));
  IF v_p = '' THEN RETURN; END IF;
  -- Letters-and-digits form of the input (f150, 280sl); NULL when it adds nothing.
  v_q := nullif(regexp_replace(v_p, '[^a-z0-9]+', '', 'g'), '');
  IF v_q = v_p THEN v_q := NULL; END IF;

  RETURN QUERY
    SELECT x.category, x.label, x.value, x.count
      FROM (SELECT DISTINCT ON (s.value) s.category, s.label, s.value, s.count
              FROM search_suggest s
             WHERE s.category = 'make'
               AND ((s.key >= v_p AND s.key < v_p || U&'\FFFF') OR (s.key >= v_q AND s.key < v_q || U&'\FFFF'))
             ORDER BY s.value) x
     ORDER BY x.count DESC, x.label
     LIMIT v_lim;

  RETURN QUERY
    SELECT x.category, x.label, x.value, x.count
      FROM (SELECT DISTINCT ON (s.value) s.category, s.label, s.value, s.count
              FROM search_suggest s
             WHERE s.category = 'model'
               AND ((s.key >= v_p AND s.key < v_p || U&'\FFFF') OR (s.key >= v_q AND s.key < v_q || U&'\FFFF'))
             ORDER BY s.value) x
     ORDER BY x.count DESC, x.label
     LIMIT v_lim;

  -- Specific vehicles: only for an input that names a year and a word. The inner pick is unordered and capped, so the
  -- plan is the search_vector index and never a walk of the year index.
  IF v_p ~ '(^| )(19|20)[0-9]{2}( |$)' AND v_p ~ '[a-z]' THEN
    RETURN QUERY
      SELECT 'vehicle'::text, m.year::text || ' ' || m.make || ' ' || m.model, m.id::text, 0::bigint
        FROM (SELECT v.year, v.make, v.model, v.id
                FROM vehicles v
               WHERE v.is_public = true
                 AND v.search_vector @@ plainto_tsquery('english', v_p)
                 AND v.year IS NOT NULL AND v.make IS NOT NULL AND v.model IS NOT NULL
                 AND (v.canonical_vehicle_type IS NULL OR v.canonical_vehicle_type IN ('CAR','TRUCK','SUV','VAN','MINIVAN'))
               LIMIT 60) m
       ORDER BY m.year DESC, m.id
       LIMIT 5;
  END IF;
END;
$function$;


GRANT EXECUTE ON FUNCTION public.search_autocomplete(text, integer) TO anon, authenticated, service_role;

DROP MATERIALIZED VIEW IF EXISTS public.mv_search_suggest;

DO $job$
BEGIN
  PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'refresh-search-suggest';
  PERFORM cron.schedule('refresh-search-suggest', '20 10 * * *',
    $cmd$SET client_min_messages = error; SET statement_timeout = '120s'; SET lock_timeout = '5s'; SELECT public.search_suggest_refresh();$cmd$);
END
$job$;

COMMIT;

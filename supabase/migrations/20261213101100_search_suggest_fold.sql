-- Search autocomplete answers from a small stored relation instead of counting vehicles per keystroke.
--
-- Before (prod, role anon, 2026-12-13 09:55Z): search_autocomplete('chev', 8), ('porsche', 8) and ('911', 8) were all
-- cancelled at the 15 s limit. Three costs per keystroke:
--   make branch    bitmap scan of every public vehicle of the prefix's makes to count them (chev: ~216,000 rows,
--                  178,887 blocks), grouped on raw make text (Chevrolet, Chevelle, Chevron, Cheverolet, Chevy, Chev);
--   model branch   the same scan grouped on raw (make, model);
--   vehicle branch search_vector @@ query ORDER BY year DESC LIMIT 5, planned as a backward walk of idx_vehicles_ymm
--                  filtering every row (measured alone: porsche 1.6 s, 911 18.6 s, 1967 mustang 121 s, chev 136 s).
--
-- After: mv_search_suggest holds one row per (category, key, value):
--   make   canonical_makes.display_name, count = public vehicles whose make is that name (mv_vehicle_name_dictionary),
--          keyed by its name and aliases, so chev / chevy find Chevrolet once and mis-parsed make text is not offered;
--   model  the market map's folds: one row per (brand, family) of mv_family_market and one per folded sub-model of
--          model_name_decodes with 3 or more sales, count = sales, value = brand TAB family [TAB sub-model], which is
--          the map's ?make=&family=&model= address.
-- Each name is keyed twice: lower-cased, and with everything but letters and digits removed (f150 finds F-150).
-- The function reads only that relation by a range on key (COLLATE "C"), so the input is never a LIKE pattern.
-- The vehicle branch runs only for an input that carries a year and a word, over at most 60 index matches.
-- Refresh: daily 10:20Z, after refresh-vehicle-name-dictionary (03:50Z) and refresh-family-market (09:50Z).
-- No index is added to any existing relation.

BEGIN;

SET LOCAL lock_timeout = '10s';
SET LOCAL statement_timeout = '120s';

CREATE MATERIALIZED VIEW IF NOT EXISTS public.mv_search_suggest AS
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

CREATE UNIQUE INDEX IF NOT EXISTS mv_search_suggest_key ON public.mv_search_suggest (category, key, value);

COMMENT ON MATERIALIZED VIEW public.mv_search_suggest IS
  'Search-bar suggestions, one row per (category, key, value). make: canonical_makes names and aliases with the public-vehicle count of mv_vehicle_name_dictionary. model: mv_family_market families and model_name_decodes sub-models (3+ sales) with sales counts; value = brand TAB family [TAB sub-model]. key is lower-cased text and its letters-and-digits form, COLLATE "C" for prefix ranges. Read by search_autocomplete. Refreshed daily by cron refresh-search-suggest.';

REVOKE ALL ON public.mv_search_suggest FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.mv_search_suggest TO service_role;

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
              FROM mv_search_suggest s
             WHERE s.category = 'make'
               AND ((s.key >= v_p AND s.key < v_p || U&'\FFFF') OR (s.key >= v_q AND s.key < v_q || U&'\FFFF'))
             ORDER BY s.value) x
     ORDER BY x.count DESC, x.label
     LIMIT v_lim;

  RETURN QUERY
    SELECT x.category, x.label, x.value, x.count
      FROM (SELECT DISTINCT ON (s.value) s.category, s.label, s.value, s.count
              FROM mv_search_suggest s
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

DO $job$
BEGIN
  PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'refresh-search-suggest';
  PERFORM cron.schedule('refresh-search-suggest', '20 10 * * *',
    $cmd$SET client_min_messages = error; SET statement_timeout = '120s'; SET lock_timeout = '5s'; REFRESH MATERIALIZED VIEW CONCURRENTLY public.mv_search_suggest;$cmd$);
END
$job$;

COMMIT;

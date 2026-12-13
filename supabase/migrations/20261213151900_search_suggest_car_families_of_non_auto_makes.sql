-- Search suggestions keep the car families of makes on the non-auto list.
--
-- 20261213130300 dropped every make in non_auto_makes_excluded (87 rows) from search_suggest, and with it Suzuki
-- Samurai / Jimny / Carry / Cappuccino and Triumph TR6 / TR3 / TR4 / Spitfire / GT6 / TR2 / TR8 / TR250 / TR7 / Stag.
-- The rule table is unchanged (other readers still drop those makes whole). search_suggest_refresh now keeps a
-- family of such a make when 20+ of its sales are typed as a car (vehicles.canonical_vehicle_type) and those are
-- 80%+ of its typed sales, and keeps the make when it has such a family. Motorcycle families (GSX-R, Bonneville)
-- stay out. Heavy-truck and RV makes are judged on CAR and SUV only, so their trucks do not come back.
-- Function replaced, then one refresh. No schedule change, no index.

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
    SELECT lower(btrim(x.make)) AS make_l,
           bool_or(x.category IN ('heavy_truck', 'rv')) AS truck_is_its_own_kind
      FROM public.non_auto_makes_excluded x WHERE x.make IS NOT NULL
     GROUP BY 1
  ), car_fam AS (
    -- Some of those makes also built cars (Suzuki Samurai, Triumph TR6). A family of such a make is a car family
    -- when 20+ of its sales are typed as a car (canonical_vehicle_type) and those are 80%+ of its typed sales.
    -- For a heavy-truck or RV make a TRUCK or VAN type says nothing new, so only CAR and SUV count there.
    SELECT f.brand, f.family_id::text AS family_key
      FROM public.mv_family_outcomes f
      JOIN non_auto na ON na.make_l = lower(f.brand)
      JOIN public.vehicles v ON v.id = f.vehicle_id
     WHERE f.sold_amount > 0 AND f.family_id IS NOT NULL AND v.canonical_vehicle_type IS NOT NULL
     GROUP BY f.brand, f.family_id
    HAVING count(*) FILTER (WHERE v.canonical_vehicle_type IN ('CAR', 'SUV')
                               OR (v.canonical_vehicle_type IN ('TRUCK', 'VAN') AND NOT na.truck_is_its_own_kind)) >= 20
       AND count(*) FILTER (WHERE v.canonical_vehicle_type IN ('CAR', 'SUV')
                               OR (v.canonical_vehicle_type IN ('TRUCK', 'VAN') AND NOT na.truck_is_its_own_kind)) * 5 >= count(*) * 4
  ), fk AS (
    -- A brand can hold one family label under two family keys (Willys Jeepster); suggestions are by label.
    SELECT m.brand, m.family_key, max(m.family) AS family
      FROM public.mv_family_market m
     WHERE m.family_key <> 'other' AND m.family IS NOT NULL AND m.brand IS NOT NULL
       -- families of a non-auto make are suggested only when they are car families
       AND (NOT EXISTS (SELECT 1 FROM non_auto na WHERE na.make_l = lower(m.brand))
            OR EXISTS (SELECT 1 FROM car_fam c WHERE c.brand = m.brand AND c.family_key = m.family_key))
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
       AND (NOT EXISTS (SELECT 1 FROM non_auto na WHERE na.make_l = lower(cm.display_name))
            OR EXISTS (SELECT 1 FROM car_fam c WHERE lower(c.brand) = lower(cm.display_name)))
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

SELECT public.search_suggest_refresh();
ANALYZE public.search_suggest;

COMMIT;

-- A copy of the live function body, read 2026-12-30 (AST). Not a migration: read the live function before changing it.
CREATE OR REPLACE FUNCTION public.vehicle_card_foil(p_vehicle_ids uuid[])
 RETURNS TABLE(vehicle_id uuid, set_key text, set_name text, pattern smallint, set_rule text, set_url text, ink text, ink_name text, ink_basis text, ink_rule text, ink_url text, cut_deg real, cut_x real, cut_y real, parallel_key text, parallel_name text, sat real, ink_amount real, gold real, strength real, produced integer, tier text, basis text, production_url text)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  WITH v AS (
    SELECT v.id, v.year, v.canonical_make_id,
           lower(btrim(coalesce(v.make, ''))) AS make,
           split_part(lower(btrim(coalesce(v.model, ''))), ' ', 1) AS model_word,
           CASE lower(btrim(m.country_of_origin))
             WHEN 'usa' THEN 'United States' WHEN 'united states' THEN 'United States'
             WHEN 'uk' THEN 'United Kingdom' WHEN 'united kingdom' THEN 'United Kingdom' WHEN 'england' THEN 'United Kingdom'
             ELSE btrim(m.country_of_origin) END AS country
      FROM public.vehicles v
      LEFT JOIN public.canonical_makes m ON m.id = v.canonical_make_id
     WHERE v.id = ANY (p_vehicle_ids[1:200])
       AND v.deleted_at IS NULL
       AND v.year IS NOT NULL
  ), s AS (
    SELECT * FROM public.vehicle_card_scarcity(p_vehicle_ids[1:200])
  ), dress AS (
    SELECT DISTINCT ON (c.vehicle_id) c.vehicle_id, c.parallel_tier
      FROM public.card_cohorts_with_current_production(p_vehicle_ids) c
     WHERE c.vehicle_id = ANY (p_vehicle_ids[1:200])
     ORDER BY c.vehicle_id, c.as_of DESC
  )
  SELECT v.id,
         fs.key, fs.name, coalesce(fp.pattern, fs.pattern), fs.rule, fs.source_url,
         coalesce(mi.ink, ci.ink, '#C0C6CC'),
         coalesce(mi.ink_name, ci.ink_name, 'Silver'),
         CASE WHEN mi.id IS NOT NULL THEN 'make' WHEN ci.id IS NOT NULL THEN 'country' ELSE 'none' END,
         coalesce(mi.rule, ci.rule), coalesce(mi.source_url, ci.source_url),
         -- the cut: make and model's first word, so every Corvette shares a cut and a Camaro gets another
         ((h.h % 360))::real,
         (((h.h / 360) % 1000) / 1000.0)::real,
         (((h.h / 360000) % 1000) / 1000.0)::real,
         fp.key, fp.name, fp.sat, fp.ink_amount, fp.gold, fp.strength,
         s.produced, coalesce(s.tier, 'unrated'), s.basis, s.source_url
    FROM v
    CROSS JOIN LATERAL (SELECT (hashtext(v.make || '|' || v.model_word)::bigint & 2147483647) AS h) h
    JOIN public.card_foil_sets fs
      ON fs.retired_at IS NULL
     AND (fs.year_min IS NULL OR v.year >= fs.year_min)
     AND (fs.year_max IS NULL OR v.year <= fs.year_max)
    LEFT JOIN s ON s.vehicle_id = v.id
    LEFT JOIN dress d ON d.vehicle_id = v.id
    -- The parallel is the card's earned dress (card_dress_tiers.parallel_tier) when the cohort fold has reached it;
    -- otherwise the production tier as before. The production tier still prints as rarity (tier, produced).
    JOIN public.card_foil_parallels fp ON fp.tier = coalesce(d.parallel_tier, s.tier, 'unrated')
    LEFT JOIN public.card_foil_inks mi
      ON mi.retired_at IS NULL AND mi.canonical_make_id = v.canonical_make_id
    LEFT JOIN public.card_foil_inks ci
      ON ci.retired_at IS NULL AND ci.country = v.country;
$function$

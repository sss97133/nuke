-- vehicle_card_scarcity: the card's foil tier from how many of the car were built, cited.
--
-- Reader for the iOS card foil ladder (apps/nuke-capture-ios CardFoil.swift). One row per requested vehicle that
-- matches a cited, non-quarantined vehicle_production_data row (source_url present; the cited-wins rule of
-- 20260623050000_production_cited_wins_quarantine.sql). No match, no row: the card stays plain (Unrated, never Common).
--
-- Match: same year, same make, and the production model equals the car's model or is its leading words
-- ("Chevelle SS" over "Chevelle" for a "Chevelle SS 396"; the longest model wins). A row whose trim_level equals the
-- car's trim or series is the trim's own run (basis 'trim'); otherwise the model-year run, the largest cited figure
-- for that year (basis 'model_year').
-- Tier (SCARCITY_INPUT_MAP, 2026-11-30): 1 one_off · <100 grail · <1,000 ultra · <10,000 rare · <100,000 uncommon ·
-- else common. Price never enters it.
-- Coverage at writing (scripts/data/q.sh): 321 cited rows, 27 make/models, model years 1945–2006.

SET lock_timeout = '5s';
SET statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.vehicle_card_scarcity(p_vehicle_ids uuid[])
 RETURNS TABLE(vehicle_id uuid, produced integer, tier text, basis text, production_row_id uuid, source_url text)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  WITH v AS (
    SELECT v.id, v.year, lower(btrim(v.make)) AS make, lower(btrim(v.model)) AS model,
           lower(btrim(coalesce(v.trim, ''))) AS trim, lower(btrim(coalesce(v.series, ''))) AS series
      FROM public.vehicles v
     WHERE v.id = ANY (p_vehicle_ids[1:200])
       AND v.deleted_at IS NULL
       AND v.year IS NOT NULL AND v.make IS NOT NULL AND v.model IS NOT NULL
  ), m AS (
    SELECT v.id AS vehicle_id, p.id AS row_id, p.total_produced, p.source_url,
           (lower(coalesce(p.trim_level, '')) <> '' AND lower(p.trim_level) IN (v.trim, v.series)) AS trim_hit,
           length(p.model) AS model_len
      FROM v
      JOIN public.vehicle_production_data p
        ON p.year = v.year
       AND lower(p.make) = v.make
       AND (v.model = lower(p.model) OR v.model LIKE lower(p.model) || ' %')
     WHERE p.source_url IS NOT NULL
       AND NOT coalesce(p.quarantined, false)
       AND p.total_produced > 0
  ), best AS (
    SELECT DISTINCT ON (m.vehicle_id) m.*
      FROM m
     ORDER BY m.vehicle_id, m.model_len DESC, m.trim_hit DESC, m.total_produced DESC
  )
  SELECT b.vehicle_id, b.total_produced,
         CASE WHEN b.total_produced = 1 THEN 'one_off'
              WHEN b.total_produced < 100 THEN 'grail'
              WHEN b.total_produced < 1000 THEN 'ultra'
              WHEN b.total_produced < 10000 THEN 'rare'
              WHEN b.total_produced < 100000 THEN 'uncommon'
              ELSE 'common' END,
         CASE WHEN b.trim_hit THEN 'trim' ELSE 'model_year' END,
         b.row_id, b.source_url
    FROM best b;
$function$;

COMMENT ON FUNCTION public.vehicle_card_scarcity(uuid[]) IS
  'Card foil tier from cited production (vehicle_production_data, source_url present, not quarantined). One row per matched vehicle; no row = unrated. At most 200 ids.';

GRANT EXECUTE ON FUNCTION public.vehicle_card_scarcity(uuid[]) TO anon, authenticated, service_role;

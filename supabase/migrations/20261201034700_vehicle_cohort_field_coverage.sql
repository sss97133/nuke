-- vehicle_cohort_field_coverage — how well the records in one year/make/model cohort are
-- backed, for the iOS vehicle data pane (iPhone Duo phase 2). NOT APPLIED: written with the
-- client so the pane's "Coverage" layer has a contract; until it ships the pane says "Needs
-- data" and draws nothing.
--
-- Counts only what public.vehicles already holds per record; no new state, no inference:
--   population        public, not deleted records in the cohort
--   vin_recorded      vin is present
--   vin_from_photo    vin_source_image_id is present (the VIN was read from a photo)
--   year_sourced      year_source is present
--   year_conf_median  median year_confidence among records that carry one
--   title_recorded    title_status is present
--   source_mix        where the cohort's records came from: top 8 of
--                     coalesce(canonical_platform, platform_source, source), with counts
CREATE OR REPLACE FUNCTION public.vehicle_cohort_field_coverage(p_make text, p_model text, p_year int DEFAULT NULL)
RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $fn$
  WITH cohort AS (
    SELECT v.*
    FROM public.vehicles v
    WHERE v.deleted_at IS NULL
      AND coalesce(v.is_public, true)
      AND lower(v.make) = lower(p_make)
      AND lower(v.model) = lower(p_model)
      AND (p_year IS NULL OR v.year = p_year)
  ),
  mix AS (
    SELECT coalesce(nullif(btrim(coalesce(c.canonical_platform, c.platform_source, c.source)), ''), 'unknown') AS source,
           count(*) AS n
    FROM cohort c
    GROUP BY 1
    ORDER BY 2 DESC
    LIMIT 8
  )
  SELECT jsonb_build_object(
    'source_mix',       (SELECT coalesce(jsonb_agg(jsonb_build_object('source', m.source, 'n', m.n) ORDER BY m.n DESC), '[]'::jsonb) FROM mix m),
    'population',       count(*),
    'vin_recorded',     count(*) FILTER (WHERE nullif(btrim(v.vin), '') IS NOT NULL),
    'vin_from_photo',   count(*) FILTER (WHERE v.vin_source_image_id IS NOT NULL),
    'year_sourced',     count(*) FILTER (WHERE nullif(btrim(v.year_source), '') IS NOT NULL),
    'year_conf_median', percentile_cont(0.5) WITHIN GROUP (ORDER BY v.year_confidence)
                          FILTER (WHERE v.year_confidence IS NOT NULL),
    'title_recorded',   count(*) FILTER (WHERE nullif(btrim(v.title_status), '') IS NOT NULL)
  )
  FROM cohort v;
$fn$;

COMMENT ON FUNCTION public.vehicle_cohort_field_coverage(text, text, int) IS
  'Per-cohort counts of VIN, year-source and title coverage, plus the source mix, from public.vehicles (iOS data pane).';

GRANT EXECUTE ON FUNCTION public.vehicle_cohort_field_coverage(text, text, int) TO anon, authenticated;

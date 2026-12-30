-- vehicle_cohort_field_coverage: plan with the year it was asked for.
--
-- WHY (prod, 2026-12-30, logged out). The car data page's cohort read: 1967 Corvette 500 at 15.2 s cold and 11.9 s on
--   the second call; 1987 Porsche 911 9.0 s cold. EXPLAIN (ANALYZE, BUFFERS) of the body as a generic plan, which is
--   how a LANGUAGE sql function is planned: `(p_year IS NULL OR v.year = p_year)` cannot use an index on year, so it
--   fetched every Corvette and dropped 39,383 of 41,057 rows (41,430 blocks). With the year known at planning it
--   combines the model and year indexes: 3,034 blocks, the same 1,674 cars.
-- WHAT. The same query, run with EXECUTE ... USING as cohort_sellers does, so each call is planned with its own
--   arguments; and the eight columns it counts instead of v.*. The answer is unchanged.
-- Reversal: re-run the previous definition of the function.

SET lock_timeout = '5s';
SET statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.vehicle_cohort_field_coverage(p_make text, p_model text, p_year integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_out jsonb;
BEGIN
  EXECUTE $q$
    WITH cohort AS (
        SELECT v.canonical_platform, v.platform_source, v.source, v.vin, v.vin_source_image_id, v.year_source,
               v.year_confidence, v.title_status
        FROM public.vehicles v
        WHERE v.deleted_at IS NULL
          AND coalesce(v.is_public, true)
          AND lower(v.make) = lower($1)
          AND lower(v.model) = lower($2)
          AND ($3 IS NULL OR v.year = $3)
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
      FROM cohort v
  $q$ INTO v_out USING p_make, p_model, p_year;
  RETURN v_out;
END;
$function$;

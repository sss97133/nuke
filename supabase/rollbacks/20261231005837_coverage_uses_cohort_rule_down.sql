-- Undoes 20261231005837: coverage matches the model text exactly again (the body of 20261230231600), and the uuid readers carry
-- their own copy of the rule. Drop the by-name rule only after every later reader that calls it is reverted.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';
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

CREATE OR REPLACE FUNCTION public.cohort_scope_rule(p_subject_id uuid)
 RETURNS TABLE(canonical_make text, grain text, year integer, year_start integer, year_end integer, pattern text)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  RETURN QUERY

  -- The one membership rule, as data: make, years and the word-boundary model regex built from the canonical model and
  -- its aliases, refusing model text that opens with another car's name (canonical_model_foreign_names).
  -- NULL pattern = no usable model words (cohort_members() then returns nothing).
  WITH p AS (
    SELECT mp.canonical_make, mp.grain, mp.year, mp.year_start, mp.year_end, mp.canonical_model, mp.canonical_model_id
      FROM public.make_model_profiles mp
     WHERE mp.subject_id = p_subject_id
  ), alts AS (
    SELECT string_agg(regexp_replace(lower(s.t), '([.^$*+?()\[\]{}|\\-])', '\\\1', 'g'), '|') AS a
      FROM (
        SELECT lower(p.canonical_model) AS t FROM p
        UNION
        SELECT lower(al) FROM p JOIN public.canonical_models cm ON cm.id = p.canonical_model_id, unnest(cm.aliases) al
      ) s
     WHERE s.t IS NOT NULL AND length(trim(s.t)) > 0
  ), refused AS (
    SELECT string_agg(regexp_replace(f.foreign_name, '([.^$*+?()\[\]{}|\\-])', '\\\1', 'g'), '|' ORDER BY f.foreign_name) AS f
      FROM p JOIN public.canonical_model_foreign_names f
        ON f.make = lower(btrim(p.canonical_make)) AND f.canonical_model = lower(btrim(p.canonical_model))
  )
  SELECT p.canonical_make, p.grain, p.year, p.year_start, p.year_end,
         CASE WHEN alts.a IS NOT NULL AND alts.a <> '' THEN
           CASE WHEN refused.f IS NOT NULL THEN '^(?!\s*(' || refused.f || ')\y).*' ELSE '' END || '\y(' || alts.a || ')\y' END
    FROM p CROSS JOIN alts CROSS JOIN refused;
END
$function$;

CREATE OR REPLACE FUNCTION public.cohort_members_public(p_subject_id uuid)
 RETURNS TABLE(vehicle_id uuid)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE r record;
BEGIN
  SELECT * INTO r FROM public.cohort_scope_rule(p_subject_id);
  IF NOT FOUND OR r.pattern IS NULL THEN RETURN; END IF;
  -- definer: the visitor's view of a cohort is public, undeleted, non-part vehicles, stated here so the make, model and
  -- year quals can use the partial indexes on public vehicles instead of waiting behind the row policies.
  -- EXECUTE with the values written in, like cohort_members(): every call is planned for its own make and years, and
  -- never settles on a cached generic plan.
  IF r.grain = 'year' THEN
    RETURN QUERY EXECUTE format(
      'SELECT v.id FROM public.vehicles v
        WHERE lower(v.make) = lower(%L) AND v.year = %L::integer AND lower(v.model) ~ %L
          AND v.listing_kind IS DISTINCT FROM ''non_vehicle_item'' AND v.is_public AND v.deleted_at IS NULL',
      r.canonical_make, r.year, r.pattern);
  ELSE
    RETURN QUERY EXECUTE format(
      'SELECT v.id FROM public.vehicles v
        WHERE lower(v.make) = lower(%L) AND v.year BETWEEN %L::integer AND %L::integer AND lower(v.model) ~ %L
          AND v.listing_kind IS DISTINCT FROM ''non_vehicle_item'' AND v.is_public AND v.deleted_at IS NULL',
      r.canonical_make, r.year_start, r.year_end, r.pattern);
  END IF;
END
$function$;

COMMENT ON FUNCTION public.vehicle_cohort_field_coverage(text, text, integer) IS 'Per-cohort counts of VIN, year-source and title coverage, plus the source mix, from public.vehicles (iOS data pane).';
DROP FUNCTION IF EXISTS public.cohort_scope_rule(text, text, integer);
DROP FUNCTION IF EXISTS public.cohort_public_where(text, text, integer, integer, integer, text);
DROP FUNCTION IF EXISTS public.cohort_model_pattern(text, text, uuid);
COMMIT;

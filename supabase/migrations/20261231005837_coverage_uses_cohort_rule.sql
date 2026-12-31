-- vehicle_cohort_field_coverage: count the cars the cohort terminal counts.
--
-- WHY (prod, 2026-12-30, logged out). The car data page calls this with the car's make, model and year and prints "n of
--   <population>". It matched the model text letter for letter, so "Corvette" left out "Corvette Convertible" and the other 197 longer names:
--     1967 Chevrolet Corvette 1,674 here, 2,549 in the terminal's cohort; 1987 Porsche 911 90 here, 932 there.
--   It also counted rows that are not cars (listing_kind non_vehicle_item).
-- WHAT. The membership rule stays in one place and gets a second way in, by name, so a cohort nobody has opened answers too:
--   cohort_model_pattern(make, model, catalog row)  the word pattern, moved out of cohort_scope_rule(uuid) unchanged
--   cohort_public_where(rule)                       the public-cars condition, moved out of cohort_members_public(uuid) unchanged
--   cohort_scope_rule(make, model, year)            the rule for a name: the terminal's own page when there is one (looked up as
--                                                   register_make_model_subject does), else the catalog row that page would get
--   The answer names its cohort ("cohort": make, model, year), because an alias can resolve to a wider model: "Ram 1500" is an
--   alias of Dodge "Ram", so its cohort is every 1995 Dodge Ram, as in the terminal.
-- Built on the live definition of 20261230231600: vehicles is read once, planned for the asked make and year, with its eight columns.
-- Reversal: supabase/rollbacks/20261231005837_coverage_uses_cohort_rule_down.sql.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.cohort_model_pattern(p_make text, p_model text, p_canonical_model_id uuid)
 RETURNS text
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  -- The word-boundary model regex built from the model name and its catalog aliases, refusing model text that opens with
  -- another car's name (canonical_model_foreign_names). NULL = no usable model words.
  WITH alts AS (
    SELECT string_agg(regexp_replace(lower(s.t), '([.^$*+?()\[\]{}|\\-])', '\\\1', 'g'), '|') AS a
      FROM (
        SELECT lower(p_model) AS t
        UNION
        SELECT lower(al) FROM public.canonical_models cm, unnest(cm.aliases) al WHERE cm.id = p_canonical_model_id
      ) s
     WHERE s.t IS NOT NULL AND length(trim(s.t)) > 0
  ), refused AS (
    SELECT string_agg(regexp_replace(f.foreign_name, '([.^$*+?()\[\]{}|\\-])', '\\\1', 'g'), '|' ORDER BY f.foreign_name) AS f
      FROM public.canonical_model_foreign_names f
     WHERE f.make = lower(btrim(p_make)) AND f.canonical_model = lower(btrim(p_model))
  )
  SELECT CASE WHEN alts.a IS NOT NULL AND alts.a <> '' THEN
           CASE WHEN refused.f IS NOT NULL THEN '^(?!\s*(' || refused.f || ')\y).*' ELSE '' END || '\y(' || alts.a || ')\y' END
    FROM alts CROSS JOIN refused
$function$;

CREATE OR REPLACE FUNCTION public.cohort_scope_rule(p_subject_id uuid)
 RETURNS TABLE(canonical_make text, grain text, year integer, year_start integer, year_end integer, pattern text)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
 SET plan_cache_mode TO 'force_generic_plan'
AS $function$
BEGIN
  -- The one membership rule, as data: make, years and the model pattern (cohort_model_pattern).
  -- NULL pattern = no usable model words (cohort_members() then returns nothing).
  RETURN QUERY
  SELECT mp.canonical_make, mp.grain, mp.year, mp.year_start, mp.year_end,
         public.cohort_model_pattern(mp.canonical_make, mp.canonical_model, mp.canonical_model_id)
    FROM public.make_model_profiles mp
   WHERE mp.subject_id = p_subject_id;
END
$function$;

CREATE OR REPLACE FUNCTION public.cohort_scope_rule(p_make text, p_model text, p_year integer)
 RETURNS TABLE(canonical_make text, canonical_model text, grain text, year integer, year_start integer, year_end integer, pattern text)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE v_cm record; v_page record;
BEGIN
  -- The same rule for a name and a year, which is what a page is opened with.
  IF nullif(btrim(p_make), '') IS NULL OR nullif(btrim(p_model), '') IS NULL OR p_year IS NULL THEN RETURN; END IF;
  -- The catalog holds some models twice (Corvette five times, with different aliases): the model's own name before an
  -- alias, then the row the model's existing pages use.
  SELECT cm.id, cm.make, cm.canonical_model INTO v_cm FROM public.canonical_models cm
   WHERE lower(cm.make) = lower(p_make)
     AND (lower(cm.canonical_model) = lower(p_model) OR lower(p_model) = ANY (SELECT lower(a) FROM unnest(cm.aliases) a))
   ORDER BY lower(cm.canonical_model) = lower(p_model) DESC,
            (SELECT count(*) FROM public.make_model_profiles u WHERE u.canonical_model_id = cm.id) DESC, cm.id
   LIMIT 1;
  -- the lookup and the tie order of register_make_model_subject
  SELECT m.canonical_make, m.canonical_model, m.canonical_model_id INTO v_page FROM public.make_model_profiles m
   WHERE lower(m.canonical_make) = lower(coalesce(v_cm.make, p_make))
     AND lower(m.canonical_model) = lower(coalesce(v_cm.canonical_model, p_model))
     AND m.grain = 'year' AND m.year = p_year
   ORDER BY (m.canonical_model = p_model) DESC, m.subject_id
   LIMIT 1;
  IF FOUND THEN
    RETURN QUERY SELECT v_page.canonical_make, v_page.canonical_model, 'year'::text, p_year, NULL::integer, NULL::integer,
      public.cohort_model_pattern(v_page.canonical_make, v_page.canonical_model, v_page.canonical_model_id);
  ELSE
    RETURN QUERY SELECT coalesce(v_cm.make, p_make), coalesce(v_cm.canonical_model, p_model),
      'year'::text, p_year, NULL::integer, NULL::integer,
      public.cohort_model_pattern(coalesce(v_cm.make, p_make), coalesce(v_cm.canonical_model, p_model), v_cm.id);
  END IF;
END
$function$;

CREATE OR REPLACE FUNCTION public.cohort_public_where(p_make text, p_grain text, p_year integer, p_year_start integer, p_year_end integer, p_pattern text)
 RETURNS text
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  -- The visitor's view of a cohort as a condition on vehicles v: public, undeleted, non-part vehicles of the make, years and
  -- pattern. The values are written in, so the reader that runs it is planned for its own make and years.
  SELECT CASE WHEN p_make IS NULL OR p_pattern IS NULL THEN 'false' ELSE
    format('lower(v.make) = lower(%L)', p_make)
    || CASE p_grain WHEN 'year' THEN format(' AND v.year = %L::integer', p_year)
                    ELSE format(' AND v.year BETWEEN %L::integer AND %L::integer', p_year_start, p_year_end) END
    || format(' AND lower(v.model) ~ %L', p_pattern)
    || ' AND v.listing_kind IS DISTINCT FROM ''non_vehicle_item'' AND v.is_public AND v.deleted_at IS NULL' END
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
  -- definer: cohort_public_where states the visitor's view here, so the make, model and year quals can use the partial
  -- indexes on public vehicles instead of waiting behind the row policies.
  RETURN QUERY EXECUTE 'SELECT v.id FROM public.vehicles v WHERE '
    || public.cohort_public_where(r.canonical_make, r.grain, r.year, r.year_start, r.year_end, r.pattern);
END
$function$;

CREATE OR REPLACE FUNCTION public.vehicle_cohort_field_coverage(p_make text, p_model text, p_year integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  r record;
  v_where text;
  v_out jsonb;
BEGIN
  -- definer: both conditions admit public, undeleted cars only, and the answer is counts.
  SELECT * INTO r FROM public.cohort_scope_rule(p_make, p_model, p_year);
  -- Without a year there is no terminal page to agree with; the model's own text, which has an index, as before.
  v_where := CASE WHEN p_year IS NULL THEN
      format('lower(v.make) = lower(%L) AND lower(v.model) = lower(%L)', p_make, p_model)
      || ' AND v.listing_kind IS DISTINCT FROM ''non_vehicle_item'' AND v.is_public AND v.deleted_at IS NULL'
    ELSE public.cohort_public_where(r.canonical_make, r.grain, r.year, r.year_start, r.year_end, r.pattern) END;
  EXECUTE $q$
    WITH cohort AS MATERIALIZED (
        SELECT v.canonical_platform, v.platform_source, v.source, v.vin, v.vin_source_image_id, v.year_source,
               v.year_confidence, v.title_status
        FROM public.vehicles v
        WHERE $q$ || v_where || $q$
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
  $q$ INTO v_out;
  RETURN v_out || jsonb_build_object('cohort',
    jsonb_build_object('make', coalesce(r.canonical_make, p_make), 'model', coalesce(r.canonical_model, p_model), 'year', p_year));
END;
$function$;

REVOKE ALL ON FUNCTION public.cohort_model_pattern(text, text, uuid), public.cohort_scope_rule(text, text, integer),
  public.cohort_public_where(text, text, integer, integer, integer, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.cohort_model_pattern(text, text, uuid), public.cohort_scope_rule(text, text, integer),
  public.cohort_public_where(text, text, integer, integer, integer, text) TO anon, authenticated, service_role;

COMMENT ON FUNCTION public.cohort_model_pattern(text, text, uuid) IS 'The model regex of a cohort: the model name and its catalog aliases as whole words, refusing names in canonical_model_foreign_names. Used by both forms of cohort_scope_rule().';
COMMENT ON FUNCTION public.cohort_scope_rule(text, text, integer) IS 'The cohort membership rule for a make, model and year by name: the registered page''s rule when there is one, else the rule its page would get.';
COMMENT ON FUNCTION public.cohort_public_where(text, text, integer, integer, integer, text) IS 'A cohort rule as a condition on vehicles v, limited to public, undeleted cars that are not parts. Used by cohort_members_public() and vehicle_cohort_field_coverage().';
COMMENT ON FUNCTION public.vehicle_cohort_field_coverage(text, text, integer) IS 'How well the cohort of a make, model and year is backed (VIN, year source, title, sources), over the cars cohort_members_public() returns for it (without a year: cars with exactly this model text). "cohort" names the model it resolved to.';
COMMIT;

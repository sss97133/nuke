-- The group membership functions as they were live on 2026-12-20 (pg_get_functiondef), before 20261220190500.
CREATE OR REPLACE FUNCTION public.cohort_scope_rule(p_subject_id uuid)
 RETURNS TABLE(canonical_make text, grain text, year integer, year_start integer, year_end integer, pattern text)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  -- The rule cohort_members() applies, as data: make, years and the word-boundary model regex built from the canonical
  -- model and its aliases. NULL pattern = no usable model words (cohort_members() then returns nothing).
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
  )
  SELECT p.canonical_make, p.grain, p.year, p.year_start, p.year_end,
         CASE WHEN alts.a IS NOT NULL AND alts.a <> '' THEN '\y(' || alts.a || ')\y' END
    FROM p CROSS JOIN alts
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
CREATE OR REPLACE FUNCTION public.cohort_members(p_subject_id uuid)
 RETURNS TABLE(vehicle_id uuid)
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE p record; alts text; pattern text;
BEGIN
  SELECT * INTO p FROM public.make_model_profiles WHERE subject_id = p_subject_id;
  IF NOT FOUND THEN RETURN; END IF;

  SELECT string_agg(
           regexp_replace(lower(t), '([.^$*+?()\[\]{}|\\-])', '\\\1', 'g'), '|')
    INTO alts
  FROM (
    SELECT lower(p.canonical_model) AS t
    UNION
    SELECT lower(a) FROM public.canonical_models cm, unnest(cm.aliases) a
     WHERE cm.id = p.canonical_model_id
  ) s
  WHERE t IS NOT NULL AND length(trim(t)) > 0;

  IF alts IS NULL OR alts = '' THEN RETURN; END IF;
  pattern := '\y(' || alts || ')\y';

  IF p.grain = 'year' THEN
    RETURN QUERY EXECUTE format(
      'SELECT v.id FROM public.vehicles v
        WHERE lower(v.make) = lower(%L) AND v.year = %s AND lower(v.model) ~ %L
          AND v.listing_kind IS DISTINCT FROM ''non_vehicle_item''',
      p.canonical_make, p.year, pattern);
  ELSE
    RETURN QUERY EXECUTE format(
      'SELECT v.id FROM public.vehicles v
        WHERE lower(v.make) = lower(%L) AND v.year BETWEEN %s AND %s AND lower(v.model) ~ %L
          AND v.listing_kind IS DISTINCT FROM ''non_vehicle_item''',
      p.canonical_make, p.year_start, p.year_end, pattern);
  END IF;
END;
$function$;
CREATE OR REPLACE FUNCTION public.cohort_members(p_subject_id uuid, p_candidate_ids uuid[])
 RETURNS TABLE(vehicle_id uuid)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE p record; alts text; pattern text;
BEGIN
  IF p_candidate_ids IS NULL OR cardinality(p_candidate_ids)>2000 THEN
    RAISE EXCEPTION 'Requires explicit cohort candidates, at most 2000 IDs' USING ERRCODE='22023';
  END IF;
  IF cardinality(p_candidate_ids)=0 THEN RETURN; END IF;
  SELECT * INTO p FROM public.make_model_profiles WHERE subject_id=p_subject_id;
  IF NOT FOUND THEN RETURN; END IF;
  SELECT string_agg(regexp_replace(lower(t),'([.^$*+?()\[\]{}|\\-])','\\\1','g'),'|') INTO alts
  FROM (
    SELECT lower(p.canonical_model) AS t
    UNION
    SELECT lower(a) FROM public.canonical_models cm,unnest(cm.aliases) a WHERE cm.id=p.canonical_model_id
  ) s WHERE t IS NOT NULL AND length(trim(t))>0;
  IF alts IS NULL OR alts='' THEN RETURN; END IF;
  pattern:='\y('||alts||')\y';
  IF p.grain='year' THEN
    RETURN QUERY EXECUTE
      'SELECT v.id FROM public.vehicles v WHERE v.id=ANY($1)
       AND lower(v.make)=lower($2) AND v.year=$3 AND lower(v.model)~$4
       AND v.listing_kind IS DISTINCT FROM ''non_vehicle_item'''
      USING p_candidate_ids,p.canonical_make,p.year,pattern;
  ELSE
    RETURN QUERY EXECUTE
      'SELECT v.id FROM public.vehicles v WHERE v.id=ANY($1)
       AND lower(v.make)=lower($2) AND v.year BETWEEN $3 AND $4 AND lower(v.model)~$5
       AND v.listing_kind IS DISTINCT FROM ''non_vehicle_item'''
      USING p_candidate_ids,p.canonical_make,p.year_start,p.year_end,pattern;
  END IF;
END;
$function$;

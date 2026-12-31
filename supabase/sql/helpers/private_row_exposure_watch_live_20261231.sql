-- public.private_row_exposure_watch() as pg_get_functiondef gave it on production on 2026-12-31 (md5 of prosrc 34f22251c27cf093e1438098df84c637). For contracts only.
CREATE OR REPLACE FUNCTION public.private_row_exposure_watch()
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE r jsonb; n int; m int; k int; j int; line text; detail text; stale text; missing_h int; open_rules text;
BEGIN
  -- private_row_watch_budget_v1
  -- private_row_watch_missing_age_v1
  r := public.assay_private_row_exposure();
  -- per relation label: not assessed when any of its probes was skipped or timed out; probed otherwise (missing readers aside)
  SELECT count(*) FILTER (WHERE NOT unread AND NOT missing), count(*) FILTER (WHERE unread)
    INTO m, k
    FROM (SELECT e->>'relation' AS lbl,
                 bool_or(coalesce((e->>'not_assessed')::boolean, false)) AS unread,
                 bool_and(coalesce((e->>'missing')::boolean, false)) AS missing
            FROM jsonb_array_elements(r->'relations') e GROUP BY 1) s;
  -- rows reading missing longer than the configured age (the assay's own tests, read from the catalog)
  missing_h := coalesce((SELECT CASE WHEN c.config_value->>'missing_after_hours' ~ '^\d{1,5}$'
                                     THEN (c.config_value->>'missing_after_hours')::int END
                           FROM public.platform_config c WHERE c.config_key = 'private_row_watch'), 72);
  SELECT string_agg(lbl, ', ' ORDER BY lbl), count(*) INTO stale, j FROM (
    SELECT DISTINCT CASE WHEN p.subject_kind = 'private_column' THEN p.relation || '.' || p.subject_column
                         WHEN p.reader = '' THEN p.relation ELSE p.reader || '()' END AS lbl
      FROM public.private_row_probes p
     WHERE p.active AND p.added_at < now() - make_interval(hours => missing_h)
       AND (NOT EXISTS (SELECT 1 FROM pg_catalog.pg_attribute a
                         WHERE a.attrelid = to_regclass(format('public.%I', p.relation)) AND a.attname = p.row_key
                           AND NOT a.attisdropped)
            -- a private_column probe (20261126014900) whose column is gone, renamed for instance, as the assay reads it
            OR (p.subject_kind = 'private_column' AND NOT EXISTS (SELECT 1 FROM pg_catalog.pg_attribute a
                         WHERE a.attrelid = to_regclass(format('public.%I', p.relation)) AND a.attname = p.subject_column
                           AND NOT a.attisdropped))
            OR (p.reader <> '' AND NOT EXISTS (SELECT 1 FROM pg_catalog.pg_proc f
                                                WHERE f.pronamespace = 'public'::regnamespace AND f.proname = p.reader)))
    UNION
    SELECT c.reader || ' policy copy of ' || c.relation
      FROM public.private_row_policy_copies c
     WHERE c.active AND c.first_recorded_at < now() - make_interval(hours => missing_h)
       AND to_regprocedure('public.' || c.reader) IS NULL) s;
  -- car_rows_follow_the_car_v1 (20261230135500): read rules that cannot tell one car from another
  SELECT string_agg(DISTINCT o.table_name, ', ') INTO open_rules FROM public.car_rows_open() o;
  n := (r->>'exposed_relations')::int;
  line := format('exposed %s of %s probed, not assessed %s', n, m, k)
          || CASE WHEN j > 0 THEN format(', missing too long %s', j) ELSE '' END;
  r := r || jsonb_build_object('line', line, 'assessed_relations', m, 'not_assessed_relations', k,
                               'missing_too_long', coalesce(to_jsonb(string_to_array(stale, ', ')), '[]'::jsonb),
                               'missing_after_hours', missing_h);
  IF n > 0 OR k > 0 OR j > 0 OR open_rules IS NOT NULL THEN
    SELECT string_agg(format('%s [%s] anon %s, stranger %s of %s', x->>'relation', x->>'owner',
                             coalesce(x#>>'{visible,anon}', '-'), coalesce(x#>>'{visible,authenticated}', '-'),
                             coalesce(x->>'private_sampled', '-')), '; ')
      INTO detail FROM jsonb_array_elements(r->'relations') x WHERE coalesce((x->>'exposed')::boolean, false);
    detail := concat_ws('; ', detail,
      CASE WHEN k > 0 THEN 'not assessed (budget ' || (r->>'budget_ms') || ' ms, ran ' || (r->>'ms') || ' ms): '
                           || (SELECT string_agg(x, ', ') FROM jsonb_array_elements_text(r->'not_assessed') x) END,
      CASE WHEN jsonb_array_length(coalesce(r->'timed_out', '[]')) > 0
           THEN 'timed out: ' || (SELECT string_agg(x, ', ') FROM jsonb_array_elements_text(r->'timed_out') x) END,
      CASE WHEN j > 0 THEN format('missing over %s h: %s', missing_h, stale) END,
      'rule does not look at the car (car_rows_open): ' || open_rules);
    RAISE EXCEPTION 'private rows: %: %', line, detail;
  END IF;
  RETURN r;
END $function$;

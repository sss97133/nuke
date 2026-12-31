-- Undo of 20261231112500: every run of the exposure watch looks at all of its lines again, every four hours. The texts are taken back line by line, so what others changed in them since stays; where one
-- of these lines was changed the file stops and nothing is undone. It can run twice.
BEGIN;
SET LOCAL lock_timeout = '5s';
DO $patch$
DECLARE r record; d text;
BEGIN
  FOR r IN SELECT x.f, array_agg(x.was ORDER BY x.n) AS was, array_agg(x.now_is ORDER BY x.n) AS now_is FROM (VALUES
      (1, 'public.assay_private_row_exposure()', E'c.config_key = ''private_row_watch''), 10));\nBEGIN\n',
          E'c.config_key = ''private_row_watch''), 10));\n  -- private_row_watch_parts_v1: ''1/2'' is the second of two parts of the lines; without it, all of them\n'
          || E'  part_no int := substring(current_setting(''private_row_watch.part'', true) FROM ''^(\\d{1,2})/[1-9]\\d?$'')::int;\n'
          || E'  part_of int := substring(current_setting(''private_row_watch.part'', true) FROM ''^\\d{1,2}/([1-9]\\d?)$'')::int;\nBEGIN\n'),
      (2, 'public.assay_private_row_exposure()', 'row_number() OVER (ORDER BY x.rank, x.relation, x.reader) AS rot_n', 'row_number() OVER (ORDER BY x.rank, x.relation, x.reader, x.subject_kind, x.subject_column) AS rot_n'),
      (3, 'public.assay_private_row_exposure()', E'FROM public.private_row_probes x WHERE x.active) q\n            ORDER BY',
          E'FROM public.private_row_probes x WHERE x.active) q\n            WHERE part_of IS NULL OR q.rot_n % part_of = part_no % part_of\n            ORDER BY'),
      (4, 'public.assay_private_row_exposure()', '''probes'', jsonb_array_length(per), ''relations'', per,',
          '''probes'', jsonb_array_length(per), ''part'', (part_no % part_of + 1) || '' of '' || part_of, ''relations'', per,'),
      (5, 'public.private_row_exposure_watch()', 'stale text; missing_h int; open_rules text;', 'stale text; missing_h int; open_rules text; parts int;'),
      (6, 'public.private_row_exposure_watch()', E'  r := public.assay_private_row_exposure();\n',
          E'  -- private_row_watch_parts_v1: this run looks at the next part of the lines\n'
          || E'  parts := (SELECT CASE WHEN c.config_value->>''parts'' ~ ''^[1-9]\\d?$'' THEN (c.config_value->>''parts'')::int END FROM public.platform_config c WHERE c.config_key = ''private_row_watch'');\n'
          || E'  IF parts > 1 AND current_setting(''transaction_read_only'') = ''off'' THEN\n'
          || E'    PERFORM set_config(''private_row_watch.part'', (nextval(''public.private_row_watch_runs'') % parts) || ''/'' || parts, true);\n  END IF;\n'
          || E'  r := public.assay_private_row_exposure();\n  PERFORM set_config(''private_row_watch.part'', '''', true);\n'),
      (7, 'public.private_row_exposure_watch()', 'CASE WHEN j > 0 THEN format('', missing too long %s'', j) ELSE '''' END;',
          'CASE WHEN j > 0 THEN format('', missing too long %s'', j) ELSE '''' END || coalesce('', part '' || (r->>''part''), '''');')) x (n, f, was, now_is) GROUP BY x.f LOOP
    d := pg_get_functiondef(to_regprocedure(r.f));
    IF strpos(d, 'private_row_watch_parts_v1') = 0 THEN CONTINUE; END IF;
    FOR i IN 1..cardinality(r.was) LOOP
      IF length(d) - length(replace(d, r.now_is[i], '')) <> length(r.now_is[i]) THEN
        RAISE EXCEPTION '% was changed since: % is not in it once', r.f, quote_literal(r.now_is[i]);
      END IF;
      d := replace(d, r.now_is[i], r.was[i]);
    END LOOP;
    EXECUTE d;
  END LOOP;
END $patch$;
UPDATE public.platform_config SET config_value = config_value - 'parts',
       description = replace(description, ' parts (20261231112500): over how many runs of the job the lines are spread; each run takes the next part.', '') WHERE config_key = 'private_row_watch';
DO $job$
BEGIN
  PERFORM cron.alter_job(job_id := j.jobid, schedule := '15 */4 * * *') FROM cron.job j WHERE j.jobname = 'private-row-exposure-watch' AND j.schedule = '15 */2 * * *';
END $job$;
DROP SEQUENCE IF EXISTS public.private_row_watch_runs;
COMMIT;

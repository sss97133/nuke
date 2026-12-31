-- The exposure watch looks at half of its lines a run and runs twice as often. Each line is still looked at every four hours.
--
-- private_row_exposure_watch() asks for a few rows of every table that keeps something for its owner, as a visitor and as somebody signed in, and fails when one comes back. It starts no
-- line once its 20 s are over (platform_config private_row_watch.budget_ms), and the job is cancelled at 30 s. A run took 5 s until 2026-12-29. With the lines of 2026-12-30 it takes 10 to
-- 15 s, and at 20:15 UTC that day it ran out of time with 27 tables unread. The next lines would not fit.
--
--   platform_config private_row_watch.parts   over how many runs the lines are spread: 2 from here on. Without it every run looks at all of them, as before.
--   private_row_watch_runs                    the counter the next part is taken from. A failed run gives nothing back to a counter, so a run that found something does not keep the
--                                             next one from the other half.
--   private_row_watch.part                    a setting of the transaction, '0/2' or '1/2', in which the watch hands the part to assay_private_row_exposure(). Asked by hand, without it,
--                                             the assay looks at every line, as before; so does the watch where nothing can be written.
--
-- The recorded copies of read rules, car_rows_open() and readers missing too long are compared on every run. A run says which part it was: 'exposed 0 of 31 probed, not assessed 0, part 1 of 2'.
-- Both functions are patched in the live text; the file refuses where a line it stands on is not there exactly once.
-- Undo: supabase/rollbacks/20261231112500_exposure_watch_in_halves_down.sql. Contract: supabase/sql/test_private_row_reader_watch_in_halves.sql.
BEGIN;
SET LOCAL lock_timeout = '5s';
CREATE SEQUENCE IF NOT EXISTS public.private_row_watch_runs;
REVOKE ALL ON SEQUENCE public.private_row_watch_runs FROM PUBLIC, anon, authenticated;
COMMENT ON SEQUENCE public.private_row_watch_runs IS 'Runs of private_row_exposure_watch() that looked at a part of the lines; the next number says which part comes next. Migration 20261231112500.';

DO $patch$
DECLARE r record; d text; marked int := 0;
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
    IF strpos(d, 'private_row_watch_parts_v1') > 0 THEN marked := marked + 1; CONTINUE; END IF;
    FOR i IN 1..cardinality(r.was) LOOP
      IF length(d) - length(replace(d, r.was[i], '')) <> length(r.was[i]) THEN
        RAISE EXCEPTION '% is not the text this file was built on: % is not in it once', r.f, quote_literal(r.was[i]);
      END IF;
      d := replace(d, r.was[i], r.now_is[i]);
    END LOOP;
    EXECUTE d;
  END LOOP;
  IF marked = 1 THEN RAISE EXCEPTION 'exposure_watch_in_halves: one of the two functions has the parts and the other lost them; read both'; END IF;
END $patch$;

INSERT INTO public.platform_config (config_key, config_value) VALUES ('private_row_watch', '{"parts": 2}')
ON CONFLICT (config_key) DO UPDATE SET config_value = '{"parts": 2}' || platform_config.config_value;
UPDATE public.platform_config SET description = concat_ws(' ', description, 'parts (20261231112500): over how many runs of the job the lines are spread; each run takes the next part.')
 WHERE config_key = 'private_row_watch' AND coalesce(description, '') NOT LIKE '%20261231112500%';

DO $job$
DECLARE j record;
BEGIN
  SELECT * INTO j FROM cron.job WHERE jobname = 'private-row-exposure-watch';
  IF j.schedule = '15 */4 * * *' THEN PERFORM cron.alter_job(job_id := j.jobid, schedule := '15 */2 * * *');
  ELSIF j.schedule IS DISTINCT FROM '15 */2 * * *' THEN
    RAISE EXCEPTION 'exposure_watch_in_halves: private-row-exposure-watch runs at %, not every four hours; half of the lines a run needs twice the runs', coalesce(j.schedule, 'no time at all');
  END IF;
END $job$;
COMMIT;

-- Contract: 20261231112500, on the check and the watch as they stand on production (md5 of both bodies compared). Nine lines on seven made-up tables, three of them on one table with one rank:
--   * two runs look at every line once between them, over ten runs each line five times; a run says which part it was;
--   * a run that found something fails, and the next one looks at the other part all the same; what is compared whole (car_rows_open, readers missing too long, copies of rules) is on every run;
--   * asked by hand the assay looks at every line, also right after a run in the same transaction; so does the watch where nothing can be written, and without the setting, or with one that is no number;
--   * a part that runs out of time names its own lines and not the other part's; the job runs every two hours with its command as it was; nobody but the owner has the counter;
--   * the file runs twice; it refuses a text it does not know, one function without the other, and a job that runs at another time; the undo brings both texts back to the letter.
-- Empty disposable PG17 only. Every row here is invented.
\ir test_private_row_reader_probes.sql
CREATE TABLE public.platform_config (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), config_key text NOT NULL UNIQUE, config_value jsonb NOT NULL, description text, updated_at timestamptz DEFAULT now(), updated_by uuid);
\ir ../migrations/20261125204500_private_row_policy_copy_drift.sql
\ir ../migrations/20261125235500_private_row_watch_budget.sql
\ir ../migrations/20261126013700_private_row_watch_missing_age.sql
\ir ../migrations/20261126014900_private_row_private_column.sql
\ir ../migrations/20261209233100_private_row_probe_sample_cap.sql
\ir helpers/private_row_exposure_watch_live_20261231.sql
SET client_min_messages = warning;
CREATE FUNCTION public.t_assert(p_ok boolean, p_what text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN IF NOT coalesce(p_ok, false) THEN RAISE EXCEPTION 'FAIL: %', p_what; END IF; END $$;
CREATE FUNCTION public.t_bodies() RETURNS text LANGUAGE sql AS $$ SELECT string_agg(md5(pg_get_functiondef(p.oid)), ' ' ORDER BY p.proname) FROM pg_proc p WHERE p.oid IN ('public.assay_private_row_exposure()'::regprocedure, 'public.private_row_exposure_watch()'::regprocedure) $$;
SELECT public.t_assert(string_agg(md5(p.prosrc), ' ' ORDER BY p.proname) = 'e0b14e22429ee0d3b2f0387030377bb9 34f22251c27cf093e1438098df84c637', 'fixture: both bodies are production''s: ' || string_agg(md5(p.prosrc), ' ' ORDER BY p.proname))
  FROM pg_proc p WHERE p.oid IN ('public.assay_private_row_exposure()'::regprocedure, 'public.private_row_exposure_watch()'::regprocedure);
CREATE TABLE public.t_open (table_name text);
CREATE FUNCTION public.car_rows_open() RETURNS TABLE (table_name text) LANGUAGE sql STABLE AS $$ SELECT o.table_name FROM public.t_open o $$;
ALTER TABLE cron.job ADD COLUMN jobid bigint GENERATED ALWAYS AS IDENTITY;
CREATE FUNCTION cron.alter_job(job_id bigint, schedule text DEFAULT NULL, command text DEFAULT NULL) RETURNS void LANGUAGE sql AS $$ UPDATE cron.job j SET schedule = coalesce($2, j.schedule), command = coalesce($3, j.command) WHERE j.jobid = $1 $$;
UPDATE cron.job SET schedule = '15 */4 * * *' WHERE jobname = 'private-row-exposure-watch';
CREATE TABLE public.t_job AS SELECT command FROM cron.job WHERE jobname = 'private-row-exposure-watch';

UPDATE public.private_row_probes SET active = false;
UPDATE public.private_row_policy_copies SET active = false;
DO $$ BEGIN FOR i IN 1..7 LOOP
  EXECUTE format('CREATE TABLE public.fx_%s (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), who uuid DEFAULT gen_random_uuid(), whose uuid DEFAULT gen_random_uuid(), whom uuid DEFAULT gen_random_uuid())', i);
  EXECUTE format('ALTER TABLE public.fx_%s ENABLE ROW LEVEL SECURITY', i);
  EXECUTE format('GRANT SELECT ON public.fx_%s TO anon, authenticated', i);
  EXECUTE format('INSERT INTO public.fx_%s DEFAULT VALUES', i);
END LOOP; END $$;
INSERT INTO public.private_row_probes (rank, relation, row_key, subject_kind, subject_column, owner_lane, note)
SELECT 200 + x.t, 'fx_' || x.t, 'id', 'user', x.c, 'line ' || x.t || x.c, 'a made-up table that shows nothing' FROM (VALUES (1, 'who'), (2, 'who'), (3, 'who'), (4, 'who'), (5, 'who'), (6, 'who'), (7, 'who'), (7, 'whose'), (7, 'whom')) x (t, c);

-- One run, as the job makes it: which lines it looked at and what it said.
CREATE TABLE public.t_runs (n int GENERATED ALWAYS AS IDENTITY, what text, lines text[], said text);
CREATE FUNCTION public.t_lines(r jsonb) RETURNS text[] LANGUAGE sql AS $$ SELECT coalesce(array_agg(e ->> 'owner' ORDER BY e ->> 'owner'), '{}') FROM jsonb_array_elements(r -> 'relations') e WHERE e ->> 'owner' LIKE 'line %' AND NOT coalesce((e ->> 'not_assessed')::boolean, false) $$;
CREATE FUNCTION public.t_run() RETURNS public.t_runs LANGUAGE plpgsql AS $$
DECLARE r jsonb; o public.t_runs;
BEGIN
  r := public.private_row_exposure_watch();
  o.lines := public.t_lines(r); o.said := r ->> 'line'; RETURN o;
EXCEPTION WHEN raise_exception THEN o.said := SQLERRM; RETURN o;
END $$;
CREATE PROCEDURE public.t_go(p_what text, p_times int) LANGUAGE plpgsql AS $$ DECLARE o public.t_runs; BEGIN FOR i IN 1..p_times LOOP
  UPDATE public.private_row_probes SET note = note WHERE relation = 'fx_7' AND subject_column = (ARRAY['who', 'whose', 'whom'])[1 + i % 3];  -- lines of one table and rank are read back in another order each time
  o := public.t_run(); INSERT INTO public.t_runs (what, lines, said) VALUES (p_what, o.lines, o.said); COMMIT; END LOOP; END $$;
CREATE TABLE public.t_was AS SELECT public.t_bodies() AS bodies, (SELECT config_value FROM public.platform_config WHERE config_key = 'private_row_watch') AS config, (SELECT description FROM public.platform_config WHERE config_key = 'private_row_watch') AS description;

CALL public.t_go('before', 1);
SELECT public.t_assert(cardinality(lines) = 9 AND said = 'exposed 0 of 7 probed, not assessed 0', 'before: every line in one run: ' || said) FROM public.t_runs WHERE what = 'before';

\ir ../migrations/20261231112500_exposure_watch_in_halves.sql
CREATE TABLE public.t_once AS SELECT public.t_bodies() AS bodies;
\ir ../migrations/20261231112500_exposure_watch_in_halves.sql
SELECT public.t_assert((SELECT bodies FROM public.t_once) = public.t_bodies() AND public.t_bodies() <> (SELECT bodies FROM public.t_was), 'the file runs twice');
SELECT public.t_assert(c.config_value = w.config || '{"parts": 2}' AND c.description = concat_ws(' ', w.description, 'parts (20261231112500): over how many runs of the job the lines are spread; each run takes the next part.'), 'the setting: ' || c.config_value::text || ' ' || c.description)
  FROM public.platform_config c, public.t_was w WHERE c.config_key = 'private_row_watch';
SELECT public.t_assert(j.schedule = '15 */2 * * *' AND j.command = w.command, 'the job runs every two hours, its command as it was: ' || j.schedule) FROM cron.job j, public.t_job w WHERE j.jobname = 'private-row-exposure-watch';
SELECT public.t_assert(NOT has_sequence_privilege(x, 'public.private_row_watch_runs', 'USAGE, SELECT, UPDATE'), x || ' may not touch the counter') FROM unnest(ARRAY['anon', 'authenticated']) x;

-- Ten runs.
CALL public.t_go('halves', 10);
SELECT public.t_assert(count(*) = 9 AND bool_and(q.times = 5), 'ten runs look at each line five times: ' || string_agg(q.line || ' ' || q.times, ', ')) FROM (SELECT l AS line, count(*) AS times FROM public.t_runs, unnest(lines) l WHERE what = 'halves' GROUP BY 1) q;
SELECT public.t_assert(NOT a.lines && b.lines AND cardinality(a.lines) + cardinality(b.lines) = 9 AND cardinality(a.lines) IN (4, 5) AND a.said <> b.said, 'a run and the next share no line: ' || a.said || ' / ' || b.said)
  FROM public.t_runs a JOIN public.t_runs b ON b.n = a.n + 1 AND b.what = a.what WHERE a.what = 'halves';
SELECT public.t_assert(bool_and(said ~ '^exposed 0 of [3-5] probed, not assessed 0, part [12] of 2$') AND count(DISTINCT right(said, 6)) = 2, 'a run says which part it was: ' || string_agg(DISTINCT said, ' / ')) FROM public.t_runs WHERE what = 'halves';

-- By hand, also right after a run in the same transaction, and where nothing can be written.
SELECT public.t_assert(cardinality(public.t_lines(public.assay_private_row_exposure())) = 9 AND public.assay_private_row_exposure() ->> 'part' IS NULL, 'by hand: every line');
DO $$ DECLARE o public.t_runs := public.t_run(); BEGIN PERFORM public.t_assert(cardinality(o.lines) < 9 AND cardinality(public.t_lines(public.assay_private_row_exposure())) = 9, 'by hand after a run: every line'); END $$;
BEGIN READ ONLY;
SELECT public.t_assert(cardinality(r.lines) = 9 AND r.said = 'exposed 0 of 7 probed, not assessed 0', 'where nothing can be written: ' || r.said) FROM public.t_run() r;
COMMIT;
-- A part that is not there is counted round, never left empty.
SELECT public.t_assert(cardinality(public.t_lines(public.assay_private_row_exposure())) IN (4, 5) AND set_config('private_row_watch.part', '', false) = '', 'part 3 of 2') FROM (SELECT set_config('private_row_watch.part', '3/2', false) OFFSET 0) s;

-- One table shows its row: one of two runs fails, the next does not, and the one after fails again.
CREATE POLICY opened ON public.fx_3 FOR SELECT TO anon USING (true);
CALL public.t_go('opened', 4);
SELECT public.t_assert(count(*) FILTER (WHERE said LIKE 'private rows: exposed 1 of %part _ of 2: fx_3 [line 3who] anon 1, stranger 0 of 1') = 2 AND count(*) FILTER (WHERE said LIKE 'exposed 0 of %') = 2
    AND bool_and((said LIKE 'private rows:%') = (odd.found)) , 'a table opened: ' || string_agg(said, ' / ' ORDER BY n))
  FROM (SELECT r.*, (r.n - min(r.n) FILTER (WHERE r.said LIKE 'private rows:%') OVER ()) % 2 = 0 AS found FROM public.t_runs r WHERE r.what = 'opened') odd;
DROP POLICY opened ON public.fx_3;

-- What is compared whole is compared on every run.
INSERT INTO public.t_open VALUES ('fx_whole');
CALL public.t_go('rules', 2);
SELECT public.t_assert(bool_and(said LIKE 'private rows: %rule does not look at the car (car_rows_open): fx_whole'), 'a rule that does not look at the car: ' || string_agg(said, ' / ')) FROM public.t_runs WHERE what = 'rules';
DELETE FROM public.t_open;
INSERT INTO public.private_row_probes (rank, relation, row_key, subject_kind, subject_column, owner_lane, note, added_at) VALUES (300, 'fx_gone', 'id', 'user', 'who', 'line gone', 'a table that is not there', now() - interval '9 days');
CALL public.t_go('gone', 2);
SELECT public.t_assert(bool_and(said LIKE 'private rows: %missing over 72 h: fx_gone'), 'a table missing too long: ' || string_agg(said, ' / ')) FROM public.t_runs WHERE what = 'gone';
DELETE FROM public.private_row_probes WHERE relation = 'fx_gone';
-- A part without time names its own lines.
UPDATE public.platform_config SET config_value = config_value || '{"budget_ms": 0}' WHERE config_key = 'private_row_watch';
CALL public.t_go('no time', 2);
SELECT public.t_assert(bool_and(said LIKE 'private rows: exposed 0 of 0 probed, not assessed _, part _ of 2: not assessed (budget 0 ms%') AND count(DISTINCT said) = 2
    AND bool_and(cardinality(regexp_split_to_array(said, 'fx_')) - 1 = substring(said FROM 'not assessed (\d)')::int), 'no time: ' || string_agg(said, ' / ')) FROM public.t_runs WHERE what = 'no time';
UPDATE public.platform_config SET config_value = (SELECT config FROM public.t_was) || '{"parts": 3}' WHERE config_key = 'private_row_watch';
\ir ../migrations/20261231112500_exposure_watch_in_halves.sql
CALL public.t_go('thirds', 3);
SELECT public.t_assert(count(*) = 9 AND count(DISTINCT q.l) = 9, 'three parts, also after the file ran again: three runs look at each line once') FROM (SELECT unnest(lines) AS l FROM public.t_runs WHERE what = 'thirds') q;
UPDATE public.platform_config SET config_value = (SELECT config FROM public.t_was) || x.c FROM (SELECT '{"parts": 1}'::jsonb AS c) x WHERE config_key = 'private_row_watch';
CALL public.t_go('whole', 1);
UPDATE public.platform_config SET config_value = (SELECT config FROM public.t_was) || '{"parts": "half"}' WHERE config_key = 'private_row_watch';
CALL public.t_go('whole', 1);
UPDATE public.platform_config SET config_value = (SELECT config FROM public.t_was) WHERE config_key = 'private_row_watch';
CALL public.t_go('whole', 1);
SELECT public.t_assert(count(*) = 3 AND bool_and(cardinality(lines) = 9 AND said = 'exposed 0 of 7 probed, not assessed 0'), 'one part, no number, no setting: every line: ' || string_agg(said, ' / ')) FROM public.t_runs WHERE what = 'whole';

-- The undo, and what the file refuses.
UPDATE public.platform_config SET config_value = config_value || '{"parts": 2}' WHERE config_key = 'private_row_watch';
\ir ../rollbacks/20261231112500_exposure_watch_in_halves_down.sql
\ir ../rollbacks/20261231112500_exposure_watch_in_halves_down.sql
SELECT public.t_assert(public.t_bodies() = w.bodies AND c.config_value = w.config AND c.description IS NOT DISTINCT FROM w.description AND to_regclass('public.private_row_watch_runs') IS NULL
    AND (SELECT schedule FROM cron.job WHERE jobname = 'private-row-exposure-watch') = '15 */4 * * *', 'undone, as before') FROM public.t_was w, public.platform_config c WHERE c.config_key = 'private_row_watch';
CALL public.t_go('undone', 1);
SELECT public.t_assert(cardinality(lines) = 9, 'undone: every line') FROM public.t_runs WHERE what = 'undone';

CREATE FUNCTION public.t_same() RETURNS boolean LANGUAGE sql AS $$ SELECT to_regclass('public.private_row_watch_runs') IS NULL AND NOT (SELECT config_value ? 'parts' FROM public.platform_config WHERE config_key = 'private_row_watch') AND (SELECT count(*) FROM pg_proc WHERE proname IN ('assay_private_row_exposure', 'private_row_exposure_watch') AND strpos(prosrc, 'part_of') > 0) = 0 $$;
\set ON_ERROR_STOP off
UPDATE cron.job SET schedule = '41 * * * *' WHERE jobname = 'private-row-exposure-watch';
\ir ../migrations/20261231112500_exposure_watch_in_halves.sql
\set ON_ERROR_STOP on
SELECT public.t_assert(public.t_same() AND (SELECT schedule FROM cron.job WHERE jobname = 'private-row-exposure-watch') = '41 * * * *', 'a job that runs at another time: refused, nothing changed');
UPDATE cron.job SET schedule = '15 */4 * * *' WHERE jobname = 'private-row-exposure-watch';
DO $$ BEGIN EXECUTE replace(pg_get_functiondef('public.assay_private_row_exposure()'::regprocedure), 'WHERE x.active) q', 'WHERE x.active AND x.rank > 0) q'); END $$;
\set ON_ERROR_STOP off
\ir ../migrations/20261231112500_exposure_watch_in_halves.sql
\set ON_ERROR_STOP on
SELECT public.t_assert(public.t_same(), 'a text it does not know: refused, nothing changed');
DO $$ BEGIN EXECUTE replace(pg_get_functiondef('public.assay_private_row_exposure()'::regprocedure), 'WHERE x.active AND x.rank > 0) q', 'WHERE x.active) q'); END $$;
SELECT public.t_assert(public.t_bodies() = (SELECT bodies FROM public.t_was), 'fixture: the texts as before');
\ir ../migrations/20261231112500_exposure_watch_in_halves.sql
SELECT public.t_assert(public.t_bodies() = (SELECT bodies FROM public.t_once), 'and it applies again');
\ir helpers/private_row_exposure_watch_live_20261231.sql
\set ON_ERROR_STOP off
\ir ../migrations/20261231112500_exposure_watch_in_halves.sql
\set ON_ERROR_STOP on
SELECT public.t_assert(strpos((SELECT prosrc FROM pg_proc WHERE oid = 'public.private_row_exposure_watch()'::regprocedure), 'private_row_watch_parts_v1') = 0, 'one function without the other: refused');
SELECT 'PASS private_row_watch_in_halves' AS result;

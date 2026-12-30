-- Undo of 20261230131800_done_checks_nothing_to_count.sql: 0 of 0 reads 'done' again. No reading is changed.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
ALTER TABLE public.done_check_runs DROP CONSTRAINT IF EXISTS done_check_runs_population_check;
COMMENT ON COLUMN public.done_check_runs.of_n IS NULL;
DO $do$
DECLARE v_def text := pg_get_functiondef('public.done_checks_record()'::regprocedure);
BEGIN
  EXECUTE replace(v_def, $x$ WHEN v_of = 0 THEN 'there is nothing to count: of_n has to stay above 0 when nothing is left'$x$, '');
END $do$;
COMMIT;

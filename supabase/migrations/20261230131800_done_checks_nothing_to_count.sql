-- done_checks: nothing to count is not finished work, whoever wrote the query.
--
-- WHY. 0 of 0 (a source that stopped, a queue that was emptied) read 'done'. 20261230113000 closed that inside two of its own queries only. The
--   next three pull requests that brought a row (#5701, #5714, #5720) each wrote a query that can return 0 of 0. So the rule moves out of the
--   query, to the one that writes the readings and to the table that holds them.
-- WHAT.
--   done_checks_record()   0 of 0 is a failed count: the row is not 'done', and rings like any other count that fails.
--   done_check_runs        holds no reading without a population, nor one with more left than there are, whoever writes it.
-- Rows changed: none (production, 2026-12-30: 5 readings, every one with a population).
-- Contract: supabase/sql/test_done_checks_nothing_to_count.sql. Undo: supabase/rollbacks/20261230131800_done_checks_nothing_to_count_down.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

DO $do$
DECLARE
  c_was constant text := $x$WHEN v_of IS NULL THEN 'the count does not say of how many'$x$;
  c_now constant text := c_was || $x$ WHEN v_of = 0 THEN 'there is nothing to count: of_n has to stay above 0 when nothing is left'$x$;
  v_def text := pg_get_functiondef('public.done_checks_record()'::regprocedure);
BEGIN
  IF position(c_now IN v_def) > 0 THEN RETURN; END IF;                      -- applied before
  IF (length(v_def) - length(replace(v_def, c_was, ''))) <> length(c_was) THEN
    RAISE EXCEPTION 'done_checks_record() is not the body this change was written for; recheck it';
  END IF;
  EXECUTE replace(v_def, c_was, c_now);
END $do$;

ALTER TABLE public.done_check_runs DROP CONSTRAINT IF EXISTS done_check_runs_population_check;
ALTER TABLE public.done_check_runs ADD CONSTRAINT done_check_runs_population_check
  CHECK (left_n IS NULL OR (of_n IS NOT NULL AND of_n > 0 AND left_n <= of_n));
COMMENT ON COLUMN public.done_check_runs.of_n IS 'Of how many. Always above 0 in a reading that holds: a count that finds nothing to count has failed.';
COMMIT;

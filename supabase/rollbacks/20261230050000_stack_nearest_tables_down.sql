-- Reverse 20261230050000_stack_nearest_tables: drops the four columns. Run the rollback of 20261230050500 first; the list reads three of them.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
ALTER TABLE public.stack_substrates DROP CONSTRAINT IF EXISTS stack_substrates_nearest_says_what_and_when,
  DROP CONSTRAINT IF EXISTS stack_substrates_looked_for_first,
  DROP COLUMN IF EXISTS nearest_table, DROP COLUMN IF EXISTS nearest_lacks, DROP COLUMN IF EXISTS nearest_checked_on,
  DROP COLUMN IF EXISTS worked_out_in;
COMMIT;

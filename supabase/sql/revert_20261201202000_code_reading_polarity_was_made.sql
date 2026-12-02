-- Revert 20261201202000_code_reading_polarity_was_made.
-- Call code_reading_non_asserted_retire_revert_v1(run_id) for every applied run first.
-- Drops the producer, backup tables, and the reference_was_made rule. Does not remove the
-- 20261201120000 polarity rules or restore the pre-20261201120000 polarity check.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DROP FUNCTION IF EXISTS public.code_reading_non_asserted_retire_revert_v1(text);
DROP FUNCTION IF EXISTS public.code_reading_non_asserted_retire_v1(boolean, integer, text);
DROP TABLE IF EXISTS public.code_reading_retire_backup;
DROP TABLE IF EXISTS public.code_reading_retire_runs;
DELETE FROM public.code_reading_polarity_rules WHERE rule_key = 'reference_was_made';

COMMIT;

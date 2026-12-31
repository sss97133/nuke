-- Undo of 20261225050000_retire_asset_lot_coverage_cache_job.sql: put the job back on its schedule. Needed only if
-- something calls asset_lot_next_department again (for example, before going back to the previous extract-bonhams-typesense).
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '10s';
SELECT public.job_governor_resume('asset-lot-coverage-cache-refresh', 'revert of 20261225050000',
  'asset_lot_next_department has a caller again, so its coverage cache is needed.');
COMMIT;

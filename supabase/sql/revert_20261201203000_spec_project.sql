-- Revert 20261201203000_spec_project.
-- Call spec_project_revert_v1(run_id) for every applied run first.
-- Drops the producer, map, backup and run tables.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DROP FUNCTION IF EXISTS public.spec_project_revert_v1(text);
DROP FUNCTION IF EXISTS public.spec_project_v1(boolean, integer, text, uuid);
DROP FUNCTION IF EXISTS public.spec_project_value_v1(text, text);
DROP TABLE IF EXISTS public.spec_project_backup;
DROP TABLE IF EXISTS public.spec_project_runs;
DROP TABLE IF EXISTS public.spec_project_column_map;

COMMIT;

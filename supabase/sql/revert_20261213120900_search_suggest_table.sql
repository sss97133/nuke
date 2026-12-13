-- Revert of 20261213120900_search_suggest_table: re-apply 20261213101100_search_suggest_fold.sql (it recreates
-- mv_search_suggest, points search_autocomplete and the cron job back at it), then drop the table and its writer.
BEGIN;
DROP FUNCTION IF EXISTS public.search_suggest_refresh();
DROP TABLE IF EXISTS public.search_suggest;
COMMIT;

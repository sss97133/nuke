-- Revert of 20261213101100_search_suggest_fold: unschedule the refresh and drop the relation. search_autocomplete must
-- be restored first from its prior definition (first minted in 20260302040000_search_rpc_smart.sql; it reads vehicles directly and timed out at
-- 15 s as anon on 2026-12-13), since the current body reads mv_search_suggest.
BEGIN;
SELECT cron.unschedule(jobid) FROM cron.job WHERE jobname = 'refresh-search-suggest';
DROP MATERIALIZED VIEW IF EXISTS public.mv_search_suggest;
COMMIT;

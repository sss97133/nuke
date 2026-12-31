-- Undo of 20261231235500_closed_lots_have_a_result.sql. The count is closed, not deleted: its daily readings point at it.
SET lock_timeout = '5s';
UPDATE public.done_checks SET closed_at = now(), closed_reason = 'undone together with the reading of Purple Wave''s results'
 WHERE key = 'closed-lots-have-a-result' AND closed_at IS NULL;
UPDATE public.job_registry SET purpose = 'Reads every open vehicle lot of Purple Wave in one request, for the live board, its schedule and the lots'' own records.'
 WHERE jobname = 'sync-live-purplewave';

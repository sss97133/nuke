-- Undo of 20261231233000_open_lots_reach_an_importer.sql. The count is closed, not deleted: its daily readings point at it.
SET lock_timeout = '5s';
UPDATE public.done_checks SET closed_at = now(), closed_reason = 'undone together with the importer''s reading of the schedule'
 WHERE key = 'open-lots-reach-an-importer' AND closed_at IS NULL;

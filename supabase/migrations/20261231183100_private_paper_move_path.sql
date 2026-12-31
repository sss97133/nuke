-- 20261231183100_private_paper_move_path.sql
-- private_paper_move (20261231160500) changes a paper's timeline line, and the triggers of timeline_events name their tables without a schema (detect_timeline_conflicts writes
-- "timeline_event_conflicts"). A function that runs with an empty search_path hands that empty path to every trigger it sets off, so such a line could not follow its paper: the
-- step stopped and nothing was changed. The function now runs with the path those triggers are written for. Its own body names every object with its schema and does not lean on it.
-- Contract: supabase/sql/test_private_paper_moves.sql, whose timeline table carries such a trigger. Undo: supabase/rollbacks/20261231183100_private_paper_move_path_down.sql
SET lock_timeout = '3s';
ALTER FUNCTION public.private_paper_move(uuid, text) SET search_path = public, extensions, pg_temp;
RESET lock_timeout;

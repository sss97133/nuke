-- Undo of 20261231183100_private_paper_move_path.sql.
SET lock_timeout = '3s';
ALTER FUNCTION public.private_paper_move(uuid, text) SET search_path = '';
RESET lock_timeout;

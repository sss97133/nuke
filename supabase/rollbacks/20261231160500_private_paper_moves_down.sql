-- Takes back 20261231160500_private_paper_moves. Refuses while a paper's rows name an address this function gave them: bring
-- those back first (move the file back, then private_paper_move(paper, 'back')), or the record of where they were is lost.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '15s';
DO $$
BEGIN
  IF EXISTS (SELECT FROM public.private_paper_moves WHERE state = 'moved') THEN
    RAISE EXCEPTION 'papers are still at the address private_paper_move gave them';
  END IF;
END $$;
DROP FUNCTION IF EXISTS public.private_paper_move(uuid, text);
DROP TABLE IF EXISTS public.private_paper_moves;
COMMIT;

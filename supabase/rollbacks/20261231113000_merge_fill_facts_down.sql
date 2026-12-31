-- Reverse of supabase/migrations/20261231113000_merge_fill_facts.sql. It removes the functions, not the facts they filled: run
-- undo_fill_facts_for_merged_pair for each merge whose journal has 'facts' first, while the function exists.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';
DO $$ DECLARE n int; BEGIN
  SELECT count(*) INTO n FROM public.vehicle_merge_proposals WHERE merge_journal ? 'facts' AND status = 'merged';
  IF n > 0 THEN RAISE EXCEPTION '% merges still hold filled facts: undo them first', n; END IF;
END $$;
DROP FUNCTION IF EXISTS public.undo_fill_facts_for_merged_pair(uuid, text);
DROP FUNCTION IF EXISTS public.fill_facts_for_merged_pair(uuid, text);
DROP FUNCTION IF EXISTS public.merge_fill_facts(uuid, uuid);
COMMIT;

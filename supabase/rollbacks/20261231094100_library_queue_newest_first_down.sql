-- Undo of 20261231094100_library_queue_newest_first.sql: oldest waiting photo first again.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.library_inventory_next_batch(p_limit integer DEFAULT 50, p_max_attempts integer DEFAULT 3)
RETURNS TABLE (asset_local_id text)
LANGUAGE sql STABLE SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
  SELECT li.asset_local_id FROM public.library_inventory li
  WHERE li.user_id = auth.uid() AND li.drain_state = 'pending' AND li.gate_verdict = 'at_site'
    AND li.drain_attempts < p_max_attempts
  ORDER BY li.drain_attempts, li.creation_date NULLS LAST, li.asset_local_id
  LIMIT LEAST(GREATEST(p_limit,1), 500);
$$;
COMMENT ON FUNCTION public.library_inventory_next_batch(integer, integer) IS NULL;

COMMIT;

-- The phone sends its newest waiting photos first.
--
-- library_inventory_next_batch() handed the phone its oldest waiting photo first. A drain moves about a hundred photos
-- a day, so in a library of tens of thousands a photo of the work on the bench today came after every older one: months.
-- The profile of the car then has a hole where the work is, and nothing can go back to the photo to fill it.
--
-- Only the order changes. The rows handed out are the same: this person's, waiting, let out by the phone's own gate
-- (gate_verdict 'at_site'), under the attempt limit. A photo with no date comes last, as before. Fewest attempts still
-- come first, so a photo that keeps failing cannot hold up the rest.
--
-- library_inventory_drain_idx (user_id, drain_attempts, creation_date, asset_local_id) is read backwards, one attempt
-- count at a time, so a batch of 50 reads about 50 entries, not the whole queue. No index is built here.
-- Contract: supabase/sql/test_library_queue_newest_first.sql
-- Undo: supabase/rollbacks/20261231094100_library_queue_newest_first_down.sql
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

DO $guard$
DECLARE
  body text := pg_get_functiondef('public.library_inventory_next_batch(integer,integer)'::regprocedure);
BEGIN
  IF strpos(body, 'ORDER BY li.drain_attempts, li.creation_date NULLS LAST, li.asset_local_id') = 0
     AND strpos(body, 'ORDER BY li.creation_date DESC, li.asset_local_id DESC') = 0 THEN
    RAISE EXCEPTION 'library_inventory_next_batch is not the version this file replaces';
  END IF;
END $guard$;

CREATE OR REPLACE FUNCTION public.library_inventory_next_batch(p_limit integer DEFAULT 50, p_max_attempts integer DEFAULT 3)
RETURNS TABLE (asset_local_id text)
LANGUAGE sql STABLE SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
  SELECT b.asset_local_id
    FROM generate_series(0, p_max_attempts - 1) AS tried (n)
   CROSS JOIN LATERAL (
     (SELECT li.asset_local_id, li.creation_date
        FROM public.library_inventory li
       WHERE li.user_id = auth.uid() AND li.drain_state = 'pending' AND li.gate_verdict = 'at_site'
         AND li.drain_attempts = tried.n AND li.creation_date IS NOT NULL
       ORDER BY li.creation_date DESC, li.asset_local_id DESC
       LIMIT LEAST(GREATEST(p_limit, 1), 500))
     UNION ALL
     (SELECT li.asset_local_id, li.creation_date
        FROM public.library_inventory li
       WHERE li.user_id = auth.uid() AND li.drain_state = 'pending' AND li.gate_verdict = 'at_site'
         AND li.drain_attempts = tried.n AND li.creation_date IS NULL
       ORDER BY li.asset_local_id
       LIMIT LEAST(GREATEST(p_limit, 1), 500))
   ) b
   ORDER BY tried.n, b.creation_date DESC NULLS LAST, b.asset_local_id DESC
   LIMIT LEAST(GREATEST(p_limit, 1), 500);
$$;

COMMENT ON FUNCTION public.library_inventory_next_batch(integer, integer) IS
  'The next photos the phone should send: this person''s waiting rows that the phone''s own gate lets out (at_site), fewest attempts first, then newest first, undated last. Order only; it decides nothing about what may leave the phone.';

COMMIT;

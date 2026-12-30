-- WHAT: the day receipt lists, for a caller who is not tied to the car, the photos the read policy on vehicle_images gives them, and no others.
-- WHY: get_daily_work_receipt() runs with its owner's rights, so its own WHERE clause is the only rule its photo list has. It now states the policy
-- "Users can view images for public vehicles" whole. People tied to the car (owner, uploader, a contributor with access) read what they read before.
-- READERS: the day page (/vehicle/:id/day/:date) and the day card. Counts on both are taken from the same list, so they follow it.
-- PROOF: supabase/sql/test_public_readers_skip_deleted_cars.sql compares the two lists, photo by photo, for a visitor and for a signed-in stranger.
-- ROLLBACK: supabase/rollbacks/20261230151220_day_receipt_photo_policy_down.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

DO $patch$
DECLARE
  fn constant regprocedure := 'public.get_daily_work_receipt(uuid, date)'::regprocedure;
  was constant text := $was$  -- A sensitive photo (a document, a private thread photo) reaches only the tied viewers (20261202221500).
  AND (vi.is_sensitive IS NOT TRUE OR v_money);$was$;
  now_is constant text := $now$  -- Whoever is not tied to the car gets what the policy on vehicle_images gives them: nothing sensitive, nothing a person still has to check.
  AND (v_money OR (vi.is_sensitive IS NOT TRUE AND vi.vision_gate_status::text IS DISTINCT FROM 'review_needed'));$now$;
  body text := pg_get_functiondef(fn);
  found_n integer := (length(body) - length(replace(body, was, ''))) / length(was);
BEGIN
  IF found_n <> 1 THEN
    RAISE EXCEPTION '% holds the photo rule this migration replaces % times, expected once: rebuild it on the current body', fn, found_n;
  END IF;
  EXECUTE replace(body, was, now_is);
END $patch$;

COMMIT;

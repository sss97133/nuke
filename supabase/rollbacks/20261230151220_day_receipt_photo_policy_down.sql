-- Takes 20261230151220 back: the photo rule get_daily_work_receipt() had before it.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

DO $patch$
DECLARE
  fn constant regprocedure := 'public.get_daily_work_receipt(uuid, date)'::regprocedure;
  was constant text := $was$  -- Whoever is not tied to the car gets what the policy on vehicle_images gives them: nothing sensitive, nothing a person still has to check.
  AND (v_money OR (vi.is_sensitive IS NOT TRUE AND vi.vision_gate_status::text IS DISTINCT FROM 'review_needed'));$was$;
  now_is constant text := $now$  -- A sensitive photo (a document, a private thread photo) reaches only the tied viewers (20261202221500).
  AND (vi.is_sensitive IS NOT TRUE OR v_money);$now$;
  body text := pg_get_functiondef(fn);
  found_n integer := (length(body) - length(replace(body, was, ''))) / length(was);
BEGIN
  IF found_n <> 1 THEN
    RAISE EXCEPTION '% holds the photo rule this rollback replaces % times, expected once: rebuild it on the current body', fn, found_n;
  END IF;
  EXECUTE replace(body, was, now_is);
END $patch$;

COMMIT;

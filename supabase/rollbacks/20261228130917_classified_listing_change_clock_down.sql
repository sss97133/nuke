-- Withdraw only this signal. The ordinary update clock function is shared.
BEGIN;
SET LOCAL search_path = pg_catalog, public;
SET LOCAL lock_timeout = '500ms';
SET LOCAL statement_timeout = '4s';
DO $guard$
DECLARE
  existing text;
BEGIN
  SELECT md5(pg_get_triggerdef(oid)) INTO existing FROM pg_trigger
    WHERE tgrelid = 'public.vehicle_events'::regclass
      AND tgname = 'trg_vehicle_events_classified_change_clock';
  IF NOT FOUND THEN RETURN; END IF;
  IF existing <> 'be0d684bc1c8b529998b3aa60d68028e' THEN
    RAISE EXCEPTION 'Recheck the changed classified update signal before withdrawal';
  END IF;
  DROP TRIGGER trg_vehicle_events_classified_change_clock ON public.vehicle_events;
END;
$guard$;
COMMIT;

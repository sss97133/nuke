-- Reverse 20261230215500_private_notes_by_writer: the trigger goes back to its words-only rule and nobody but the service role reads
-- vehicle_notes. The user_id column and what it says stay, so no note loses its writer; the visitor role gets no grant back.
SET statement_timeout = '60s';
SET lock_timeout = '5s';

BEGIN;
DROP POLICY IF EXISTS vehicle_notes_own_select ON public.vehicle_notes;
DROP POLICY IF EXISTS vehicle_notes_own_insert ON public.vehicle_notes;
DROP POLICY IF EXISTS vehicle_notes_own_update ON public.vehicle_notes;
REVOKE ALL ON public.vehicle_notes FROM authenticated;
COMMENT ON TABLE public.vehicle_notes IS
  'Notes about a car that no visitor may read: sent in by a person, or moved here from a public car''s note columns by trg_00_shop_note (source names the column). Row security has no policy, so only the service role reads it.';
COMMIT;

DO $trigger$
BEGIN
  SET LOCAL lock_timeout = '2s';
  FOR i IN 1..15 LOOP
    BEGIN
      CREATE OR REPLACE TRIGGER trg_00_shop_note
        BEFORE INSERT OR UPDATE OF notes, relationship_notes, maintenance_notes, is_public ON public.vehicles FOR EACH ROW
        WHEN (NEW.is_public AND concat(NEW.notes, NEW.relationship_notes, NEW.maintenance_notes) <> '')
        EXECUTE FUNCTION public.trg_shop_note();
      EXIT;
    EXCEPTION WHEN lock_not_available OR deadlock_detected THEN
      IF i = 15 THEN RAISE; END IF;
      PERFORM pg_sleep(1.5);
    END;
  END LOOP;
END $trigger$;

CREATE OR REPLACE FUNCTION public.trg_shop_note() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $f$
BEGIN
  INSERT INTO vehicle_notes (vehicle_id, note, source, created_by)
  SELECT NEW.id, x.note, 'vehicles.' || x.field, 'trg_00_shop_note'
    FROM (VALUES ('notes', NEW.notes), ('relationship_notes', NEW.relationship_notes), ('maintenance_notes', NEW.maintenance_notes)) x(field, note)
   WHERE x.note IS NOT NULL AND visitor_note(x.field, x.note) IS NULL
     AND NOT EXISTS (SELECT 1 FROM vehicle_notes n WHERE n.vehicle_id = NEW.id AND n.note = x.note);
  NEW.notes := visitor_note('notes', NEW.notes);
  NEW.relationship_notes := visitor_note('relationship_notes', NEW.relationship_notes);
  NEW.maintenance_notes := visitor_note('maintenance_notes', NEW.maintenance_notes);
  RETURN NEW;
END $f$;

RESET lock_timeout;
RESET statement_timeout;

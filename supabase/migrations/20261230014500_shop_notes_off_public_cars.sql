-- A shop's own note about a customer (a name, what is owed, whose car it is) stood in vehicles.notes, which every visitor of a
-- public car can read. Read 2026-12-29: 23 of 25,907 public notes; the rest is auction and advert text.
--
--   visitor_note(field, text)      what a visitor may read of a note: nothing of relationship_notes, which are about people;
--                                  nothing of a shop note; any other text without its phone numbers and emails
--                                  (text_redact_contact). Tried on all 25,907: it takes those 23 and no auction or advert text.
--   trg_00_shop_note on vehicles   applies it to notes, relationship_notes and maintenance_notes on every write to a public car,
--                                  and when a car is made public. What a visitor may not read moves to vehicle_notes, which only
--                                  the service role reads. It never raises, so no writer starts to fail.
--   correct_vehicle_text_field     also takes the two other note columns, only to store what visitor_note makes of them.
--
-- The columns stay readable: vehicle_sale_basis, and through it the public price readers, reads the auction result in notes.
-- Tables written: vehicle_notes (a row for each note moved), vehicles by its own writers. This file changes no row.
-- Undo: supabase/rollbacks/20261230014500_shop_notes_off_public_cars_down.sql. Contract: supabase/sql/test_shop_notes_off_public_cars.sql.
SET statement_timeout = '60s';
SET lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.visitor_note(p_field text, p_text text) RETURNS text
LANGUAGE sql IMMUTABLE PARALLEL SAFE SET search_path TO '' AS $f$
  SELECT CASE WHEN p_field = 'relationship_notes' OR p_text ~* '\m(customer|client)[- ](owned|vehicle)\M|\mclient car\M|\mdiscovered_persons\M|\mA/R\M|\moutstanding (work|balance|a/r)\M|\m(owes|owed) (me|us|\$)|\mper Skylar\M|\mpersonal beater\M|(^|[.|\]])\s*(owner|customer|client): *\S'
              THEN NULL ELSE public.text_redact_contact(p_text) END
$f$;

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

DO $patch$
DECLARE
  v_def text := pg_get_functiondef('public.correct_vehicle_text_field(uuid,text,text,text,jsonb,text)'::regprocedure);
  c_old CONSTANT text := $q$public.vehicle_label_rule(p_field, p_expected)) THEN$q$;
  c_new CONSTANT text := $q$public.vehicle_label_rule(p_field, p_expected))
     AND NOT (p_field IN ('relationship_notes', 'maintenance_notes') AND p_value IS DISTINCT FROM p_expected AND p_value IS NOT DISTINCT FROM public.visitor_note(p_field, p_expected)) THEN$q$;
BEGIN
  IF position('public.visitor_note(p_field, p_expected)' IN v_def) > 0 THEN RETURN; END IF;
  IF (length(v_def) - length(replace(v_def, c_old, ''))) / length(c_old) <> 1 THEN
    RAISE EXCEPTION 'correct_vehicle_text_field: 20261230013500 must be live first';
  END IF;
  EXECUTE replace(v_def, c_old, c_new);
END $patch$;

REVOKE ALL ON FUNCTION public.visitor_note(text, text), public.trg_shop_note() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.visitor_note(text, text), public.trg_shop_note() TO service_role;
COMMENT ON FUNCTION public.visitor_note(text, text) IS
  'What a visitor may read of a note column on a car: NULL for relationship_notes and for a shop note about a customer or money, any other text without its phone numbers and emails. Applied by trg_00_shop_note on every write to a public car.';
COMMENT ON TABLE public.vehicle_notes IS
  'Notes about a car that no visitor may read: sent in by a person, or moved here from a public car''s note columns by trg_00_shop_note (source names the column). Row security has no policy, so only the service role reads it.';

DO $trigger$
BEGIN
  SET LOCAL lock_timeout = '2s';
  FOR i IN 1..15 LOOP
    BEGIN
      CREATE OR REPLACE TRIGGER trg_00_shop_note
        BEFORE INSERT OR UPDATE OF notes, relationship_notes, maintenance_notes, is_public ON public.vehicles FOR EACH ROW
        WHEN (NEW.is_public AND concat(NEW.notes, NEW.relationship_notes, NEW.maintenance_notes) <> '')
        EXECUTE FUNCTION public.trg_shop_note();
      RETURN;
    EXCEPTION WHEN lock_not_available OR deadlock_detected THEN
      IF i = 15 THEN RAISE; END IF;
      PERFORM pg_sleep(1.5);
    END;
  END LOOP;
END $trigger$;

RESET lock_timeout;
RESET statement_timeout;

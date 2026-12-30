-- A note is private because a signed-in person wrote it, not because of its words (Skylar, 2026-12-30: "the data coming from a user is
-- user source data so it can be rls protected immediately right there").
--
--   vehicle_notes.user_id   the account that wrote the note. A signed-in person reads, adds and changes their own rows and no others;
--                           there is no clause for an admin or for someone tied to the car. A row without a user is the service role's.
--   trg_00_shop_note        text a signed-in person puts in notes, relationship_notes or maintenance_notes of a car goes to their own row
--                           and the column keeps what it held, on a private car too, so making it public later shows nothing typed.
--                           That covers a page or app from before this file. A row is added only when the text differs from the person's
--                           latest one, and none is overwritten: such a page never showed the note it would replace.
--                           What the column itself holds on a public car still passes visitor_note, whoever writes. It never raises.
--   the notes already here  are the shop owner's own: they go to the active admin account that signed in last, and to nobody when
--                           that is not exactly one account. Only rows from before 2026-12-30 04:00Z, so a second run gives nothing away.
--
-- Tables written: vehicle_notes. No row of vehicles changes. Undo: supabase/rollbacks/20261230215500_private_notes_by_writer_down.sql.
-- Contract: supabase/sql/test_private_notes_by_writer.sql.
SET statement_timeout = '60s';
SET lock_timeout = '5s';

BEGIN;
ALTER TABLE public.vehicle_notes ADD COLUMN IF NOT EXISTS user_id uuid REFERENCES auth.users (id) ON DELETE CASCADE;
CREATE INDEX IF NOT EXISTS vehicle_notes_user_vehicle_idx ON public.vehicle_notes (user_id, vehicle_id);
ALTER TABLE public.vehicle_notes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.vehicle_notes FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON public.vehicle_notes TO authenticated;
DROP POLICY IF EXISTS vehicle_notes_own_select ON public.vehicle_notes;
DROP POLICY IF EXISTS vehicle_notes_own_insert ON public.vehicle_notes;
DROP POLICY IF EXISTS vehicle_notes_own_update ON public.vehicle_notes;
CREATE POLICY vehicle_notes_own_select ON public.vehicle_notes FOR SELECT TO authenticated USING (user_id = (SELECT auth.uid()));
CREATE POLICY vehicle_notes_own_insert ON public.vehicle_notes FOR INSERT TO authenticated WITH CHECK (user_id = (SELECT auth.uid()));
CREATE POLICY vehicle_notes_own_update ON public.vehicle_notes FOR UPDATE TO authenticated
  USING (user_id = (SELECT auth.uid())) WITH CHECK (user_id = (SELECT auth.uid()));
COMMENT ON TABLE public.vehicle_notes IS
  'Private notes about a car. user_id is the account that wrote the note, and row security shows it to that account only; a row without a user is read only by the service role. source ''vehicles.<column>'' marks a note written for that column of the car: typed in a form, or moved off a public car by trg_00_shop_note.';
COMMENT ON COLUMN public.vehicle_notes.user_id IS 'The account that wrote the note: the only one that may read or change it. Empty when no signed-in person wrote it.';
COMMIT;

DO $fill$
DECLARE v_accounts uuid[];
BEGIN
  SELECT array_agg(s.id) INTO v_accounts
    FROM (SELECT u.id FROM auth.users u
           WHERE u.last_sign_in_at IS NOT NULL AND EXISTS (SELECT 1 FROM public.admin_users a WHERE a.user_id = u.id AND a.is_active)
           ORDER BY u.last_sign_in_at DESC FETCH FIRST 1 ROW WITH TIES) s;
  IF coalesce(cardinality(v_accounts), 0) <> 1 THEN
    RAISE NOTICE 'vehicle_notes: % accounts signed in last, no note given a user', coalesce(cardinality(v_accounts), 0);
    RETURN;
  END IF;
  UPDATE public.vehicle_notes SET user_id = v_accounts[1] WHERE user_id IS NULL AND created_at < '2026-12-30 04:00:00+00';
END $fill$;

CREATE OR REPLACE FUNCTION public.trg_shop_note() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $f$
DECLARE
  v_user uuid := auth.uid();
BEGIN
  -- private_notes_by_writer_v1
  IF v_user IS NOT NULL THEN
    -- An account deleted while its session lives on keeps the note for the service role only. OLD reads as empty on insert.
    v_user := (SELECT u.id FROM auth.users u WHERE u.id = v_user);
    INSERT INTO vehicle_notes (vehicle_id, user_id, note, source, created_by, created_at)
    SELECT NEW.id, v_user, x.typed, 'vehicles.' || x.field, 'trg_00_shop_note', clock_timestamp()
      FROM (VALUES ('notes', NEW.notes, OLD.notes), ('relationship_notes', NEW.relationship_notes, OLD.relationship_notes),
                   ('maintenance_notes', NEW.maintenance_notes, OLD.maintenance_notes)) x(field, typed, kept)
     WHERE x.typed IS DISTINCT FROM x.kept AND btrim(x.typed) <> ''
       AND x.typed IS DISTINCT FROM (SELECT n.note FROM vehicle_notes n
                                      WHERE n.vehicle_id = NEW.id AND n.user_id IS NOT DISTINCT FROM v_user AND n.source = 'vehicles.' || x.field
                                      ORDER BY n.created_at DESC LIMIT 1);
    NEW.notes := OLD.notes;
    NEW.relationship_notes := OLD.relationship_notes;
    NEW.maintenance_notes := OLD.maintenance_notes;
  END IF;
  IF NEW.is_public THEN
    INSERT INTO vehicle_notes (vehicle_id, user_id, note, source, created_by)
    SELECT NEW.id, v_user, x.note, 'vehicles.' || x.field, 'trg_00_shop_note'
      FROM (VALUES ('notes', NEW.notes), ('relationship_notes', NEW.relationship_notes), ('maintenance_notes', NEW.maintenance_notes)) x(field, note)
     WHERE x.note IS NOT NULL AND visitor_note(x.field, x.note) IS NULL
       AND NOT EXISTS (SELECT 1 FROM vehicle_notes n WHERE n.vehicle_id = NEW.id AND n.note = x.note AND (v_user IS NULL OR n.user_id = v_user));
    NEW.notes := visitor_note('notes', NEW.notes);
    NEW.relationship_notes := visitor_note('relationship_notes', NEW.relationship_notes);
    NEW.maintenance_notes := visitor_note('maintenance_notes', NEW.maintenance_notes);
  END IF;
  RETURN NEW;
END $f$;
REVOKE ALL ON FUNCTION public.trg_shop_note() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.trg_shop_note() TO service_role;

DO $trigger$
BEGIN
  SET LOCAL lock_timeout = '2s';
  FOR i IN 1..15 LOOP
    BEGIN
      CREATE OR REPLACE TRIGGER trg_00_shop_note
        BEFORE INSERT OR UPDATE OF notes, relationship_notes, maintenance_notes, is_public ON public.vehicles FOR EACH ROW
        WHEN (auth.uid() IS NOT NULL OR (NEW.is_public AND concat(NEW.notes, NEW.relationship_notes, NEW.maintenance_notes) <> ''))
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

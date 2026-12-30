-- An AI reading of an advert's description or of an auction's comments (description_discoveries, comment_discoveries) can repeat a
-- phone number or an email from the text it read. Such a row joins contact_withheld_rows (20261230031500): it is read directly only
-- by a viewer tied to the car. The readings stay as landed; the test is the redactor every public reader uses, jsonb_redact_contact.
--
--   trg_reading_contact_withheld      on both tables: puts such a reading on the list in the transaction that lands it. It never
--                                     raises, so no writer starts to fail.
--   <table>_contact_withheld_read     RESTRICTIVE read policy: a listed row needs a tied viewer.
--   viewer_text.comment_reading(car)  one car's readings for whoever asks: as landed for a tied viewer, a listed row redacted for
--   viewer_text.description_reading   anyone else. viewer_text is a schema the API does not expose.
--   popup_vehicle_intel               reads both through them, so a visitor keeps the summary without the contact.
--   contact_withheld_scan_readings    the trigger's test for up to 500 rows that already stand, as counts. service_role only.
--
-- observation_discoveries was open to every signed-in person whatever the car; it now takes the car's own read rule, as the two
-- tables above have had all along.
-- This file changes no reading. Undo: supabase/rollbacks/20261230064500_contact_withheld_readings_down.sql.
-- Contract: supabase/sql/test_contact_withheld_readings.sql.
SET statement_timeout = '60s';
SET lock_timeout = '5s';

DO $guard$
BEGIN
  IF to_regprocedure('viewer_text.contact_withheld(text,uuid)') IS NULL THEN
    RAISE EXCEPTION 'contact_withheld (20261230031500) is not live; apply it first';
  END IF;
END $guard$;

CREATE OR REPLACE FUNCTION public.reading_holds_contact(p_reading jsonb) RETURNS boolean
LANGUAGE sql STABLE PARALLEL SAFE SET search_path TO '' AS $f$
  -- The redactor itself and no cheaper test before it, so a rule added to contact_redaction_rules counts here too. 5 to 7 ms a
  -- reading (600 of each table, 2026-12-30), and about 110 readings land a day.
  SELECT public.jsonb_redact_contact(p_reading) IS DISTINCT FROM p_reading
$f$;

CREATE OR REPLACE FUNCTION public.trg_reading_contact_withheld() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $f$
BEGIN
  IF public.reading_holds_contact(NEW.raw_extraction) THEN
    INSERT INTO public.contact_withheld_rows (relation, row_id) VALUES (TG_TABLE_NAME, NEW.id) ON CONFLICT DO NOTHING;
  END IF;
  RETURN NULL;
EXCEPTION WHEN OTHERS THEN
  RAISE WARNING 'contact_withheld_rows: % % was not tested (%)', TG_TABLE_NAME, NEW.id, SQLSTATE;
  RETURN NULL;
END $f$;

CREATE OR REPLACE FUNCTION public.contact_withheld_scan_readings(p_table text, p_ids uuid[]) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $f$
DECLARE v_held integer; v_added integer;
BEGIN
  IF p_table NOT IN ('description_discoveries', 'comment_discoveries') OR coalesce(cardinality(p_ids), 0) NOT BETWEEN 1 AND 500 THEN
    RAISE EXCEPTION 'contact_withheld_scan_readings: description_discoveries or comment_discoveries, and 1 to 500 rows a call';
  END IF;
  EXECUTE format($q$
    WITH held AS MATERIALIZED (
      SELECT d.id FROM public.%1$I d WHERE d.id = ANY ($1) AND public.reading_holds_contact(d.raw_extraction)
    ), added AS (
      INSERT INTO public.contact_withheld_rows (relation, row_id) SELECT %1$L, h.id FROM held h ON CONFLICT DO NOTHING RETURNING 1
    )
    SELECT (SELECT count(*) FROM held), (SELECT count(*) FROM added)$q$, p_table) INTO v_held, v_added USING p_ids;
  RETURN jsonb_build_object('asked', cardinality(p_ids), 'held', v_held, 'added', v_added);
END $f$;

CREATE OR REPLACE FUNCTION viewer_text.comment_reading(p_vehicle_id uuid) RETURNS SETOF public.comment_discoveries
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $f$
DECLARE
  r public.comment_discoveries;
  v_tied boolean := coalesce(public.vehicle_viewer_tied(p_vehicle_id), false);
BEGIN
  IF NOT v_tied AND NOT EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = p_vehicle_id AND v.is_public AND v.deleted_at IS NULL) THEN
    RETURN;
  END IF;
  FOR r IN SELECT d.* FROM public.comment_discoveries d WHERE d.vehicle_id = p_vehicle_id LOOP
    IF NOT v_tied AND viewer_text.contact_withheld('comment_discoveries', r.id) THEN
      r.raw_extraction := public.jsonb_redact_contact(r.raw_extraction);
    END IF;
    RETURN NEXT r;
  END LOOP;
END $f$;

CREATE OR REPLACE FUNCTION viewer_text.description_reading(p_vehicle_id uuid) RETURNS SETOF public.description_discoveries
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $f$
DECLARE
  r public.description_discoveries;
  v_tied boolean := coalesce(public.vehicle_viewer_tied(p_vehicle_id), false);
BEGIN
  IF NOT v_tied AND NOT EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = p_vehicle_id AND v.is_public AND v.deleted_at IS NULL) THEN
    RETURN;
  END IF;
  FOR r IN SELECT d.* FROM public.description_discoveries d WHERE d.vehicle_id = p_vehicle_id LOOP
    IF NOT v_tied AND viewer_text.contact_withheld('description_discoveries', r.id) THEN
      r.raw_extraction := public.jsonb_redact_contact(r.raw_extraction);
    END IF;
    RETURN NEXT r;
  END LOOP;
END $f$;

REVOKE ALL ON FUNCTION public.reading_holds_contact(jsonb), public.trg_reading_contact_withheld(),
  public.contact_withheld_scan_readings(text, uuid[]), viewer_text.comment_reading(uuid), viewer_text.description_reading(uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.reading_holds_contact(jsonb), public.trg_reading_contact_withheld(),
  public.contact_withheld_scan_readings(text, uuid[]) TO service_role;
GRANT EXECUTE ON FUNCTION viewer_text.comment_reading(uuid), viewer_text.description_reading(uuid) TO anon, authenticated, service_role;
COMMENT ON FUNCTION viewer_text.comment_reading(uuid) IS
  'One car''s comment_discoveries rows for whoever asks: as landed for a tied viewer; for anyone else only on a public car, with the contacts out of a row on contact_withheld_rows. Reader: popup_vehicle_intel.';
COMMENT ON FUNCTION viewer_text.description_reading(uuid) IS
  'One car''s description_discoveries rows for whoever asks: as landed for a tied viewer; for anyone else only on a public car, with the contacts out of a row on contact_withheld_rows. Reader: popup_vehicle_intel.';
COMMENT ON FUNCTION public.contact_withheld_scan_readings(text, uuid[]) IS
  'Puts the readings among up to 500 rows of one table that hold a contact on contact_withheld_rows. Counts only. service_role.';

-- The pop-up reads as its caller, so without this it would lose the whole summary of a listed row.
DO $popup$
DECLARE
  v_def text := pg_get_functiondef('public.popup_vehicle_intel(uuid)'::regprocedure);
  v_old text; r record;
BEGIN
  IF position('viewer_text.comment_reading(' IN v_def) > 0 THEN RETURN; END IF;
  FOR r IN SELECT * FROM (VALUES ('comment_discoveries', 'comment_reading'), ('description_discoveries', 'description_reading')) x(tab, fn) LOOP
    v_old := format(E'      FROM %s\n      WHERE vehicle_id = p_vehicle_id\n', r.tab);
    IF (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 THEN
      RAISE EXCEPTION 'popup_vehicle_intel: % is not read where this patch expects it; re-read the reader', r.tab;
    END IF;
    v_def := replace(v_def, v_old, format(E'      FROM viewer_text.%s(p_vehicle_id)\n', r.fn));
  END LOOP;
  EXECUTE v_def;
END $popup$;

DO $tables$
DECLARE t text;
BEGIN
  SET LOCAL lock_timeout = '2s';
  -- The register last: every public read of a listing waits while it is locked.
  FOREACH t IN ARRAY ARRAY['description_discoveries', 'comment_discoveries', 'observation_discoveries', 'contact_withheld_rows'] LOOP
    FOR i IN 1..15 LOOP
      BEGIN
        IF t = 'observation_discoveries' THEN
          DROP POLICY IF EXISTS allow_authenticated_read_observation_discoveries ON public.observation_discoveries;
          DROP POLICY IF EXISTS observation_discovery_select ON public.observation_discoveries;
          CREATE POLICY observation_discovery_select ON public.observation_discoveries FOR SELECT TO authenticated
            USING (EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = observation_discoveries.vehicle_id));
        ELSIF t = 'contact_withheld_rows' THEN
          ALTER TABLE public.contact_withheld_rows DROP CONSTRAINT IF EXISTS contact_withheld_rows_relation_check;
          ALTER TABLE public.contact_withheld_rows ADD CONSTRAINT contact_withheld_rows_relation_check
            CHECK (relation IN ('vehicle_observations', 'description_discoveries', 'comment_discoveries'));
        ELSE
          EXECUTE format('CREATE OR REPLACE TRIGGER trg_reading_contact_withheld AFTER INSERT OR UPDATE OF raw_extraction ON public.%I
            FOR EACH ROW EXECUTE FUNCTION public.trg_reading_contact_withheld()', t);
          EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', t || '_contact_withheld_read', t);
          EXECUTE format('CREATE POLICY %I ON public.%I AS RESTRICTIVE FOR SELECT TO anon, authenticated
            USING (CASE WHEN viewer_text.contact_withheld(%L, id) THEN coalesce(public.vehicle_viewer_tied(vehicle_id), false) ELSE true END)',
            t || '_contact_withheld_read', t, t);
        END IF;
        EXIT;
      EXCEPTION WHEN lock_not_available OR deadlock_detected THEN
        IF i = 15 THEN RAISE; END IF;
        PERFORM pg_sleep(1.5);
      END;
    END LOOP;
  END LOOP;
END $tables$;

RESET lock_timeout;
RESET statement_timeout;

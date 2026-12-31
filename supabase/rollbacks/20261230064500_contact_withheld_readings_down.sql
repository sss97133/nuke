-- Undo of 20261230064500_contact_withheld_readings.sql. The readings were never changed.
SET lock_timeout = '5s';
DO $popup$
DECLARE v_def text := pg_get_functiondef('public.popup_vehicle_intel(uuid)'::regprocedure);
BEGIN
  v_def := replace(v_def, E'      FROM viewer_text.comment_reading(p_vehicle_id)\n', E'      FROM comment_discoveries\n      WHERE vehicle_id = p_vehicle_id\n');
  v_def := replace(v_def, E'      FROM viewer_text.description_reading(p_vehicle_id)\n', E'      FROM description_discoveries\n      WHERE vehicle_id = p_vehicle_id\n');
  EXECUTE v_def;
END $popup$;
DROP POLICY IF EXISTS description_discoveries_contact_withheld_read ON public.description_discoveries;
DROP POLICY IF EXISTS comment_discoveries_contact_withheld_read ON public.comment_discoveries;
DROP TRIGGER IF EXISTS trg_reading_contact_withheld ON public.description_discoveries;
DROP TRIGGER IF EXISTS trg_reading_contact_withheld ON public.comment_discoveries;
DROP FUNCTION IF EXISTS viewer_text.comment_reading(uuid), viewer_text.description_reading(uuid), public.trg_reading_contact_withheld(),
  public.contact_withheld_scan_readings(text, uuid[]), public.reading_holds_contact(jsonb);
DELETE FROM public.contact_withheld_rows WHERE relation <> 'vehicle_observations';
ALTER TABLE public.contact_withheld_rows DROP CONSTRAINT IF EXISTS contact_withheld_rows_relation_check;
ALTER TABLE public.contact_withheld_rows ADD CONSTRAINT contact_withheld_rows_relation_check CHECK (relation = 'vehicle_observations');
-- observation_discoveries keeps the car's own read rule: being open to every signed-in person was the defect.
RESET lock_timeout;

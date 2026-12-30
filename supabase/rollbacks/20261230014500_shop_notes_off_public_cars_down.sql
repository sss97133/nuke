-- Reverse 20261230014500_shop_notes_off_public_cars: the trigger and the rule go, and correct_vehicle_text_field no longer takes the
-- two other note columns. The notes it moved stay in vehicle_notes (created_by = 'trg_00_shop_note', source names the column).
SET lock_timeout = '5s';
SET statement_timeout = '60s';
DROP TRIGGER IF EXISTS trg_00_shop_note ON public.vehicles;
DO $patch$
DECLARE
  v_def text := pg_get_functiondef('public.correct_vehicle_text_field(uuid,text,text,text,jsonb,text)'::regprocedure);
  v_new text := regexp_replace(v_def, '\n     AND NOT \(p_field IN \(''relationship_notes''[^\n]*visitor_note\(p_field, p_expected\)\) THEN', ' THEN');
BEGIN
  IF position('visitor_note' IN v_new) > 0 THEN RAISE EXCEPTION 'correct_vehicle_text_field: the clause is not where this file expects it'; END IF;
  EXECUTE v_new;
END $patch$;
DROP FUNCTION IF EXISTS public.trg_shop_note();
DROP FUNCTION IF EXISTS public.visitor_note(text, text);
RESET lock_timeout;
RESET statement_timeout;

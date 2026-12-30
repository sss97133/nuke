-- Reverse 20261230013500_vehicle_label_contact: the trigger, the rule and the repair go, and correct_vehicle_text_field takes
-- its earlier field list again. The cleaned labels stay clean; the words as landed are in superseded_rows
-- (source ->> 'ref' = 'public.vehicle_label_rule(text,text)').
SET lock_timeout = '5s';
SET statement_timeout = '60s';
DROP TRIGGER IF EXISTS trg_00_label_contact ON public.vehicles;
DO $patch$
DECLARE
  v_def text := pg_get_functiondef('public.correct_vehicle_text_field(uuid,text,text,text,jsonb,text)'::regprocedure);
  v_new text := regexp_replace(v_def, '\n     AND NOT \(p_field IN \([^)]*\)\n[^\n]*vehicle_label_rule\(p_field, p_expected\)\) THEN', ' THEN');
BEGIN
  IF position('vehicle_label_rule' IN v_new) > 0 THEN RAISE EXCEPTION 'correct_vehicle_text_field: the clause is not where this file expects it'; END IF;
  EXECUTE v_new;
END $patch$;
DROP FUNCTION IF EXISTS public.vehicle_label_contact_repair(uuid[]);
DROP FUNCTION IF EXISTS public.trg_vehicle_label_contact();
DROP FUNCTION IF EXISTS public.vehicle_labels_of(public.vehicles);
DROP FUNCTION IF EXISTS public.vehicle_label_rule(text, text);
DROP FUNCTION IF EXISTS public.label_without_contact(text);
DROP FUNCTION IF EXISTS public.label_contact_at(text);
RESET lock_timeout;
RESET statement_timeout;

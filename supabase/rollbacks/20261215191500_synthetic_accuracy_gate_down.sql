-- Rollback of 20261215191500_synthetic_accuracy_gate: the ledger goes back to a writer-set justified, the gate to the newest-justified-row read,
-- and the API role gets its table privileges back. The back-filled metrics.at_threshold / baseline.at_threshold keys stay (inert).
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '20s';
DROP TRIGGER IF EXISTS synthetic_spec_accuracy_guard_ins ON public.synthetic_spec_accuracy;
DROP TRIGGER IF EXISTS synthetic_spec_accuracy_guard_mod ON public.synthetic_spec_accuracy;
ALTER TABLE public.synthetic_spec_accuracy ALTER COLUMN justified SET DEFAULT false;
ALTER TABLE public.synthetic_spec_accuracy ALTER COLUMN label_provenance SET DEFAULT 'listing_text_stated';
ALTER TABLE public.synthetic_spec_accuracy DROP CONSTRAINT IF EXISTS synthetic_spec_accuracy_label_provenance_check;
GRANT INSERT, UPDATE, DELETE, TRUNCATE ON public.synthetic_spec_accuracy TO service_role;
CREATE OR REPLACE FUNCTION public.vehicle_synthetic_specs_gate() RETURNS trigger LANGUAGE plpgsql SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE v_thr real;
BEGIN
  SELECT a.conf_threshold INTO v_thr
    FROM public.synthetic_spec_accuracy a
   WHERE a.model_version = NEW.model_version AND a.spec = NEW.spec AND a.justified AND a.conf_threshold IS NOT NULL
   ORDER BY a.measured_at DESC LIMIT 1;
  IF v_thr IS NULL THEN
    RAISE EXCEPTION 'no justified accuracy row for % / %: a synthetic value needs a measured holdout first', NEW.model_version, NEW.spec;
  END IF;
  IF NEW.confidence < v_thr THEN
    RAISE EXCEPTION 'confidence % is below the ledger threshold % for %', NEW.confidence, v_thr, NEW.model_version;
  END IF;
  RETURN NEW;
END $fn$;
DROP FUNCTION IF EXISTS public.record_synthetic_accuracy(text, text, integer, jsonb, jsonb, real, text, text, integer, text);
DROP FUNCTION IF EXISTS public.synthetic_spec_accuracy_guard();
DROP FUNCTION IF EXISTS public.synthetic_accuracy_gate(text, real, jsonb, jsonb, integer);
DROP TABLE IF EXISTS public.synthetic_spec_gate_rules;
COMMIT;

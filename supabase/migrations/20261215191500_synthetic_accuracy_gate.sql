-- The accuracy ledger decides whether a synthetic value may be written, so no writer may decide it for itself.
--
-- Before (2026-12-15): synthetic_spec_accuracy.justified was a boolean any writer set, and vehicle_synthetic_specs_gate read the
-- newest JUSTIFIED row, so a later failed measurement never revoked an earlier pass. Six rows were inserted by hand.
-- After: justified is computed by a trigger from metrics, baseline, conf_threshold and gate_rule; a write to it is refused;
-- rows enter only through record_synthetic_accuracy(), which requires label_provenance; the gate reads the LATEST row per
-- (model_version, spec); and service_role/anon/authenticated lose INSERT/UPDATE/DELETE/TRUNCATE on the ledger.
--
-- The gate (synthetic_spec_gate_rules 'v1', the rule text the six existing rows already carry):
--   accuracy at the threshold >= 0.90, on >= 30 vehicles, and >= 0.05 above the baseline on the SAME vehicles.
--   30 is the usual floor for a normal approximation of a proportion and is the number the rule text already stated; it is a
--   floor, not a target (the v2 VIN row has 85). At n=30 and 0.90 the 95% Wilson lower bound is about 0.74, so the 5-point margin
--   over the baseline on the same vehicles is the guard that does the work. A stricter rule is a new row in the rules table,
--   never an edit of v1.
-- Inputs the gate reads (metrics and baseline stay free-form otherwise):
--   metrics.at_threshold  = {"thr": <conf_threshold>, "n": <vehicles at or above it>, "acc": <top-1 there>}
--   baseline.at_threshold = {"thr": <conf_threshold>, "n": <same vehicles>, "acc": <baseline top-1 on them>}
--   Missing, mismatched thr/n, conf_threshold NULL, or an unknown gate_rule text => justified = false.
-- The v2 VIN-decode row gets its at_threshold from its own vin_prior_threshold_table['0.70'] (n 85, acc 0.941, prior_same 0.718);
-- the migration aborts if any existing row's justified value would change.
-- Rollback: supabase/rollbacks/20261215191500_synthetic_accuracy_gate_down.sql
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '20s';

CREATE TABLE IF NOT EXISTS public.synthetic_spec_gate_rules (
  rule_key     text PRIMARY KEY,
  description  text NOT NULL UNIQUE,
  min_accuracy numeric NOT NULL CHECK (min_accuracy > 0 AND min_accuracy <= 1),
  min_vehicles integer NOT NULL CHECK (min_vehicles >= 1),
  min_margin   numeric NOT NULL CHECK (min_margin >= 0 AND min_margin < 1),
  basis        text NOT NULL CHECK (length(btrim(basis)) > 0),
  created_at   timestamptz NOT NULL DEFAULT now(),
  retired_at   timestamptz
);
ALTER TABLE public.synthetic_spec_gate_rules ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.synthetic_spec_gate_rules IS 'Layer: Dimension. The rules that turn a measured holdout into justified true/false. A row is never edited; a stricter rule is a new row. synthetic_spec_accuracy.gate_rule holds the description of the rule applied.';
INSERT INTO public.synthetic_spec_gate_rules (rule_key, description, min_accuracy, min_vehicles, min_margin, basis)
VALUES ('v1', $g$justified iff some confidence threshold gives >=30 holdout vehicles, top-1 >=0.90, and >=+0.05 over the strong make+model+year prior on the same vehicles$g$, 0.90, 30, 0.05,
  'Owner 2026-12-09: synthetic is preferred when consistently accurate. 0.90 at the threshold, at least 30 vehicles (normal-approximation floor; the 5-point margin over the baseline on the same vehicles is the real guard), and the baseline is the make+model+year prior with no image, so a model that only learned the label cannot pass.')
ON CONFLICT (rule_key) DO NOTHING;

-- 1. The gate as a function of the row's own columns.
CREATE OR REPLACE FUNCTION public.synthetic_accuracy_gate(p_gate_rule text, p_conf_threshold real, p_metrics jsonb, p_baseline jsonb, p_n_vehicles integer)
RETURNS boolean LANGUAGE plpgsql STABLE SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE r public.synthetic_spec_gate_rules; a jsonb; b jsonb; k text; thr numeric; an numeric; aa numeric; bn numeric; ba numeric;
BEGIN
  SELECT * INTO r FROM public.synthetic_spec_gate_rules WHERE description = p_gate_rule AND retired_at IS NULL;
  IF NOT FOUND OR p_conf_threshold IS NULL THEN RETURN false; END IF;
  a := p_metrics -> 'at_threshold'; b := p_baseline -> 'at_threshold';
  IF jsonb_typeof(a) IS DISTINCT FROM 'object' OR jsonb_typeof(b) IS DISTINCT FROM 'object' THEN RETURN false; END IF;
  FOREACH k IN ARRAY ARRAY['thr','n','acc'] LOOP
    IF jsonb_typeof(a -> k) IS DISTINCT FROM 'number' OR jsonb_typeof(b -> k) IS DISTINCT FROM 'number' THEN RETURN false; END IF;
  END LOOP;
  thr := round(p_conf_threshold::numeric, 4);
  an := (a ->> 'n')::numeric; aa := (a ->> 'acc')::numeric; bn := (b ->> 'n')::numeric; ba := (b ->> 'acc')::numeric;
  RETURN round((a ->> 'thr')::numeric, 4) = thr AND round((b ->> 'thr')::numeric, 4) = thr
     AND an = floor(an) AND an = bn AND an >= r.min_vehicles AND an <= p_n_vehicles
     AND aa BETWEEN 0 AND 1 AND ba BETWEEN 0 AND 1
     AND aa >= r.min_accuracy AND aa - ba >= r.min_margin;
END $fn$;
COMMENT ON FUNCTION public.synthetic_accuracy_gate(text, real, jsonb, jsonb, integer) IS 'The v1 gate: accuracy at the threshold >= min_accuracy on >= min_vehicles vehicles and >= min_margin above the baseline on the same vehicles (metrics.at_threshold vs baseline.at_threshold). Returns false when anything is missing.';

-- 2. Back-fill at_threshold for the v2 VIN-decode row from its own threshold table, then prove no existing row changes.
DO $bf$
BEGIN
  PERFORM set_config('nuke.synthetic_ledger_maintenance', 'on', true);
  UPDATE public.synthetic_spec_accuracy a
     SET metrics  = a.metrics  || jsonb_build_object('at_threshold', jsonb_build_object('thr', a.conf_threshold, 'n', t.v -> 'n', 'acc', t.v -> 'acc')),
         baseline = a.baseline || jsonb_build_object('at_threshold', jsonb_build_object('thr', a.conf_threshold, 'n', t.v -> 'n', 'acc', t.v -> 'prior_same'))
    FROM (SELECT x.id, x.metrics -> 'vin_prior_threshold_table' -> to_char(x.conf_threshold, 'FM0.00') AS v FROM public.synthetic_spec_accuracy x
           WHERE x.conf_threshold IS NOT NULL) t
   WHERE a.id = t.id AND t.v IS NOT NULL AND NOT (a.metrics ? 'at_threshold');
  IF EXISTS (SELECT 1 FROM public.synthetic_spec_accuracy a
              WHERE a.justified IS DISTINCT FROM public.synthetic_accuracy_gate(a.gate_rule, a.conf_threshold, a.metrics, a.baseline, a.n_vehicles)) THEN
    RAISE EXCEPTION 'synthetic_accuracy_gate disagrees with an existing justified value; the migration must not change any (ids: %)',
      (SELECT string_agg(a.id::text, ',') FROM public.synthetic_spec_accuracy a
        WHERE a.justified IS DISTINCT FROM public.synthetic_accuracy_gate(a.gate_rule, a.conf_threshold, a.metrics, a.baseline, a.n_vehicles));
  END IF;
END $bf$;

-- 3. justified and label_provenance have no writer-side default; a blank label is refused.
ALTER TABLE public.synthetic_spec_accuracy ALTER COLUMN justified DROP DEFAULT;
ALTER TABLE public.synthetic_spec_accuracy ALTER COLUMN label_provenance DROP DEFAULT;
DO $c$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public.synthetic_spec_accuracy'::regclass AND conname = 'synthetic_spec_accuracy_label_provenance_check') THEN
    ALTER TABLE public.synthetic_spec_accuracy ADD CONSTRAINT synthetic_spec_accuracy_label_provenance_check CHECK (length(btrim(label_provenance)) > 0);
  END IF;
END $c$;
COMMENT ON COLUMN public.synthetic_spec_accuracy.justified IS 'Computed by synthetic_accuracy_gate() from metrics, baseline, conf_threshold and gate_rule when the row is inserted; a writer cannot set it. Only the latest row per (model_version, spec) opens vehicle_synthetic_specs.';
COMMENT ON COLUMN public.synthetic_spec_accuracy.label_provenance IS 'What the holdout truth is (required, no default): listing_text_stated = the listing text itself states the value.';

-- 4. The ledger writer: computes justified, stamps measured_at, refuses direct inserts and any later change.
CREATE OR REPLACE FUNCTION public.synthetic_spec_accuracy_guard() RETURNS trigger LANGUAGE plpgsql SET search_path TO 'public', 'pg_temp'
AS $fn$
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF coalesce(current_setting('nuke.synthetic_accuracy_writer', true), '') <> 'record_synthetic_accuracy' THEN
      RAISE EXCEPTION 'synthetic_spec_accuracy takes rows only through record_synthetic_accuracy()' USING ERRCODE = 'insufficient_privilege';
    END IF;
    IF NEW.justified IS NOT NULL THEN
      RAISE EXCEPTION 'justified is computed by the gate rule and cannot be written' USING ERRCODE = 'check_violation';
    END IF;
    NEW.justified := public.synthetic_accuracy_gate(NEW.gate_rule, NEW.conf_threshold, NEW.metrics, NEW.baseline, NEW.n_vehicles);
    NEW.measured_at := clock_timestamp();
    RETURN NEW;
  END IF;
  IF coalesce(current_setting('nuke.synthetic_ledger_maintenance', true), '') = 'on' THEN
    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
    RETURN NEW;
  END IF;
  RAISE EXCEPTION 'synthetic_spec_accuracy is append-only: a later measurement supersedes a row, nothing edits or deletes it' USING ERRCODE = 'insufficient_privilege';
END $fn$;
DROP TRIGGER IF EXISTS synthetic_spec_accuracy_guard_ins ON public.synthetic_spec_accuracy;
CREATE TRIGGER synthetic_spec_accuracy_guard_ins BEFORE INSERT ON public.synthetic_spec_accuracy FOR EACH ROW EXECUTE FUNCTION public.synthetic_spec_accuracy_guard();
DROP TRIGGER IF EXISTS synthetic_spec_accuracy_guard_mod ON public.synthetic_spec_accuracy;
CREATE TRIGGER synthetic_spec_accuracy_guard_mod BEFORE UPDATE OR DELETE ON public.synthetic_spec_accuracy FOR EACH ROW EXECUTE FUNCTION public.synthetic_spec_accuracy_guard();

CREATE OR REPLACE FUNCTION public.record_synthetic_accuracy(
  p_model_version text, p_spec text, p_n_vehicles integer, p_metrics jsonb, p_baseline jsonb,
  p_conf_threshold real, p_label_provenance text, p_gate_rule_key text DEFAULT 'v1', p_n_images integer DEFAULT NULL, p_notes text DEFAULT NULL)
RETURNS public.synthetic_spec_accuracy LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE r public.synthetic_spec_gate_rules; row_out public.synthetic_spec_accuracy;
BEGIN
  IF p_label_provenance IS NULL OR length(btrim(p_label_provenance)) = 0 THEN
    RAISE EXCEPTION 'label_provenance is required: say what the holdout truth is (e.g. listing_text_stated)' USING ERRCODE = 'not_null_violation';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.synthetic_spec_models m WHERE m.model_version = p_model_version AND m.spec = p_spec) THEN
    RAISE EXCEPTION 'no synthetic_spec_models row for % / %', p_model_version, p_spec USING ERRCODE = 'foreign_key_violation';
  END IF;
  SELECT * INTO r FROM public.synthetic_spec_gate_rules WHERE rule_key = p_gate_rule_key AND retired_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'unknown or retired gate rule %', p_gate_rule_key USING ERRCODE = 'foreign_key_violation'; END IF;
  PERFORM set_config('nuke.synthetic_accuracy_writer', 'record_synthetic_accuracy', true);
  INSERT INTO public.synthetic_spec_accuracy (model_version, spec, split, n_vehicles, n_images, metrics, baseline, conf_threshold, gate_rule, label_provenance, notes)
  VALUES (p_model_version, p_spec, 'holdout', p_n_vehicles, p_n_images, p_metrics, p_baseline, p_conf_threshold, r.description, p_label_provenance, p_notes)
  RETURNING * INTO row_out;
  PERFORM set_config('nuke.synthetic_accuracy_writer', '', true);
  RETURN row_out;
END $fn$;
COMMENT ON FUNCTION public.record_synthetic_accuracy(text, text, integer, jsonb, jsonb, real, text, text, integer, text) IS 'The only way a holdout measurement enters the accuracy ledger. Needs label_provenance and a model row for the spec; justified comes back computed (metrics.at_threshold vs baseline.at_threshold under the named gate rule).';

-- 5. The write gate reads the LATEST row per (model_version, spec): a later failure revokes an earlier pass.
CREATE OR REPLACE FUNCTION public.vehicle_synthetic_specs_gate() RETURNS trigger LANGUAGE plpgsql SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE v_thr real; v_just boolean; v_id bigint;
BEGIN
  SELECT a.id, a.justified, a.conf_threshold INTO v_id, v_just, v_thr
    FROM public.synthetic_spec_accuracy a
   WHERE a.model_version = NEW.model_version AND a.spec = NEW.spec
   ORDER BY a.measured_at DESC, a.id DESC LIMIT 1;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'no justified accuracy row for % / %: a synthetic value needs a measured holdout first', NEW.model_version, NEW.spec;
  END IF;
  IF v_just IS NOT TRUE OR v_thr IS NULL THEN
    RAISE EXCEPTION 'the latest accuracy row (id %) for % / % is not justified: a later failed measurement revokes an earlier pass', v_id, NEW.model_version, NEW.spec;
  END IF;
  IF NEW.confidence < v_thr THEN
    RAISE EXCEPTION 'confidence % is below the ledger threshold % for %', NEW.confidence, v_thr, NEW.model_version;
  END IF;
  RETURN NEW;
END $fn$;

-- 6. Privileges: no API role writes the ledger; the function is for service_role and the owner.
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON public.synthetic_spec_accuracy FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.record_synthetic_accuracy(text, text, integer, jsonb, jsonb, real, text, text, integer, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_synthetic_accuracy(text, text, integer, jsonb, jsonb, real, text, text, integer, text) TO service_role;
REVOKE ALL ON FUNCTION public.synthetic_spec_accuracy_guard() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public.synthetic_spec_gate_rules FROM PUBLIC, anon, authenticated;

COMMIT;

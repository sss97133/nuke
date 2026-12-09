-- Synthetic specs v1: a typed home for values Nuke INFERS from photos (provenance class 'synthetic'), the accuracy ledger that
-- decides when an inferred value may be written, and a cited reference table mapping engine class + make + years to a stated rating.
--
-- WHY. Owner (2026-12-09): "synthetic horsepower" is a value Nuke infers by reading listings and photos the way an expert does,
-- preferred when it is consistently accurate; its credibility is its measured accuracy against listings that state the value.
-- Serves the brief: a card figure may one day print an inferred value only if the ledger shows the model beats its baseline.
-- Today vehicles.horsepower mixes stated, parsed and decoded values with no provenance; an inferred number must never land there.
--
-- WHAT (new objects only; no existing table, function or cron is changed; nothing reads these yet - no card, no zone).
-- 1. synthetic_spec_models        one row per trained model version (embedder, classifier, label source, train size).
-- 2. synthetic_spec_accuracy      the ledger: one row per backtest of a model version on a holdout of vehicles whose listing text
--                                 states the value; carries the metrics, the confidence threshold and whether it is justified.
-- 3. engine_spec_reference        factory/stated rating per make + engine class + model-year span, each row citing the listings
--                                 (vehicle ids) whose own text states the rating. No value is typed in; no row without a citation.
-- 4. vehicle_synthetic_specs      the inferred value per vehicle and spec, always provenance_class 'synthetic', with the model
--                                 version, confidence, evidence image ids and the reference rows used.
-- 5. a trigger on (4) that refuses a write unless the model version has a justified ledger row whose threshold the confidence meets.
-- Rollback: supabase/rollbacks/20261209165500_synthetic_specs_v1_down.sql (drops only these objects).
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

CREATE TABLE public.synthetic_spec_models (
  model_version text PRIMARY KEY,
  spec          text NOT NULL CHECK (spec IN ('engine_identity', 'horsepower')),
  embedder      text NOT NULL,
  classifier    text NOT NULL,
  label_source  text NOT NULL,
  n_train       integer NOT NULL CHECK (n_train > 0),
  n_classes     integer,
  params        jsonb NOT NULL DEFAULT '{}'::jsonb,
  code_ref      text,
  trained_at    timestamptz NOT NULL DEFAULT now(),
  notes         text
);
COMMENT ON TABLE public.synthetic_spec_models IS
  'Layer: Prediction. One row per trained model that infers a spec from photos. Grain: model_version. Clock: trained_at. Owner 2026-12-09 (synthetic horsepower).';
COMMENT ON COLUMN public.synthetic_spec_models.model_version IS 'Unique model id, e.g. synth-engine-vitb32-laion2b-lr-20261209. Never reused: a retrain gets a new version.';
COMMENT ON COLUMN public.synthetic_spec_models.spec IS 'What the model infers: engine_identity (class text such as 5.7L V8) or horsepower (number via engine_spec_reference).';
COMMENT ON COLUMN public.synthetic_spec_models.embedder IS 'Image embedding model and weights, run locally on CPU (no paid API).';
COMMENT ON COLUMN public.synthetic_spec_models.classifier IS 'Classifier fitted on the embeddings and its settings.';
COMMENT ON COLUMN public.synthetic_spec_models.label_source IS 'Where the training labels came from, e.g. card_listing_specs(vehicles.description): the listing text states the value.';
COMMENT ON COLUMN public.synthetic_spec_models.n_train IS 'Training images (or vehicles for the horsepower model).';
COMMENT ON COLUMN public.synthetic_spec_models.n_classes IS 'Distinct classes the model can output.';
COMMENT ON COLUMN public.synthetic_spec_models.params IS 'Hyperparameters, split rule and seed.';
COMMENT ON COLUMN public.synthetic_spec_models.code_ref IS 'Commit or path of the training script.';
COMMENT ON COLUMN public.synthetic_spec_models.trained_at IS 'When the fit finished (system clock).';

CREATE TABLE public.synthetic_spec_accuracy (
  id            bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  model_version text NOT NULL REFERENCES public.synthetic_spec_models (model_version),
  spec          text NOT NULL CHECK (spec IN ('engine_identity', 'horsepower')),
  split         text NOT NULL CHECK (split IN ('holdout')),
  n_vehicles    integer NOT NULL CHECK (n_vehicles > 0),
  n_images      integer,
  metrics       jsonb NOT NULL,
  baseline      jsonb NOT NULL,
  conf_threshold real,
  justified     boolean NOT NULL DEFAULT false,
  gate_rule     text NOT NULL,
  label_provenance text NOT NULL DEFAULT 'listing_text_stated',
  measured_at   timestamptz NOT NULL DEFAULT now(),
  notes         text
);
CREATE INDEX synthetic_spec_accuracy_model_idx ON public.synthetic_spec_accuracy (model_version, spec, measured_at DESC);
COMMENT ON TABLE public.synthetic_spec_accuracy IS
  'Layer: Outcome. The accuracy ledger for inferred specs: model version vs holdout vehicles whose listing text states the value. Append-only by convention. Grain: one backtest. Clock: measured_at.';
COMMENT ON COLUMN public.synthetic_spec_accuracy.metrics IS 'Measured on the holdout: top1, top3, n per class, hp error (MAE, median abs % error, share within 10%), coverage at the threshold.';
COMMENT ON COLUMN public.synthetic_spec_accuracy.baseline IS 'Same metrics for the make/model/year-only prior (no image). An image model that does not beat it has learned the label, not the photo.';
COMMENT ON COLUMN public.synthetic_spec_accuracy.conf_threshold IS 'Lowest confidence at which the holdout shows the accuracy the gate_rule demands; predictions below it are never written.';
COMMENT ON COLUMN public.synthetic_spec_accuracy.justified IS 'True when the holdout shows the model beats its baseline and the rule in gate_rule at conf_threshold. Only a justified row opens vehicle_synthetic_specs.';
COMMENT ON COLUMN public.synthetic_spec_accuracy.gate_rule IS 'The rule applied, in words, so the number can be re-read later.';
COMMENT ON COLUMN public.synthetic_spec_accuracy.label_provenance IS 'What the holdout truth is: listing_text_stated = the listing text itself states the value (card_listing_horsepower / card_listing_specs).';

CREATE TABLE public.engine_spec_reference (
  id            bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  make          text NOT NULL,
  engine_class  text NOT NULL,
  year_from     integer NOT NULL,
  year_to       integer NOT NULL CHECK (year_to >= year_from),
  hp_median     numeric NOT NULL CHECK (hp_median BETWEEN 30 AND 1500),
  hp_min        numeric NOT NULL,
  hp_max        numeric NOT NULL,
  n_vehicles    integer NOT NULL CHECK (n_vehicles >= 1),
  source_kind   text NOT NULL CHECK (source_kind IN ('listing_stated', 'oem_published')),
  source_vehicle_ids uuid[] NOT NULL CHECK (cardinality(source_vehicle_ids) >= 1),
  source_ref    text NOT NULL,
  built_by_run  text NOT NULL,
  built_at      timestamptz NOT NULL DEFAULT now(),
  UNIQUE (make, engine_class, year_from, year_to, source_kind, built_by_run)
);
COMMENT ON TABLE public.engine_spec_reference IS
  'Layer: Baseline. Stated horsepower per make + engine class + model-year span, built only from listings whose own text states the rating (card_listing_horsepower) or from a published OEM row; every row cites its vehicles. No guessed values.';
COMMENT ON COLUMN public.engine_spec_reference.make IS 'Make as stored on vehicles.make (lower-cased).';
COMMENT ON COLUMN public.engine_spec_reference.engine_class IS 'Displacement in litres (1 dp) + configuration, e.g. 5.7L V8 (350ci and 5.7L both map here). Same normaliser as the model labels.';
COMMENT ON COLUMN public.engine_spec_reference.year_from IS 'First model year of the span the cited vehicles cover.';
COMMENT ON COLUMN public.engine_spec_reference.year_to IS 'Last model year of the span.';
COMMENT ON COLUMN public.engine_spec_reference.hp_median IS 'Median stated horsepower of the cited vehicles. Unit: hp as stated (gross or net as the listing says).';
COMMENT ON COLUMN public.engine_spec_reference.n_vehicles IS 'Cited vehicles; a row with 1 is a single-listing reference and carries lower trust.';
COMMENT ON COLUMN public.engine_spec_reference.source_kind IS 'listing_stated = listing text states it; oem_published = a published OEM row (oem_vehicle_specs / vintage_rpo_codes).';
COMMENT ON COLUMN public.engine_spec_reference.source_vehicle_ids IS 'The vehicles whose listing text states the rating. The citation.';
COMMENT ON COLUMN public.engine_spec_reference.source_ref IS 'How the row was derived (function and run).';
COMMENT ON COLUMN public.engine_spec_reference.built_by_run IS 'Build run id; a rebuild writes a new run and the reader takes the latest.';

CREATE TABLE public.vehicle_synthetic_specs (
  id            bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  vehicle_id    uuid NOT NULL REFERENCES public.vehicles (id) ON DELETE CASCADE,
  spec          text NOT NULL CHECK (spec IN ('engine_identity', 'horsepower')),
  value_text    text,
  value_num     numeric,
  provenance_class text NOT NULL DEFAULT 'synthetic' CHECK (provenance_class = 'synthetic'),
  model_version text NOT NULL REFERENCES public.synthetic_spec_models (model_version),
  confidence    real NOT NULL CHECK (confidence > 0 AND confidence <= 1),
  evidence_image_ids uuid[] NOT NULL CHECK (cardinality(evidence_image_ids) >= 1),
  reference_ids bigint[],
  created_at    timestamptz NOT NULL DEFAULT now(),
  superseded_at timestamptz,
  CHECK (value_text IS NOT NULL OR value_num IS NOT NULL)
);
CREATE UNIQUE INDEX vehicle_synthetic_specs_current ON public.vehicle_synthetic_specs (vehicle_id, spec) WHERE superseded_at IS NULL;
CREATE INDEX vehicle_synthetic_specs_model_idx ON public.vehicle_synthetic_specs (model_version);
COMMENT ON TABLE public.vehicle_synthetic_specs IS
  'Layer: Feature. Values Nuke infers from photos, kept apart from stated values (vehicles.horsepower and friends). Always provenance_class synthetic. Grain: vehicle x spec (current row has superseded_at NULL). Clock: created_at. A write needs a justified accuracy-ledger row.';
COMMENT ON COLUMN public.vehicle_synthetic_specs.spec IS 'engine_identity (value_text = engine class) or horsepower (value_num = hp via engine_spec_reference).';
COMMENT ON COLUMN public.vehicle_synthetic_specs.value_text IS 'Inferred engine class, e.g. 5.7L V8.';
COMMENT ON COLUMN public.vehicle_synthetic_specs.value_num IS 'Inferred horsepower. Unit: hp.';
COMMENT ON COLUMN public.vehicle_synthetic_specs.provenance_class IS 'Always synthetic: inferred by a model from images, never stated by a source.';
COMMENT ON COLUMN public.vehicle_synthetic_specs.model_version IS 'The model that produced it; its accuracy is in synthetic_spec_accuracy.';
COMMENT ON COLUMN public.vehicle_synthetic_specs.confidence IS 'Classifier probability of the value in value_text, 0..1; at or above the ledger threshold.';
COMMENT ON COLUMN public.vehicle_synthetic_specs.evidence_image_ids IS 'vehicle_images.id of the photos that carried the inference (engine-bay shots).';
COMMENT ON COLUMN public.vehicle_synthetic_specs.reference_ids IS 'engine_spec_reference.id rows used to turn an engine class into horsepower.';
COMMENT ON COLUMN public.vehicle_synthetic_specs.superseded_at IS 'Set when a newer prediction replaces this one; rows are never edited.';

-- the gate: a synthetic value is written only where the ledger justifies it
CREATE OR REPLACE FUNCTION public.vehicle_synthetic_specs_gate()
RETURNS trigger LANGUAGE plpgsql SET search_path TO 'public', 'pg_temp' AS $fn$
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
REVOKE ALL ON FUNCTION public.vehicle_synthetic_specs_gate() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER vehicle_synthetic_specs_gate BEFORE INSERT ON public.vehicle_synthetic_specs
  FOR EACH ROW EXECUTE FUNCTION public.vehicle_synthetic_specs_gate();

-- service role only: nothing reads these yet, and a card must not reach for them before the owner sees the accuracy number
ALTER TABLE public.synthetic_spec_models   ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.synthetic_spec_accuracy ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.engine_spec_reference   ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vehicle_synthetic_specs ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.synthetic_spec_models, public.synthetic_spec_accuracy, public.engine_spec_reference, public.vehicle_synthetic_specs FROM PUBLIC, anon, authenticated;
COMMIT;

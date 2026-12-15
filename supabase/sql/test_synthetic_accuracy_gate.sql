-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
-- Run: scripts/ci/run-db-contracts.sh test_synthetic_accuracy_gate.sql
-- Contract for 20261215191500_synthetic_accuracy_gate.sql.
-- The accuracy ledger decides whether a synthetic value may be written, so a writer cannot decide it: justified is computed
-- from metrics / baseline / conf_threshold / gate_rule, rows enter only through record_synthetic_accuracy(), API roles lose
-- write access, and the gate on vehicle_synthetic_specs reads the LATEST row per (model, spec) so a later failure revokes a pass.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 dm_refinement_* database';
  END IF;
END $$;
DO $$ DECLARE r text; BEGIN
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated', 'service_role'] LOOP
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I NOLOGIN', r); END IF;
  END LOOP;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
END $$;
CREATE FUNCTION pg_temp.fails(p_sql text, p_state text) RETURNS boolean LANGUAGE plpgsql AS $$ BEGIN
  EXECUTE p_sql; RETURN false;
EXCEPTION WHEN OTHERS THEN RETURN SQLSTATE = p_state; END $$;
GRANT EXECUTE ON FUNCTION pg_temp.ok(text, boolean), pg_temp.fails(text, text) TO PUBLIC;

-- The world before the migration: the v1 ledger, with the rows production had (hand-inserted, justified written by the writer).
CREATE TABLE public.vehicles (id uuid PRIMARY KEY DEFAULT gen_random_uuid());
\ir ../migrations/20261209165500_synthetic_specs_v1.sql
GRANT ALL ON public.synthetic_spec_accuracy, public.vehicle_synthetic_specs TO anon, authenticated, service_role;  -- Supabase's default grants
INSERT INTO public.synthetic_spec_models (model_version, spec, embedder, classifier, label_source, n_train) VALUES
  ('m-vin', 'engine_identity', 'none', 'fusion', 'listing text', 100), ('m-ocr', 'engine_identity', 'ocr', 'fusion', 'listing text', 100),
  ('m-hp', 'horsepower', 'none', 'table', 'listing text', 100);
INSERT INTO public.synthetic_spec_accuracy (model_version, spec, split, n_vehicles, metrics, baseline, conf_threshold, justified, gate_rule) VALUES
  ('m-vin', 'engine_identity', 'holdout', 206,
   '{"top1_all":{"prior":0.544},"vin_prior_threshold_table":{"0.60":{"n":103,"acc":0.893,"prior_same":0.689},"0.70":{"n":85,"acc":0.941,"prior_same":0.718}}}',
   '{"strong_prior_make_model_year":{"top1":0.544}}', 0.7, true,
   'justified iff some confidence threshold gives >=30 holdout vehicles, top-1 >=0.90, and >=+0.05 over the strong make+model+year prior on the same vehicles'),
  ('m-ocr', 'engine_identity', 'holdout', 214,
   '{"ocr_plus_prior_top1":0.57,"threshold_table":{"0.5":{"n":67,"acc":0.806,"prior_same":0.746}}}',
   '{"strong_prior":{"top1":0.551}}', NULL, false,
   'justified iff some confidence threshold gives >=30 holdout vehicles, top-1 >=0.90, and >=+0.05 over the strong make+model+year prior on the same vehicles');

\ir ../migrations/20261215191500_synthetic_accuracy_gate.sql
\ir ../migrations/20261215191500_synthetic_accuracy_gate.sql

-- 1. Existing rows keep their justified values; the VIN row (94.1% on 85 against 71.8% on the same vehicles) stays justified.
SELECT pg_temp.ok('the VIN row stays justified, the OCR row stays unjustified',
  (SELECT bool_and(justified = (model_version = 'm-vin')) FROM public.synthetic_spec_accuracy) AND (SELECT count(*) FROM public.synthetic_spec_accuracy) = 2);
SELECT pg_temp.ok('the VIN row carries its at_threshold read from its own table',
  (SELECT metrics -> 'at_threshold' = '{"thr":0.7,"n":85,"acc":0.941}'::jsonb AND baseline -> 'at_threshold' = '{"thr":0.7,"n":85,"acc":0.718}'::jsonb
     FROM public.synthetic_spec_accuracy WHERE model_version = 'm-vin'));
SELECT pg_temp.ok('a second run left one gate rule', (SELECT count(*) FROM public.synthetic_spec_gate_rules) = 1);

-- 2. The gate itself: each leg, at its boundary.
CREATE FUNCTION pg_temp.g(n int, acc numeric, base numeric, thr real DEFAULT 0.7, nveh int DEFAULT 206, rule text DEFAULT NULL) RETURNS boolean LANGUAGE sql AS $$
  SELECT public.synthetic_accuracy_gate(coalesce(rule, (SELECT description FROM public.synthetic_spec_gate_rules WHERE rule_key = 'v1')), thr,
    jsonb_build_object('at_threshold', jsonb_build_object('thr', 0.7, 'n', n, 'acc', acc)),
    jsonb_build_object('at_threshold', jsonb_build_object('thr', 0.7, 'n', n, 'acc', base)), nveh) $$;
SELECT pg_temp.ok('0.90 on 30 vehicles, +0.05 over the baseline passes', pg_temp.g(30, 0.90, 0.85));
SELECT pg_temp.ok('0.899 fails', NOT pg_temp.g(30, 0.899, 0.80));
SELECT pg_temp.ok('29 vehicles fail', NOT pg_temp.g(29, 0.95, 0.80));
SELECT pg_temp.ok('a 4.9-point margin fails', NOT pg_temp.g(60, 0.95, 0.901));
SELECT pg_temp.ok('more vehicles at the threshold than in the holdout fail', NOT pg_temp.g(300, 0.95, 0.80));
SELECT pg_temp.ok('no threshold fails', NOT pg_temp.g(60, 0.95, 0.80, NULL));
SELECT pg_temp.ok('a threshold that is not the one measured fails', NOT pg_temp.g(60, 0.95, 0.80, 0.6));
SELECT pg_temp.ok('an unknown rule text fails', NOT pg_temp.g(60, 0.95, 0.80, 0.7, 206, 'trust me'));
SELECT pg_temp.ok('missing at_threshold fails, never errors', NOT public.synthetic_accuracy_gate((SELECT description FROM public.synthetic_spec_gate_rules), 0.7, '{}', '{}', 206));
SELECT pg_temp.ok('a baseline on other vehicles fails',
  NOT public.synthetic_accuracy_gate((SELECT description FROM public.synthetic_spec_gate_rules), 0.7,
    '{"at_threshold":{"thr":0.7,"n":60,"acc":0.95}}', '{"at_threshold":{"thr":0.7,"n":206,"acc":0.5}}', 206));

-- 3. A fake justified = true is rejected, by an owner and by the API roles.
SELECT pg_temp.ok('the owner cannot insert a row directly',
  pg_temp.fails($q$INSERT INTO public.synthetic_spec_accuracy (model_version, spec, split, n_vehicles, metrics, baseline, justified, gate_rule, label_provenance)
    VALUES ('m-ocr', 'engine_identity', 'holdout', 10, '{}', '{}', true, 'x', 'listing_text_stated')$q$, '42501'));
SELECT pg_temp.ok('even inside the writer function a written justified is refused',
  pg_temp.fails($q$SELECT set_config('nuke.synthetic_accuracy_writer', 'record_synthetic_accuracy', false);
    INSERT INTO public.synthetic_spec_accuracy (model_version, spec, split, n_vehicles, metrics, baseline, justified, gate_rule, label_provenance)
    VALUES ('m-ocr', 'engine_identity', 'holdout', 10, '{}', '{}', true, 'x', 'listing_text_stated')$q$, '23514'));
SELECT set_config('nuke.synthetic_accuracy_writer', '', false);
SET ROLE service_role;
SELECT pg_temp.ok('service_role cannot insert directly', pg_temp.fails($q$INSERT INTO public.synthetic_spec_accuracy (model_version, spec, split, n_vehicles, metrics, baseline, justified, gate_rule, label_provenance)
    VALUES ('m-ocr', 'engine_identity', 'holdout', 10, '{}', '{}', true, 'x', 'listing_text_stated')$q$, '42501'));
SELECT pg_temp.ok('service_role cannot flip a row to justified', pg_temp.fails($q$UPDATE public.synthetic_spec_accuracy SET justified = true WHERE model_version = 'm-ocr'$q$, '42501'));
SELECT pg_temp.ok('service_role cannot delete a measurement', pg_temp.fails($q$DELETE FROM public.synthetic_spec_accuracy$q$, '42501'));
RESET ROLE;
SET ROLE anon;
SELECT pg_temp.ok('anon cannot call the writer', pg_temp.fails($q$SELECT public.record_synthetic_accuracy('m-ocr', 'engine_identity', 10, '{}', '{}', NULL, 'listing_text_stated')$q$, '42501'));
RESET ROLE;
SELECT pg_temp.ok('the owner cannot edit or delete a row either', pg_temp.fails($q$UPDATE public.synthetic_spec_accuracy SET justified = true WHERE model_version = 'm-ocr'$q$, '42501')
  AND pg_temp.fails($q$DELETE FROM public.synthetic_spec_accuracy WHERE model_version = 'm-ocr'$q$, '42501'));
SELECT pg_temp.ok('nothing above changed the ledger', (SELECT count(*) FROM public.synthetic_spec_accuracy) = 2);

-- 4. The writer function: service_role may call it; label_provenance, model and spec are required; justified comes back computed.
SET ROLE service_role;
SELECT pg_temp.ok('a label_provenance is required', pg_temp.fails($q$SELECT public.record_synthetic_accuracy('m-ocr', 'engine_identity', 100, '{}', '{}', NULL, '  ')$q$, '23502'));
SELECT pg_temp.ok('a model that does not infer the spec is refused', pg_temp.fails($q$SELECT public.record_synthetic_accuracy('m-ocr', 'horsepower', 100, '{}', '{}', NULL, 'listing_text_stated')$q$, '23503'));
SELECT pg_temp.ok('an unknown gate rule is refused', pg_temp.fails($q$SELECT public.record_synthetic_accuracy('m-ocr', 'engine_identity', 100, '{}', '{}', NULL, 'listing_text_stated', 'v0')$q$, '23503'));
SELECT pg_temp.ok('a measurement without at_threshold is recorded unjustified',
  (SELECT NOT justified AND label_provenance = 'listing_text_stated' FROM public.record_synthetic_accuracy('m-ocr', 'engine_identity', 100, '{"top1":0.5}', '{"top1":0.5}', 0.7, 'listing_text_stated')));
RESET ROLE;

-- 5. The write gate reads the LATEST row: pass, then a later failure revokes it, then a later pass reinstates it.
INSERT INTO public.vehicles (id) VALUES ('20000000-0000-4000-8000-000000000001');
CREATE FUNCTION pg_temp.spec_insert() RETURNS text LANGUAGE sql AS $$
  INSERT INTO public.vehicle_synthetic_specs (vehicle_id, spec, value_text, model_version, confidence, evidence_image_ids)
  VALUES ('20000000-0000-4000-8000-000000000001', 'engine_identity', '5.7L V8', 'm-vin', 0.9, ARRAY['20000000-0000-4000-8000-0000000000a1']::uuid[])
  RETURNING 'ok' $$;
SELECT pg_temp.ok('the existing VIN pass opens the gate', pg_temp.spec_insert() = 'ok');
DELETE FROM public.vehicle_synthetic_specs;
SELECT pg_temp.ok('a later measurement that fails (n 25) is recorded unjustified',
  (SELECT NOT justified FROM public.record_synthetic_accuracy('m-vin', 'engine_identity', 206,
    '{"at_threshold":{"thr":0.7,"n":25,"acc":0.95}}', '{"at_threshold":{"thr":0.7,"n":25,"acc":0.70}}', 0.7, 'listing_text_stated')));
SELECT pg_temp.ok('the failure revokes the earlier pass', pg_temp.fails($q$SELECT pg_temp.spec_insert()$q$, 'P0001'));
SELECT pg_temp.ok('a later passing measurement (n 85, 0.94 vs 0.72) is justified',
  (SELECT justified FROM public.record_synthetic_accuracy('m-vin', 'engine_identity', 206,
    '{"at_threshold":{"thr":0.7,"n":85,"acc":0.94}}', '{"at_threshold":{"thr":0.7,"n":85,"acc":0.72}}', 0.7, 'listing_text_stated', 'v1', NULL, 'rerun')));
SELECT pg_temp.ok('and reinstates it', pg_temp.spec_insert() = 'ok');
DELETE FROM public.vehicle_synthetic_specs;
SELECT pg_temp.ok('confidence below the threshold is still refused',
  pg_temp.fails($q$INSERT INTO public.vehicle_synthetic_specs (vehicle_id, spec, value_text, model_version, confidence, evidence_image_ids)
    VALUES ('20000000-0000-4000-8000-000000000001', 'engine_identity', '5.7L V8', 'm-vin', 0.5, ARRAY['20000000-0000-4000-8000-0000000000a1']::uuid[])$q$, 'P0001'));
SELECT pg_temp.ok('a model with no accuracy row at all is refused',
  pg_temp.fails($q$INSERT INTO public.vehicle_synthetic_specs (vehicle_id, spec, value_text, model_version, confidence, evidence_image_ids)
    VALUES ('20000000-0000-4000-8000-000000000001', 'horsepower', NULL, 'm-hp', 0.9, ARRAY['20000000-0000-4000-8000-0000000000a1']::uuid[])$q$, 'P0001')
  OR pg_temp.fails($q$INSERT INTO public.vehicle_synthetic_specs (vehicle_id, spec, value_num, model_version, confidence, evidence_image_ids)
    VALUES ('20000000-0000-4000-8000-000000000001', 'horsepower', 300, 'm-hp', 0.9, ARRAY['20000000-0000-4000-8000-0000000000a1']::uuid[])$q$, 'P0001'));

-- 6. The revert puts the old behaviour back and keeps the rows.
\ir ../rollbacks/20261215191500_synthetic_accuracy_gate_down.sql
SELECT pg_temp.ok('reverted: the guard, the writer and the rules are gone, the rows stay',
  to_regclass('public.synthetic_spec_gate_rules') IS NULL AND to_regprocedure('public.record_synthetic_accuracy(text,text,integer,jsonb,jsonb,real,text,text,integer,text)') IS NULL
  AND NOT EXISTS (SELECT FROM pg_trigger WHERE tgname LIKE 'synthetic_spec_accuracy_guard%') AND (SELECT count(*) FROM public.synthetic_spec_accuracy) = 5);
SELECT pg_temp.ok('reverted: service_role writes the ledger again', has_table_privilege('service_role', 'public.synthetic_spec_accuracy', 'INSERT'));

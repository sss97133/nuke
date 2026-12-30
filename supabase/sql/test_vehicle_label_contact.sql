-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_label_contact -f this-file.sql
-- Proves 20261230013500: a phone number or email typed into a car label never stands on the car row, on insert, on update or
-- when the car is made public; real values with digits survive; a value that stood there is kept; the writer takes the other
-- label columns only for the rule's own result; and the repair cleans the copies. Every name and number here is invented.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
    OR current_setting('server_version_num')::int / 10000 <> 17
    OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;

CREATE TABLE public.vehicles (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), created_at timestamptz NOT NULL DEFAULT now(), is_public boolean DEFAULT true, deleted_at timestamptz,
  description text, notes text, engine_displacement text, listing_kind text,
  make text, model text, normalized_model text, title text, listing_title text, location text, listing_location text,
  listing_location_raw text, city text, trim text, series text, body_style text, engine_type text, engine_size text,
  engine_code text, transmission text, drivetrain text, fuel_type text, color text, interior_color text, title_status text);
CREATE TABLE public.superseded_rows (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), source_table text NOT NULL, row_id uuid NOT NULL, row_data jsonb NOT NULL,
  superseded_at timestamptz NOT NULL DEFAULT now(), asserted_by text NOT NULL, source jsonb NOT NULL, reason text NOT NULL,
  restored_at timestamptz);
CREATE TABLE public.vehicle_card_numbers (vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles (id) ON DELETE CASCADE, make_key text NOT NULL, model_key text NOT NULL, n integer NOT NULL CHECK (n > 0), UNIQUE (make_key, model_key, n));
CREATE TABLE public.card_number_families (make_key text, model_key text, total integer NOT NULL, updated_at timestamptz DEFAULT now(), PRIMARY KEY (make_key, model_key));
CREATE TABLE public.vehicle_card_face_fold (vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles (id) ON DELETE CASCADE, trim text, card_make_key text, card_model_key text, card_n integer, folded_at timestamptz NOT NULL);
CREATE TABLE public.vehicle_field_provenance (vehicle_id uuid REFERENCES public.vehicles (id) ON DELETE CASCADE, field_name text, current_value text, updated_at timestamptz, PRIMARY KEY (vehicle_id, field_name));
CREATE TABLE public.vehicle_model_text_decodes (vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles (id) ON DELETE CASCADE, model_text text NOT NULL);
CREATE TABLE public.classified_asks_live (vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles (id) ON DELETE CASCADE, card jsonb NOT NULL);

-- The writer as it stood live on 2026-12-29 (20261225004000 was the last to widen its field list).
CREATE OR REPLACE FUNCTION public.correct_vehicle_text_field(p_vehicle_id uuid, p_field text, p_expected text, p_value text, p_source jsonb, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  c_writer     CONSTANT text := 'correct_vehicle_text_field';
  v_timeout_ms bigint := (SELECT setting::bigint FROM pg_settings WHERE name = 'statement_timeout');
  v_live       text;
  v_asserted   text;
BEGIN
  IF v_timeout_ms < 1 OR v_timeout_ms > 60000 THEN
    RAISE EXCEPTION '%: caller must set statement_timeout between 1 ms and 60 s (now % ms)', c_writer, v_timeout_ms;
  END IF;
  PERFORM set_config('lock_timeout', '3s', true);
  IF p_vehicle_id IS NULL THEN RAISE EXCEPTION '%: p_vehicle_id is required', c_writer; END IF;
  IF p_field NOT IN ('description', 'body_style', 'series', 'trim', 'notes', 'engine_type', 'engine_size', 'engine_displacement', 'engine_code', 'transmission', 'listing_kind') THEN
    RAISE EXCEPTION '%: field % is not correctable here', c_writer, p_field;
  END IF;
  IF p_reason IS NULL OR length(btrim(p_reason)) < 10 THEN
    RAISE EXCEPTION '%: vehicle % needs a reason (at least 10 characters)', c_writer, p_vehicle_id;
  END IF;
  IF p_source IS NULL OR jsonb_typeof(p_source) <> 'object'
     OR coalesce(btrim(p_source ->> 'type'), '') = '' OR coalesce(btrim(p_source ->> 'ref'), '') = ''
     OR coalesce(btrim(p_source ->> 'title'), '') = '' THEN
    RAISE EXCEPTION '%: vehicle % has no cited source (source.type, source.ref and source.title)', c_writer, p_vehicle_id;
  END IF;
  v_asserted := coalesce(nullif(btrim(p_source ->> 'asserted_by'), ''), nullif(current_setting('app.writer', true), ''), 'agent');

  EXECUTE format('SELECT %I FROM vehicles WHERE id = $1 FOR UPDATE', p_field) INTO v_live USING p_vehicle_id;
  IF NOT FOUND THEN RETURN jsonb_build_object('status', 'not_found', 'vehicle_id', p_vehicle_id); END IF;
  IF v_live IS DISTINCT FROM p_expected THEN
    RETURN jsonb_build_object('status', 'stale', 'vehicle_id', p_vehicle_id, 'live', v_live);
  END IF;

  INSERT INTO superseded_rows (source_table, row_id, row_data, asserted_by, source, reason)
  VALUES ('vehicles', p_vehicle_id,
          jsonb_build_object('field', p_field, 'value', v_live, 'replacement', p_value),
          v_asserted, p_source, p_reason);

  PERFORM set_config('app.writer', c_writer, true);
  EXECUTE format('UPDATE vehicles SET %I = $1 WHERE id = $2', p_field) USING p_value, p_vehicle_id;

  RETURN jsonb_build_object('status', 'corrected', 'vehicle_id', p_vehicle_id, 'field', p_field, 'was', v_live, 'now', p_value);
END;
$function$;

CREATE FUNCTION public.t_assert(p_ok boolean, p_what text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF NOT coalesce(p_ok, false) THEN RAISE EXCEPTION 'FAIL: %', p_what; END IF; END $$;
CREATE FUNCTION public.t_error(p_sql text) RETURNS text LANGUAGE plpgsql AS $$
BEGIN EXECUTE p_sql; RETURN NULL; EXCEPTION WHEN OTHERS THEN RETURN SQLERRM; END $$;

-- Cars from before the rule: two labels each on 1; a model that is only the ad on 2; a private car on 3; a clean car on 4.
INSERT INTO public.vehicles (id, is_public, make, model, title, trim) VALUES
 ('10000000-0000-0000-0000-000000000001', true, 'Mini', 'Cooper S (Call 702-555-0134)', '2019 Mini Cooper S (Call 702-555-0134) - $12,500', NULL),
 ('10000000-0000-0000-0000-000000000002', true, 'Ram', 'Ann Example @ (702) 555-0134', '2024 Ram 1500', 'CALL/TEXT 702-555-0134'),
 ('10000000-0000-0000-0000-000000000003', false, 'Ford', 'Bronco', '1974 Ford Bronco', 'TEXT ANN 702.555.0134'),
 ('10000000-0000-0000-0000-000000000004', true, 'Chevrolet', 'K10', '1975 Chevrolet K10 350 454 - $29,950', 'Silverado');
INSERT INTO public.vehicle_card_numbers VALUES
 ('10000000-0000-0000-0000-000000000001', 'mini', 'cooper s (call 702-555-0134)', 1),
 ('10000000-0000-0000-0000-000000000002', 'ram', 'ann example @ (702) 555-0134', 1),
 ('10000000-0000-0000-0000-000000000004', 'chevrolet', 'k10', 7);
INSERT INTO public.card_number_families VALUES ('mini', 'cooper s (call 702-555-0134)', 1), ('mini', 'cooper s', 4),
 ('ram', 'ann example @ (702) 555-0134', 1), ('chevrolet', 'k10', 9);
INSERT INTO public.vehicle_card_face_fold VALUES
 ('10000000-0000-0000-0000-000000000001', NULL, 'mini', 'cooper s (call 702-555-0134)', 1, '2026-12-29'),
 ('10000000-0000-0000-0000-000000000002', 'CALL/TEXT 702-555-0134', 'ram', 'ann example @ (702) 555-0134', 1, '2026-12-29'),
 ('10000000-0000-0000-0000-000000000004', 'Silverado', 'chevrolet', 'k10', 7, '2026-12-29');
INSERT INTO public.vehicle_field_provenance VALUES
 ('10000000-0000-0000-0000-000000000002', 'trim', 'CALL/TEXT 702-555-0134', '2026-12-29'),
 ('10000000-0000-0000-0000-000000000004', 'trim', 'Silverado', '2026-12-29');
INSERT INTO public.vehicle_model_text_decodes VALUES ('10000000-0000-0000-0000-000000000001', 'Cooper S (Call 702-555-0134)'), ('10000000-0000-0000-0000-000000000004', 'K10');
INSERT INTO public.classified_asks_live VALUES
 ('10000000-0000-0000-0000-000000000001', '{"model": "Cooper S (Call 702-555-0134)", "year": 2019, "ask": 12500, "photo": null, "phone_free": "702-555-0134 stays: not a label"}'),
 ('10000000-0000-0000-0000-000000000004', '{"model": "K10", "year": 1975}');

\ir ../migrations/20261230013500_vehicle_label_contact.sql
\ir ../migrations/20261230013500_vehicle_label_contact.sql
SELECT public.t_assert((SELECT count(*) FROM public.superseded_rows) = 0, 'the migration itself changes no row');

-- What is a contact, and what is not.
DO $$
DECLARE v text;
BEGIN
  FOREACH v IN ARRAY ARRAY['CALL 702-555-0134', 'Call or Text Ann @ (702) 555-0134', 'LX 702.555.0134', 'ann@example.com', '7025550134',
    '702 555 0134', '+1 702 555 0134', 'text 555-0134', '1972 Ford F100 - 7025550134 - Runs', '1-702-555-0134', 'SLT (702)555-0134 cell', 'Ann 702-555-0134 call'] LOOP
    PERFORM public.t_assert(public.label_contact_at(v) IS NOT NULL, 'a contact: ' || v);
  END LOOP;
  FOREACH v IN ARRAY ARRAY['1HGCM82633A004352', 'VIN 242670123456', 'part no 388-462-3970', '1967-1972', '350/350 TH350', '426 Hemi 425 hp 4 speed',
    '1975 K10 350 454 - $29,950', '123,456 miles', 'F-250 6.7', '300 SEL 6.3', '1969 350 4 bbl', 'Last Call 2023', '911 993 2001', '2.0L 122 cu in 210 hp',
    'L88 427 430 1969', 'Z/28 302 1969', 'engine no 113 043 1012', '1969 Camaro | 350 | 4 speed'] LOOP
    PERFORM public.t_assert(public.label_contact_at(v) IS NULL, 'not a contact: ' || v);
    PERFORM public.t_assert(public.vehicle_label_rule('trim', v) = v AND public.vehicle_label_rule('title', v) = v, 'kept whole: ' || v);
  END LOOP;
  PERFORM public.t_assert(public.vehicle_label_rule('title', '2019 Mini Cooper S (Call Ann 702-555-0134) - $12,500') = '2019 Mini Cooper S', 'a title keeps the words before the contact');
  PERFORM public.t_assert(public.vehicle_label_rule('location', 'Boulder City | 702-555-0134') = 'Boulder City', 'a place keeps the words before the bar');
  PERFORM public.t_assert(public.vehicle_label_rule('model', 'Ann Example 702-555-0134') IS NULL, 'a name before a bare number goes with it');
  PERFORM public.t_assert(public.vehicle_label_rule('trim', 'SLT call 702-555-0134') IS NULL, 'a one-value field is emptied');
  PERFORM public.t_assert(public.vehicle_label_rule('model', repeat('very nice truck ', 5) || 'call 702-555-0134') IS NULL, 'prose is not a model');
  PERFORM public.t_assert(public.vehicle_label_rule('description', 'call 702-555-0134') = 'call 702-555-0134', 'other fields are not this rule''s');
END $$;

-- Every label column, on insert and on update; a real value in it survives both.
DO $$
DECLARE k text; v_id uuid; v_got text; n integer := 0; v_dirty CONSTANT text := 'Limited call Ann 702-555-0134'; v_clean CONSTANT text := '350 454 1969';
BEGIN
  FOR k IN SELECT jsonb_object_keys(public.vehicle_labels_of(NULL::public.vehicles)) LOOP
    n := n + 1;
    EXECUTE format('INSERT INTO public.vehicles (%I) VALUES ($1) RETURNING id, %1$I', k) INTO v_id, v_got USING v_dirty;
    PERFORM public.t_assert(v_got IS NOT DISTINCT FROM public.vehicle_label_rule(k, v_dirty) AND coalesce(v_got, '') !~ '555', 'cut on insert: ' || k);
    EXECUTE format('UPDATE public.vehicles SET %I = $1 WHERE id = $2 RETURNING %1$I', k) INTO v_got USING v_clean, v_id;
    PERFORM public.t_assert(v_got = v_clean, 'a real value is written: ' || k);
    EXECUTE format('UPDATE public.vehicles SET %I = $1 WHERE id = $2 RETURNING %1$I', k) INTO v_got USING v_dirty, v_id;
    PERFORM public.t_assert(coalesce(v_got, '') !~ '555', 'cut on update: ' || k);
  END LOOP;
  PERFORM public.t_assert(n = 21, format('21 label columns, got %s', n));
  PERFORM public.t_assert((SELECT count(*) FROM public.superseded_rows) = 0, 'an incoming value never stood on the row, so nothing is superseded');
END $$;

-- Made public: the old text goes, and is kept.
UPDATE public.vehicles SET is_public = true WHERE id = '10000000-0000-0000-0000-000000000003';
SELECT public.t_assert((SELECT trim IS NULL AND model = 'Bronco' FROM public.vehicles WHERE id = '10000000-0000-0000-0000-000000000003'), 'a car made public is cleaned');
SELECT public.t_assert((SELECT count(*) = 1 AND max(row_data ->> 'value') = 'TEXT ANN 702.555.0134' FROM public.superseded_rows WHERE row_id = '10000000-0000-0000-0000-000000000003'), 'and its words are kept');

-- The writer: the rule's result only. It refuses a caller without a time limit.
SET statement_timeout = '30s';
DO $$
DECLARE src CONSTANT text := $q$'{"type":"t","ref":"r","title":"t"}', 'ten characters long')$q$;
BEGIN
  PERFORM public.t_assert(public.t_error($q$SELECT public.correct_vehicle_text_field('10000000-0000-0000-0000-000000000004', 'title', '1975 Chevrolet K10 350 454 - $29,950', 'Another title', $q$ || src) LIKE '%not correctable%', 'a title is not freely correctable here');
  PERFORM public.t_assert(public.t_error($q$SELECT public.correct_vehicle_text_field('10000000-0000-0000-0000-000000000004', 'title', '1975 Chevrolet K10 350 454 - $29,950', '1975 Chevrolet K10 350 454 - $29,950', $q$ || src) LIKE '%not correctable%', 'nor rewritten as it is');
  PERFORM public.t_assert(public.t_error($q$SELECT public.correct_vehicle_text_field('10000000-0000-0000-0000-000000000004', 'trim', 'Silverado', 'Silverado Deluxe', $q$ || src) IS NULL, 'trim stays correctable');
  UPDATE public.vehicles SET trim = 'Silverado' WHERE id = '10000000-0000-0000-0000-000000000004';
  DELETE FROM public.superseded_rows WHERE row_id = '10000000-0000-0000-0000-000000000004';
END $$;

-- The repair.
CREATE TEMP TABLE got AS SELECT public.vehicle_label_contact_repair(ARRAY(SELECT id FROM public.vehicles)) AS r;
SELECT public.t_assert((SELECT (r ->> 'corrected')::int = 2 AND (r ->> 'cars')::int = 2 AND (r ->> 'still')::int = 0 AND (r ->> 'locked')::int = 0 FROM got), 'two cars repaired: ' || (SELECT r::text FROM got));
SELECT public.t_assert((SELECT model = 'Cooper S' AND title = '2019 Mini Cooper S' FROM public.vehicles WHERE id = '10000000-0000-0000-0000-000000000001'), 'car 1 keeps its words');
SELECT public.t_assert((SELECT model IS NULL AND trim IS NULL AND title = '2024 Ram 1500' FROM public.vehicles WHERE id = '10000000-0000-0000-0000-000000000002'), 'car 2 keeps its title');
SELECT public.t_assert((SELECT model = 'K10' AND trim = 'Silverado' FROM public.vehicles WHERE id = '10000000-0000-0000-0000-000000000004'), 'car 4 is untouched');
SELECT public.t_assert((SELECT count(*) FROM public.superseded_rows WHERE row_id IN ('10000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000002')
  AND row_data ->> 'value' ~ '555') = 4, 'all four old values are kept, whoever cut them');
SELECT public.t_assert((SELECT (model_key, n) = ('cooper s', 5) FROM public.vehicle_card_numbers WHERE vehicle_id = '10000000-0000-0000-0000-000000000001'), 'car 1 is number 5 of its own model');
SELECT public.t_assert((SELECT total FROM public.card_number_families WHERE make_key = 'mini' AND model_key = 'cooper s') = 5, 'and the family counts it');
SELECT public.t_assert(NOT EXISTS (SELECT 1 FROM public.vehicle_card_numbers WHERE vehicle_id = '10000000-0000-0000-0000-000000000002'), 'a car with no model has no number');
SELECT public.t_assert((SELECT n FROM public.vehicle_card_numbers WHERE vehicle_id = '10000000-0000-0000-0000-000000000004') = 7, 'other numbers stay');
SELECT public.t_assert(NOT EXISTS (SELECT 1 FROM public.card_number_families WHERE model_key ~ '555'), 'no family is named after an ad');
SELECT public.t_assert((SELECT trim IS NULL AND card_n IS NULL AND card_model_key IS NULL AND folded_at < '2026-11-01' FROM public.vehicle_card_face_fold WHERE vehicle_id = '10000000-0000-0000-0000-000000000002'), 'the card face is clean and first in line');
SELECT public.t_assert((SELECT card_model_key = 'cooper s' AND card_n = 5 FROM public.vehicle_card_face_fold WHERE vehicle_id = '10000000-0000-0000-0000-000000000001'), 'the card face shows the new number');
SELECT public.t_assert((SELECT folded_at = '2026-12-29' AND trim = 'Silverado' FROM public.vehicle_card_face_fold WHERE vehicle_id = '10000000-0000-0000-0000-000000000004'), 'an untouched card is not refolded');
SELECT public.t_assert((SELECT current_value IS NULL FROM public.vehicle_field_provenance WHERE vehicle_id = '10000000-0000-0000-0000-000000000002'), 'the provenance copy is clean');
SELECT public.t_assert((SELECT array_agg(model_text) FROM public.vehicle_model_text_decodes) = ARRAY['K10'], 'the decoded text is gone until its job decodes the clean model');
SELECT public.t_assert((SELECT card = '{"model": "Cooper S", "year": 2019, "ask": 12500, "photo": null, "phone_free": "702-555-0134 stays: not a label"}'::jsonb FROM public.classified_asks_live
  WHERE vehicle_id = '10000000-0000-0000-0000-000000000001'), 'the ask card changes in its label only');
SELECT public.t_assert((SELECT public.vehicle_label_contact_repair(ARRAY(SELECT id FROM public.vehicles)) - 'asked') = '{"corrected": 0, "locked": 0, "cars": 0, "still": 0}'::jsonb, 'a second repair finds nothing');
SELECT public.t_assert((SELECT count(*) FROM public.superseded_rows) = 5, 'and keeps nothing twice');

SELECT public.t_assert(NOT has_function_privilege(r, f, 'EXECUTE'), r || ' may not run ' || f)
  FROM unnest(ARRAY['anon', 'authenticated']) r, unnest(ARRAY['public.vehicle_label_contact_repair(uuid[])', 'public.vehicle_label_rule(text,text)',
    'public.vehicle_labels_of(public.vehicles)', 'public.label_contact_at(text)', 'public.label_without_contact(text)']) f;
-- A signed-in person's own edit still works: the trigger runs as its owner.
GRANT INSERT, UPDATE, SELECT ON public.vehicles TO authenticated;
SET ROLE authenticated;
UPDATE public.vehicles SET trim = 'LX call 702-555-0134' WHERE id = '10000000-0000-0000-0000-000000000004';
SELECT trim IS NULL AS cut FROM public.vehicles WHERE id = '10000000-0000-0000-0000-000000000004' \gset
RESET ROLE;
SELECT public.t_assert(:'cut'::boolean, 'a signed-in edit is cut, not refused');

-- The undo file removes the rule and gives the writer its earlier field list.
\ir ../rollbacks/20261230013500_vehicle_label_contact_down.sql
SET statement_timeout = '30s';
SELECT public.t_assert(NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_00_label_contact') AND to_regprocedure('public.vehicle_label_rule(text,text)') IS NULL, 'the rule is gone');
SELECT public.t_assert(position('vehicle_label_rule' IN pg_get_functiondef('public.correct_vehicle_text_field(uuid,text,text,text,jsonb,text)'::regprocedure)) = 0, 'the writer no longer names it');
SELECT public.t_assert(public.t_error($q$SELECT public.correct_vehicle_text_field('10000000-0000-0000-0000-000000000004', 'trim', NULL, 'Silverado', '{"type":"t","ref":"r","title":"t"}', 'ten characters long')$q$) IS NULL, 'the writer still works');

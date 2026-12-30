-- Sellers type a phone number, an email or a name into a listing's title, "Trim" or "Model" box, and the car row showed the
-- text to signed-out visitors. Scanned 2026-12-29: 236 public cars (title 116, trim 93, model 33, nine other columns 16),
-- the newest from the day before.
--
--   label_contact_at(text)             where a phone number or email starts in a short label, NULL when there is none. VINs,
--                                      part numbers, engine codes, year ranges, prices and mileages are not contacts.
--   label_without_contact(text)        the words before the contact and before what leads to it; NULL when a name cannot be
--                                      told from the label.
--   vehicle_label_rule(field, text)    what the car row keeps: those words for a name or a place, nothing for a one-value field.
--   trg_00_label_contact on vehicles   applies the rule to every write of a label, and when a car is made public. It never
--                                      raises, so no writer starts to fail. A value that already stood on the row is kept in
--                                      superseded_rows, which no visitor can read.
--   correct_vehicle_text_field         also takes the other label columns, only to write the rule's own result.
--   vehicle_label_contact_repair(ids)  the repair of a list of cars through that writer, and of the copies of a label that do
--                                      not refresh by themselves within a day.
--
-- Not here: the listing rows the words came from (vehicle_observations, field_evidence, extraction_metadata, vehicle_events)
-- are testimony and stay as landed; who may read them is a policy's business, in its own migration. The search feed and the model
-- name lists refresh from vehicles by their own jobs (every 6 hours, and daily).
--
-- This file changes no row. The cars found are repaired after the deploy by vehicle_label_contact_repair; the list is not in
-- this repository, because it is public. The function writes vehicles and superseded_rows (through the writer),
-- vehicle_card_numbers, card_number_families, vehicle_card_face_fold, vehicle_field_provenance, vehicle_model_text_decodes
-- and classified_asks_live, for the listed cars only.
-- Undo: supabase/rollbacks/20261230013500_vehicle_label_contact_down.sql.
SET statement_timeout = '60s';
SET lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.label_contact_at(p_text text) RETURNS integer
LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE SET search_path TO '' AS $f$
DECLARE
  c_word  CONSTANT text := '(?:e-?mail|calls?|texts?|txts?|sms|phone|ph|cell|mobile|tel|telephone|contact|whats ?app|dial|toll[- ]?free)(?![a-z])';
  c_num   CONSTANT text := '[0-9]{3}[^0-9a-z]{0,4}[0-9]{3}[^0-9a-z]{0,4}[0-9]{4}(?![0-9])';
  c_area  CONSTANT text := '[2-9](?!11)[0-9]{2}';
  c_doc   CONSTANT text := '(?<!(?:vin|vins|chassis|(?:serial|engine|motor|frame|body|casting|part|stock|transmission|gearbox|lot|title)(?: ?#| ?(?:no|num|nr|number|code)\.?))(?: ?#| ?(?:no|num|nr|number|code)\.?)?[ :=#]{0,3})';
  c_shape CONSTANT text := '[a-z0-9._%+-]+@[a-z0-9-]+(?:\.[a-z0-9-]+)*\.[a-z]{2,}'
    || '|(?<![0-9])\([0-9]{3}\)[-. )]{0,3}[0-9]{3}[-. :]{0,3}[0-9]{4}(?![0-9])'
    || '|(?<![0-9-])' || c_doc || '(?:1[-. ]{1,2})?[0-9]{3}-{1,2}[0-9]{3}[-:]{1,2}[0-9]{4}(?![0-9])'
    || '|(?<![0-9a-z.-])' || c_doc || c_area || '-[2-9][0-9]{6}(?![0-9])'
    || '|(?<![0-9.])1[-. ][2-9][0-9]{2}[-. ][2-9][0-9]{2}[-. ][0-9]{4}(?![0-9])'
    || '|(?<![0-9]\.? ?)' || c_doc || c_area || ' [2-9][0-9]{2} (?!19[0-9]{2}|20[0-4][0-9])[0-9]{4}(?![0-9])'
    || '|(?<![0-9.])' || c_doc || c_area || '\.[2-9][0-9]{2}\.[0-9]{4}(?![0-9.])'
    || '|^[^0-9a-z]*(?:1[- ]?)?' || c_area || '[2-9][0-9]{6}(?![0-9a-z])'
    || '|\+[0-9]{1,3}(?:[-. ()]{0,2}[0-9]){9,12}(?![0-9])'
    || '|(?<![0-9])(?=' || c_num || '[^0-9a-z]{0,6}' || c_word || ')[0-9]';
  c_beside CONSTANT text := '(?:(?<![a-z])' || c_word || '[^0-9$]{0,40}(?:1[-. ]{1,2})?(?=\(?(?:' || c_num
    || '|[0-9]{3}-[0-9]{4}(?![0-9])|[0-9]{3}\)?[-. ]{0,2}[0-9]{3}-[0-9]{1,3}(?![0-9])))|@ ?(?=\(?' || c_num || '))(\(?[0-9])';
BEGIN
  RETURN least(nullif(pg_catalog.regexp_instr(p_text, c_shape, 1, 1, 0, 'i'), 0),
               nullif(pg_catalog.regexp_instr(p_text, c_beside, 1, 1, 0, 'i', 1), 0));
END $f$;
CREATE OR REPLACE FUNCTION public.label_without_contact(p_text text) RETURNS text
LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE SET search_path TO '' AS $f$
DECLARE
  v_at integer := public.label_contact_at(p_text);
  v_before text; v_cut integer; v_head text; v_who text; v_again integer;
BEGIN
  IF v_at IS NULL THEN RETURN p_text; END IF;
  v_before := left(p_text, v_at - 1);
  v_cut := least(nullif(pg_catalog.regexp_instr(v_before, '[([{][^)\]}]*$'), 0),
                 nullif(pg_catalog.regexp_instr(v_before, '(?<![a-z])(?<!last )(?:e-?mail|calls?|texts?|txts?|sms|phone|ph|cell|mobile|tel|telephone|contact|whats ?app|dial|toll[- ]?free)(?![a-z])[^0-9]*$', 1, 1, 0, 'i'), 0));
  IF v_cut IS NULL THEN RETURN NULL; END IF;
  v_head := left(v_before, v_cut - 1);
  v_who := lower(btrim(substr(v_before, v_cut + 1), ' -:,|*#'));
  v_again := CASE WHEN length(v_who) > 5 THEN strpos(lower(v_head), v_who) ELSE 0 END;
  IF v_again > 0 THEN v_head := pg_catalog.regexp_replace(left(v_head, v_again - 1), '(?<![a-z])(?:from|by|at)\s*$', '', 'i'); END IF;
  RETURN nullif(pg_catalog.regexp_replace(v_head, '[^a-z0-9)\]"''\u00C0-\u024F]+$', '', 'i'), '');
END $f$;

CREATE OR REPLACE FUNCTION public.vehicle_label_rule(p_field text, p_value text) RETURNS text
LANGUAGE plpgsql IMMUTABLE PARALLEL SAFE SET search_path TO '' AS $f$
DECLARE v_kept text;
BEGIN
  -- The first test is a cheap superset: most labels stop there.
  IF p_value IS NULL OR p_value !~ '@|\+[0-9]|[0-9]{3}[^0-9A-Za-z]{0,4}[0-9]{3}' OR public.label_contact_at(p_value) IS NULL THEN
    RETURN p_value;
  END IF;
  IF p_field IN ('trim', 'series', 'body_style', 'engine_type', 'engine_size', 'engine_code', 'transmission', 'drivetrain',
                 'fuel_type', 'color', 'interior_color', 'title_status') THEN
    RETURN NULL;
  END IF;
  IF p_field IN ('make', 'model', 'normalized_model', 'title', 'listing_title', 'location', 'listing_location',
                 'listing_location_raw', 'city') THEN
    v_kept := public.label_without_contact(p_value);
    -- A model longer than this is the ad's prose.
    RETURN CASE WHEN p_field IN ('model', 'normalized_model') AND length(v_kept) > 60 THEN NULL ELSE v_kept END;
  END IF;
  RETURN p_value;
END $f$;

-- The labels of one car as {column: text}.
CREATE OR REPLACE FUNCTION public.vehicle_labels_of(p_car public.vehicles) RETURNS jsonb
LANGUAGE sql STABLE SET search_path TO '' AS $f$
  SELECT pg_catalog.jsonb_build_object(
    'make', p_car.make,
    'model', p_car.model,
    'normalized_model', p_car.normalized_model,
    'title', p_car.title,
    'listing_title', p_car.listing_title,
    'location', p_car.location,
    'listing_location', p_car.listing_location,
    'listing_location_raw', p_car.listing_location_raw,
    'city', p_car.city,
    'trim', p_car."trim",
    'series', p_car.series,
    'body_style', p_car.body_style,
    'engine_type', p_car.engine_type,
    'engine_size', p_car.engine_size,
    'engine_code', p_car.engine_code,
    'transmission', p_car.transmission,
    'drivetrain', p_car.drivetrain,
    'fuel_type', p_car.fuel_type,
    'color', p_car.color,
    'interior_color', p_car.interior_color,
    'title_status', p_car.title_status)
$f$;

CREATE OR REPLACE FUNCTION public.trg_vehicle_label_contact() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $f$
BEGIN
  IF TG_OP = 'UPDATE' THEN
    -- A value that already stood on the row is kept. An incoming one never stood there; its words are on the listing row.
    INSERT INTO superseded_rows (source_table, row_id, row_data, asserted_by, source, reason)
    SELECT 'vehicles', NEW.id,
           jsonb_build_object('field', o.key, 'value', o.value, 'replacement', vehicle_label_rule(o.key, o.value)),
           'trg_00_label_contact',
           jsonb_build_object('type', 'rule', 'ref', 'public.vehicle_label_rule(text,text)', 'title', 'A contact typed into a car label'),
           'A phone number or email typed into a label is not part of it; the words as landed are kept here.'
      FROM jsonb_each_text(vehicle_labels_of(OLD)) o
      JOIN jsonb_each_text(vehicle_labels_of(NEW)) n USING (key)
     WHERE o.value = n.value AND vehicle_label_rule(o.key, o.value) IS DISTINCT FROM o.value;
  END IF;
  NEW.make := vehicle_label_rule('make', NEW.make);
  NEW.model := vehicle_label_rule('model', NEW.model);
  NEW.normalized_model := vehicle_label_rule('normalized_model', NEW.normalized_model);
  NEW.title := vehicle_label_rule('title', NEW.title);
  NEW.listing_title := vehicle_label_rule('listing_title', NEW.listing_title);
  NEW.location := vehicle_label_rule('location', NEW.location);
  NEW.listing_location := vehicle_label_rule('listing_location', NEW.listing_location);
  NEW.listing_location_raw := vehicle_label_rule('listing_location_raw', NEW.listing_location_raw);
  NEW.city := vehicle_label_rule('city', NEW.city);
  NEW."trim" := vehicle_label_rule('trim', NEW."trim");
  NEW.series := vehicle_label_rule('series', NEW.series);
  NEW.body_style := vehicle_label_rule('body_style', NEW.body_style);
  NEW.engine_type := vehicle_label_rule('engine_type', NEW.engine_type);
  NEW.engine_size := vehicle_label_rule('engine_size', NEW.engine_size);
  NEW.engine_code := vehicle_label_rule('engine_code', NEW.engine_code);
  NEW.transmission := vehicle_label_rule('transmission', NEW.transmission);
  NEW.drivetrain := vehicle_label_rule('drivetrain', NEW.drivetrain);
  NEW.fuel_type := vehicle_label_rule('fuel_type', NEW.fuel_type);
  NEW.color := vehicle_label_rule('color', NEW.color);
  NEW.interior_color := vehicle_label_rule('interior_color', NEW.interior_color);
  NEW.title_status := vehicle_label_rule('title_status', NEW.title_status);
  RETURN NEW;
END $f$;

-- The writer takes the other label columns too, for one purpose: storing what the rule makes of the live value.
DO $patch$
DECLARE
  v_def text := pg_get_functiondef('public.correct_vehicle_text_field(uuid,text,text,text,jsonb,text)'::regprocedure);
  c_old CONSTANT text := $q$'engine_code', 'transmission', 'listing_kind') THEN$q$;
  c_new CONSTANT text := $q$'engine_code', 'transmission', 'listing_kind')
     AND NOT (p_field IN ('make', 'model', 'normalized_model', 'title', 'listing_title', 'location', 'listing_location', 'listing_location_raw', 'city', 'drivetrain', 'fuel_type', 'color', 'interior_color', 'title_status')
              AND p_value IS DISTINCT FROM p_expected AND p_value IS NOT DISTINCT FROM public.vehicle_label_rule(p_field, p_expected)) THEN$q$;
BEGIN
  IF position('public.vehicle_label_rule(p_field, p_expected)' IN v_def) > 0 THEN RETURN; END IF;
  IF (length(v_def) - length(replace(v_def, c_old, ''))) / length(c_old) <> 1 THEN
    RAISE EXCEPTION 'correct_vehicle_text_field: the field list is not where this patch expects it';
  END IF;
  EXECUTE replace(v_def, c_old, c_new);
END $patch$;

CREATE OR REPLACE FUNCTION public.vehicle_label_contact_repair(p_ids uuid[]) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $f$
DECLARE
  c_source CONSTANT jsonb := jsonb_build_object('type', 'rule', 'ref', 'public.vehicle_label_rule(text,text)',
    'title', 'A contact typed into a car label', 'asserted_by', 'vehicle_label_contact_repair');
  c_reason CONSTANT text := 'A phone number or email typed into a label is not part of it; the words as landed are kept here.';
  r record; v_status text; v_corrected integer := 0; v_locked integer := 0; v_total integer; v_cars uuid[] := '{}';
BEGIN
  IF coalesce(cardinality(p_ids), 0) > 5000 THEN RAISE EXCEPTION 'vehicle_label_contact_repair: at most 5000 cars a call'; END IF;
  FOR r IN
    SELECT v.id, l.key AS field, l.value AS was, vehicle_label_rule(l.key, l.value) AS kept
      FROM vehicles v CROSS JOIN LATERAL jsonb_each_text(vehicle_labels_of(v)) l
     WHERE v.id = ANY (p_ids) AND vehicle_label_rule(l.key, l.value) IS DISTINCT FROM l.value
     ORDER BY v.id, l.key
  LOOP
    BEGIN
      -- The first label of a car goes through the writer; the trigger cuts and keeps the car's others in the same update, so
      -- they answer 'stale' here.
      v_status := correct_vehicle_text_field(r.id, r.field, r.was, r.kept, c_source, c_reason) ->> 'status';
      IF v_status = 'corrected' THEN v_corrected := v_corrected + 1; END IF;
      v_cars := v_cars || r.id;
    EXCEPTION WHEN lock_not_available OR deadlock_detected THEN v_locked := v_locked + 1;
    END;
  END LOOP;

  -- A card number belongs to a make and model. A car numbered under the ad's text moves to its own model, or has none.
  IF EXISTS (SELECT 1 FROM vehicle_card_numbers n WHERE n.vehicle_id = ANY (p_ids) AND vehicle_label_rule('model', n.model_key) IS DISTINCT FROM n.model_key) THEN
    PERFORM pg_advisory_xact_lock(hashtext('card_numbers_run'));
  END IF;
  FOR r IN
    SELECT n.vehicle_id, n.make_key, n.model_key, lower(nullif(btrim(v.make), '')) AS make_now, lower(nullif(btrim(v.model), '')) AS model_now
      FROM vehicle_card_numbers n JOIN vehicles v ON v.id = n.vehicle_id
     WHERE n.vehicle_id = ANY (p_ids) AND (vehicle_label_rule('model', n.model_key) IS DISTINCT FROM n.model_key
                                        OR vehicle_label_rule('make', n.make_key) IS DISTINCT FROM n.make_key)
     ORDER BY n.vehicle_id
  LOOP
    IF r.make_now IS NULL OR r.model_now IS NULL THEN
      DELETE FROM vehicle_card_numbers WHERE vehicle_id = r.vehicle_id;
    ELSIF (r.make_now, r.model_now) IS DISTINCT FROM (r.make_key, r.model_key) THEN
      INSERT INTO card_number_families AS f (make_key, model_key, total) VALUES (r.make_now, r.model_now, 1)
      ON CONFLICT (make_key, model_key) DO UPDATE SET total = f.total + 1, updated_at = now()
      RETURNING f.total INTO v_total;
      UPDATE vehicle_card_numbers SET make_key = r.make_now, model_key = r.model_now, n = v_total WHERE vehicle_id = r.vehicle_id;
    END IF;
    DELETE FROM card_number_families f
     WHERE f.make_key = r.make_key AND f.model_key = r.model_key
       AND NOT EXISTS (SELECT 1 FROM vehicle_card_numbers n WHERE n.make_key = f.make_key AND n.model_key = f.model_key);
    v_cars := v_cars || r.vehicle_id;
  END LOOP;

  UPDATE vehicle_field_provenance p SET current_value = vehicle_label_rule(p.field_name, p.current_value), updated_at = now()
   WHERE p.vehicle_id = ANY (p_ids) AND vehicle_label_rule(p.field_name, p.current_value) IS DISTINCT FROM p.current_value;
  DELETE FROM vehicle_model_text_decodes d WHERE d.vehicle_id = ANY (p_ids) AND vehicle_label_rule('model', d.model_text) IS DISTINCT FROM d.model_text;
  UPDATE classified_asks_live a SET card = c.card
    FROM (SELECT x.vehicle_id, jsonb_object_agg(e.key, CASE WHEN jsonb_typeof(e.value) = 'string'
                 THEN coalesce(to_jsonb(vehicle_label_rule(e.key, e.value #>> '{}')), 'null'::jsonb) ELSE e.value END) AS card
            FROM classified_asks_live x CROSS JOIN LATERAL jsonb_each(x.card) e
           WHERE x.vehicle_id = ANY (p_ids) GROUP BY x.vehicle_id) c
   WHERE a.vehicle_id = c.vehicle_id AND a.card IS DISTINCT FROM c.card;
  -- The card face: the text goes now, and the clock goes back so card-face-fold takes these cars first (it sweeps the oldest).
  UPDATE vehicle_card_face_fold f
     SET trim = vehicle_label_rule('trim', f.trim), card_model_key = n.model_key, card_make_key = n.make_key, card_n = n.n,
         folded_at = f.folded_at - interval '60 days'
    FROM vehicles v LEFT JOIN vehicle_card_numbers n ON n.vehicle_id = v.id
   WHERE v.id = f.vehicle_id AND f.vehicle_id = ANY (p_ids)
     AND (f.vehicle_id = ANY (v_cars) OR vehicle_label_rule('trim', f.trim) IS DISTINCT FROM f.trim
          OR vehicle_label_rule('model', f.card_model_key) IS DISTINCT FROM f.card_model_key);

  RETURN jsonb_build_object('asked', cardinality(p_ids), 'corrected', v_corrected, 'locked', v_locked,
    'cars', (SELECT count(DISTINCT c) FROM unnest(v_cars) c),
    'still', (SELECT count(*) FROM vehicles v WHERE v.id = ANY (p_ids) AND EXISTS (
                SELECT 1 FROM jsonb_each_text(vehicle_labels_of(v)) l WHERE vehicle_label_rule(l.key, l.value) IS DISTINCT FROM l.value)));
END $f$;

DO $acl$
DECLARE f text;
BEGIN
  FOREACH f IN ARRAY ARRAY['label_contact_at(text)', 'label_without_contact(text)', 'vehicle_label_rule(text,text)',
    'vehicle_labels_of(public.vehicles)', 'trg_vehicle_label_contact()', 'vehicle_label_contact_repair(uuid[])'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon, authenticated', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO service_role', f);
  END LOOP;
END $acl$;

COMMENT ON FUNCTION public.vehicle_label_rule(text, text) IS
  'What a car row keeps of a label holding a phone number or email: the words before it for a name or place column, NULL for a one-value column, any other text unchanged. Applied by trg_00_label_contact on every write.';
COMMENT ON FUNCTION public.vehicle_label_contact_repair(uuid[]) IS
  'Applies vehicle_label_rule to a list of cars (at most 5000) through correct_vehicle_text_field, and to the copies of a label that do not refresh within a day. Counts only. service_role.';
COMMENT ON FUNCTION public.correct_vehicle_text_field(uuid, text, text, text, jsonb, text) IS
  'Sanctioned writer for a vehicle''s descriptive text fields: description, body_style, series, trim, notes, engine_type, engine_size, engine_displacement, engine_code, transmission, listing_kind; and any other label column, only to store what vehicle_label_rule makes of the live value. Needs a cited source (type, ref, title), a reason and the expected live value; the prior value is kept in superseded_rows.';

-- Writers touch vehicles all the time, so the trigger waits for its lock in short tries.
DO $trigger$
BEGIN
  SET LOCAL lock_timeout = '2s';
  FOR i IN 1..15 LOOP
    BEGIN
      CREATE OR REPLACE TRIGGER trg_00_label_contact
        BEFORE INSERT OR UPDATE OF make, model, normalized_model, title, listing_title, location, listing_location, listing_location_raw, city, "trim", series, body_style, engine_type, engine_size, engine_code, transmission, drivetrain, fuel_type, color, interior_color, title_status, is_public
        ON public.vehicles FOR EACH ROW
        WHEN (concat_ws(' x ', NEW.make, NEW.model, NEW.normalized_model, NEW.title, NEW.listing_title, NEW.location, NEW.listing_location, NEW.listing_location_raw, NEW.city, NEW."trim", NEW.series, NEW.body_style, NEW.engine_type, NEW.engine_size, NEW.engine_code, NEW.transmission, NEW.drivetrain, NEW.fuel_type, NEW.color, NEW.interior_color, NEW.title_status)
              ~ '@|\+[0-9]|[0-9]{3}[^0-9A-Za-z]{0,4}[0-9]{3}')
        EXECUTE FUNCTION public.trg_vehicle_label_contact();
      RETURN;
    EXCEPTION WHEN lock_not_available OR deadlock_detected THEN
      IF i = 15 THEN RAISE; END IF;
      PERFORM pg_sleep(1.5);
    END;
  END LOOP;
END $trigger$;

RESET lock_timeout;
RESET statement_timeout;

-- correct_vehicle_vin accepts the zero a printed letter O stands for.
--
-- Auction and dealer text prints 'WPOZZZ96ZRS815244' for WP0ZZZ96ZRS815244. The function requires the new value to be
-- readable in the cited chassis_text or url, so the correction could only be made with a doctored citation. Measured
-- 2026-12-23: 30 live cars hold a 17-character VIN spelled with the letter O that is provably a zero.
--
-- One line added: when the new value is a well-formed 17-character VIN (no I, O or Q), O in the cited text compares as 0.
-- Nothing else in the body changes. Tables touched: none (function only).
SET statement_timeout = '30s';
SET lock_timeout = '5s';

DO $guard$
DECLARE v_fn oid := to_regprocedure('public.correct_vehicle_vin(uuid,text,text,jsonb,text)');
BEGIN
  IF v_fn IS NOT NULL AND md5(pg_get_functiondef(v_fn)) <> '15417e822952543bf358eedde948b2e3'
     AND pg_get_functiondef(v_fn) NOT LIKE '%translate(v_haystack, ''O'', ''0'')%' THEN
    RAISE EXCEPTION 'correct_vehicle_vin changed since this was written; rebuild on the live body';
  END IF;
END $guard$;

CREATE OR REPLACE FUNCTION public.correct_vehicle_vin(p_vehicle_id uuid, p_expected text, p_value text, p_source jsonb, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  c_writer     CONSTANT text := 'correct_vehicle_vin';
  v_timeout_ms bigint := (SELECT setting::bigint FROM pg_settings WHERE name = 'statement_timeout');
  v_live       text;
  v_haystack   text;
  v_other      uuid;
  v_asserted   text;
BEGIN
  IF v_timeout_ms < 1 OR v_timeout_ms > 60000 THEN
    RAISE EXCEPTION '%: caller must set statement_timeout between 1 ms and 60 s (now % ms)', c_writer, v_timeout_ms;
  END IF;
  PERFORM set_config('lock_timeout', '3s', true);

  IF p_vehicle_id IS NULL THEN RAISE EXCEPTION '%: p_vehicle_id is required', c_writer; END IF;
  IF p_reason IS NULL OR length(btrim(p_reason)) < 10 THEN
    RAISE EXCEPTION '%: vehicle % needs a reason (at least 10 characters)', c_writer, p_vehicle_id;
  END IF;
  IF p_source IS NULL OR jsonb_typeof(p_source) <> 'object'
     OR coalesce(btrim(p_source ->> 'type'), '') = '' OR coalesce(btrim(p_source ->> 'ref'), '') = '' THEN
    RAISE EXCEPTION '%: vehicle % has no cited source (source.type and source.ref)', c_writer, p_vehicle_id;
  END IF;
  -- A NULL expected value is a fill of an EMPTY vin and must say so (source.fill_empty = true); otherwise the live value is expected.
  IF (p_expected IS NULL OR btrim(p_expected) = '') AND coalesce(p_source ->> 'fill_empty', '') <> 'true' THEN
    RAISE EXCEPTION '%: vehicle % needs the expected live vin (or source.fill_empty = true to fill an empty one)', c_writer, p_vehicle_id;
  END IF;
  IF (p_expected IS NULL OR btrim(p_expected) = '') AND p_value IS NULL THEN
    RAISE EXCEPTION '%: vehicle % fill of an empty vin needs a value', c_writer, p_vehicle_id;
  END IF;
  IF p_value IS NOT NULL AND (btrim(p_value) = '' OR p_value <> upper(btrim(p_value)) OR p_value !~ '^[A-Z0-9*][A-Z0-9*./-]{1,29}$') THEN
    RAISE EXCEPTION '%: vehicle % replacement must be upper-case chassis or VIN characters (2 to 30)', c_writer, p_vehicle_id;
  END IF;
  IF p_value IS NOT DISTINCT FROM p_expected THEN
    RAISE EXCEPTION '%: vehicle % replacement equals the expected value', c_writer, p_vehicle_id;
  END IF;
  IF p_value IS NULL AND coalesce(btrim(p_source ->> 'finding'), '') = '' THEN
    RAISE EXCEPTION '%: vehicle %: a retraction to unknown must state its finding (source.finding)', c_writer, p_vehicle_id;
  END IF;
  IF p_value IS NOT NULL THEN
    -- The new value must be readable in the cited text: alphanumerics only, case-insensitive.
    v_haystack := regexp_replace(upper(coalesce(p_source ->> 'chassis_text', '') || ' ' || coalesce(p_source ->> 'url', '')), '[^A-Z0-9]', '', 'g');
    -- A 17-character VIN has no letter O, so an O printed in the cited text is read as the zero it stands for.
    IF length(p_value) = 17 AND p_value !~ '[^A-HJ-NPR-Z0-9]' THEN v_haystack := translate(v_haystack, 'O', '0'); END IF;
    IF v_haystack = '' OR position(regexp_replace(p_value, '[^A-Z0-9]', '', 'g') IN v_haystack) = 0 THEN
      RAISE EXCEPTION '%: vehicle %: replacement % is not present in the cited chassis_text or url', c_writer, p_vehicle_id, p_value;
    END IF;
  END IF;

  v_asserted := coalesce(nullif(btrim(p_source ->> 'asserted_by'), ''), nullif(current_setting('app.writer', true), ''), 'agent');

  SELECT vin INTO v_live FROM vehicles WHERE id = p_vehicle_id FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('status', 'not_found', 'vehicle_id', p_vehicle_id); END IF;
  IF v_live IS DISTINCT FROM nullif(btrim(coalesce(p_expected, '')), '') THEN
    RETURN jsonb_build_object('status', 'stale', 'vehicle_id', p_vehicle_id, 'live', v_live, 'expected', p_expected);
  END IF;

  IF p_value IS NOT NULL THEN
    -- The owners enforce_vin_uniqueness and the VIN unique indexes count: a merged-away row owns nothing.
    -- Mirror the owners: identifiers of 11+ characters are unique across makes (enforce_vin_uniqueness);
    -- shorter chassis numbers are only unique within a make (vehicles_vin_unique_short_v2 is on (vin, make)),
    -- so a short chassis held by a different make is a coincidence, not a holder.
    SELECT o.id INTO v_other FROM vehicles o
     WHERE upper(btrim(o.vin)) = p_value AND o.id <> p_vehicle_id AND o.status IS DISTINCT FROM 'merged'
       AND (length(p_value) >= 11
            -- an unknown make on either side cannot prove the cars differ, so it still holds
            OR nullif(btrim(o.make), '') IS NULL
            OR nullif(btrim((SELECT s.make FROM vehicles s WHERE s.id = p_vehicle_id)), '') IS NULL
           -- 1108bp2: a make that is not a recognised canonical make (e.g. 'The', 'The-Ex-Michele' from a
           -- mis-parsed title) cannot prove the cars differ either, so it still holds
           OR NOT EXISTS (SELECT 1 FROM canonical_makes cm WHERE upper(public.normalize_make(o.make)) IN (upper(cm.canonical_name), upper(cm.display_name)))
           OR NOT EXISTS (SELECT 1 FROM canonical_makes cm WHERE upper(public.normalize_make((SELECT s.make FROM vehicles s WHERE s.id = p_vehicle_id))) IN (upper(cm.canonical_name), upper(cm.display_name)))
            OR upper(public.normalize_make(o.make)) =
               upper(public.normalize_make((SELECT s.make FROM vehicles s WHERE s.id = p_vehicle_id))))
     LIMIT 1;
    IF v_other IS NOT NULL THEN
      RETURN jsonb_build_object('status', 'held_by', 'vehicle_id', p_vehicle_id, 'held_by', v_other, 'value', p_value);
    END IF;
  END IF;

  INSERT INTO superseded_rows (source_table, row_id, row_data, asserted_by, source, reason)
  VALUES ('vehicles', p_vehicle_id, jsonb_build_object('field', 'vin', 'value', v_live, 'replacement', p_value), v_asserted, p_source, p_reason);

  PERFORM set_config('app.writer', c_writer, true);
  UPDATE vehicles SET vin = p_value WHERE id = p_vehicle_id;

  RETURN jsonb_build_object('status', 'corrected', 'vehicle_id', p_vehicle_id, 'was', v_live, 'now', p_value);
END;
$function$;
REVOKE ALL ON FUNCTION public.correct_vehicle_vin(uuid, text, text, jsonb, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.correct_vehicle_vin(uuid, text, text, jsonb, text) TO service_role;

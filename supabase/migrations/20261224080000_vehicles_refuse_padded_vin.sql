-- vehicles.vin never takes a placeholder or a zero-padded serial.
--
-- Measured 2026-12-23: 999 cars not merged held a 17-character vin starting "0000" (classiccars 805, ebay motors 152,
-- craigslist 12, bat 10, others 20), 68 of the classiccars ones and 16 of the ebay ones new in December. No 17-character
-- VIN starts "0000": a seller's form pads a short serial to fill its box, so the same car on another site never matches.
-- A few more hold a typed filler (seventeen ones, 12345671234567812; all 21 stored values starting 1234567 are filler).
--
-- vin_is_word(text) gains both shapes; the trigger trg_aa_a_refuse_word_vin already calls it on every write of vin.
-- refuse_word_vin() now lets a row keep the refused value it already has when a write repeats it: those 999 are corrected
-- one by one through correct_vehicle_vin, never blanked as a side effect of an unrelated re-read.
-- Changes two functions. No table, row, grant or trigger is changed.
SET statement_timeout = '60s';
SET lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.vin_is_word(p_vin text)
RETURNS boolean LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
  SELECT coalesce(btrim(p_vin) <> '' AND (
    p_vin !~ '[0-9]'
    OR upper(btrim(p_vin)) ~ '^((SC|FL|PA)[0-9]+)?[A-Z][0-9]+([.][0-9]+)?BOS$'
    OR upper(btrim(p_vin)) ~ '^(BILL ?OF ?SALE|SOLD ?ON ?B|NO ?VIN|NO ?TITLE)'
    OR btrim(p_vin) ~ '^0000.{13}$'
    OR btrim(p_vin) ~ '^([0-9])\1{7,}$'
    OR btrim(p_vin) ~ '^1234567'
  ), false)
$$;
COMMENT ON FUNCTION public.vin_is_word(text) IS
  'True when a vin value is a word, a bill-of-sale marker, a "no VIN" note, a typed filler (one digit repeated, a counting run) or a serial zero-padded to 17, not a serial. Used by refuse_word_vin.';

CREATE OR REPLACE FUNCTION public.refuse_word_vin()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_kept text := NULL;
BEGIN
  IF coalesce(current_setting('app.vin_revert_ok', true), '') = 'on' THEN RETURN NEW; END IF;
  IF TG_OP = 'UPDATE' THEN
    IF NEW.vin = OLD.vin THEN RETURN NEW; END IF;
    IF NOT public.vin_is_word(OLD.vin) THEN v_kept := OLD.vin; END IF;
  END IF;
  INSERT INTO vin_revert_guard_log(vehicle_id, kept_vin, blocked_vin, app_writer, application_name, db_user, query_head, kind)
  VALUES (NEW.id, v_kept, NEW.vin, current_setting('app.writer', true), current_setting('application_name', true),
          session_user, left(current_query(), 500), 'not_a_serial');
  NEW.vin := v_kept;
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION public.refuse_word_vin() FROM PUBLIC, anon, authenticated;

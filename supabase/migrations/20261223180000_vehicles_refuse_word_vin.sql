-- vehicles.vin never takes a word.
--
-- Measured 2026-12-23: 408 cars held a vin with no digit in it ("ROADART" on 109, "SEEMS", "HTTPS") or an auction
-- house's bill-of-sale marker ("FL26S22BOS"). The 364 that were neither deleted nor merged were set back to unknown with
-- correct_vehicle_vin. guard_vin_supersession_revert cannot keep them so: it returns when OLD.vin is null, and extractors
-- fill blank columns.
--
-- vin_is_word(text): the rule. No serial, chassis number or plate-derived id on file is made of letters only.
-- refuse_word_vin(): BEFORE INSERT OR UPDATE OF vin; keeps the vin the car had, else null, and logs to
-- vin_revert_guard_log (kind 'not_a_serial'). The row itself always lands. The WHEN clause keeps every other write free.
SET statement_timeout = '60s';
SET lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.vin_is_word(p_vin text)
RETURNS boolean LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
  SELECT coalesce(btrim(p_vin) <> '' AND (
    p_vin !~ '[0-9]'
    OR upper(btrim(p_vin)) ~ '^((SC|FL|PA)[0-9]+)?[A-Z][0-9]+([.][0-9]+)?BOS$'
    OR upper(btrim(p_vin)) ~ '^(BILL ?OF ?SALE|SOLD ?ON ?B|NO ?VIN|NO ?TITLE)'
  ), false)
$$;
COMMENT ON FUNCTION public.vin_is_word(text) IS
  'True when a vin value is a word, a bill-of-sale marker or a "no VIN" note, not a serial. Used by refuse_word_vin.';

CREATE OR REPLACE FUNCTION public.refuse_word_vin()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_kept text := NULL;
BEGIN
  IF coalesce(current_setting('app.vin_revert_ok', true), '') = 'on' THEN RETURN NEW; END IF;
  IF TG_OP = 'UPDATE' AND NOT public.vin_is_word(OLD.vin) THEN v_kept := OLD.vin; END IF;
  INSERT INTO vin_revert_guard_log(vehicle_id, kept_vin, blocked_vin, app_writer, application_name, db_user, query_head, kind)
  VALUES (NEW.id, v_kept, NEW.vin, current_setting('app.writer', true), current_setting('application_name', true),
          session_user, left(current_query(), 500), 'not_a_serial');
  NEW.vin := v_kept;
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION public.refuse_word_vin() FROM PUBLIC, anon, authenticated;
COMMENT ON FUNCTION public.refuse_word_vin() IS
  'Trigger on vehicles: a vin that is a word is not stored; the prior vin stays, and the refusal is logged in vin_revert_guard_log.';

-- Sorts before trg_aa_guard_vin_supersession_revert and trg_enforce_vin_uniqueness, so both see the cleaned value.
DROP TRIGGER IF EXISTS trg_aa_a_refuse_word_vin ON public.vehicles;
CREATE TRIGGER trg_aa_a_refuse_word_vin
  BEFORE INSERT OR UPDATE OF vin ON public.vehicles
  FOR EACH ROW WHEN (public.vin_is_word(NEW.vin))
  EXECUTE FUNCTION public.refuse_word_vin();

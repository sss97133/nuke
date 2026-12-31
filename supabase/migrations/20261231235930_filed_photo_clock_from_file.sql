-- guardrail-allow(testimony-write): capture_clock_backfill_apply: the live writer of 20261115121000, redefined with its one change of exif_data and taken_at; every row it changes is logged first with what it held and put back by capture_clock_backfill_revert
-- A filed photo, or one that already has a clock, takes the time its own file states.
--
-- capture_clock_backfill_apply wrote only unfiled rows with no clock. A photo can be on a car with the time it was
-- uploaded, with the camera's local time stored as if it were UTC, or with the time of another file of the same name; its
-- file states the real one. Such a row is corrected when the file gives its zone (OffsetTimeOriginal), so nothing is
-- assumed: the function works the instant out from the two values itself and refuses a clock that is not that one.
-- Without a zone in the file these rows stay as they are. Personal and sensitive photos are never touched.
-- Same log and same undo: select capture_clock_backfill_revert('<run>', false);
-- Producer: scripts/photo-pipeline/capture_clock_from_file.py --filed
-- Down: supabase/rollbacks/20261231235930_filed_photo_clock_from_file_down.sql
BEGIN;
SET LOCAL lock_timeout = '5s';

DO $$
BEGIN
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.capture_clock_backfill_apply(uuid,uuid,timestamptz,jsonb,boolean)'::regprocedure)
     <> '7262c119ceb49585bd6ca99d4e3bc95d' THEN
    RAISE EXCEPTION 'capture_clock_backfill_apply drifted from 20261115121000; refusing';
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.capture_clock_backfill_apply(
  p_run uuid, p_image uuid, p_clock timestamptz, p_keys jsonb, p_set_taken_at boolean)
RETURNS jsonb LANGUAGE plpgsql SET search_path = public AS $function$
DECLARE
  r record;
  v_src text := p_keys -> 'capture_clock' ->> 'source';
  v_dto text := p_keys ->> 'DateTimeOriginal';
  v_stated timestamptz;  -- the instant the file states, only when it gives its zone
BEGIN
  -- camera originals: a DateTimeOriginal from the file's EXIF IFD (file_exif). Make is optional.
  -- screenshots and edited graphics that only have XMP dates, and any guessed clock, are not written.
  IF p_run IS NULL OR p_clock IS NULL OR v_src IS DISTINCT FROM 'file_exif'
     OR NOT (p_keys ? 'DateTimeOriginal')
     OR (p_keys -> 'capture_clock' ->> 'run_id') IS DISTINCT FROM p_run::text THEN
    RAISE EXCEPTION 'capture_clock_backfill_apply: bad arguments';
  END IF;
  IF v_dto ~ '^[0-9]{4}:[0-9]{2}:[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}$' AND (p_keys ->> 'OffsetTimeOriginal') ~ '^[+-][0-9]{2}:[0-9]{2}$' THEN
    v_stated := (replace(left(v_dto, 10), ':', '-') || substr(v_dto, 11) || (p_keys ->> 'OffsetTimeOriginal'))::timestamptz;
    -- the file may add a fraction of the second
    IF p_clock < v_stated OR p_clock >= v_stated + interval '1 second' THEN
      RAISE EXCEPTION 'capture_clock_backfill_apply: the clock is not the one the file states';
    END IF;
  END IF;
  SELECT id, exif_data, taken_at, vehicle_id, coalesce(is_sensitive, false) AS sens, source, vision_gate_status::text AS gate
    INTO r FROM vehicle_images WHERE id = p_image FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('status', 'missing'); END IF;
  IF r.sens OR r.gate = 'rejected_personal' THEN
    RETURN jsonb_build_object('status', 'skipped_not_eligible');
  END IF;
  IF r.vehicle_id IS NOT NULL OR coalesce(r.exif_data ? 'DateTimeOriginal', false) THEN
    IF v_stated IS NULL OR v_stated > now() OR p_set_taken_at IS NOT TRUE
       OR r.source NOT IN ('user_upload', 'owner_upload', 'drop-folder', 'image_intake', 'iphoto', 'hd_archive', 'ssd_blast') THEN
      RETURN jsonb_build_object('status', 'skipped_not_eligible');
    END IF;
    IF abs(extract(epoch FROM (r.taken_at - p_clock))) <= 120 THEN
      RETURN jsonb_build_object('status', 'already_right');
    END IF;
  ELSIF r.source NOT IN ('user_upload', 'owner_upload', 'drop-folder', 'image_intake') THEN
    RETURN jsonb_build_object('status', 'skipped_not_eligible');
  END IF;
  INSERT INTO capture_clock_backfill_log (run_id, image_id, prior_exif, prior_taken_at, new_clock, clock_source, set_taken_at)
  VALUES (p_run, p_image, r.exif_data, r.taken_at, p_clock, v_src, coalesce(p_set_taken_at, false));
  UPDATE vehicle_images
     SET exif_data = coalesce(exif_data, '{}'::jsonb) || (p_keys - 'capture_clock')
                     || jsonb_build_object('capture_clock', (p_keys -> 'capture_clock') || jsonb_build_object('at', now())),
         taken_at = CASE WHEN coalesce(p_set_taken_at, false) THEN p_clock ELSE taken_at END
   WHERE id = p_image;
  RETURN jsonb_build_object('status', 'written', 'set_taken_at', coalesce(p_set_taken_at, false));
END $function$;

COMMENT ON FUNCTION public.capture_clock_backfill_apply(uuid, uuid, timestamptz, jsonb, boolean) IS
  'Writes the camera clock read from a stored file onto its photo row, logged in capture_clock_backfill_log and undone per run by capture_clock_backfill_revert. An unfiled row with no clock takes a file DateTimeOriginal. A filed row, or one that has a clock, is corrected only when the file also states its zone (OffsetTimeOriginal) and the two instants differ by more than two minutes; the function works the instant out from the file values and refuses any other. Personal and sensitive photos are skipped.';

COMMIT;

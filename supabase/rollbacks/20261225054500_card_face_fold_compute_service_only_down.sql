-- Undo 20261225054500: execute on the card-face fold is open to PUBLIC again, as before it.
BEGIN;
SET LOCAL lock_timeout = '5s';
GRANT EXECUTE ON FUNCTION public.vehicle_card_face_fold_compute(uuid[]) TO PUBLIC, anon, authenticated;
COMMIT;

-- Undo of 20261231193700_photo_file_place_every_photo: photos are no longer put in line by their id, and what waits without an account leaves the line.
--
-- Kept on purpose, because files without their place are in the store: clean_etag and photo_first_etag that asks it, the empty accounts on records that
-- have none, and the bodies of keep, settle and to_rows, which act on the rows of 20261231142300 as they did before.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';
DROP FUNCTION IF EXISTS public.photo_file_place_line_up_photos(uuid[]);
DELETE FROM public.photo_file_place_work WHERE user_id IS NULL AND state = 'waiting';
COMMIT;

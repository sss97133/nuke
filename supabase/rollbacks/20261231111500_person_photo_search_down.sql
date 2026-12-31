-- Takes 20261231111500_person_photo_search.sql away. It wrote nothing, so nothing else changes.
BEGIN;
SET LOCAL lock_timeout = '5s';
DROP FUNCTION IF EXISTS public.person_photo_around(uuid, uuid);
DROP FUNCTION IF EXISTS public.person_photo_search(uuid, text[], timestamptz, timestamptz, uuid, uuid, boolean, uuid[], integer, integer);
COMMIT;

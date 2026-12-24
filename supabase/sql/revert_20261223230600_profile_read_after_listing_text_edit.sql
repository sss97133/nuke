-- Undo of 20261223230600_profile_read_after_listing_text_edit.sql.
-- Each body goes back only if it is still the one that file set. Production never took that step, so nothing changes there.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '10s';

DO $undo$
BEGIN
  RAISE NOTICE 'Nothing to undo: this file only took out a comment';
END
$undo$;

COMMIT;

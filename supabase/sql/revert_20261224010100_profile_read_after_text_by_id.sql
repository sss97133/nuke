-- Undo of 20261224010100_profile_read_after_text_by_id.sql.
-- Each body goes back only if it is still the one that file set. Production never took that step, so nothing changes there.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '10s';

DO $undo$
BEGIN
  RAISE NOTICE 'Nothing to undo: this file only put back the body 20261223235930 had kept';
END
$undo$;

COMMIT;

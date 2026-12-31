-- Undo of 20261230141500_done_checks_registered_needs.sql: the row stops being counted. Its readings stay.
BEGIN;
SET LOCAL lock_timeout = '5s';
UPDATE public.done_checks SET closed_at = now(), closed_reason = 'The migration that added it was rolled back.'
 WHERE key = 'registered-needs-met' AND closed_at IS NULL;
COMMIT;

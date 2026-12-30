-- Undo of 20261230121700_done_checks_merged_sales_villa_calendars.sql: the two rows stop being counted. Their readings stay.
BEGIN;
SET LOCAL lock_timeout = '5s';
UPDATE public.done_checks SET closed_at = now(), closed_reason = 'The migration that added it was rolled back.'
 WHERE key IN ('bat-sales-on-the-kept-car', 'sbh-villa-calendars-read-again') AND closed_at IS NULL;
COMMIT;

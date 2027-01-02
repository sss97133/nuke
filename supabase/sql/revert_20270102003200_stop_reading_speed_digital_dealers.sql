-- Undo 20270102003200_stop_reading_speed_digital_dealers: read the feeds it turned off again.
BEGIN;
SET LOCAL statement_timeout = '10s';
SET LOCAL lock_timeout = '5s';
UPDATE public.listing_feeds SET enabled = true, last_error = NULL, updated_at = now()
 WHERE source_slug IN ('gr_auto_gallery', 'vanguard_motors', 'streetside_classics') AND NOT enabled AND last_error LIKE 'off 2027-01-02: %';
COMMIT;

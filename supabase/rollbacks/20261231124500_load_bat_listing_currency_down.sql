-- Removes the two functions. Rows they loaded stay in the register: take a run out first with unload_bat_listing_currency(run_id).
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '30s';
DROP FUNCTION IF EXISTS public.load_bat_listing_currency(jsonb, text);
DROP FUNCTION IF EXISTS public.unload_bat_listing_currency(text);
COMMIT;

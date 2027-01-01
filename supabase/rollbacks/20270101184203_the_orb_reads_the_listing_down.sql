-- The orb goes back to what the page tells it. The page shows its old line when the read is gone.
SET lock_timeout = '5s';
DROP FUNCTION IF EXISTS public.listing_read(uuid, integer);
DROP TABLE IF EXISTS public.listing_fact_words;

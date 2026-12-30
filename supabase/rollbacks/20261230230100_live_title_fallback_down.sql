-- Undo 20261230230100_live_title_fallback.sql: both readers look at vehicles.title only.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
DO $down$
BEGIN
  EXECUTE replace(pg_get_functiondef('public.market_pulse_live()'::regprocedure),
    'coalesce(bound.title,v.title,v.listing_title) title', 'coalesce(bound.title,v.title) title');
  EXECUTE replace(pg_get_functiondef('public.market_pulse_live_build()'::regprocedure),
    'COALESCE(v.title, v.listing_title) AS title,', 'v.title,');
END $down$;
COMMIT;

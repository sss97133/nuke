-- Reverts 20261209012000_card_zone_gates.sql (two new tables, one view, two new functions; nothing else touched).
BEGIN;
SET LOCAL lock_timeout = '5s';
DROP FUNCTION IF EXISTS public.card_zone_coverage(uuid[]);
DROP FUNCTION IF EXISTS public.card_zone_readiness(uuid[]);
DROP VIEW IF EXISTS public.brand_marks;
DROP TABLE IF EXISTS public.card_venue_marks;
DROP TABLE IF EXISTS public.card_zone_requirements;
COMMIT;

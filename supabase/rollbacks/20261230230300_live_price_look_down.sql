-- Undo 20261230230300_live_price_look.sql. The rows exist only here: copy them first if any were changed.
SET lock_timeout = '5s';
DROP FUNCTION IF EXISTS public.live_price_look();
DROP TABLE IF EXISTS public.live_price_look_rule, public.live_price_look_measure;
RESET lock_timeout;

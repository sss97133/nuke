-- Undo 20261230230300_live_price_look.sql. The rows exist only here: copy them first if any were changed.
SET lock_timeout = '5s';
DROP FUNCTION IF EXISTS public.live_price_look();
DROP FUNCTION IF EXISTS public.live_price_value(timestamptz, numeric, numeric, timestamptz, numeric, text);
DROP TABLE IF EXISTS public.live_price_look_rule, public.live_price_look_measure, public.live_price_value_rule;
DO $registry$ BEGIN
  IF to_regclass('public.reference_table_registry') IS NOT NULL THEN
    DELETE FROM public.reference_table_registry WHERE table_name IN ('live_price_look_rule', 'live_price_look_measure', 'live_price_value_rule');
  END IF;
END $registry$;
RESET lock_timeout;

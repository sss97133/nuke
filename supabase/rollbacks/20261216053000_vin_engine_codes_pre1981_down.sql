-- Rollback for 20261216053000_vin_engine_codes_pre1981.sql: removes the decode function, the rows that migration added and its CHECK.
-- Rows are matched on what the migration wrote (rule key, cited_on 2026-12-16, the pages it cites); older rows are untouched.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '50s';
DROP FUNCTION IF EXISTS public.vin_engine_decode_v1(text, integer, text, text);
DELETE FROM public.vehicle_decode_rules
WHERE rule_key IN ('vin_engine_char', 'hp_rating_basis') AND cited_on = DATE '2026-12-16' AND source_kind = 'secondary'
  AND qualifiers ? 'quote';
ALTER TABLE public.vehicle_decode_rules DROP CONSTRAINT IF EXISTS vehicle_decode_rules_vin_engine_char_shape;
COMMIT;

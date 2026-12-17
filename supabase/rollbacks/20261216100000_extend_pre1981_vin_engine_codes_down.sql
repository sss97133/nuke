-- Rollback for 20261216100000_extend_pre1981_vin_engine_codes.sql: removes only the rows that migration added.
-- Those rows carry qualifiers.gb27 = true; the #5055 rows and older rows are untouched. The decode function is not changed.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '50s';
DELETE FROM public.vehicle_decode_rules
WHERE rule_key IN ('vin_engine_char', 'no_engine_char') AND qualifiers ->> 'gb27' = 'true';
COMMIT;

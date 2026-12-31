-- Revert 20261231005200_listing_kind_karts_and_furniture: the row stays, inactive. Rows the insert trigger marked while it
-- was active carry its id in origin_metadata ->> 'listing_kind_rule_id'; correct_vehicle_sale_provenance_batch sets them back.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
UPDATE public.listing_kind_rules SET active = false
 WHERE created_by = 'listing_kind_karts_and_furniture_20261231005200' AND active;
COMMIT;

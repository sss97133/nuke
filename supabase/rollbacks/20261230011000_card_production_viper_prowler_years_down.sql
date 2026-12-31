-- Reverts 20261230011000_card_production_viper_prowler_years.sql: removes the rows it added (reviews first) and nothing else.
BEGIN;
DELETE FROM private.card_production_scope_reviews r USING public.vehicle_production_data p
 WHERE p.id = r.production_row_id AND p.verified_by = 'production-census-20261230';
DELETE FROM public.vehicle_production_data p WHERE p.verified_by = 'production-census-20261230';
COMMIT;

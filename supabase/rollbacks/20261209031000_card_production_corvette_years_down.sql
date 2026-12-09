-- Reverts 20261209031000_card_production_corvette_years.sql: removes the rows it added (reviews first) and nothing else.
BEGIN;
DELETE FROM private.card_production_scope_reviews r USING public.vehicle_production_data p
 WHERE p.id = r.production_row_id AND p.verified_by = 'card-zone-gaps-20261209' AND p.source_url = 'https://www.corvsport.com/corvette-research/corvette-production-numbers/';
DELETE FROM public.vehicle_production_data p
 WHERE p.verified_by = 'card-zone-gaps-20261209' AND p.source_url = 'https://www.corvsport.com/corvette-research/corvette-production-numbers/';
COMMIT;

-- Rollback for 20261209070000_card_make_marks_batch2.sql
BEGIN;
DELETE FROM public.vehicle_visual_assets
WHERE catalogue = 'vehicle-identities' AND role = 'make' AND era_basis = 'evidenced'
  AND (make, file_path, year_start) IN (
    ('Honda', '/stacks/makes/honda-wordmark.svg', 2010),
    ('Ram', '/stacks/makes/ram-wordmark-2009-commons.svg', 2010));
COMMIT;

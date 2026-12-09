-- Rollback for 20261209060000_card_make_marks_batch1.sql
BEGIN;
DELETE FROM public.vehicle_visual_assets
WHERE catalogue = 'vehicle-identities' AND role = 'make' AND era_basis = 'evidenced'
  AND (make, file_path, year_start) IN (
    ('Jeep', '/stacks/makes/jeep-wordmark.svg', 2008),
    ('Ram', '/stacks/makes/ram-wordmark-2009-commons.svg', 2021),
    ('Nissan', '/stacks/makes/nissan-logo-2020-commons.svg', 2023),
    ('Hyundai', '/stacks/makes/hyundai-logo-commons.svg', 2020),
    ('Honda', '/stacks/makes/honda-wordmark.svg', 2002));
COMMIT;

-- Rollback for 20261209120000_volvo_wordmark_retire.sql (makes the old Volvo mark live again for 2025+ Volvos)
BEGIN;
UPDATE public.vehicle_visual_assets
SET retired_at = NULL,
    notes = replace(notes, ' RETIRED 2026-12-09: not Volvo''s current wordmark (volvocars.com/us header shows thin widely spaced capitals; ink IoU 0.35 against this mark).', '')
WHERE catalogue = 'cardog-wordmarks' AND role = 'make' AND make = 'Volvo'
  AND file_path = '/stacks/makes/volvo-wordmark.svg' AND era_basis = 'current_at_pin';
COMMIT;

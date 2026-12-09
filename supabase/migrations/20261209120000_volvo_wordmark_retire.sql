-- The cardog 'volvo-wordmark' row (current_at_pin, 2025 onward) is the old heavy blue Volvo lettering.
-- volvocars.com/us (headless Chrome, 2026-12-09) shows Volvo's current wordmark as thin, widely spaced capitals
-- (header element volvo-spread-wordmark.svg; element screenshot sha256 4328ebc6c0fd29cbc38fd2ec7370de54a861aac0353859d46ae022d98bb6affd);
-- ink IoU against the stored mark is 0.35. Clear fail: retired (retired_at), not deleted.
BEGIN;
UPDATE public.vehicle_visual_assets
SET retired_at = now(),
    notes = coalesce(notes, '') || ' RETIRED 2026-12-09: not Volvo''s current wordmark (volvocars.com/us header shows thin widely spaced capitals; ink IoU 0.35 against this mark).'
WHERE catalogue = 'cardog-wordmarks' AND role = 'make' AND make = 'Volvo'
  AND file_path = '/stacks/makes/volvo-wordmark.svg' AND era_basis = 'current_at_pin' AND retired_at IS NULL;
COMMIT;

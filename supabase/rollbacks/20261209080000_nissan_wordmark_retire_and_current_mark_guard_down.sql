-- Rollback for 20261209080000_nissan_wordmark_retire_and_current_mark_guard.sql
-- (restoring the Nissan row makes the wrong pre-2020 mark live again for 2025+ Nissans; use only if the guard itself breaks writes)
BEGIN;
DROP TRIGGER IF EXISTS vehicle_visual_assets_current_mark_guard ON public.vehicle_visual_assets;
DROP FUNCTION IF EXISTS public.vehicle_visual_assets_current_mark_guard();
DROP VIEW IF EXISTS public.vehicle_mark_current_unverified;
DROP TABLE IF EXISTS public.vehicle_mark_current_checks;
UPDATE public.vehicle_visual_assets
SET retired_at = NULL,
    notes = replace(notes, ' RETIRED 2026-12-09: this is the pre-2020 Nissan lettering (0.956 on a 2015 Nissan brochure, 0.38 against nissanusa.com 2023-2026 header logo); it is not Nissan''s current mark.', '')
WHERE catalogue = 'cardog-wordmarks' AND role = 'make' AND make = 'Nissan' AND file_path = '/stacks/makes/nissan-wordmark.svg';
COMMIT;

-- Revert 20261231101500_org_image_work_order_group: drops the group key and its trigger. The body before it could not save
-- a work-order photo at all, so it is not put back.
BEGIN;
DROP TRIGGER IF EXISTS trg_bundle_work_order_images ON public.organization_images;
DROP FUNCTION IF EXISTS public.bundle_org_images_into_work_orders();
ALTER TABLE public.organization_images DROP COLUMN IF EXISTS work_order_group_id;
COMMIT;

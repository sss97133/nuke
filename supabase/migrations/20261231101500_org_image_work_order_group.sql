-- org_image_work_order_group: a work-order photo can be saved again, and names the photo its group formed around.
--
-- WHY. bundle_org_images_into_work_orders() wrote organization_images.metadata, a column the table does not have. It ran
-- before every insert of a photo marked is_sensitive + 'work_order' and always set NEW.metadata, so each such insert
-- failed with 42703. The newest row of the table is from 2025-12-06; 3 of its rows are work-order photos (read 2026-12-31).
--
-- CHANGE. The group is a key, not a value in jsonb: work_order_group_id -> organization_images.id. The trigger runs after
-- the insert, because a row cannot be pointed at before it exists; it sorts after trg_auto_create_contractor_contribution,
-- so the contribution it counts on is there. The match rule is unchanged: same organization, same person, within 24 hours,
-- within 100 m when the new photo has a place, 20 at most. acos() gets a value held to -1..1, as rounding can pass 1.
--
-- NOT CHANGED. The 3 stored rows, every grant, and the paid analysis trigger, which reads other categories only.
-- REVERT. supabase/sql/revert_20261231101500_org_image_work_order_group.sql.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

ALTER TABLE public.organization_images
  ADD COLUMN IF NOT EXISTS work_order_group_id uuid REFERENCES public.organization_images(id) ON DELETE SET NULL;
COMMENT ON COLUMN public.organization_images.work_order_group_id IS
  'The work-order photo this one was grouped with: the last to arrive of a set by one person for one organization within 24 hours (and 100 m, when it has a place). That photo points at itself. Written by bundle_org_images_into_work_orders. Blank: not a work-order photo, or stored before 2026-12-31. A guess from time and place, not a statement that the photos show one job.';
CREATE INDEX IF NOT EXISTS organization_images_work_order_group_idx
  ON public.organization_images (work_order_group_id) WHERE work_order_group_id IS NOT NULL;

CREATE OR REPLACE FUNCTION public.bundle_org_images_into_work_orders()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_count integer;
BEGIN
  UPDATE public.organization_images o
     SET work_order_group_id = NEW.id
   WHERE o.id = NEW.id
      OR o.id IN (
        SELECT s.id FROM public.organization_images s
         WHERE s.organization_id = NEW.organization_id
           AND s.user_id = NEW.user_id
           AND s.is_sensitive AND s.sensitivity_type = 'work_order'
           AND s.id <> NEW.id
           AND abs(extract(epoch FROM (s.taken_at - NEW.taken_at))) < 86400
           AND (NEW.latitude IS NULL OR NEW.longitude IS NULL OR
                6371000 * acos(least(1, greatest(-1,
                  cos(radians(NEW.latitude)) * cos(radians(s.latitude)) * cos(radians(s.longitude) - radians(NEW.longitude))
                  + sin(radians(NEW.latitude)) * sin(radians(s.latitude))))) < 100)
         ORDER BY s.taken_at DESC, s.id
         LIMIT 20);
  GET DIAGNOSTICS v_count = ROW_COUNT;

  IF v_count > 1 THEN
    UPDATE public.contractor_work_contributions c
       SET metadata = jsonb_set(coalesce(c.metadata, '{}'::jsonb), '{bundled_images_count}', to_jsonb(v_count))
     WHERE c.source_image_id = NEW.id;
  END IF;
  RETURN NULL;
END;
$function$;
COMMENT ON FUNCTION public.bundle_org_images_into_work_orders() IS
  'Groups a new work-order photo with its neighbours in time and place (organization_images.work_order_group_id). SECURITY DEFINER because it reads latitude and longitude, which callers do not hold (20261125093500).';
REVOKE ALL ON FUNCTION public.bundle_org_images_into_work_orders() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_bundle_work_order_images ON public.organization_images;
CREATE TRIGGER trg_bundle_work_order_images AFTER INSERT ON public.organization_images FOR EACH ROW
  WHEN (new.is_sensitive = true AND new.sensitivity_type = 'work_order'::text)
  EXECUTE FUNCTION public.bundle_org_images_into_work_orders();
COMMIT;

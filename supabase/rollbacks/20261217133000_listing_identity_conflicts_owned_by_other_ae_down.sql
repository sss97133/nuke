-- Reverts 20261217133000: restores the conflict_kind CHECK without 'listing_url_owned_by_other_ae' and the earlier
-- page_vin comment.
-- The cited rows are kept, never deleted: rows of run listing_url_xveh_probe_v1_20261217 are retired first (216 live
-- rows on prod as of 2026-12-17), because the restored CHECK is validated against every existing row.
SET lock_timeout = '20s';
SET statement_timeout = '30s';

UPDATE public.vehicle_listing_identity_conflicts
   SET retired_at = now(), retired_reason = 'rollback'
 WHERE conflict_kind = 'listing_url_owned_by_other_ae' AND retired_at IS NULL;

-- The CHECK covers retired rows too, so the narrower CHECK can be restored only when no row of the new kind is left
-- (none exist unless rows were inserted after this rollback's retire step, or the retire was skipped). Otherwise the
-- wider CHECK stays and a notice says so; nothing is deleted.
DO $narrow$
BEGIN
  IF EXISTS (SELECT 1 FROM public.vehicle_listing_identity_conflicts WHERE conflict_kind = 'listing_url_owned_by_other_ae') THEN
    RAISE NOTICE 'listing_url_owned_by_other_ae rows remain (retired); keeping the wider conflict_kind CHECK';
    RETURN;
  END IF;
  ALTER TABLE public.vehicle_listing_identity_conflicts DROP CONSTRAINT IF EXISTS vehicle_listing_identity_conflicts_conflict_kind_check;
  ALTER TABLE public.vehicle_listing_identity_conflicts ADD CONSTRAINT vehicle_listing_identity_conflicts_conflict_kind_check
    CHECK (conflict_kind = ANY (ARRAY['page_vin_on_other_vehicle','page_vin_differs_unheld']));
END
$narrow$;
COMMENT ON COLUMN public.vehicle_listing_identity_conflicts.page_vin IS NULL;

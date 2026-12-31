-- Allow conflict kind 'listing_url_owned_by_other_ae' on public.vehicle_listing_identity_conflicts.
--
-- WHY. vehicles.listing_url can hold a listing link that belongs to another vehicle's auction_events record, where
-- the two vehicles carry different VINs. The watchdog's cross-vehicle probe recorded 216 such cited conflicts on
-- prod under run listing_url_xveh_probe_v1_20261217 (161 Barrett-Jackson, 29 PCARMARKET, 18 Mecum, 8 BaT), and
-- widened the CHECK and the page_vin comment on prod by hand first (2026-12-17). This records that change in the
-- repo, exactly as prod reads, so a fresh database matches prod. No rows are written here.
-- Every statement is idempotent: on prod it drops and re-adds the same CHECK and sets the same comment.
-- Source: nuke-strategy/migration_20261217_listing_identity_conflicts_owned_by_other_ae.sql.
-- Revert: supabase/rollbacks/20261217133000_listing_identity_conflicts_owned_by_other_ae_down.sql.
SET lock_timeout = '20s';
SET statement_timeout = '30s';

ALTER TABLE public.vehicle_listing_identity_conflicts DROP CONSTRAINT IF EXISTS vehicle_listing_identity_conflicts_conflict_kind_check;
ALTER TABLE public.vehicle_listing_identity_conflicts ADD CONSTRAINT vehicle_listing_identity_conflicts_conflict_kind_check
  CHECK (conflict_kind = ANY (ARRAY['page_vin_on_other_vehicle','page_vin_differs_unheld','listing_url_owned_by_other_ae']));
COMMENT ON COLUMN public.vehicle_listing_identity_conflicts.page_vin IS 'VIN shown by the listing page or, for listing_url_owned_by_other_ae, the VIN of holder_vehicle_id (the vehicle whose auction_event owns the URL).';

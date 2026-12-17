-- Record the watchdog's prod-only table public.vehicle_listing_identity_conflicts and function
-- public.vehicle_listing_url_is_conflicted in the repo (applied on prod 2026-12-17 03:23 AST).
--
-- WHY. vehicles.listing_url / discovery_url can hold ANOTHER vehicle's listing (importer overwrite pattern, see
-- listing_identity_overwrite_history_v1_20261215). There was no first-class concept for it; evidence lived only as
-- jsonb tags on field_evidence. This table records each cited conflict; readers must not treat a conflicted URL as
-- this vehicle's listing (use vehicle_listing_url_is_conflicted()). The watchdog applied
-- nuke-strategy/migration_20261217_vehicle_listing_identity_conflicts_v1.sql on prod by hand, outside the repo.
--
-- WHAT. The table, indexes, RLS and function exactly as they read on prod. Every statement is idempotent
-- (IF NOT EXISTS / CREATE OR REPLACE), so applying it on prod changes nothing. The 411 rows of run
-- bj_lot_page_vin_crawl_v1_20261217 are prod data and are not replayed here: the source file's backfill ends in a
-- placeholder id list and is not executable SQL.
-- Revert: supabase/rollbacks/20261217084000_vehicle_listing_identity_conflicts_down.sql.
SET lock_timeout = '20s';
SET statement_timeout = '30s';

CREATE TABLE IF NOT EXISTS public.vehicle_listing_identity_conflicts (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  vehicle_id uuid NOT NULL REFERENCES public.vehicles(id) ON DELETE CASCADE,
  url_field text NOT NULL CHECK (url_field IN ('listing_url','discovery_url')),
  url text NOT NULL,
  holder_vehicle_id uuid REFERENCES public.vehicles(id) ON DELETE SET NULL,
  evidence_id uuid REFERENCES public.field_evidence(id) ON DELETE SET NULL,
  page_vin text,
  record_vin text,
  conflict_kind text NOT NULL CHECK (conflict_kind IN ('page_vin_on_other_vehicle','page_vin_differs_unheld')),
  rule text NOT NULL,
  run_id text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  retired_at timestamptz,
  retired_reason text,
  UNIQUE (vehicle_id, url_field, url, run_id)
);
CREATE INDEX IF NOT EXISTS vlic_vehicle_live_idx ON public.vehicle_listing_identity_conflicts (vehicle_id) WHERE retired_at IS NULL;
CREATE INDEX IF NOT EXISTS vlic_holder_idx ON public.vehicle_listing_identity_conflicts (holder_vehicle_id) WHERE holder_vehicle_id IS NOT NULL;
ALTER TABLE public.vehicle_listing_identity_conflicts ENABLE ROW LEVEL SECURITY;
COMMENT ON TABLE public.vehicle_listing_identity_conflicts IS 'Cited cases where a vehicles URL field holds a listing that belongs to a different vehicle (lot-page VIN mismatch). Retire, never delete.';
CREATE OR REPLACE FUNCTION public.vehicle_listing_url_is_conflicted(p_vehicle_id uuid, p_url text)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO 'public' AS $f$
  SELECT EXISTS (SELECT 1 FROM public.vehicle_listing_identity_conflicts c
                 WHERE c.vehicle_id = p_vehicle_id AND c.url = p_url AND c.retired_at IS NULL)
$f$;


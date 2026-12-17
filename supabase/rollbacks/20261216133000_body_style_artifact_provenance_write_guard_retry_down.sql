-- Rollback for 20261216133000_body_style_artifact_provenance_write_guard_retry.sql (same as the 20261216130000 rollback).
-- Rollback for 20261216130000_body_style_artifact_provenance_write_guard.sql.
-- Drops the vehicles write guard and the provenance trigger/columns. Restores the cab row's previous reason text.
-- Does not touch vehicles rows or the artifact rows themselves (those belong to 20261216123000's rollback).
BEGIN;
SET LOCAL lock_timeout = '20s';
SET LOCAL statement_timeout = '50s';

DROP TRIGGER IF EXISTS trg_vehicles_body_style_artifact_guard ON public.vehicles;
DROP FUNCTION IF EXISTS public.vehicles_body_style_artifact_guard();
DROP TRIGGER IF EXISTS body_style_nameplate_artifacts_provenance_fill ON public.body_style_nameplate_artifacts;
DROP FUNCTION IF EXISTS public.body_style_nameplate_artifacts_provenance_fill();
ALTER TABLE public.body_style_nameplate_artifacts ALTER COLUMN provenance_kind DROP NOT NULL;
ALTER TABLE public.body_style_nameplate_artifacts DROP CONSTRAINT IF EXISTS body_style_nameplate_artifacts_provenance_kind_chk;
ALTER TABLE public.body_style_nameplate_artifacts DROP CONSTRAINT IF EXISTS body_style_nameplate_artifacts_provenance_cited_chk;
ALTER TABLE public.body_style_nameplate_artifacts DROP CONSTRAINT IF EXISTS body_style_nameplate_artifacts_provenance_ref_chk;
ALTER TABLE public.body_style_nameplate_artifacts DROP COLUMN IF EXISTS provenance_kind;
ALTER TABLE public.body_style_nameplate_artifacts DROP COLUMN IF EXISTS provenance_ref;

UPDATE public.body_style_nameplate_artifacts
   SET reason = 'A pickup cab configuration (crew, club, quad, king, single, double, extended, custom cab; cab plus; chassis cab) is a closed truck cab, not a cabriolet. Bring a Trailer lot pages for such trucks carry "convertible" only in site navigation and other lots'' links (checked 2026-12-16: 1966 Ford F-100 Custom Cab lot 21,900; 2004 Ford F-350 Lariat Crew Cab lot 105,973). Models naming an open body keep it (genuine_pattern).'
 WHERE run_id = 'body_style_pickup_cab_motorcycle_artifacts_v1_20261216'
   AND body_style_pattern = '^convertible$';

COMMIT;

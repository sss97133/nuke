-- Retry of 20261216130000_body_style_artifact_provenance_write_guard.sql, whose deploy (Supabase Deploy run 49813881759,
-- 2026-12-16 14:05Z) failed with "canceling statement due to lock timeout" while creating the guard trigger on vehicles
-- (lock_timeout 3 s). The transaction rolled back and nothing from it is live. That file is not retried by later pushes
-- (the deploy base advances past a run that reached its apply step), and re-dispatching it by name needs a workflow
-- dispatch this token cannot start (403). This file repeats it unchanged except for a longer lock_timeout (20 s, still
-- under the 50 s statement limit). Every statement is idempotent, so if 20261216130000 is ever dispatched later it is a
-- harmless re-apply.
-- Rollback: supabase/rollbacks/20261216133000_body_style_artifact_provenance_write_guard_retry_down.sql
BEGIN;
SET LOCAL lock_timeout = '20s';
SET LOCAL statement_timeout = '50s';

-- 1. Honest cause.
UPDATE public.body_style_nameplate_artifacts
   SET reason = 'A pickup cab configuration (crew, club, quad, king, single, double, extended, custom cab; cab plus; chassis cab) is a closed truck cab, not a cabriolet. Cause: extract-bat-core inferBodyStyleFromTitle() returned ''Convertible'' for any title matching \bcab\b (introduced 644bd0760, 2026-01-11; removed by 516a24c53, 2026-02-14); the covered rows were created 2026-01-11..2026-02-13. The BaT lot pages checked (1966 Ford F-100 Custom Cab lot 21,900; 2004 Ford F-350 Lariat Crew Cab lot 105,973) carry "convertible" only in site navigation and other lots'' links, so the recorded value has no support on the page. Models naming an open body keep it (genuine_pattern).'
 WHERE run_id = 'body_style_pickup_cab_motorcycle_artifacts_v1_20261216'
   AND body_style_pattern = '^convertible$';

-- 2. Provenance.
SELECT public.add_vocabulary_provenance('body_style_nameplate_artifacts', 'source_url');
UPDATE public.body_style_nameplate_artifacts
   SET provenance_kind = 'live_migration',
       provenance_ref = 'inserted live 2026-11-13..17 by uncommitted migrations (run_id ' || run_id || '); codified by supabase/migrations/20261216123000_body_style_nameplate_artifacts_enforce.sql'
 WHERE provenance_kind IS NULL AND run_id <> 'body_style_pickup_cab_motorcycle_artifacts_v1_20261216';
UPDATE public.body_style_nameplate_artifacts
   SET provenance_kind = 'repo_definition',
       provenance_ref = 'supabase/migrations/20261216123000_body_style_nameplate_artifacts_enforce.sql (INSERT of run_id body_style_pickup_cab_motorcycle_artifacts_v1_20261216); world fact cited by source_url'
 WHERE provenance_kind IS NULL AND run_id = 'body_style_pickup_cab_motorcycle_artifacts_v1_20261216';

CREATE OR REPLACE FUNCTION public.body_style_nameplate_artifacts_provenance_fill() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog, public AS $f$
BEGIN
  IF NEW.provenance_kind IS NULL AND NEW.source_url ~ '^https?://' THEN
    NEW.provenance_kind := 'source_document';
    NEW.provenance_ref := coalesce(NEW.provenance_ref, NEW.source_url);
  END IF;
  RETURN NEW;
END $f$;
DROP TRIGGER IF EXISTS body_style_nameplate_artifacts_provenance_fill ON public.body_style_nameplate_artifacts;
CREATE TRIGGER body_style_nameplate_artifacts_provenance_fill
  BEFORE INSERT ON public.body_style_nameplate_artifacts
  FOR EACH ROW EXECUTE FUNCTION public.body_style_nameplate_artifacts_provenance_fill();
ALTER TABLE public.body_style_nameplate_artifacts ALTER COLUMN provenance_kind SET NOT NULL;

-- 3. Write guard.
CREATE OR REPLACE FUNCTION public.vehicles_body_style_artifact_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog, public AS $f$
BEGIN
  IF NEW.body_style IS NULL THEN RETURN NEW; END IF;
  IF EXISTS (SELECT 1 FROM public.body_style_nameplate_artifacts a
              WHERE a.run_id = 'body_style_pickup_cab_motorcycle_artifacts_v1_20261216' AND a.retired_at IS NULL
                AND NEW.body_style ~* a.body_style_pattern
                AND coalesce(NEW.make, '') ~* a.make_pattern AND coalesce(NEW.model, '') ~* a.model_pattern
                AND (a.genuine_pattern IS NULL OR NOT coalesce(NEW.model, '') ~* a.genuine_pattern)) THEN
    NEW.body_style := NULL;
  END IF;
  RETURN NEW;
END $f$;
DROP TRIGGER IF EXISTS trg_vehicles_body_style_artifact_guard ON public.vehicles;
CREATE TRIGGER trg_vehicles_body_style_artifact_guard
  BEFORE INSERT OR UPDATE OF body_style, make, model ON public.vehicles
  FOR EACH ROW EXECUTE FUNCTION public.vehicles_body_style_artifact_guard();
COMMENT ON FUNCTION public.vehicles_body_style_artifact_guard() IS
  'Stores NULL instead of a vehicles.body_style that a live body_style_nameplate_artifacts row of run body_style_pickup_cab_motorcycle_artifacts_v1_20261216 identifies as an artifact (cab pickup recorded Convertible, Suzuki GSX / Honda CT70 recorded Coupe), so no extractor can record it again.';

COMMIT;

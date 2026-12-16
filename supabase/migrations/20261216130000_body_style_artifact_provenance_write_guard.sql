-- Body-style artifacts, critique follow-up (GB-29): honest cause, provenance, and a write guard so the artifact cannot recur.
--
-- Critique: /workspace/nuke-strategy/gb29-critique.md (2026-12-16). Follows 20261216123000 (#5089), which codifies
-- body_style_nameplate_artifacts, registers it, adds the three cited rows and queues their vehicles through the
-- trigram-indexed queue_body_style_artifact_recompute().
--
-- 1. Cause. The cab row's reason said BaT lot pages carry "convertible" only in site navigation. The pages do, but that is
--    not what wrote the value. extract-bat-core inferBodyStyleFromTitle() returned 'Convertible' for a title matching
--    \bcab\b from 644bd0760 (2026-01-11) until 516a24c53 (2026-02-14) removed it. The 576 cab rows were created
--    2026-01-11..2026-02-13, and field_extraction_log shows bat-simple-extract extracted no body_style for 429 of them.
--    The reason now says so. Wikipedia "Pickup_truck" stays the citation for the world fact (a crew/club/custom cab is a
--    closed cab).
-- 2. Provenance. provenance_kind / provenance_ref (add_vocabulary_provenance, 20261216061000) on source_url:
--    the 23 legacy rows were inserted by live migrations never committed -> live_migration; the three rows added by
--    20261216123000 -> repo_definition. A BEFORE INSERT trigger fills provenance for later rows: repo_definition is not
--    assumed; a new row with an outside source_url is source_document.
-- 3. Recurrence. A BEFORE INSERT OR UPDATE OF body_style, make, model trigger on vehicles stores NULL instead of a
--    body_style that a live artifact row of this run identifies as an artifact (recorded_body_style_effective()). It is
--    limited to this run's rows, so the 23 legacy artifacts keep their current write behaviour. Existing rows are not
--    rewritten: vehicles.body_style stays as recorded, and the artifact governs the canonical taxonomy.
--    vehicles.body_style -> NULL is not a deletion of user data; it only applies to future writes of an artifact value.
-- No recompute is queued here: 20261216123000 queues the covered vehicles.
-- Rollback: supabase/rollbacks/20261216130000_body_style_artifact_provenance_write_guard_down.sql
BEGIN;
SET LOCAL lock_timeout = '3s';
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
COMMIT;

-- 3. Write guard, in its own transaction: vehicle writes read body_style_nameplate_artifacts (trg_set_vehicle_canonical_taxonomy),
--    so waiting for a vehicles lock while holding the ALTER TABLE lock above would block the writers being waited for.
BEGIN;
SET LOCAL statement_timeout = '110s';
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
-- No DROP TRIGGER first: it takes ACCESS EXCLUSIVE on vehicles even when the trigger is absent, and readers hold
-- ACCESS SHARE there almost continuously (24 of 25 samples on 2026-12-16, the oldest 170 s), so deploy runs 49813881759
-- and 49820123173 both hit the 3 s lock timeout on it. CREATE OR REPLACE TRIGGER takes only SHARE ROW EXCLUSIVE, which
-- readers do not block; writers do, so take it in short tries (same pattern as 20261210013000).
DO $$
BEGIN
  FOR i IN 1..25 LOOP
    BEGIN
      PERFORM set_config('lock_timeout', '2s', true);
      CREATE OR REPLACE TRIGGER trg_vehicles_body_style_artifact_guard
        BEFORE INSERT OR UPDATE OF body_style, make, model ON public.vehicles
        FOR EACH ROW EXECUTE FUNCTION public.vehicles_body_style_artifact_guard();
      RETURN;
    EXCEPTION WHEN lock_not_available THEN
      PERFORM pg_sleep(1);
    END;
  END LOOP;
  RAISE EXCEPTION 'trg_vehicles_body_style_artifact_guard: no lock on vehicles after 25 tries';
END
$$;
COMMENT ON FUNCTION public.vehicles_body_style_artifact_guard() IS
  'Stores NULL instead of a vehicles.body_style that a live body_style_nameplate_artifacts row of run body_style_pickup_cab_motorcycle_artifacts_v1_20261216 identifies as an artifact (cab pickup recorded Convertible, Suzuki GSX / Honda CT70 recorded Coupe), so no extractor can record it again.';

COMMIT;

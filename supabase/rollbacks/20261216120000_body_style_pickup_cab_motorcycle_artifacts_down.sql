-- Rollback for 20261216120000_body_style_pickup_cab_motorcycle_artifacts.sql.
-- Retires (does not delete) the three artifact rows and queues the same vehicles for recompute, so their canonical
-- taxonomy goes back to what the recorded body_style gives. Removes the pattern trigger, the two CHECKs and the
-- registry row with the columns it added. The table and recorded_body_style_effective() stay: they were live before.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '50s';

UPDATE public.body_style_nameplate_artifacts SET retired_at = now()
 WHERE run_id = 'body_style_pickup_cab_motorcycle_artifacts_v1_20261216' AND retired_at IS NULL;

DO $$ BEGIN
  IF to_regclass('public.vehicle_taxonomy_recompute_queue') IS NULL OR to_regclass('public.vehicles') IS NULL THEN RETURN; END IF;
  INSERT INTO public.vehicle_taxonomy_recompute_queue (vehicle_id, generation)
  SELECT v.id, s.generation
    FROM public.vehicles v CROSS JOIN public.vehicle_taxonomy_replay_state s
   WHERE s.id AND v.deleted_at IS NULL AND v.status IS DISTINCT FROM 'merged'
     AND v.body_style ~* '^(convertible|coupe)$'
     AND EXISTS (SELECT 1 FROM public.body_style_nameplate_artifacts a
                  WHERE a.run_id = 'body_style_pickup_cab_motorcycle_artifacts_v1_20261216'
                    AND v.body_style ~* a.body_style_pattern AND coalesce(v.make, '') ~* a.make_pattern
                    AND coalesce(v.model, '') ~* a.model_pattern
                    AND (a.genuine_pattern IS NULL OR NOT coalesce(v.model, '') ~* a.genuine_pattern))
  ON CONFLICT (vehicle_id) DO UPDATE SET next_due_at = now(), consecutive_failures = 0, last_error = NULL;
END $$;

DROP TRIGGER IF EXISTS body_style_nameplate_artifacts_validate ON public.body_style_nameplate_artifacts;
DROP FUNCTION IF EXISTS public.body_style_nameplate_artifacts_validate();
ALTER TABLE public.body_style_nameplate_artifacts DROP CONSTRAINT IF EXISTS body_style_nameplate_artifacts_source_url_http;
ALTER TABLE public.body_style_nameplate_artifacts DROP CONSTRAINT IF EXISTS body_style_nameplate_artifacts_reason_given;
ALTER TABLE public.body_style_nameplate_artifacts DROP CONSTRAINT IF EXISTS body_style_nameplate_artifacts_cited_chk;
ALTER TABLE public.body_style_nameplate_artifacts DROP COLUMN IF EXISTS cited_on;
ALTER TABLE public.body_style_nameplate_artifacts DROP COLUMN IF EXISTS source_kind;
DELETE FROM public.reference_table_registry WHERE table_name = 'body_style_nameplate_artifacts';

COMMIT;

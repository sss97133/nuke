-- Rollback for 20261216123000_body_style_nameplate_artifacts_enforce.sql.
-- Retires (does not delete) the three artifact rows. Re-queues the vehicles they covered (the function
-- matches retired rows too and stays in place for that reason), so their canonical taxonomy goes back to what the
-- recorded body_style gives. Removes the pattern trigger, the two CHECKs and the
-- registry row with the columns it added. The table and recorded_body_style_effective() stay: they were live before.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '50s';

UPDATE public.body_style_nameplate_artifacts SET retired_at = now()
 WHERE run_id = 'body_style_pickup_cab_motorcycle_artifacts_v1_20261216' AND retired_at IS NULL;

SELECT public.queue_body_style_artifact_recompute('body_style_pickup_cab_motorcycle_artifacts_v1_20261216')
 WHERE to_regclass('public.vehicle_taxonomy_recompute_queue') IS NOT NULL AND to_regclass('public.vehicles') IS NOT NULL;

DROP TRIGGER IF EXISTS body_style_nameplate_artifacts_validate ON public.body_style_nameplate_artifacts;
DROP FUNCTION IF EXISTS public.body_style_nameplate_artifacts_validate();
ALTER TABLE public.body_style_nameplate_artifacts DROP CONSTRAINT IF EXISTS body_style_nameplate_artifacts_source_url_http;
ALTER TABLE public.body_style_nameplate_artifacts DROP CONSTRAINT IF EXISTS body_style_nameplate_artifacts_reason_given;
ALTER TABLE public.body_style_nameplate_artifacts DROP CONSTRAINT IF EXISTS body_style_nameplate_artifacts_cited_chk;
ALTER TABLE public.body_style_nameplate_artifacts DROP COLUMN IF EXISTS cited_on;
ALTER TABLE public.body_style_nameplate_artifacts DROP COLUMN IF EXISTS source_kind;
DELETE FROM public.reference_table_registry WHERE table_name = 'body_style_nameplate_artifacts';

COMMIT;

-- Rollback for 20261215201500_claim_provenance.sql. Metadata-only drops; restores the pre-rule-2 unmapped-type check.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '50s';
DO $$ BEGIN
  IF to_regnamespace('cron') IS NOT NULL THEN
    PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'field-evidence-provenance-backfill';
  END IF;
END $$;
DELETE FROM public.platform_config WHERE config_key = 'field_evidence_provenance_backfill';
DROP FUNCTION IF EXISTS public.field_evidence_provenance_backfill_tick();
DROP TRIGGER IF EXISTS field_evidence_provenance ON public.field_evidence;
DROP FUNCTION IF EXISTS public.field_evidence_provenance();
DROP FUNCTION IF EXISTS public.field_evidence_independent_confirmations(uuid, text);
DROP FUNCTION IF EXISTS public.field_evidence_origin_key(uuid);
DROP FUNCTION IF EXISTS public.field_evidence_default_role(public.claim_provenance_role, text);
DROP FUNCTION IF EXISTS public.field_evidence_artifact_ref(uuid, uuid, uuid, jsonb);
CREATE OR REPLACE FUNCTION public.field_evidence_unmapped_source_types()
 RETURNS TABLE(raw_source_type text)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  with recursive t as (
    select min(source_type) s from field_evidence
    union all
    select (select min(source_type) from field_evidence where source_type > t.s) from t where t.s is not null)
  select s from t where s is not null
    and not exists (select 1 from field_evidence_source_type_map m where m.raw_source_type = t.s);
$function$;
-- Provisional map rows registered by the guard stay (they are real source types); review them as usual.
ALTER TABLE public.field_evidence_source_type_map DROP COLUMN IF EXISTS provenance_role;
ALTER TABLE public.field_evidence DROP COLUMN IF EXISTS provenance_role, DROP COLUMN IF EXISTS derived_from, DROP COLUMN IF EXISTS derived_from_source;
DROP TYPE IF EXISTS public.claim_provenance_role;
COMMIT;

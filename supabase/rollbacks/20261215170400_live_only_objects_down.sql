-- Rollback of 20261215170400_live_only_objects. assay_model_fold and the classified-asks-live-fold command are live definitions; their earlier
-- versions are in nuke-strategy/backup_assay_model_fold_20261214.sql and backup_cron825_command_20261214.sql.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '20s';
DO $d$ BEGIN IF to_regnamespace('cron') IS NOT NULL THEN PERFORM cron.unschedule('field-evidence-source-type-assay') WHERE EXISTS (SELECT 1 FROM cron.job WHERE jobname='field-evidence-source-type-assay'); END IF; END $d$;
DROP FUNCTION IF EXISTS public.assay_field_evidence_source_types();
DROP FUNCTION IF EXISTS public.vehicle_cohort_field_coverage(text,text,integer);
DROP INDEX IF EXISTS public.idx_auction_events_canonical_listing_url;
COMMIT;

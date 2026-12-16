-- Rollback for 20261215234500_cron_spread_outage_20261215.sql: restore the pre-change schedules, the 975 command, blocks 100 and max_active 25.
SELECT cron.alter_job(j.jobid, schedule := '29 * * * *') FROM cron.job j WHERE j.jobname = 'map-facts-recent';
SELECT cron.alter_job(j.jobid, schedule := '17 * * * *') FROM cron.job j WHERE j.jobname = 'photo-gps-location';
SELECT cron.alter_job(j.jobid, schedule := '27 * * * *') FROM cron.job j WHERE j.jobname = 'data-set-public-counts';
SELECT cron.alter_job(j.jobid, schedule := '47 * * * *') FROM cron.job j WHERE j.jobname = 'popup-make-stats-refresh';
SELECT cron.alter_job(j.jobid, schedule := '17 * * * *') FROM cron.job j WHERE j.jobname = 'mecum-reverify-corroborate';
SELECT cron.alter_job(j.jobid, schedule := '17 * * * *') FROM cron.job j WHERE j.jobname = 'pricing-v3-promote';
SELECT cron.alter_job(j.jobid, schedule := '17 * * * *') FROM cron.job j WHERE j.jobname = 'refresh-market-settling-days';
SELECT cron.alter_job(j.jobid, schedule := '17 * * * *') FROM cron.job j WHERE j.jobname = 'island-fold-stays';
SELECT cron.alter_job(j.jobid, schedule := '29 * * * *') FROM cron.job j WHERE j.jobname = 'popup-source-intel-refresh';
SELECT cron.alter_job(j.jobid, schedule := '* * * * *', command := $c$SET statement_timeout = '40s'; SET lock_timeout = '2s'; SELECT public.field_evidence_provenance_backfill_tick();$c$)
FROM cron.job j WHERE j.jobname = 'field-evidence-provenance-backfill';
UPDATE public.platform_config
   SET config_value = config_value || jsonb_build_object('blocks', 100, 'max_active', 25), updated_at = now()
 WHERE config_key = 'field_evidence_provenance_backfill';

-- Spread the hourly jobs that piled up at :17 (crash 22:17Z) and :29/:47/:27; make field-evidence-provenance-backfill cheap and steady.
-- Applied live 2026-12-15 23:4xZ during the outage-20261215 stabilization; re-running is idempotent.
-- Frequencies are unchanged; only the minute moves. Notes: /workspace/nuke-strategy/outage-20261215.md
SELECT cron.alter_job(j.jobid, schedule := '34 * * * *') FROM cron.job j WHERE j.jobname = 'map-facts-recent';  -- was '29 * * * *'
SELECT cron.alter_job(j.jobid, schedule := '26 * * * *') FROM cron.job j WHERE j.jobname = 'photo-gps-location';  -- was '17 * * * *'
SELECT cron.alter_job(j.jobid, schedule := '18 * * * *') FROM cron.job j WHERE j.jobname = 'data-set-public-counts';  -- was '27 * * * *'
SELECT cron.alter_job(j.jobid, schedule := '5 * * * *') FROM cron.job j WHERE j.jobname = 'popup-make-stats-refresh';  -- was '47 * * * *'
SELECT cron.alter_job(j.jobid, schedule := '20 * * * *') FROM cron.job j WHERE j.jobname = 'mecum-reverify-corroborate';  -- was '17 * * * *'
SELECT cron.alter_job(j.jobid, schedule := '55 * * * *') FROM cron.job j WHERE j.jobname = 'pricing-v3-promote';  -- was '17 * * * *'
SELECT cron.alter_job(j.jobid, schedule := '14 * * * *') FROM cron.job j WHERE j.jobname = 'refresh-market-settling-days';  -- was '17 * * * *'
SELECT cron.alter_job(j.jobid, schedule := '44 * * * *') FROM cron.job j WHERE j.jobname = 'island-fold-stays';  -- was '17 * * * *'
SELECT cron.alter_job(j.jobid, schedule := '3 * * * *') FROM cron.job j WHERE j.jobname = 'popup-source-intel-refresh';  -- was '29 * * * *'
-- field-evidence-provenance-backfill: every 30 s, 20 s timeout, skip while any client transaction is older than 2 min.
-- Overlap: pg_cron never runs one job twice at once, and the tick takes its config row FOR UPDATE SKIP LOCKED.
SELECT cron.alter_job(j.jobid, schedule := '30 seconds', command := $c$SET statement_timeout = '20s'; SET lock_timeout = '2s'; SELECT public.field_evidence_provenance_backfill_tick() WHERE NOT EXISTS (SELECT 1 FROM pg_stat_activity WHERE backend_type = 'client backend' AND pid <> pg_backend_pid() AND state <> 'idle' AND xact_start < now() - interval '2 minutes');$c$)
FROM cron.job j WHERE j.jobname = 'field-evidence-provenance-backfill';
UPDATE public.platform_config
   SET config_value = config_value || jsonb_build_object('blocks', 30, 'max_active', 15, 'blocks_changed_by', 'outage_20261215_cron_spread'),
       updated_at = now()
 WHERE config_key = 'field_evidence_provenance_backfill'
   AND ((config_value->>'blocks')::int <> 30 OR (config_value->>'max_active')::int <> 15);

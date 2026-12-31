-- Rollback of 20261231131500_failed_first_read_is_no_reading.sql: the former rule, no daily bound, the former room, and the daily
-- count is closed.
-- Readings made meanwhile stay: they are the photos' first readings.
BEGIN;
SET LOCAL lock_timeout = '5s';
CREATE OR REPLACE FUNCTION public.image_stage_legacy_version(p_stage text, p_meta jsonb)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$
  select case p_stage
    when 'classifier' then
      case when coalesce(p_meta #>> '{photo_pipeline,receipt,outcome}', '') = 'policy_skip'
                or jsonb_typeof(p_meta -> 'skipped') = 'string'
             then 'orchestrator-policy-skip'
           when coalesce(p_meta #>> '{classification,classifier_ok}', '') = 'false'
             then null
           when coalesce(p_meta #>> '{photo_pipeline,receipt,outcome}', '') = 'completed'
                or coalesce(p_meta #>> '{classification,classifier_ok}', '') = 'true'
             then 'orchestrator-receipt'
           when jsonb_typeof(p_meta -> 'classification') = 'object'
                and jsonb_typeof(p_meta #> '{classification,image_type}') = 'string'
                and btrim(p_meta #>> '{classification,image_type}') <> ''
                and jsonb_typeof(p_meta #> '{classification,confidence}') = 'number'
                and jsonb_typeof(p_meta -> 'pipeline_version') = 'string'
                and btrim(p_meta ->> 'pipeline_version') <> ''
             then 'legacy-' || btrim(p_meta ->> 'pipeline_version')
           else null end
    when 'deep_reading' then
      case when public.image_stage_legacy_evidence('deep_reading', p_meta, null, null) then 'legacy-byok-deep-analysis' end
    else null end
$function$;
COMMENT ON FUNCTION public.image_stage_legacy_version(text, jsonb) IS NULL;
UPDATE public.image_pipeline_stages SET daily_cap = NULL, live_min_reserved = 0 WHERE stage = 'classifier' AND daily_cap = 10000 AND live_min_reserved = 9800;
UPDATE public.platform_config SET config_value = jsonb_set(config_value, '{max_open}', '300') WHERE config_key = 'image_stage_reconciler' AND config_value -> 'max_open' = '500';
UPDATE public.done_checks SET closed_at = now(), closed_reason = 'The migration that added it was rolled back.'
 WHERE key = 'failed-first-readings-read-again' AND closed_at IS NULL;
COMMIT;

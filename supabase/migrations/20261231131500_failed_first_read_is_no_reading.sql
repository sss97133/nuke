-- A first reading that failed is not a reading (20261231131500).
--
-- WHAT BREAKS. The queue of first readings asks image_stage_legacy_version('classifier', vehicle_images.ai_scan_metadata) whether
-- a photo was read before the queue existed. Any stored classification with a type and a confidence counts. An earlier reader
-- wrote its own errors in that shape: type "other", a low confidence, "Classification failed: ..." as the description, and the
-- photo marked completed. Such a photo counts as read, so nothing reads it again, and search, filing and the car questions look
-- for words it does not have. 20261201201000 stopped landing the error text as a description and set the old rows aside; the
-- queue's rule stayed as it was.
--
-- WHAT CHANGES.
-- 1. image_stage_legacy_version(text, jsonb): a classification whose description is a failure
--    (photo_classifier_description_is_failed) names no version. image_stage_gaps then answers 'missing', and the queue's own walk
--    and enqueue_first_read take the photo. A photo closed by policy stays closed. No photo row is written here.
-- 2. image_pipeline_stages, row classifier: daily_cap 10000 with live_min_reserved 9960, so at most 40 old photos a day are read.
--    The reader runs on the owner's Claude plan, and a backlog without a bound has used that plan up before: the number
--    starts small, and a later migration raises it. New photos do not count against it: the reader itself starts at most 360
--    an hour, and takes one new and one old in turn. A photo put forward by name (enqueue_first_read) goes before the walk's.
-- 3. platform_config 'image_stage_reconciler'.max_open, 300 to 500: old photos get places of their own in the queue, also the named ones.
--    A new photo that finds the queue full goes to the metered reader (trigger_photo_pipeline_orchestrator), and an hour has
--    brought more than a hundred new photos. With this, new photos keep at least the 300 places they have today.
-- 4. done_checks 'failed-first-readings-read-again' counts what is left, once a day.
--
-- Tables touched: image_pipeline_stages (one row), platform_config (one row), done_checks (one row).
-- Contract: supabase/sql/test_failed_first_read.sql. Rollback: supabase/rollbacks/20261231131500_failed_first_read_is_no_reading_down.sql

DO $guard$
DECLARE v_have text;
BEGIN
  SELECT md5(p.prosrc) INTO v_have FROM pg_proc p WHERE p.oid = to_regprocedure('public.image_stage_legacy_version(text,jsonb)');
  IF v_have IS NULL OR v_have NOT IN ('14983fe5d168ca3606b4907c47de9da1', 'fa55aab51d3fc59694d2568de5f54c20') THEN
    RAISE EXCEPTION 'image_stage_legacy_version is not the body this was written on (%): rebuild on the live one', coalesce(v_have, 'missing');
  END IF;
  IF to_regprocedure('public.photo_classifier_description_is_failed(text)') IS NULL THEN
    RAISE EXCEPTION 'photo_classifier_description_is_failed (20261201201000) has to be there first';
  END IF;
END $guard$;

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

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
           -- the reader's own error, stored in the shape of a reading (20261231131500): nothing was read, the photo is due
           when public.photo_classifier_description_is_failed(p_meta #>> '{classification,description}') then null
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
COMMENT ON FUNCTION public.image_stage_legacy_version(text, jsonb) IS
  'Names the finished output a photo''s own metadata holds for a stage, or NULL when there is none. A classification whose description is a failure (photo_classifier_description_is_failed) is none: the photo is still due its first reading. A read, not a receipt. 20261113110000, 20261231131500.';

-- a number a person has set since stays
UPDATE public.image_pipeline_stages SET daily_cap = 10000, live_min_reserved = 9960 WHERE stage = 'classifier' AND daily_cap IS NULL;
UPDATE public.platform_config SET config_value = jsonb_set(config_value, '{max_open}', '500') WHERE config_key = 'image_stage_reconciler' AND config_value -> 'max_open' = '300';

INSERT INTO public.done_checks (key, expectation, count_sql, said_done_in) VALUES (
  'failed-first-readings-read-again',
  'Every photo whose first reading failed, and was counted as done, has been read again. How many a day: image_pipeline_stages, classifier.',
  $sql$SELECT count(*) FILTER (WHERE NOT EXISTS (SELECT 1 FROM public.image_descriptions g WHERE g.image_id = d.image_id AND g.description_type = 'classifier_v2' AND NOT g.is_superseded)) AS left_n, count(*) AS of_n
        FROM public.image_descriptions d JOIN public.vehicle_images v ON v.id = d.image_id
        WHERE d.description_type = 'classifier_v2_retired' AND public.photo_classifier_description_is_failed(d.description)
          AND v.user_id IS NOT NULL AND v.is_duplicate IS NOT TRUE AND v.is_sensitive IS NOT TRUE AND v.is_superseded IS NOT TRUE
          AND v.image_url ~ '^https?://' AND coalesce(v.vision_gate_status::text, '') <> 'rejected_personal'$sql$,
  'supabase/migrations/20261231131500_failed_first_read_is_no_reading.sql')
ON CONFLICT (key) DO NOTHING;
COMMIT;

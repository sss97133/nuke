-- Revert 20261210093100_model_text_decode. Run by hand only after a decision to back the decode out.
-- Readers first: re-run the previous bodies listed in 20261210093300 if that migration is live.
BEGIN;
SET LOCAL lock_timeout = '5s';
SELECT cron.unschedule('model-name-decode') WHERE EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'model-name-decode');
DROP FUNCTION IF EXISTS public.model_name_decode_tick_v1(integer);
DROP TABLE IF EXISTS public.model_name_decodes;
DROP FUNCTION IF EXISTS public.model_text_decode_v1(text[], text[], text[]);
DROP FUNCTION IF EXISTS public.model_text_strip_spans_v1(text, integer[], integer[]);
DROP FUNCTION IF EXISTS public.model_text_rules_version_v1();
-- rule rows are superseded, not deleted
UPDATE public.vehicle_decode_rules SET superseded_at = now(), superseded_by = id
 WHERE rule_key = 'model_text_token' AND superseded_at IS NULL;
UPDATE public.listing_kind_rules SET active = false WHERE created_by = 'model_text_decode_v1_20261210093100';
-- canonical_make_model_rules row (run_id model_text_decode_v1_20261210093100) and the canonical_models windows stay:
-- the vehicles they re-identified keep their superseded_rows trail; reverse them with resync_vehicle_canonical_make.
COMMIT;

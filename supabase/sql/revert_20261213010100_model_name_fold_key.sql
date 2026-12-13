-- Revert 20261213010100_model_name_fold_key. Run by hand only after a decision to back the fold key out.
-- 1. Re-run the model_text_rules_version_v1, model_text_decode_v1 and model_name_decode_tick_v1 bodies of
--    20261210093100_model_text_decode.sql (CREATE OR REPLACE), and its cron.schedule line (2,000 a tick).
-- 2. Then:
BEGIN;
SET LOCAL lock_timeout = '5s';
-- rule rows are superseded, not deleted
UPDATE public.vehicle_decode_rules SET superseded_at = now(), superseded_by = id
 WHERE rule_key = 'model_text_token' AND superseded_at IS NULL AND make IS NULL AND model IS NULL
   AND code IN ('DRIVETRAIN','PICKUP','SUV','SALOON','CAB','BED','LITRE_WORD','PREMIUM_PLUS','VIN','CHARITY','WITH_TRAILER');
DROP INDEX IF EXISTS public.model_name_decodes_fold_key;
ALTER TABLE public.model_name_decodes DROP COLUMN IF EXISTS fold_key, DROP COLUMN IF EXISTS sub_model_decoded;
COMMIT;
-- 3. The tick re-decodes every name under the restored rules version (sub_model and sub_model_key come back per name).

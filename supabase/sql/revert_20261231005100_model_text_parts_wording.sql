-- Revert 20261231005100_model_text_parts_wording. The row is superseded, not deleted; the ticks decode every name and vehicle
-- again under the changed rules version.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';
UPDATE public.vehicle_decode_rules SET superseded_at = now(), superseded_by = id
 WHERE rule_key = 'model_text_token' AND code = 'PARTS_WORDING' AND superseded_at IS NULL;
COMMIT;

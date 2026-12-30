-- Revert 20261231005100_model_text_not_a_tribute. The rows are superseded, not deleted; the ticks decode every name and vehicle
-- again under the changed rules version.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';
UPDATE public.vehicle_decode_rules SET superseded_at = now(), superseded_by = id
 WHERE rule_key = 'model_text_token' AND cited_on = DATE '2026-12-30' AND superseded_at IS NULL
   AND (code IN ('PARTS_WORDING', 'STYLE_EDITION', 'CHALLENGER_RR') OR code LIKE '%\_REPLICA');
COMMIT;

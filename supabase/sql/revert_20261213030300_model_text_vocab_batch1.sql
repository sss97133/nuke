-- Revert 20261213030300_model_text_vocab_batch1. Run by hand only after a decision to back these vocabularies out.
-- Rule rows are superseded, not deleted; the tick re-folds every name under the changed rules version.
BEGIN;
SET LOCAL lock_timeout = '5s';
UPDATE public.vehicle_decode_rules SET superseded_at = now(), superseded_by = id
 WHERE rule_key = 'model_text_token' AND superseded_at IS NULL AND cited_on = DATE '2026-12-12'
   AND ((make = 'Ferrari' AND model = '250 GT') OR (make = 'Mercedes-Benz' AND model = 'SL') OR (make = 'Ford' AND model = 'GT') OR (make = 'Shelby' AND model = 'Cobra') OR (make = 'Ford' AND model = 'Bronco') OR (make = 'Chevrolet' AND model = 'Chevelle') OR (make = 'Dodge' AND model = 'Challenger') OR (make = 'Ferrari' AND model = '275') OR (make = 'Toyota' AND model = 'Land Cruiser') OR (make = 'Porsche' AND model = '356') OR (make IS NULL AND code = 'TRIBUTE_SPACED'));
COMMIT;

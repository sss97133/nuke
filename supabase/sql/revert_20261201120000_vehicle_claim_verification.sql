-- Revert 20261201120000_vehicle_claim_verification.
-- 1. Revert any stored verdict runs first (each backs its rows up into vehicle_claim_verdicts_backup):
--      SELECT public.vehicle_claim_verdicts_revert_v1(run_id) FROM public.vehicle_claim_verdict_runs WHERE status = 'applied';
-- 2. Then run this file. The polarity rule rows go, so the next fold re-admits the lettering / reference spans
--    (model_fold_logic_key hashes code_reading_polarity_rules, so the fold re-derives once).
-- vehicle_claim_verdicts_backup is kept (rename or drop it by hand once it is not needed).
begin;
set local lock_timeout = '5s';
DROP FUNCTION IF EXISTS public.vehicle_claim_verdicts_revert_v1(text);
DROP FUNCTION IF EXISTS public.vehicle_claim_verdicts_produce_v1(uuid[], text, boolean, text);
DROP FUNCTION IF EXISTS public.verify_vehicle_claims_v1(uuid);
DROP FUNCTION IF EXISTS public.verify_vehicle_claim(uuid, text);
DROP FUNCTION IF EXISTS public.vehicle_claim_evidence_v1(uuid, text);
DROP FUNCTION IF EXISTS public.code_reading_origin_text_v1(uuid);
DROP FUNCTION IF EXISTS public.evidence_origin_kind_v1(text, integer, integer);
DROP FUNCTION IF EXISTS public.claim_text_span_polarity_v1(text, integer, integer, boolean);
DROP VIEW IF EXISTS public.spec_reference_identifiers;
DO $r$ BEGIN
  IF EXISTS (SELECT 1 FROM public.vehicle_claim_verdicts) THEN
    RAISE EXCEPTION 'vehicle_claim_verdicts still has rows: revert the runs first (step 1)';
  END IF;
END $r$;
DROP TABLE IF EXISTS public.vehicle_claim_verdicts;
DROP TABLE IF EXISTS public.vehicle_claim_verdict_runs;
DROP TABLE IF EXISTS public.vehicle_claim_components;
DROP TABLE IF EXISTS public.vehicle_claim_definitions;
DROP TABLE IF EXISTS public.claim_component_text_patterns;
DROP TABLE IF EXISTS public.claim_mention_polarity_rules;
DROP TABLE IF EXISTS public.evidence_origin_kind_rules;
DELETE FROM public.code_reading_polarity_rules
 WHERE rule_key IN ('unestablished_before', 'negation_after_real', 'lettering_before', 'lettering_after', 'reference_after');
ALTER TABLE public.code_reading_polarity_rules DROP CONSTRAINT IF EXISTS code_reading_polarity_rules_polarity_check;
ALTER TABLE public.code_reading_polarity_rules ADD CONSTRAINT code_reading_polarity_rules_polarity_check
  CHECK (polarity IN ('negated', 'changed_from', 'candidates'));
commit;

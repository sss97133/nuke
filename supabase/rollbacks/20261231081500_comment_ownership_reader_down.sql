-- Undo 20261231081500_comment_ownership_reader.sql: the reader, its rules and their columns go. If a later migration lands claims with it, undo that one first.
-- The key ownership_relation stays, marked deprecated: validate_ownership_claim then admits no new claim, and rows that carry the key keep it. Both proposals stay as the record.
BEGIN;
SET LOCAL lock_timeout = '5s';
DROP FUNCTION IF EXISTS public.stated_ownership_claims(text, date, boolean, integer);
DROP FUNCTION IF EXISTS public.may_state_ownership(text);
DROP FUNCTION IF EXISTS public.stated_tenure(text, date, text, integer);
DROP FUNCTION IF EXISTS public.stated_days(text, date);
DROP FUNCTION IF EXISTS public.stated_length(text);
DROP FUNCTION IF EXISTS public.exact_source_words(text, text);
DROP FUNCTION IF EXISTS public.squeeze_blanks(text);
DELETE FROM public.evidence_claim_patterns WHERE claim_kind = 'ownership_relation';
ALTER TABLE public.evidence_claim_patterns DROP CONSTRAINT IF EXISTS evidence_claim_patterns_ownership_rule_check;
DROP INDEX IF EXISTS public.evidence_claim_patterns_rule_key_active;
ALTER TABLE public.evidence_claim_patterns
  DROP COLUMN IF EXISTS rule_key, DROP COLUMN IF EXISTS speaker, DROP COLUMN IF EXISTS rank,
  DROP COLUMN IF EXISTS refuse_pattern, DROP COLUMN IF EXISTS refuse_within, DROP COLUMN IF EXISTS needs_window;
COMMENT ON TABLE public.evidence_claim_patterns IS NULL;
DELETE FROM public.schema_proposal_quote_rules WHERE category = 'provenance';
UPDATE public.observation_properties SET namespace = 'deprecated', deprecated_at = now() WHERE property_key = 'ownership_relation' AND namespace <> 'deprecated';
COMMIT;

-- Rollback for 20261216050000_gm_truck_rule_corrections.sql.
-- Restores the previous rule rows, the previous validator, the K5 decode tokens, the derived nomenclature facts
-- and identity-candidate confidences from the provenance stored by the migration, and returns both rule tables
-- to grandfathered status.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '50s';

-- enforced constraints off before citations are cleared
ALTER TABLE public.model_year_rules DROP CONSTRAINT IF EXISTS model_year_rules_cited_chk;
ALTER TABLE public.model_drivetrain_rules DROP CONSTRAINT IF EXISTS model_drivetrain_rules_cited_chk;
ALTER TABLE public.model_year_rules ALTER COLUMN citation DROP NOT NULL;
ALTER TABLE public.model_drivetrain_rules ALTER COLUMN citation DROP NOT NULL;
ALTER TABLE public.model_year_rules DROP COLUMN IF EXISTS cited_on;
ALTER TABLE public.model_year_rules DROP COLUMN IF EXISTS source_kind;
ALTER TABLE public.model_drivetrain_rules DROP COLUMN IF EXISTS cited_on;
ALTER TABLE public.model_drivetrain_rules DROP COLUMN IF EXISTS source_kind;

-- derived nomenclature facts
UPDATE public.vehicle_nomenclature n
   SET driven_wheels = n.facts->'correction_20261216'->'previous'->>'driven_wheels',
       drive_type = n.facts->'correction_20261216'->'previous'->>'drive_type',
       series = n.facts->'correction_20261216'->'previous'->>'series',
       facts = (n.facts - 'correction_20261216' - 'driven_wheels' - 'drive_type' - 'series')
               || CASE WHEN jsonb_typeof(n.facts->'correction_20261216'->'previous'->'facts_driven_wheels') = 'object' THEN jsonb_build_object('driven_wheels', n.facts->'correction_20261216'->'previous'->'facts_driven_wheels') ELSE '{}'::jsonb END
               || CASE WHEN jsonb_typeof(n.facts->'correction_20261216'->'previous'->'facts_drive_type') = 'object' THEN jsonb_build_object('drive_type', n.facts->'correction_20261216'->'previous'->'facts_drive_type') ELSE '{}'::jsonb END
               || CASE WHEN jsonb_typeof(n.facts->'correction_20261216'->'previous'->'facts_series') = 'object' THEN jsonb_build_object('series', n.facts->'correction_20261216'->'previous'->'facts_series') ELSE '{}'::jsonb END,
       updated_at = now()
 WHERE n.facts ? 'correction_20261216';

-- identity candidates
UPDATE public.vehicle_identity_candidates c
   SET confidence = (SELECT (e->>'previous_confidence')::numeric FROM jsonb_array_elements(c.evidence) e WHERE e->>'kind' = 'correction_20261216' LIMIT 1),
       evidence = (
         SELECT jsonb_agg(
           CASE WHEN e->>'kind' = 'drivetrain' THEN
             jsonb_set(e, '{rules}', (SELECT jsonb_agg((rr - 'corrected') || CASE WHEN rr ? 'corrected' THEN jsonb_build_object('result', 'conflict') ELSE '{}'::jsonb END) FROM jsonb_array_elements(e->'rules') rr))
           ELSE e END)
         FROM jsonb_array_elements(c.evidence) e WHERE e->>'kind' <> 'correction_20261216')
 WHERE EXISTS (SELECT 1 FROM jsonb_array_elements(c.evidence) e WHERE e->>'kind' = 'correction_20261216');

-- decode tokens
DELETE FROM public.vehicle_decode_rules
 WHERE rule_key = 'truck_text_token' AND code = 'k5' AND make = 'Chevrolet' AND year_min = 1970 AND year_max = 1991;
UPDATE public.vehicle_decode_rules SET year_max = 1991
 WHERE rule_key = 'truck_text_token' AND code = 'k5' AND make = 'Chevrolet' AND year_min = 1969 AND year_max = 1969;
UPDATE public.vehicle_decode_rules
   SET value = value || '{"drive_type":"K","driven_wheels":"4WD"}'::jsonb, citation_locator = NULL
 WHERE rule_key = 'truck_text_token' AND code = 'k5' AND make = 'GMC' AND superseded_at IS NULL;

-- validator
CREATE OR REPLACE FUNCTION public.validate_vehicle_cascading(p_vehicle_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
DECLARE
  v RECORD;
  issues JSONB := '[]'::JSONB;
  corrections JSONB := '[]'::JSONB;
  rule RECORD;
  new_model TEXT;
  suggested TEXT;
BEGIN
  SELECT * INTO v FROM vehicles WHERE id = p_vehicle_id;
  IF v IS NULL THEN
    RETURN jsonb_build_object('error', 'Vehicle not found');
  END IF;
  
  -- Check model-drivetrain rules
  FOR rule IN 
    SELECT * FROM model_drivetrain_rules 
    WHERE make = v.make AND v.model ~ model_pattern
  LOOP
    IF v.drivetrain IS NOT NULL AND NOT (v.drivetrain = ANY(rule.allowed_drivetrains)) THEN
      issues := issues || jsonb_build_object(
        'type', 'model_drivetrain_mismatch',
        'field', 'model',
        'current_model', v.model,
        'current_drivetrain', v.drivetrain,
        'allowed_drivetrains', rule.allowed_drivetrains,
        'message', rule.notes
      );
      
      IF rule.auto_correct AND rule.correction_model_prefix IS NOT NULL THEN
        new_model := rule.correction_model_prefix || substring(v.model from 2);
        corrections := corrections || jsonb_build_object(
          'field', 'model',
          'from', v.model,
          'to', new_model,
          'reason', 'Drivetrain ' || v.drivetrain || ' requires ' || rule.correction_model_prefix || '-series'
        );
      END IF;
    END IF;
  END LOOP;
  
  -- Check model-year rules with directional suggestions
  FOR rule IN
    SELECT * FROM model_year_rules
    WHERE make = v.make AND model = v.model
  LOOP
    IF v.year IS NOT NULL THEN
      -- Year is BEFORE valid range
      IF v.year < rule.year_start THEN
        suggested := rule.suggested_model_before;
        issues := issues || jsonb_build_object(
          'type', 'model_year_mismatch',
          'field', 'model',
          'direction', 'before',
          'current_model', v.model,
          'current_year', v.year,
          'valid_years', rule.year_start || '-' || rule.year_end,
          'suggested_model', suggested,
          'message', rule.notes
        );
        
        IF rule.action = 'correct' AND suggested IS NOT NULL THEN
          corrections := corrections || jsonb_build_object(
            'field', 'model',
            'from', v.model,
            'to', suggested,
            'reason', 'Year ' || v.year || ' is before ' || rule.year_start || '; use ' || suggested
          );
        END IF;
        
      -- Year is AFTER valid range
      ELSIF v.year > rule.year_end THEN
        suggested := rule.suggested_model_after;
        issues := issues || jsonb_build_object(
          'type', 'model_year_mismatch',
          'field', 'model',
          'direction', 'after',
          'current_model', v.model,
          'current_year', v.year,
          'valid_years', rule.year_start || '-' || rule.year_end,
          'suggested_model', suggested,
          'message', rule.notes
        );
        
        IF rule.action = 'correct' AND suggested IS NOT NULL THEN
          corrections := corrections || jsonb_build_object(
            'field', 'model',
            'from', v.model,
            'to', suggested,
            'reason', 'Year ' || v.year || ' is after ' || rule.year_end || '; use ' || suggested
          );
        END IF;
      END IF;
    END IF;
  END LOOP;
  
  RETURN jsonb_build_object(
    'vehicle_id', p_vehicle_id,
    'make', v.make,
    'model', v.model,
    'year', v.year,
    'drivetrain', v.drivetrain,
    'issues', issues,
    'corrections', corrections,
    'is_valid', jsonb_array_length(issues) = 0
  );
END;
$function$;

-- drivetrain rules
UPDATE public.model_drivetrain_rules
   SET allowed_drivetrains = ARRAY['4WD','4x4','AWD',NULL], notes = 'K5 Blazer is always 4WD', citation = NULL
 WHERE make = 'CHEVROLET' AND model_pattern = '^K5 Blazer';
UPDATE public.model_drivetrain_rules SET model_pattern = '^K[0-9]'
 WHERE model_pattern = '^K(?:[0-46-9]([^0-9]|$)|[0-9]{2})';

-- year rules
UPDATE public.model_year_rules SET year_end = 1987, notes = model || ' valid 1960-1987; 1988+ use ' || suggested_model, citation = NULL
 WHERE make = 'CHEVROLET' AND model IN ('C10','C20','C30','K10','K20','K30');
UPDATE public.model_year_rules SET year_end = 1998,
       notes = CASE model WHEN 'C1500' THEN 'C1500 valid 1988-1998; pre-1988 use C10; 1999+ use Silverado' WHEN 'K1500' THEN 'K1500 valid 1988-1998; pre-1988 use K10; 1999+ use Silverado' WHEN 'C2500' THEN 'C2500 valid 1988-1998; pre-1988 use C20' ELSE 'K2500 valid 1988-1998; pre-1988 use K20' END,
       citation = NULL
 WHERE make = 'CHEVROLET' AND model IN ('C1500','C2500','K1500','K2500');
UPDATE public.model_year_rules SET year_start = 1988, year_end = 1998, action = 'correct',
       suggested_model_before = CASE model WHEN 'C1500' THEN 'C10' ELSE 'K10' END,
       notes = CASE model WHEN 'C1500' THEN 'C1500 valid 1988-1998; pre-1988 was C1500 but designated differently' ELSE 'K1500 valid 1988-1998; pre-1988 use K10' END,
       citation = NULL
 WHERE make = 'GMC' AND model IN ('C1500','K1500');
UPDATE public.model_year_rules SET year_start = 1999, notes = 'Sierra name started 1999', citation = NULL
 WHERE make = 'GMC' AND model = 'Sierra';
UPDATE public.model_year_rules SET year_start = 1999, notes = 'Silverado name started 1999', citation = NULL
 WHERE make = 'CHEVROLET' AND model = 'Silverado';

ALTER TABLE public.model_year_rules DROP CONSTRAINT IF EXISTS model_year_rules_name_kind_chk;
ALTER TABLE public.model_year_rules DROP COLUMN IF EXISTS name_kind;
ALTER TABLE public.model_year_rules DROP COLUMN IF EXISTS model_line_from;

UPDATE public.reference_table_registry
   SET status = 'debt', citation_column = 'citation',
       reason = 'citation column added 2026-12-16: 14 of 16 rows are uncited because no repo INSERT or page read names them; reference_table_citation_audit() gives the live count. Enforce once it is 0.'
 WHERE table_name = 'model_year_rules';
UPDATE public.reference_table_registry
   SET status = 'debt', citation_column = 'citation',
       reason = 'citation column added 2026-12-16: 1 of 7 rows are uncited because no repo INSERT or page read names them; reference_table_citation_audit() gives the live count. Enforce once it is 0.'
 WHERE table_name = 'model_drivetrain_rules';

COMMIT;

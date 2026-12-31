-- Rollback of 20261216110000_cite_enforce_vehicle_decode_rules.sql: drop the provenance trigger, function, CHECKs and
-- columns from vehicle_decode_rules, and return its registry row to the previous state (enforced on citation_class, reason NULL).
-- Citations themselves are not touched by the migration, so none are restored.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '50s';

DROP TRIGGER IF EXISTS trg_vehicle_decode_rules_provenance ON public.vehicle_decode_rules;
DROP FUNCTION IF EXISTS public.vehicle_decode_rules_provenance_fill();

ALTER TABLE public.vehicle_decode_rules
  DROP CONSTRAINT IF EXISTS vehicle_decode_rules_provenance_cited_chk,
  DROP CONSTRAINT IF EXISTS vehicle_decode_rules_provenance_kind_chk;
ALTER TABLE public.vehicle_decode_rules
  DROP COLUMN IF EXISTS provenance_ref,
  DROP COLUMN IF EXISTS provenance_kind;

UPDATE public.reference_table_registry
   SET status = 'enforced', kind = 'world_fact', citation_column = 'citation_class', reason = NULL
 WHERE table_name = 'vehicle_decode_rules';

COMMIT;

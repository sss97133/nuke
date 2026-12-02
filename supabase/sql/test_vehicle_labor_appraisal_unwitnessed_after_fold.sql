-- Disposable PG17: labor_unwitnessed_v1 applied AFTER labor_fold_v1 (production order). The computation lives in
-- vehicle_labor_appraisal_compute(uuid) by then; the migration patches it there, leaves the stored-fold reader alone,
-- keeps the compute's service-only grant, and is idempotent. Synthetic rows only (the fold contract's fixture).
\set ON_ERROR_STOP on
\ir test_vehicle_labor_appraisal_fold.sql
\ir ../migrations/20261125110500_labor_unwitnessed.sql
\ir ../migrations/20261125110500_labor_unwitnessed.sql
DO $$
DECLARE c text := pg_get_functiondef('public.vehicle_labor_appraisal_compute(uuid)'::regprocedure);
BEGIN
  PERFORM public.assert(position('''unwitnessed_purchase''' IN c) = 0 AND position('labor_unwitnessed_v1' IN c) > 0
                        AND position('vehicle_labor_appraisal/20261125110500.1' IN c) > 0, 'compute patched');
  PERFORM public.assert(position('labor_unwitnessed_v1' IN pg_get_functiondef('public.vehicle_labor_appraisal(uuid)'::regprocedure)) = 0
                        AND position('labor_fold_v1' IN pg_get_functiondef('public.vehicle_labor_appraisal(uuid)'::regprocedure)) > 0,
                        'the reader is still the stored-fold reader');
  PERFORM public.assert(NOT has_function_privilege('anon', 'public.vehicle_labor_appraisal_compute(uuid)', 'EXECUTE'),
                        'anon still cannot call the compute');
  PERFORM public.assert(NOT EXISTS (SELECT 1 FROM public.labor_evidence_grade_policy WHERE counts_in = 'unwitnessed_purchase'), 'policy renamed');
END $$;
\echo labor_unwitnessed_after_fold: ok

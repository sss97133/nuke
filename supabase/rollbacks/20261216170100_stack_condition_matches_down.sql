-- Revert after returning callers to the unchanged three-argument summary.
BEGIN;
SET LOCAL lock_timeout='1s';
SET LOCAL statement_timeout='8s';
DROP FUNCTION public.photo_work_proof_read(uuid,date,date,jsonb);
DROP FUNCTION public.stack_match_cohorts(jsonb,jsonb);
DROP FUNCTION public.stack_match_conditions(jsonb,text[],text[]);
NOTIFY pgrst, 'reload schema';
COMMIT;

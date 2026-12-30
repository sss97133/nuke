-- Operator script, not a migration. Run after 20261230235700_model_alias_buckets.sql is live, outside auction closing hours.
-- One batch a run, as service_role; repeat until it returns 0 corrected. Each vehicle goes through
-- correct_vehicle_identity's normalized_model_only scope: production's normalizer decides the value, the prior value is
-- kept in superseded_rows, and year, make and model are not touched. About 23,500 vehicles on 2026-12-30.
-- psql -v batch=200 -v after=00000000-0000-0000-0000-000000000000 -f this file; pass the printed last_id as the next after.
BEGIN;
SET LOCAL statement_timeout = '55s';
SET LOCAL lock_timeout = '3s';
WITH candidate AS MATERIALIZED (
  SELECT v.id, v.year, v.make, v.model, v.normalized_model
    FROM public.vehicles v
   WHERE v.id > :'after'::uuid AND v.deleted_at IS NULL AND v.model IS NOT NULL
     AND ((lower(v.make) = 'ram' AND v.normalized_model = '1500')
       OR (lower(v.make) = 'mercedes-benz' AND v.normalized_model IN
            ('680S','280','GL','AMG GT','E-Class','C-Class','S-Class','M-Class','SL','350','300','500','540K'))
       OR (lower(v.make) = 'bmw' AND v.normalized_model IN ('3 Series','228i','435i')))
   ORDER BY v.id LIMIT :batch
), done AS (
  SELECT c.id, public.correct_vehicle_identity(c.id,
           jsonb_build_object('year', c.year, 'make', c.make, 'model', c.model),
           jsonb_build_object('model', c.model),
           jsonb_build_object('type', 'catalogue_repair', 'ref', 'canonical_model_alias_retirements:agent:app-walk',
             'title', concat_ws(' ', c.year, c.make, c.model), 'scope', 'normalized_model_only', 'asserted_by', 'agent:app-walk'),
           'model name catalogue repaired (20261230235700); refolded by the normalizer') ->> 'status' AS status
    FROM candidate c
)
SELECT count(*) AS read, count(*) FILTER (WHERE status = 'corrected') AS corrected,
       count(*) FILTER (WHERE status = 'unresolved') AS unresolved, max(id::text) AS last_id FROM done;
COMMIT;

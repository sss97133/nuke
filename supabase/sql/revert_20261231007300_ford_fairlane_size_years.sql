-- Reverts 20261231007300_ford_fairlane_size_years.sql: takes out its row and lets the two Fairlane rows start in 1950 again, as read on 2026-12-31.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';
DELETE FROM public.canonical_models WHERE id = 'ffffffff-0000-4000-f000-000000001955';
UPDATE public.canonical_models SET year_start = 1950 WHERE id IN ('f473f1e1-5bd5-4abf-9d72-eb9e0330a97f', 'cd288fb0-4f8d-49ce-a37d-bbeb848e01c5') AND year_start = 1962;
COMMIT;

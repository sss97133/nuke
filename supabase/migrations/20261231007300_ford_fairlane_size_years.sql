-- canonical_models: a Ford Fairlane of 1955 to 1961 is a full-size car, not a mid-size one.
--
-- WHY. The Fairlane row with the series Mid-Size starts in 1950, so a 1957 Fairlane 500 is filed as Mid-Size. The Fairlane was Ford's
-- full-size car from 1955; the name moved to the new intermediate for the model year 1962.
-- WHAT. A Fairlane row, series Full-Size, for 1955 to 1961. The two rows that exist start in 1962. The name stays Fairlane.
-- A Fairlane dated before 1955 gets no answer, because none was built. One without a year can be either: of equal rows the lowest id
-- answers, so the new row's id sorts last and an undated Fairlane keeps the answer it has.
-- No vehicle is rewritten here.
-- Contract: supabase/sql/test_ford_fairlane_size_years.sql
-- Revert: supabase/sql/revert_20261231007300_ford_fairlane_size_years.sql
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

INSERT INTO public.canonical_models (id, make, canonical_model, canonical_series, year_start, year_end, name_from, name_source, aliases, notes) VALUES
  ('ffffffff-0000-4000-f000-000000001955', 'Ford', 'Fairlane', 'Full-Size', 1955, 1961, 1955,
   'https://en.wikipedia.org/wiki/Ford_Fairlane_(Americas) (read 2026-12-31)', '{fairlane,"fairlane 500","fairlane convertible","fairlane 500 convertible"}',
   'Ford''s full-size car of 1955 to 1961; from 1962 the name is on the intermediate.')
ON CONFLICT (id) DO NOTHING;

UPDATE public.canonical_models SET year_start = 1962
 WHERE id IN ('f473f1e1-5bd5-4abf-9d72-eb9e0330a97f', 'cd288fb0-4f8d-49ce-a37d-bbeb848e01c5') AND canonical_model = 'Fairlane' AND year_start = 1950;
COMMIT;

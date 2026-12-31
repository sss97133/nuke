-- Reverts 20261231004300_chevelle_end_malibu_start.sql: the four rows have no cited years again.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';
UPDATE public.canonical_models SET year_end = NULL,
       notes = nullif(regexp_replace(notes, '(; )?year_end: https://en\.wikipedia\.org/wiki/Chevrolet_Chevelle .*$', ''), '')
 WHERE make = 'Chevrolet' AND canonical_model = 'Chevelle' AND year_start = 1963 AND year_end = 1977;
UPDATE public.canonical_models SET name_from = NULL, name_source = NULL, year_end = NULL
 WHERE make = 'Chevrolet' AND canonical_model IN ('Malibu', 'Malibu Classic', 'Malibu Limited') AND year_start IS NULL
   AND name_source LIKE 'https://en.wikipedia.org/wiki/Chevrolet_Malibu (read 2026-12-30%';
COMMIT;

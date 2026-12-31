-- canonical_models: Chevelle ends in 1977, Malibu starts in 1978.
--
-- WHY. The Chevelle row had no end year and carries the alias "malibu", so a 2019 Malibu was named Chevelle.
-- THE YEARS are from https://en.wikipedia.org/wiki/Chevrolet_Chevelle and https://en.wikipedia.org/wiki/Chevrolet_Malibu (read
-- 2026-12-30, secondary). Until 1977 Malibu was a trim of the Chevelle, and those cars stay Chevelle. The rows without a start
-- year get name_from and not year_start (20261231004200 says why). Malibu Limited was sold for 2016 only; with any other year the
-- text names a Malibu.
-- Goes after 20261231004200, which adds name_from and reads those rows. No vehicle is rewritten; a name changes when its row is saved.
-- Revert: supabase/sql/revert_20261231004300_chevelle_end_malibu_start.sql
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

UPDATE public.canonical_models SET year_end = 1977,
       notes = concat_ws('; ', notes, 'year_end: https://en.wikipedia.org/wiki/Chevrolet_Chevelle (read 2026-12-30, secondary): "for the 1964 to 1977 model years"')
 WHERE make = 'Chevrolet' AND canonical_model = 'Chevelle' AND year_start = 1963 AND year_end IS NULL;

UPDATE public.canonical_models cm SET name_from = v.name_from, year_end = v.year_end, name_source = v.source
  FROM (VALUES
    ('Malibu', 1978, NULL::integer, 'https://en.wikipedia.org/wiki/Chevrolet_Malibu (read 2026-12-30, secondary): "The Malibu began as a trim-level of the Chevrolet Chevelle before becoming its own model line in 1978."'),
    ('Malibu Classic', 1978, NULL, 'https://en.wikipedia.org/wiki/Chevrolet_Malibu (read 2026-12-30, secondary): "The Malibu began as a trim-level of the Chevrolet Chevelle before becoming its own model line in 1978." and "1978 Malibu Classic"'),
    ('Malibu Limited', 2016, 2016, 'https://en.wikipedia.org/wiki/Chevrolet_Malibu (read 2026-12-30, secondary): "Chevrolet Malibu Limited (2016 only)"')
  ) v(canonical_model, name_from, year_end, source)
 WHERE cm.make = 'Chevrolet' AND cm.canonical_model = v.canonical_model AND cm.year_start IS NULL AND cm.name_from IS NULL;

DO $check$
BEGIN
  IF (SELECT count(*) FROM public.canonical_models WHERE make = 'Chevrolet'
        AND (canonical_model, coalesce(year_start, name_from), coalesce(year_end, 0)) IN (('Chevelle', 1963, 1977), ('Malibu', 1978, 0), ('Malibu Classic', 1978, 0), ('Malibu Limited', 2016, 2016))) <> 4 THEN
    RAISE EXCEPTION 'one of the four rows does not have its cited years';
  END IF;
END $check$;
COMMIT;

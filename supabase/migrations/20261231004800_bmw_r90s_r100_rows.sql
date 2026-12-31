-- canonical_models: a BMW R75/5, R60/2, R50 or R27 is not an R90S, and an R65, R80 or R68 is not an R100.
--
-- WHY. The rows "R90S" and "R100" hold the spellings of some fifty other BMW motorcycles (r75/5, r60/2, r27, r12, r65, r68), so an
-- advert for a 1972 R75/5 became an R90S, a motorcycle built from 1973 to 1976.
-- WHAT.
--   1. A row for each motorcycle the adverts name that had none, with the years it was built and the page they come from. The bare
--      number (R50, R60, R69, R75) spans every version of that number, because adverts use it for all of them.
--   2. The rows that exist with the spaced spelling only (R 65, R 80 RT, R 100 RS) get the spellings adverts use.
--   3. Every alias of the R90S and R100 rows that names another motorcycle, and "r69" on the R69S row, leaves through canonical_model_alias_retirements.
--   4. The R90S row gets its own years, 1973 to 1976, and the spelling "r90 s"; the R 80 GS row its first year, 1987.
-- Kept apart: the R12 of 1935 to 1942 is a row of its own; "R 12" stays the motorcycle of 2024.
-- No vehicle is rewritten here.
-- Contract: supabase/sql/test_bmw_r90s_r100_rows.sql
-- Revert: supabase/sql/revert_20261231004800_bmw_r90s_r100_rows.sql
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

-- 1. The motorcycles without a row. "tail" is what follows the number; the spellings below are written out from both parts.
CREATE TEMP TABLE _new ON COMMIT DROP AS
SELECT md5('canonical_models:bmw:' || lower(num || tail))::uuid AS id, num || tail AS model, num, tail, y0, y1, src
  FROM (VALUES
    ('R11','',1930,1934,'https://de.wikipedia.org/wiki/BMW_R_11'),
    ('R12','',1935,1942,'https://en.wikipedia.org/wiki/BMW_R12_and_R17'),
    ('R17','',1935,1937,'https://en.wikipedia.org/wiki/BMW_R12_and_R17'),
    ('R25','',1950,1956,'https://en.wikipedia.org/wiki/List_of_BMW_vehicles'),
    ('R25','/2',1951,1953,'https://de.wikipedia.org/wiki/BMW_R_25/2'),
    ('R25','/3',1953,1956,'https://de.wikipedia.org/wiki/BMW_R_25/3'),
    ('R26','',1956,1960,'https://de.wikipedia.org/wiki/BMW_R_26'),
    ('R27','',1960,1966,'https://de.wikipedia.org/wiki/BMW_R_27'),
    ('R32','',1923,1926,'https://en.wikipedia.org/wiki/List_of_BMW_vehicles'),
    ('R37','',1924,1926,'https://de.wikipedia.org/wiki/BMW_R_37'),
    ('R42','',1925,1928,'https://de.wikipedia.org/wiki/BMW_R_42'),
    ('R50','',1955,1973,'https://en.wikipedia.org/wiki/BMW_R60/2 and https://en.wikipedia.org/wiki/BMW_/5_motorcycles'),
    ('R50','/2',1960,1969,'https://en.wikipedia.org/wiki/BMW_R60/2'),
    ('R50','/5',1969,1973,'https://de.wikipedia.org/wiki/BMW_R_75/5'),
    ('R50','S',1960,1962,'https://en.wikipedia.org/wiki/BMW_R60/2'),
    ('R50','US',1968,1969,'https://en.wikipedia.org/wiki/BMW_R60/2'),
    ('R51','',1938,1955,'https://en.wikipedia.org/wiki/List_of_BMW_vehicles'),
    ('R51','/2',1950,1951,'https://en.wikipedia.org/wiki/BMW_R51/3'),
    ('R51','/3',1951,1955,'https://en.wikipedia.org/wiki/List_of_BMW_vehicles'),
    ('R60','',1955,1980,'https://en.wikipedia.org/wiki/List_of_BMW_vehicles and https://de.wikipedia.org/wiki/BMW_R_100'),
    ('R60','/2',1960,1969,'https://en.wikipedia.org/wiki/BMW_R60/2'),
    ('R60','/5',1969,1973,'https://de.wikipedia.org/wiki/BMW_R_75/5'),
    ('R60','/6',1973,1976,'https://de.wikipedia.org/wiki/BMW_R_90_S'),
    ('R60','/7',1976,1980,'https://de.wikipedia.org/wiki/BMW_R_100'),
    ('R60','US',1968,1969,'https://en.wikipedia.org/wiki/BMW_R60/2'),
    ('R61','',1938,1941,'https://de.wikipedia.org/wiki/BMW_R_61'),
    ('R62','',1928,1929,'https://de.wikipedia.org/wiki/BMW_R_62'),
    ('R63','',1928,1929,'https://de.wikipedia.org/wiki/BMW_R_63'),
    ('R66','',1938,1941,'https://de.wikipedia.org/wiki/BMW_R_66'),
    ('R67','',1951,1956,'https://en.wikipedia.org/wiki/BMW_R51/3'),
    ('R67','/2',1951,1955,'https://en.wikipedia.org/wiki/List_of_BMW_vehicles'),
    ('R67','/3',1955,1956,'https://en.wikipedia.org/wiki/BMW_R51/3'),
    ('R68','',1952,1954,'https://en.wikipedia.org/wiki/BMW_R68'),
    ('R69','',1955,1969,'https://en.wikipedia.org/wiki/BMW_R69S'),
    ('R75','',1941,1977,'https://de.wikipedia.org/wiki/BMW_R_75_Gespann and https://de.wikipedia.org/wiki/BMW_R_100'),
    ('R75','/5',1969,1973,'https://de.wikipedia.org/wiki/BMW_R_75/5'),
    ('R75','/6',1973,1976,'https://de.wikipedia.org/wiki/BMW_R_90_S'),
    ('R75','/7',1976,1977,'https://de.wikipedia.org/wiki/BMW_R_100'),
    ('R80','/7',1977,1983,'https://de.wikipedia.org/wiki/BMW_R_100'),
    ('R80','G/S',1980,1987,'https://en.wikipedia.org/wiki/BMW_R80G/S'),
    ('R90','',1973,1976,'https://de.wikipedia.org/wiki/BMW_R_90_S'),
    ('R90','/6',1973,1976,'https://de.wikipedia.org/wiki/BMW_R_90_S'),
    ('R100','/7',1976,1978,'https://de.wikipedia.org/wiki/BMW_R_100'),
    ('R100','S',1976,NULL,'https://de.wikipedia.org/wiki/BMW_R_100'),
    ('R100','T',1978,1980,'https://de.wikipedia.org/wiki/BMW_R_100')
  ) v(num, tail, y0, y1, src)
UNION ALL
SELECT md5('canonical_models:bmw:rs54')::uuid, 'RS54', 'RS54', '', 1953, NULL, 'https://de.wikipedia.org/wiki/BMW_RS_54';

DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM _new n JOIN public.canonical_models c ON lower(c.make) = 'bmw' AND lower(c.canonical_model) = lower(n.model) AND c.id <> n.id) THEN
    RAISE EXCEPTION 'bmw_r90s_r100_rows: a row of the same name exists already';
  END IF;
END $$;

-- The spellings: "r75/5", "r 75/5", "r75 5", "r 75 5", "r75-5"; "r50s", "r 50 s". A number alone is "r75" and "r 75".
CREATE TEMP TABLE _spell ON COMMIT DROP AS
SELECT DISTINCT n.id, n.model, s.alias
  FROM _new n
 CROSS JOIN LATERAL (VALUES (lower(n.num)), (regexp_replace(lower(n.num), '^r', 'r '))) a(num)
 CROSS JOIN LATERAL (SELECT a.num || t FROM unnest(CASE
     WHEN n.tail = '' THEN ARRAY['']
     WHEN n.tail = 'G/S' THEN ARRAY['g/s', ' g/s', ' g s', 'g s']
     WHEN n.tail LIKE '/%' THEN ARRAY[n.tail, ' ' || substr(n.tail, 2), '-' || substr(n.tail, 2)]
     ELSE ARRAY[lower(n.tail), ' ' || lower(n.tail)] END) t) s(alias)
 -- "r 12" is the name of the motorcycle of 2024 and stays with it.
 WHERE NOT EXISTS (SELECT 1 FROM public.canonical_models c WHERE lower(c.make) = 'bmw' AND c.id <> n.id AND lower(c.canonical_model) = s.alias)
UNION SELECT id, model, 'rs 54' FROM _new WHERE model = 'RS54'
-- An R80GS older than 1987 is the G/S: the GS followed it that year (step 4 gives the GS its first year).
UNION SELECT id, model, unnest('{r80gs,r80 gs,r80-gs,r 80/gs,r80/gs}'::text[]) FROM _new WHERE model = 'R80G/S'
UNION
-- 2. The rows that exist: their own name without its spaces, and with the space after the R or before the letters left out.
SELECT cm.id, cm.canonical_model, s.alias
  FROM (VALUES ('R 65'), ('R 65 LS'), ('R 80'), ('R 80 GS'), ('R 80 RT'), ('R 80 ST'), ('R 100 CS'), ('R 100 GS'), ('R 100 GSPD'), ('R 100 R'),
               ('R 100 RS'), ('R 100 RT'), ('R 1250 GS'), ('R 1250 GS Adventure')) n(model)
  JOIN public.canonical_models cm ON lower(cm.make) = 'bmw' AND cm.canonical_model = n.model
 CROSS JOIN LATERAL (VALUES (regexp_replace(lower(n.model), '^r (\d+) ?(\w*)', 'r\1\2')), (regexp_replace(lower(n.model), '^r ', 'r')),
                            (regexp_replace(lower(n.model), '^r (\d+) (\w+)', 'r \1\2'))) s(alias)
UNION
SELECT cm.id, cm.canonical_model, n.alias
  FROM (VALUES ('R 1250 GS Adventure', 'r1250gsa'), ('R 100 GSPD', 'r100gs pd'), ('R 100 GSPD', 'r100 gs pd'), ('R 100 GSPD', 'r 100 gs pd'),
               ('R 100 GSPD', 'r100gs paris dakar'), ('R 100 GSPD', 'r100gs paris-dakar'), ('R 100 GSPD', 'r100 gs paris dakar'),
               ('R90S', 'r90 s'), ('R90S', 'r 90 s'), ('R90S', 'r 90s'), ('R69S', 'r69 s'), ('R69S', 'r 69 s'), ('R69S', 'r 69s'), ('R69S', 'r69 us')) n(model, alias)
  JOIN public.canonical_models cm ON lower(cm.make) = 'bmw' AND cm.canonical_model = n.model;

DO $$ BEGIN
  IF (SELECT count(DISTINCT model) FROM _spell) <> 62 THEN
    RAISE EXCEPTION 'bmw_r90s_r100_rows: expected 62 motorcycles, found %', (SELECT count(DISTINCT model) FROM _spell);
  END IF;
END $$;

-- 3. What leaves the rows R90S, R100 and R69S. This comes before the new rows: no row may carry a name that is another row's alias.
INSERT INTO public.canonical_model_alias_retirements (model_id, alias, word, basis, retired_by)
SELECT cm.id, x, lower(btrim(x)), 'names another BMW motorcycle, which has a row of its own', 'agent:bmw-r90s-r100-rows'
  FROM public.canonical_models cm
 CROSS JOIN LATERAL unnest(cm.aliases) x
 WHERE cm.id IN ('00000000-0000-4000-f000-000000000178', '00000000-0000-4000-f000-000000000736', '00000000-0000-4000-f000-000000000032')
   AND lower(btrim(x)) <> lower(cm.canonical_model) AND (lower(btrim(x)) IN (SELECT alias FROM _spell WHERE id <> cm.id) OR lower(btrim(x)) = 'r1200gs')
   AND NOT EXISTS (SELECT 1 FROM public.canonical_model_alias_retirements p
                    WHERE p.model_id = cm.id AND lower(btrim(p.alias)) = lower(btrim(x)) AND p.restored_at IS NULL);

UPDATE public.canonical_models cm
   SET aliases = ARRAY(SELECT x FROM unnest(cm.aliases) WITH ORDINALITY u(x, o)
                        WHERE NOT EXISTS (SELECT 1 FROM public.canonical_model_alias_retirements r
                                           WHERE r.model_id = cm.id AND r.word = lower(btrim(x)) AND r.restored_at IS NULL) ORDER BY o)
 WHERE cm.id IN ('00000000-0000-4000-f000-000000000178', '00000000-0000-4000-f000-000000000736', '00000000-0000-4000-f000-000000000032')
   AND EXISTS (SELECT 1 FROM unnest(cm.aliases) x JOIN public.canonical_model_alias_retirements r
                 ON r.model_id = cm.id AND r.word = lower(btrim(x)) AND r.restored_at IS NULL);

INSERT INTO public.canonical_models (id, make, canonical_model, year_start, year_end, name_from, name_source, aliases, notes)
SELECT n.id, 'BMW', n.model, n.y0, n.y1, n.y0, n.src || ' (read 2026-12-31)', (SELECT array_agg(s.alias ORDER BY s.alias) FROM _spell s WHERE s.id = n.id),
       CASE WHEN n.model = 'R75' THEN 'Two motorcycles share this number: the sidecar machine of 1941 to 1944 and the R75/5, /6 and /7 of 1969 to 1977.'
            WHEN n.model = 'R100S' THEN 'The source gives 1976 to 1978 for the first engine; when the last was built is not recorded here.' END
  FROM _new n
ON CONFLICT (id) DO NOTHING;

UPDATE public.canonical_models cm
   SET aliases = cm.aliases || n.add
  FROM (SELECT s.id, array_agg(s.alias ORDER BY s.alias) AS add
          FROM _spell s JOIN public.canonical_models m ON m.id = s.id
         WHERE s.alias <> ALL (m.aliases) GROUP BY s.id) n
 WHERE cm.id = n.id;

-- 4. The R90S itself, and the first year of the R 80 GS.
UPDATE public.canonical_models
   SET year_start = 1973, year_end = 1976, name_from = 1973, name_source = 'https://en.wikipedia.org/wiki/BMW_R90S (read 2026-12-31)'
 WHERE id = '00000000-0000-4000-f000-000000000178' AND year_start IS NULL;
UPDATE public.canonical_models
   SET year_start = 1987, name_from = 1987, name_source = 'https://en.wikipedia.org/wiki/BMW_R80G/S (read 2026-12-31)'
 WHERE lower(make) = 'bmw' AND canonical_model = 'R 80 GS' AND year_start IS NULL;
COMMIT;

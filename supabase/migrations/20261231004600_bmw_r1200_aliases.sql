-- canonical_models: a BMW R1100, R1150, R nineT or R 18 is not an R1200.
--
-- WHY. The BMW row "R1200" holds the compact spellings of other motorcycles (r1100rt, r1150gs, r18, r nine t), so an advert for an
-- R1100RT became an R1200. Each of those has a row of its own, seeded with the spaced spelling only ("r 1100 rt"). Of the 77
-- stored motorcycles named R1200 on 2026-12-31, 59 are another number. The R1200's own versions have rows too (R 1200 GS, R 1200 C).
-- WHAT.
--   1. Every alias of the R1200 row that names a row of its own leaves through canonical_model_alias_retirements. "r1200" stays.
--   2. That row gets the spellings it lacked: "r1100rt", "r1100 rt" and "r 1100rt" beside "r 1100 rt". "GSA" is BMW's GS Adventure,
--      made in both sizes (Wikipedia, BMW R1150GS and BMW R1200GS); neither size has an Adventure row, so it goes to the GS.
--   3. HP2 gets "hp2 enduro" and "hp2 sport", so an advert that also names the R1200 it is built on reads as the HP2 it names.
-- Not here: the R90S and R100 rows, which hold motorcycles of other numbers the same way, and an alias for "R1100RSL" (three
-- adverts), whose meaning no source confirmed: it reads as R 1100 RS while an alias may run on, and gets no name once it may not.
-- No row is added. No vehicle is rewritten here.
-- Contract: supabase/sql/test_bmw_r1200_aliases.sql
-- Revert: supabase/sql/revert_20261231004600_bmw_r1200_aliases.sql
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

-- The row that owns each spelling. One line per motorcycle; the three spellings are written out from its spaced name.
CREATE TEMP TABLE _own ON COMMIT DROP AS
SELECT cm.id, cm.canonical_model AS model, s.alias
  FROM (VALUES ('R 1100 GS'), ('R 1100 R'), ('R 1100 RS'), ('R 1100 RT'), ('R 1100 S'),
               ('R 1150 GS'), ('R 1150 R'), ('R 1150 RS'), ('R 1150 RT'),
               ('R 1200 C'), ('R 1200 CL'), ('R 1200 GS'), ('R 1200 R'), ('R 1200 RS'), ('R 1200 RT'), ('R 1200 S'), ('R 1200 ST')) n(model)
  JOIN public.canonical_models cm ON lower(cm.make) = 'bmw' AND cm.canonical_model = n.model
 CROSS JOIN LATERAL (VALUES (replace(lower(n.model), ' ', '')), (regexp_replace(lower(n.model), '^r ', 'r')), (regexp_replace(lower(n.model), ' ([a-z]+)$', '\1'))) s(alias)
UNION
SELECT cm.id, cm.canonical_model, n.alias
  FROM (VALUES ('R 1150 GS', 'r1150gsa'), ('R 1200 GS', 'r1200gsa'), ('R nineT', 'r nine t'), ('R nineT', 'rninet'),
               ('R 18', 'r18'), ('R 18 B', 'r18 b'), ('R 18 Classic', 'r18 classic'), ('R 18 Roctane', 'r18 roctane'),
               ('R 18 Transcontinental', 'r18 transcontinental'), ('HP2', 'hp2 enduro'), ('HP2', 'hp2 sport')) n(model, alias)
  JOIN public.canonical_models cm ON lower(cm.make) = 'bmw' AND cm.canonical_model = n.model;

DO $$ BEGIN
  IF (SELECT count(DISTINCT id) FROM _own) <> 24 OR (SELECT count(*) FROM _own) <> 62 THEN
    RAISE EXCEPTION 'bmw_r1200_aliases: expected 62 spellings on 24 rows, found % on %', (SELECT count(*) FROM _own), (SELECT count(DISTINCT id) FROM _own);
  END IF;
END $$;

INSERT INTO public.canonical_model_alias_retirements (model_id, alias, word, basis, retired_by)
SELECT cm.id, x, lower(btrim(x)), format('names another BMW motorcycle, which has its own row: %s', o.model), 'agent:bmw-r1200-aliases'
  FROM public.canonical_models cm
 CROSS JOIN LATERAL unnest(cm.aliases) x
  JOIN _own o ON o.alias = lower(btrim(x))
 WHERE cm.id = '00000000-0000-4000-f000-000000000737'
   AND NOT EXISTS (SELECT 1 FROM public.canonical_model_alias_retirements p
                    WHERE p.model_id = cm.id AND lower(btrim(p.alias)) = lower(btrim(x)) AND p.restored_at IS NULL);

UPDATE public.canonical_models cm
   SET aliases = ARRAY(SELECT x FROM unnest(cm.aliases) WITH ORDINALITY u(x, o)
                        WHERE NOT EXISTS (SELECT 1 FROM _own w WHERE w.alias = lower(btrim(x))) ORDER BY o)
 WHERE cm.id = '00000000-0000-4000-f000-000000000737'
   AND EXISTS (SELECT 1 FROM unnest(cm.aliases) x JOIN _own w ON w.alias = lower(btrim(x)));

UPDATE public.canonical_models cm
   SET aliases = cm.aliases || n.add
  FROM (SELECT o.id, array_agg(o.alias ORDER BY o.alias) AS add
          FROM _own o JOIN public.canonical_models m ON m.id = o.id
         WHERE o.alias <> ALL (m.aliases) GROUP BY o.id) n
 WHERE cm.id = n.id;
COMMIT;

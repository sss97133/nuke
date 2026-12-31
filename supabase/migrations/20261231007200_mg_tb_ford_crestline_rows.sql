-- canonical_models: an MG TB is not an MGB, and a Crestline, Sunliner or Skyliner of the 1950s is not a Galaxie.
--
-- WHY. The two Galaxie rows start in 1949 and hold "crestline", "sunliner" and "skyliner", so a 1954 Crestline becomes a Galaxie, a name
-- Ford first used in 1959. The MG TB has no row.
-- WHAT. The three names leave both Galaxie rows through canonical_model_alias_retirements and stand on rows with years:
--   1952 to 1954  Crestline, with its Sunliner and Skyliner
--   1955 to 1958  Fairlane, for the bare names Sunliner and Skyliner
--   1959 to 1964  Galaxie, for the same two bare names
-- In 1959 the full name was "Fairlane 500 Galaxie Skyliner", so a bare name of that year fits both and keeps the Galaxie it has.
-- An advert that writes Galaxie keeps Galaxie (yields_to).
-- No vehicle is rewritten here.
-- Contract: supabase/sql/test_mg_tb_ford_crestline_rows.sql
-- Revert: supabase/sql/revert_20261231007200_mg_tb_ford_crestline_rows.sql
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM public.canonical_models c
              WHERE (lower(c.make), lower(c.canonical_model)) IN (('mg', 'tb'), ('ford', 'crestline'))
                AND c.id NOT IN (md5('canonical_models:mg:tb')::uuid, md5('canonical_models:ford:crestline')::uuid)) THEN
    RAISE EXCEPTION 'mg_tb_ford_crestline_rows: a row of the same name exists already';
  END IF;
END $$;

-- The retirements come before the new rows: no row may carry a name that is another row's alias.
INSERT INTO public.canonical_model_alias_retirements (model_id, alias, word, basis, retired_by)
SELECT cm.id, x, lower(btrim(x)), 'a Ford name of 1952 to 1964 that is a Galaxie only from 1959 on; it stands on rows with years', 'agent:mg-tb-ford-crestline-rows'
  FROM public.canonical_models cm CROSS JOIN LATERAL unnest(cm.aliases) x
 WHERE cm.id IN ('942b234d-8082-4927-a233-cb97ec78952f', '41cd6bf5-6b20-4131-a722-42780dcd3849') AND lower(btrim(x)) IN ('crestline', 'sunliner', 'skyliner')
   AND NOT EXISTS (SELECT 1 FROM public.canonical_model_alias_retirements p
                    WHERE p.model_id = cm.id AND p.word = lower(btrim(x)) AND p.restored_at IS NULL);

UPDATE public.canonical_models cm
   SET aliases = ARRAY(SELECT x FROM unnest(cm.aliases) WITH ORDINALITY u(x, o)
                        WHERE lower(btrim(x)) NOT IN ('crestline', 'sunliner', 'skyliner') ORDER BY o)
 WHERE cm.id IN ('942b234d-8082-4927-a233-cb97ec78952f', '41cd6bf5-6b20-4131-a722-42780dcd3849')
   AND EXISTS (SELECT 1 FROM unnest(cm.aliases) x WHERE lower(btrim(x)) IN ('crestline', 'sunliner', 'skyliner'));

INSERT INTO public.canonical_models (id, make, canonical_model, canonical_series, year_start, year_end, name_from, name_source, aliases, yields_to, notes) VALUES
  (md5('canonical_models:mg:tb')::uuid, 'MG', 'TB', 'T-Series', 1939, 1939, 1939,
   'https://en.wikipedia.org/wiki/MG_T-type (read 2026-12-31)', '{tb,"tb midget","midget tb"}', NULL,
   'Followed the TA in May 1939; 379 were made before the war ended production.'),
  (md5('canonical_models:ford:crestline')::uuid, 'Ford', 'Crestline', 'Full-Size', 1952, 1954, 1952,
   'https://en.wikipedia.org/wiki/Ford_Crestline (read 2026-12-31)',
   '{crestline,sunliner,skyliner,"crestline victoria","crestline country squire"}', 'galax',
   'The top line of 1952 to 1954; its convertible was the Sunliner, its glass-roof hardtop of 1954 the Skyliner.'),
  (md5('canonical_models:ford:fairlane:1955-1958')::uuid, 'Ford', 'Fairlane', 'Full-Size', 1955, 1958, 1955,
   'https://en.wikipedia.org/wiki/Ford_Skyliner and https://en.wikipedia.org/wiki/Ford_Sunliner (read 2026-12-31)',
   '{sunliner,skyliner}', 'galax', 'For the bare names: the Fairlane replaced the Crestline in 1955 and carried its Sunliner and Skyliner.'),
  (md5('canonical_models:ford:galaxie:1959-1964')::uuid, 'Ford', 'Galaxie', 'Full-Size', 1959, 1964, 1959,
   'https://en.wikipedia.org/wiki/Ford_Skyliner and https://en.wikipedia.org/wiki/Ford_Sunliner (read 2026-12-31)', '{sunliner,skyliner}', NULL,
   'For the bare names: the Skyliner of 1959, called Fairlane 500 Galaxie Skyliner, and the Galaxie Sunliner to 1964.')
ON CONFLICT (id) DO NOTHING;
COMMIT;

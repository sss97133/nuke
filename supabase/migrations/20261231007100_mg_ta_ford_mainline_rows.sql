-- canonical_models: an MG TA is not a TC, and a Ford Mainline is not a Galaxie.
--
-- WHY. The catalogue has no row for the MG TA, so TA adverts get no name or an old one (TC, MGA). "mainline" is a spelling of the two
-- Galaxie rows, so a Mainline of 1952 to 1956 becomes a Galaxie, a name Ford first used in 1959.
-- WHAT. One row each, in the series its neighbours have (T-Series, Full-Size), with years and source. "mainline" leaves both Galaxie
-- rows through canonical_model_alias_retirements. No vehicle is rewritten here.
-- Not here: the other cars of the Galaxie rows (Crestline, Sunliner, Skyliner) and the MG TB.
-- Contract: supabase/sql/test_mg_ta_ford_mainline_rows.sql
-- Revert: supabase/sql/revert_20261231007100_mg_ta_ford_mainline_rows.sql
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM public.canonical_models c
              WHERE (lower(c.make), lower(c.canonical_model)) IN (('mg', 'ta'), ('ford', 'mainline'))
                AND c.id NOT IN (md5('canonical_models:mg:ta')::uuid, md5('canonical_models:ford:mainline')::uuid)) THEN
    RAISE EXCEPTION 'mg_ta_ford_mainline_rows: a row of the same name exists already';
  END IF;
END $$;

-- The retirement comes before the new row: no row may carry a name that is another row's alias.
INSERT INTO public.canonical_model_alias_retirements (model_id, alias, word, basis, retired_by)
SELECT cm.id, x, lower(btrim(x)), 'names the Ford Mainline of 1952 to 1956, which has a row of its own', 'agent:mg-ta-ford-mainline-rows'
  FROM public.canonical_models cm CROSS JOIN LATERAL unnest(cm.aliases) x
 WHERE cm.id IN ('942b234d-8082-4927-a233-cb97ec78952f', '41cd6bf5-6b20-4131-a722-42780dcd3849') AND lower(btrim(x)) = 'mainline'
   AND NOT EXISTS (SELECT 1 FROM public.canonical_model_alias_retirements p
                    WHERE p.model_id = cm.id AND p.word = 'mainline' AND p.restored_at IS NULL);

UPDATE public.canonical_models cm
   SET aliases = ARRAY(SELECT x FROM unnest(cm.aliases) WITH ORDINALITY u(x, o) WHERE lower(btrim(x)) <> 'mainline' ORDER BY o)
 WHERE cm.id IN ('942b234d-8082-4927-a233-cb97ec78952f', '41cd6bf5-6b20-4131-a722-42780dcd3849')
   AND EXISTS (SELECT 1 FROM unnest(cm.aliases) x WHERE lower(btrim(x)) = 'mainline');

-- The longer spellings are there because the longest one wins: "ta midget" and "midget ta" over Midget, "mainline tudor" over Tudor, "mainline ranch
-- wagon" over the wagon.
INSERT INTO public.canonical_models (id, make, canonical_model, canonical_series, year_start, year_end, name_from, name_source, aliases, notes) VALUES
  (md5('canonical_models:mg:ta')::uuid, 'MG', 'TA', 'T-Series', 1936, 1939, 1936,
   'https://en.wikipedia.org/wiki/MG_T-type (read 2026-12-31)', '{ta,"ta midget","midget ta"}',
   'Followed the PB in 1936; the TB followed it in May 1939.'),
  (md5('canonical_models:ford:mainline')::uuid, 'Ford', 'Mainline', 'Full-Size', 1952, 1959, 1952,
   'https://en.wikipedia.org/wiki/Ford_Mainline (read 2026-12-31)', '{mainline,mainliner,"mainline ranch wagon","mainline tudor"}',
   'United States 1952 to 1956; the Australian Mainline utility was built until 1959.')
ON CONFLICT (id) DO NOTHING;
COMMIT;

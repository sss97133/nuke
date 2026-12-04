-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_alias_retire -f this-file.sql
-- Proves 20261126020500_canonical_model_alias_retirements.sql: generic-noun aliases leave canonical_models.aliases with a
-- retirement row each; an alias that is the model's own name stays; other aliases keep their order; the guard refuses a
-- generic alias or a retired one coming back; a restore needs the word ruled non-generic first; applying twice is a
-- no-op; API roles reach none of it. Rows are a disposable database's rows, never testimony.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
    OR current_setting('server_version_num')::int / 10000 <> 17
    OR to_regclass('public.canonical_models') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
END $$;
DO $$ DECLARE r text; BEGIN
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated', 'service_role'] LOOP
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I NOLOGIN', r); END IF;
  END LOOP;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;

-- canonical_models as live (columns read 2026-11-25)
CREATE TABLE public.canonical_models (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), make text NOT NULL, canonical_model text NOT NULL,
  canonical_series text, year_start integer, year_end integer, body_styles text[], aliases text[], generation text, notes text,
  created_at timestamptz DEFAULT now(), platform text);
GRANT SELECT ON public.canonical_models TO anon, authenticated;
INSERT INTO public.canonical_models (id, make, canonical_model, aliases) VALUES
  ('10000000-0000-0000-0000-000000000001', 'BMW', '3 Series', ARRAY['328i', 'car', 'E30', 'Project', '3er']),
  ('10000000-0000-0000-0000-000000000002', 'Land Rover', 'Defender', ARRAY['speed', 'D90']),
  ('10000000-0000-0000-0000-000000000003', 'Bentley', 'Speed', ARRAY['speed', 'Continental Speed']),
  ('10000000-0000-0000-0000-000000000004', 'Porsche', '356', ARRAY[' Junior ', 'junior', '356A']),
  ('10000000-0000-0000-0000-000000000005', 'Ford', 'Model T', ARRAY['tin lizzie']),
  ('10000000-0000-0000-0000-000000000006', 'Dodge', 'D-Series', NULL);

\ir ../migrations/20261126020500_canonical_model_alias_retirements.sql
\ir ../migrations/20261126020500_canonical_model_alias_retirements.sql

DO $t$
DECLARE rid uuid;
BEGIN
  -- generic nouns leave, names and order stay
  IF (SELECT aliases FROM public.canonical_models WHERE id = '10000000-0000-0000-0000-000000000001') <> ARRAY['328i', 'E30', '3er'] THEN
    RAISE EXCEPTION 'BMW aliases wrong: %', (SELECT aliases FROM public.canonical_models WHERE id = '10000000-0000-0000-0000-000000000001'); END IF;
  IF (SELECT aliases FROM public.canonical_models WHERE id = '10000000-0000-0000-0000-000000000002') <> ARRAY['D90'] THEN
    RAISE EXCEPTION 'Defender kept speed'; END IF;
  IF (SELECT aliases FROM public.canonical_models WHERE id = '10000000-0000-0000-0000-000000000003') <> ARRAY['speed', 'Continental Speed'] THEN
    RAISE EXCEPTION 'a model lost its own name'; END IF;
  IF (SELECT aliases FROM public.canonical_models WHERE id = '10000000-0000-0000-0000-000000000004') <> ARRAY['356A'] THEN
    RAISE EXCEPTION '356 kept a junior spelling'; END IF;
  IF (SELECT aliases FROM public.canonical_models WHERE id = '10000000-0000-0000-0000-000000000005') <> ARRAY['tin lizzie'] THEN
    RAISE EXCEPTION 'an untouched model changed'; END IF;
  -- one retirement row per alias (the second apply added none); the junior spellings are one current row per lower(alias)
  IF (SELECT count(*) FROM public.canonical_model_alias_retirements WHERE restored_at IS NULL) <> 4 THEN
    RAISE EXCEPTION 'retirement rows: %', (SELECT count(*) FROM public.canonical_model_alias_retirements); END IF;
  IF EXISTS (SELECT 1 FROM public.canonical_model_alias_retirements WHERE retired_by <> 'job:migration-20261126020500') THEN
    RAISE EXCEPTION 'retired_by not the migration job'; END IF;

  -- the guard: a generic alias cannot come back, by update or insert; a retired alias cannot come back
  BEGIN UPDATE public.canonical_models SET aliases = aliases || ARRAY['car'] WHERE id = '10000000-0000-0000-0000-000000000001';
        RAISE EXCEPTION 'generic alias re-added';
  EXCEPTION WHEN raise_exception THEN IF SQLERRM = 'generic alias re-added' THEN RAISE; END IF;
    IF SQLERRM NOT LIKE '%generic word%' THEN RAISE; END IF; END;
  BEGIN INSERT INTO public.canonical_models (make, canonical_model, aliases) VALUES ('Nissan', 'Sentra', ARRAY['project']);
        RAISE EXCEPTION 'generic alias inserted';
  EXCEPTION WHEN raise_exception THEN IF SQLERRM = 'generic alias inserted' THEN RAISE; END IF;
    IF SQLERRM NOT LIKE '%generic word%' THEN RAISE; END IF; END;
  -- a model whose own name is a generic word may carry it as an alias
  INSERT INTO public.canonical_models (make, canonical_model, aliases) VALUES ('Testmake', 'Junior', ARRAY['junior', 'JR']);
  -- a word ruled non-generic: its retired alias still cannot come back by hand, only by the restore writer
  SELECT id INTO rid FROM public.canonical_model_alias_retirements WHERE model_id = '10000000-0000-0000-0000-000000000002';
  BEGIN PERFORM public.canonical_model_alias_restore(rid, 'agent:ta-facts', 'speed is still generic here');
        RAISE EXCEPTION 'restore of a generic word admitted';
  EXCEPTION WHEN raise_exception THEN IF SQLERRM = 'restore of a generic word admitted' THEN RAISE; END IF;
    IF SQLERRM NOT LIKE '%still a generic word%' THEN RAISE; END IF; END;
END
$t$;

-- a retired alias cannot come back by hand; once 'speed' is ruled non-generic (its word row removed), the restore writer
-- puts it back and the guard admits it
DO $t$
DECLARE rid uuid;
BEGIN
  SELECT id INTO rid FROM public.canonical_model_alias_retirements WHERE model_id = '10000000-0000-0000-0000-000000000002';
  DELETE FROM public.canonical_generic_words WHERE word = 'speed';
  BEGIN UPDATE public.canonical_models SET aliases = aliases || ARRAY['speed'] WHERE id = '10000000-0000-0000-0000-000000000002';
        RAISE EXCEPTION 'retired alias re-added by hand';
  EXCEPTION WHEN raise_exception THEN IF SQLERRM = 'retired alias re-added by hand' THEN RAISE; END IF;
    IF SQLERRM NOT LIKE '%is retired%' THEN RAISE; END IF; END;
  PERFORM public.canonical_model_alias_restore(rid, 'agent:ta-facts', 'ruled a name for this test');
  IF (SELECT aliases FROM public.canonical_models WHERE id = '10000000-0000-0000-0000-000000000002') <> ARRAY['D90', 'speed'] THEN
    RAISE EXCEPTION 'restore did not put the alias back'; END IF;
  IF (SELECT restored_by FROM public.canonical_model_alias_retirements WHERE id = rid) <> 'agent:ta-facts' THEN
    RAISE EXCEPTION 'restore not stamped'; END IF;
END
$t$;

DO $t$
BEGIN
  IF has_table_privilege('anon', 'public.canonical_generic_words', 'select')
     OR has_table_privilege('anon', 'public.canonical_model_alias_retirements', 'select')
     OR has_function_privilege('anon', 'public.canonical_model_aliases_retire_generic(text)', 'execute')
     OR has_function_privilege('authenticated', 'public.canonical_model_alias_restore(uuid, text, text)', 'execute') THEN
    RAISE EXCEPTION 'rule tables or writers reachable by an API role'; END IF;
END
$t$;
\echo canonical_model_alias_retirements: ok

-- 20261203232500: five Kia models leave the Stinger's alias array and get rows of their own; twice is a no-op.
INSERT INTO public.canonical_models (id, make, canonical_model, aliases) VALUES
  ('00000000-0000-4000-f000-000000000574', 'Kia', 'Stinger', ARRAY['stinger', 'ev6', 'k900', 'telluride', 'soul', 'sorento']),
  ('10000000-0000-0000-0000-000000000007', 'Kia', 'Soul', ARRAY['soul']);
\ir ../migrations/20261203232500_kia_stinger_alias_bucket.sql
\ir ../migrations/20261203232500_kia_stinger_alias_bucket.sql
DO $t$
BEGIN
  IF (SELECT aliases FROM public.canonical_models WHERE id = '00000000-0000-4000-f000-000000000574') <> ARRAY['stinger'] THEN
    RAISE EXCEPTION 'Stinger aliases not cut to its own name'; END IF;
  IF (SELECT count(*) FROM public.canonical_model_alias_retirements WHERE model_id = '00000000-0000-4000-f000-000000000574') <> 5 THEN
    RAISE EXCEPTION 'expected five retirement rows'; END IF;
  IF (SELECT count(*) FROM public.canonical_models WHERE make = 'Kia') <> 6 THEN
    RAISE EXCEPTION 'expected Stinger, the existing Soul and four new Kia rows'; END IF;
  IF (SELECT aliases FROM public.canonical_models WHERE make = 'Kia' AND canonical_model = 'Sorento') <> ARRAY['sorento'] THEN
    RAISE EXCEPTION 'Sorento row missing'; END IF;
  BEGIN
    UPDATE public.canonical_models SET aliases = aliases || ARRAY['sorento'] WHERE id = '00000000-0000-4000-f000-000000000574';
    RAISE EXCEPTION 'guard let a retired alias back';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM = 'guard let a retired alias back' THEN RAISE; END IF;
  END;
END
$t$;
\echo kia_stinger_alias_bucket: ok

-- 20261204004500: an alias naming another model of the same make leaves its row; Saturn Sky and Honda CR-V; the guard.
INSERT INTO public.canonical_models (id, make, canonical_model, aliases) VALUES
  ('10000000-0000-0000-0000-000000000008', 'bmw', '328i', ARRAY['328I']),
  ('00000000-0000-4000-f000-000000000205', 'Saturn', 'Sky', ARRAY['sky', 'sky red line', 'ion', 'ion red line', 'sc2', 'sl2', 'vue', 'l200', 'lw2', 'lw300', 'sc', 'sc1', 'sl', 'sl1', 'lw1']),
  ('10000000-0000-0000-0000-000000000009', 'Honda', 'CR-V', ARRAY['cr-v']),
  ('10000000-0000-0000-0000-00000000000a', 'Honda', 'CT90', ARRAY['ct90', 'cr']),
  ('10000000-0000-0000-0000-00000000000b', 'Chevrolet', 'Chevelle', ARRAY['chevelle', 'malibu']),
  ('10000000-0000-0000-0000-00000000000c', 'Chevrolet', 'Malibu', ARRAY['malibu']);
\ir ../migrations/20261204004500_canonical_model_alias_collisions.sql
\ir ../migrations/20261204004500_canonical_model_alias_collisions.sql
DO $t$
BEGIN
  IF (SELECT '328i' = ANY (aliases) FROM public.canonical_models WHERE id = '10000000-0000-0000-0000-000000000001') THEN
    RAISE EXCEPTION '3 Series still holds 328i'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.canonical_model_alias_retirements WHERE model_id = '10000000-0000-0000-0000-000000000001'
                  AND word = '328i' AND basis LIKE '%10000000-0000-0000-0000-000000000008%') THEN
    RAISE EXCEPTION '328i retirement does not name the 328i row'; END IF;
  IF (SELECT aliases FROM public.canonical_models WHERE id = '10000000-0000-0000-0000-000000000008') <> ARRAY['328I', '328i'] THEN
    RAISE EXCEPTION '328i row not matched by its own lowercased name'; END IF;
  IF (SELECT aliases FROM public.canonical_models WHERE id = '00000000-0000-4000-f000-000000000205') <> ARRAY['sky', 'sky red line'] THEN
    RAISE EXCEPTION 'Saturn Sky still holds other models'; END IF;
  IF (SELECT array_agg(canonical_model ORDER BY canonical_model COLLATE "C") FROM public.canonical_models WHERE make = 'Saturn')
     <> ARRAY['Ion', 'L-Series', 'S-Series', 'Sky', 'Vue'] THEN RAISE EXCEPTION 'Saturn rows wrong'; END IF;
  IF (SELECT aliases FROM public.canonical_models WHERE make = 'Saturn' AND canonical_model = 'S-Series') <> ARRAY['s-series', 'sc', 'sc1', 'sc2', 'sl', 'sl1', 'sl2'] THEN
    RAISE EXCEPTION 'S-Series aliases wrong'; END IF;
  IF (SELECT aliases FROM public.canonical_models WHERE id = '10000000-0000-0000-0000-000000000009') <> ARRAY['cr-v', 'crv', 'cr v'] THEN
    RAISE EXCEPTION 'CR-V aliases wrong'; END IF;
  IF EXISTS (SELECT 1 FROM public.canonical_models a CROSS JOIN LATERAL unnest(a.aliases) x JOIN public.canonical_models b
               ON lower(btrim(b.make)) = lower(btrim(a.make)) AND b.id <> a.id AND lower(btrim(b.canonical_model)) = lower(btrim(x))
              WHERE lower(btrim(x)) <> lower(btrim(a.canonical_model))) THEN
    RAISE EXCEPTION 'a colliding alias remains'; END IF;
  BEGIN
    UPDATE public.canonical_models SET aliases = aliases || ARRAY['vue'] WHERE make = 'Saturn' AND canonical_model = 'Ion';
    RAISE EXCEPTION 'guard let an alias name another model';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM NOT LIKE '%names another Saturn model row%' THEN RAISE; END IF;
  END;
  BEGIN
    INSERT INTO public.canonical_models (make, canonical_model, aliases) VALUES ('BMW', 'E30', ARRAY['e30']);
    RAISE EXCEPTION 'guard let a row be named by another row''s alias';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM NOT LIKE '%retire it there first%' THEN RAISE; END IF;
  END;
  -- A row may carry its own name, and a new model with a fresh name lands.
  INSERT INTO public.canonical_models (make, canonical_model, aliases) VALUES ('Saturn', 'Outlook', ARRAY['outlook']);
END
$t$;
\echo canonical_model_alias_collisions: ok

-- 20261204024500: a Chevrolet/GMC alias whose named row has no year_start is restored, and the guard lets a restored one stand.
\ir ../migrations/20261204024500_canonical_model_alias_gm_restore.sql
\ir ../migrations/20261204024500_canonical_model_alias_gm_restore.sql
DO $t$
BEGIN
  IF NOT (SELECT 'malibu' = ANY (aliases) FROM public.canonical_models WHERE id = '10000000-0000-0000-0000-00000000000b') THEN
    RAISE EXCEPTION 'Chevelle did not get malibu back'; END IF;
  IF (SELECT count(*) FROM public.canonical_model_alias_retirements WHERE model_id = '10000000-0000-0000-0000-00000000000b'
       AND word = 'malibu' AND restored_at IS NOT NULL AND restored_by = 'agent:lane-listings') <> 1 THEN
    RAISE EXCEPTION 'malibu restore not stamped'; END IF;
  IF (SELECT '328i' = ANY (aliases) FROM public.canonical_models WHERE id = '10000000-0000-0000-0000-000000000001') THEN
    RAISE EXCEPTION 'a non-GM retirement was restored'; END IF;
  UPDATE public.canonical_models SET aliases = aliases || ARRAY['chevelle ss'] WHERE id = '10000000-0000-0000-0000-00000000000b';
  BEGIN
    UPDATE public.canonical_models SET aliases = aliases || ARRAY['vue'] WHERE make = 'Saturn' AND canonical_model = 'Ion';
    RAISE EXCEPTION 'guard let an alias name another model';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM NOT LIKE '%names another Saturn model row%' THEN RAISE; END IF;
  END;
END
$t$;
\echo canonical_model_alias_gm_restore: ok

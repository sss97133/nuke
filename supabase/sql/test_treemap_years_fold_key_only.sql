-- Contract for 20261213125100_treemap_years_fold_key_only in a fresh database: a sub-model label that is a fold key
-- reads only the names under that key; a family name reads its family; a label with no fold key keeps starts-with.
\set ON_ERROR_STOP on
DO $roles$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
END
$roles$;
CREATE TABLE public.mv_treemap_outcomes (brand_name text, model text, year int, sold_amount numeric, outcome text,
  source_name text, bat_bids int, bat_watchers int);
CREATE TABLE public.model_name_decodes (brand text, family_key text, model_key text, sub_model_key text);
CREATE TABLE public.mv_model_family_names (make text, make_l text, family text, model_l text);

INSERT INTO public.model_name_decodes VALUES
  ('Land Rover', 'defender', 'defender 90', 'defender 90'), ('Land Rover', 'defender', 'defender 90 soft top', 'defender 90'),
  ('Land Rover', 'defender', 'defender 90 nas', 'defender 90 nas'), ('Land Rover', 'defender', 'defender', 'defender'),
  ('Land Rover', 'range rover', 'range rover', 'range rover');
INSERT INTO public.mv_model_family_names VALUES
  ('Land Rover', 'land rover', 'Defender', 'defender'), ('Land Rover', 'land rover', 'Defender', 'defender 90'),
  ('Land Rover', 'land rover', 'Defender', 'defender 90 soft top'), ('Land Rover', 'land rover', 'Defender', 'defender 90 nas'),
  ('Land Rover', 'land rover', 'Range Rover', 'range rover'), ('Land Rover', 'land rover', 'Range Rover Sport', 'range rover sport'),
  ('Land Rover', 'land rover', 'Series', 'series iia'), ('Land Rover', 'land rover', 'Series', 'series iia 88');
INSERT INTO public.mv_treemap_outcomes (brand_name, model, year, sold_amount, outcome) VALUES
  ('Land Rover', 'Defender 90', 1995, 50000, 'sold'), ('Land Rover', 'Defender 90', 1995, 60000, 'sold'),
  ('Land Rover', 'Defender 90 Soft Top', 1994, 70000, 'sold'),
  ('Land Rover', 'Defender 90 NAS', 1997, 90000, 'sold'), ('Land Rover', 'Defender 90 NAS', 1997, 95000, 'sold'),
  ('Land Rover', 'Defender', 1990, 30000, 'sold'),
  ('Land Rover', 'Range Rover', 1993, 20000, 'sold'), ('Land Rover', 'Range Rover Sport', 2010, 15000, 'sold'),
  ('Land Rover', 'Series IIA', 1967, 25000, 'sold'), ('Land Rover', 'Series IIA 88', 1968, 27000, 'sold');

\ir ../migrations/20261213125100_treemap_years_fold_key_only.sql

DO $t$
DECLARE v bigint;
BEGIN
  -- Defender 90 is a fold key: its two names (3 sales), not Defender 90 NAS.
  SELECT sum(count) INTO v FROM public.treemap_years(NULL, 'Land Rover', 'Defender 90');
  IF v <> 3 THEN RAISE EXCEPTION 'Defender 90 header: % (want 3)', v; END IF;
  SELECT sum(count) INTO v FROM public.treemap_years(NULL, 'land rover', 'Defender 90 NAS');
  IF v <> 2 THEN RAISE EXCEPTION 'Defender 90 NAS header: %', v; END IF;
  -- A family name still reads the whole family (6 sales), and no longer another family that starts with its name.
  SELECT sum(count) INTO v FROM public.treemap_years(NULL, 'Land Rover', 'Defender');
  IF v <> 6 THEN RAISE EXCEPTION 'Defender family: %', v; END IF;
  SELECT sum(count) INTO v FROM public.treemap_years(NULL, 'Land Rover', 'Range Rover');
  IF v <> 1 THEN RAISE EXCEPTION 'Range Rover family took Range Rover Sport: %', v; END IF;
  -- A label with no fold key keeps the starts-with match.
  SELECT sum(count) INTO v FROM public.treemap_years(NULL, 'Land Rover', 'Series IIA');
  IF v <> 2 THEN RAISE EXCEPTION 'unfolded label: %', v; END IF;
  -- p_exact reads the one name.
  SELECT sum(count) INTO v FROM public.treemap_years(NULL, 'Land Rover', 'Defender 90', true);
  IF v <> 2 THEN RAISE EXCEPTION 'exact: %', v; END IF;
END
$t$;
SELECT 'treemap_years_fold_key_only contract ok' AS result;

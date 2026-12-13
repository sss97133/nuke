-- Contract for 20261213133300_readers_canonical_make_labels in a fresh database: canonical_make_labels maps a make's
-- spellings to one display name, and the stored make-heat fold holds one row per make after the raw count.
-- The other readers' bodies are created unchecked here (their relations are not in this fixture); their folded blocks
-- are dry-run against production as anon in the PR.
\set ON_ERROR_STOP on
DO $roles$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END
$roles$;
SET check_function_bodies = off;
CREATE TABLE public.canonical_makes (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), canonical_name text, display_name text,
  aliases text[], is_active boolean);
CREATE TABLE public.vehicles (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), make text, heat_score numeric, is_public boolean,
  deleted_at timestamptz, listing_kind text);
CREATE TABLE public.hero_make_heat (make text PRIMARY KEY, total_heat numeric, vehicle_count integer, computed_at timestamptz);

INSERT INTO public.canonical_makes (canonical_name, display_name, aliases, is_active) VALUES
  ('CHEVROLET', 'Chevrolet', '{chevy,Chev,"shared alias"}', true),
  ('FORD', 'Ford', '{}', true),
  ('LAND ROVER', 'Land Rover', '{landrover,"shared alias"}', true),
  ('RAM', 'Ram', NULL, true),
  ('OLDCO', 'Oldco', '{ford}', false);
INSERT INTO public.vehicles (make, heat_score, is_public, listing_kind) VALUES
  ('Chevrolet', 10, true, 'vehicle'), ('Chev', 2, true, 'vehicle'), (' chevy ', 1, true, NULL),
  ('FORD', 5, true, 'vehicle'), ('Ford', 7, true, 'vehicle'),
  ('Landrover', 3, true, 'vehicle'), ('LAND ROVER', 4, true, 'vehicle'),
  ('RAM', 6, true, 'vehicle'), ('Shared Alias', 9, true, 'vehicle'), ('Mystery', 8, true, 'vehicle'),
  ('MYSTERY', 1, true, 'vehicle'), ('Mystery', 1, true, 'vehicle'),
  (NULL, 1.5, true, 'vehicle'), ('Ford', 100, false, 'vehicle'), ('Ford', 100, true, 'non_vehicle_item');
INSERT INTO public.hero_make_heat VALUES ('Chev', 2, 1, now() - interval '1 hour'), ('FORD', 5, 1, now() - interval '1 hour');

\ir ../migrations/20261213133300_readers_canonical_make_labels.sql

DO $t$
DECLARE v_txt text;
BEGIN
  -- An alias shared by two makes maps to neither; an inactive make's alias does not capture "ford".
  IF EXISTS (SELECT 1 FROM public.canonical_make_labels WHERE make_l = 'shared alias')
     OR (SELECT display_name FROM public.canonical_make_labels WHERE make_l = 'ford') <> 'Ford'
     OR (SELECT display_name FROM public.canonical_make_labels WHERE make_l = 'chev') <> 'Chevrolet'
     OR (SELECT count(*) FROM public.canonical_make_labels) <> (SELECT count(DISTINCT make_l) FROM public.canonical_make_labels) THEN
    RAISE EXCEPTION 'canonical_make_labels: %', (SELECT string_agg(make_l || '>' || display_name, ', ' ORDER BY make_l) FROM public.canonical_make_labels);
  END IF;
  IF NOT has_table_privilege('anon', 'public.canonical_make_labels', 'SELECT') THEN RAISE EXCEPTION 'anon cannot read the labels'; END IF;

  -- The migration's refresh already folded the stored rows: one row per make, raw spellings gone, sums kept;
  -- a make outside canonical_makes folds its case variants under its most common spelling.
  SELECT string_agg(make || '=' || total_heat || '/' || vehicle_count, ', ' ORDER BY make) INTO v_txt FROM public.hero_make_heat;
  IF v_txt IS DISTINCT FROM 'Chevrolet=13/3, Ford=12/2, Land Rover=7/2, Mystery=10/3, Ram=6/1, Shared Alias=9/1, Unknown=1.5/1' THEN
    RAISE EXCEPTION 'hero_make_heat: %', v_txt;
  END IF;
  -- Idempotent.
  PERFORM public.hero_make_heat_refresh();
  IF (SELECT count(*) FROM public.hero_make_heat) <> 7 THEN RAISE EXCEPTION 'second refresh changed the row count'; END IF;
END
$t$;
SELECT 'readers_canonical_make_labels contract ok' AS result;

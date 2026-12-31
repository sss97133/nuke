-- Contract for 20261213181100_model_group_by_alias in a fresh database: an exact group name (any case, extra spaces,
-- with or without punctuation) returns its group and stored count as anon; a prefix or another category does not.
\set ON_ERROR_STOP on
DO $r$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role; END IF;
END $r$;
CREATE TABLE public.search_suggest (category text NOT NULL, key text COLLATE "C" NOT NULL, label text NOT NULL, value text NOT NULL,
  count bigint NOT NULL, PRIMARY KEY (category, key, value));
ALTER TABLE public.search_suggest ENABLE ROW LEVEL SECURITY;
INSERT INTO public.search_suggest VALUES
  ('group', 'gm trucks', 'GM full-size trucks (Chevrolet and GMC)', 'gm_ck', 58000),
  ('group', 'gmtrucks', 'GM full-size trucks (Chevrolet and GMC)', 'gm_ck', 58000),
  ('group', 'c/k', 'GM full-size trucks (Chevrolet and GMC)', 'gm_ck', 58000),
  ('group', 'ck', 'GM full-size trucks (Chevrolet and GMC)', 'gm_ck', 58000),
  ('group', 'squarebody', 'C/K 1973-87 (R/V to 1991)', 'gm_ck_gen3', 14000),
  ('group', 'c10', 'C10 / R10 (half-ton 2WD)', 'gm_ck_series_c10', 9000),
  ('model', 'gm trucks', 'not a group', 'x', 1);
\ir ../migrations/20261213181100_model_group_by_alias.sql
SET ROLE anon;
DO $a$
DECLARE k record;
BEGIN
  SELECT * INTO k FROM public.model_group_by_alias('  GM   Trucks ');
  IF k.group_key <> 'gm_ck' OR k.records <> 58000 THEN RAISE EXCEPTION 'gm trucks: %', k; END IF;
  IF (SELECT group_key FROM public.model_group_by_alias('C/K')) <> 'gm_ck' OR (SELECT group_key FROM public.model_group_by_alias('c-k')) <> 'gm_ck' THEN RAISE EXCEPTION 'c/k'; END IF;
  IF (SELECT group_key FROM public.model_group_by_alias('Squarebody')) <> 'gm_ck_gen3' THEN RAISE EXCEPTION 'squarebody'; END IF;
  IF (SELECT group_key FROM public.model_group_by_alias('c10')) <> 'gm_ck_series_c10' THEN RAISE EXCEPTION 'c10'; END IF;
  IF EXISTS (SELECT 1 FROM public.model_group_by_alias('gm tru')) OR EXISTS (SELECT 1 FROM public.model_group_by_alias(''))
     OR EXISTS (SELECT 1 FROM public.model_group_by_alias(NULL)) OR EXISTS (SELECT 1 FROM public.model_group_by_alias('mustang')) THEN
    RAISE EXCEPTION 'only an exact group name answers'; END IF;
END
$a$;
RESET ROLE;
SELECT 'model_group_by_alias contract ok' AS result;

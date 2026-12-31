-- psql -X -v ON_ERROR_STOP=1 -d dm_refinement_chevrolet_model_aliases -f supabase/sql/test_chevrolet_model_aliases.sql
-- Proves 20261231004000_chevrolet_model_aliases.sql on production's own Chevrolet rows for the models it touches and their neighbours
-- (read 2026-12-30) and production's normalizer and guards: a Chevette is not a Corvette, text that names the model keeps it,
-- a retired name cannot return, a second run changes nothing, the revert restores every list.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.canonical_models') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable database'; END IF;
END $$;
CREATE TABLE public.canonical_models (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), make text NOT NULL, canonical_model text NOT NULL,
  canonical_series text, year_start int, year_end int, body_styles text[], aliases text[] NOT NULL, generation text, notes text,
  created_at timestamptz DEFAULT now(), platform text);
CREATE TABLE public.canonical_generic_words (word text PRIMARY KEY, basis text);
CREATE TABLE public.canonical_model_alias_retirements (id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  model_id uuid NOT NULL REFERENCES public.canonical_models(id) ON DELETE CASCADE, alias text NOT NULL,
  word text NOT NULL CHECK (word = lower(btrim(word))), basis text NOT NULL CHECK (length(btrim(basis)) >= 12),
  retired_at timestamptz NOT NULL DEFAULT now(), retired_by text NOT NULL CHECK (retired_by ~ '^(agent|job):'),
  restored_at timestamptz, restored_by text CHECK (restored_by ~ '^(agent|job):'), restore_basis text,
  CHECK ((restored_at IS NULL) = (restored_by IS NULL) AND (restored_at IS NULL) = (restore_basis IS NULL)));
CREATE UNIQUE INDEX ON public.canonical_model_alias_retirements (model_id, lower(btrim(alias))) WHERE restored_at IS NULL;
INSERT INTO public.canonical_models (id, make, canonical_model, year_start, year_end, aliases) VALUES
  ('3f3e7278-f47c-412f-b6fc-0ab5d8485924', 'CHEVROLET', 'Corvette', 1953, NULL, '{"corvette","CORVETTE","vette","Vette","corvette base"}'),
  ('b551ede2-a52c-4b48-ba4c-39c85c68eb4b', 'CHEVROLET', 'Camaro', 1966, NULL, '{"camaro","CAMARO","copo","copo camaro","iroc-z","yenko","z/28","z28"}'),
  ('5c62fdf4-9b91-404f-aa32-ed3df57ca3e7', 'CHEVROLET', 'Impala', 1956, NULL, '{"impala","IMPALA","impala custom","impala ss"}'),
  ('18684b7a-2406-4660-bfea-f78595181cf6', 'CHEVROLET', 'Nova', 1961, NULL, '{"chevy ii","Chevy II","chevy ii nova","nova","NOVA","nova custom","nova ss","yenko deuce"}'),
  ('0db0d4e5-da39-4ddb-8f95-3aef3021cf79', 'Chevrolet', 'SS', NULL, NULL, '{"ss"}'),
  ('a0c1bede-43a2-4266-952f-fb1e11284e3d', 'Chevrolet', 'Chevette', NULL, NULL, '{"chevette"}'),
  ('2c2f5a0f-7424-49d8-830c-3b5ffa43d0f5', 'Chevrolet', '210', 1953, 1957, '{"210","210 sedan","210 coupe","210 wagon","two-ten"}'),
  ('e9050d46-5257-4362-97d7-7eb185d9c0a4', 'Chevrolet', '150', 1953, 1957, '{"150","150 sedan","one-fifty"}'),
  ('aebc65e7-9760-4936-b6c3-b5233d079df4', 'Chevrolet', 'Chevelle', 1963, NULL, '{"chevelle","chevelle convertible","chevelle custom","chevelle custom coupe","Chevelle Laguna S3","chevelle malibu","chevelle ss","chevelle ss 396","chevelle ss 454","chevelle wagon","Laguna S3","malibu"}'),
  ('ac469ae4-59ff-47eb-aede-7fe30aa75a94', 'Chevrolet', 'Master Deluxe', 1933, 1942, '{"master deluxe","master"}'),
  ('441913a8-e9c9-4e68-b928-2bd1d6ec7f67', 'Chevrolet', 'Biscayne', NULL, NULL, '{"biscayne"}'),
  ('59a2ef49-c5f1-4d8f-93f5-f335051796a1', 'Chevrolet', 'Corvair', NULL, NULL, '{"corvair","cosworth vega","monza","vega"}'),
  ('087360bf-d5b0-48aa-8e62-042fa6325770', 'Chevrolet', 'Special Deluxe', 1941, 1952, '{"special deluxe"}'),
  ('ece32452-7e72-4e0e-9eb8-e5add9217032', 'Chevrolet', '3100', 1947, 1959, '{"3100","3100 pickup","3100 truck","3100 panel","3100 stepside","3100 custom pickup","3100 5-window","3100 5-window pickup","3100 5-window custom pickup","3100 3-window"}'),
  ('00000000-0000-4000-f000-000000000209', 'Chevrolet', 'Custom', 1915, NULL, '{"custom","confederate","eagle","standard"}'),
  ('af3eac23-02a6-47d3-8776-4288afdbe97e', 'Chevrolet', 'Bel Air', NULL, NULL, '{"bel air","belair","bel air convertible","bel air coupe","bel air hardtop","bel air nomad","bel air sedan","bel air wagon","brookwood","delray","el morocco","handyman","independence","townsman","yeoman","deluxe"}'),
  ('5d4192f0-9d02-497f-b4a9-c890c42414fa', 'Chevrolet', 'C10', 1947, NULL, '{"c 10","c-10","c/10","c10","c10 cheyenne","c10 custom","c-10 pickup","c10 pickup","c-10 silverado","c10 silverado","r-10","r10","r-10 silverado","r10 silverado","c10 custom pickup","c10 scottsdale","c10 custom deluxe"}'),
  ('022cef91-1b4b-406d-9f39-d08072175cbd', 'CHEVROLET', 'C10', 1947, NULL, '{"c/10","c10","C 10","C-10","c10 cheyenne","c10 custom","c-10 silverado","c10 silverado","c/k 10","ck10","r-10","r10","r-10 silverado","r10 silverado"}'),
  ('f624bbc9-7d78-45eb-b540-f5ce5487e26a', 'Chevrolet', 'Corvette', 1953, NULL, '{"cerv","split window","split-window","split window coupe","stingray","sting ray"}'),
  ('e569a133-dc4c-497c-8261-0053164953a1', 'Chevrolet', 'Corvette', 1953, NULL, '{"corvette gtp","split window","split-window","split window coupe","stingray","sting ray"}'),
  ('4129e045-4497-4de1-b58d-e1ccfa62253d', 'Chevrolet', 'Corvette', 1953, NULL, '{"manta ray","split window","split-window","split window coupe","stingray","sting ray"}'),
  ('0916df62-aa86-48a8-a672-8923f58aa730', 'Chevrolet', 'Corvette', 1953, NULL, '{"c8","split window","split-window","split window coupe","stingray","sting ray","c1 corvette","c2 corvette","c3 corvette","c4 corvette","c5 corvette","c6 corvette","c7 corvette","c8 corvette"}');
CREATE OR REPLACE FUNCTION public.normalize_vehicle_model(p_make text, p_raw_model text, p_year integer DEFAULT NULL::integer)
 RETURNS TABLE(canonical_model text, canonical_series text, generation text, confidence integer)
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
  cleaned_model TEXT;
  v_canonical_model TEXT;
  v_canonical_series TEXT;
  v_generation TEXT;
  v_confidence INT := 0;
  v_exact_make boolean := p_make IS NOT NULL
    AND position('%' IN p_make) = 0
    AND position('_' IN p_make) = 0
    AND position('\' IN p_make) = 0;
  -- Preserve the separately held GM truck lookup decisions and unqualified make requests.
  v_repaired_rules boolean := p_make IS NOT NULL
    AND lower(p_make) NOT IN ('chevrolet','gmc')
    AND position('%' IN p_make)=0 AND position('_' IN p_make)=0;
BEGIN
  IF p_raw_model IS NULL OR btrim(p_raw_model) = '' THEN
    RETURN QUERY SELECT NULL::TEXT, NULL::TEXT, NULL::TEXT, 0;
    RETURN;
  END IF;

  -- Clean the input: lowercase, trim, remove common junk
  cleaned_model := LOWER(TRIM(p_raw_model));
  -- Remove location suffixes like "in Roseville, California"
  cleaned_model := REGEXP_REPLACE(cleaned_model, '\s+in\s+[a-z]+.*$', '', 'i');
  -- Remove common noise words
  cleaned_model := REGEXP_REPLACE(cleaned_model, '\s+(truck|vehicle|car|for sale)$', '', 'i');
  -- Normalize spaces
  cleaned_model := REGEXP_REPLACE(cleaned_model, '\s+', ' ', 'g');

  -- Try exact alias match first (sargable lower(make) when p_make has no LIKE wildcards)
  IF v_exact_make THEN
    SELECT cm.canonical_model, cm.canonical_series, cm.generation, 100
    INTO v_canonical_model, v_canonical_series, v_generation, v_confidence
    FROM canonical_models cm
    WHERE lower(cm.make) = lower(p_make)
      AND cleaned_model = ANY(cm.aliases)
      AND (p_year IS NULL OR ((cm.year_start <= p_year OR (v_repaired_rules AND cm.year_start IS NULL)) AND (cm.year_end IS NULL OR cm.year_end >= p_year)))
    LIMIT 1;
  ELSE
    SELECT cm.canonical_model, cm.canonical_series, cm.generation, 100
    INTO v_canonical_model, v_canonical_series, v_generation, v_confidence
    FROM canonical_models cm
    WHERE (cm.make ILIKE p_make OR p_make IS NULL)
      AND cleaned_model = ANY(cm.aliases)
      AND (p_year IS NULL OR ((cm.year_start <= p_year OR (v_repaired_rules AND cm.year_start IS NULL)) AND (cm.year_end IS NULL OR cm.year_end >= p_year)))
    LIMIT 1;
  END IF;

  IF v_canonical_model IS NOT NULL THEN
    RETURN QUERY SELECT v_canonical_model, v_canonical_series, v_generation, v_confidence;
    RETURN;
  END IF;

  -- Partial aliases are literal; adjacent digits cannot turn130 into1300 or911 into9110.
  -- Rank what actually matched, rather than an unrelated display-name length.
  IF v_exact_make THEN
    SELECT cm.canonical_model, cm.canonical_series, cm.generation, 75
    INTO v_canonical_model, v_canonical_series, v_generation, v_confidence
    FROM canonical_models cm
    CROSS JOIN LATERAL (
      SELECT max(length(alias)) AS alias_length FROM unnest(cm.aliases) alias
      WHERE (NOT v_repaired_rules AND cleaned_model LIKE '%' || alias || '%')
         OR (v_repaired_rules AND alias <> '' AND position(alias IN cleaned_model) > 0
           AND (left(alias,1) !~ '[0-9]' OR
                substr(cleaned_model,position(alias IN cleaned_model)-1,1) !~ '[0-9]')
           AND (right(alias,1) !~ '[0-9]' OR
                substr(cleaned_model,position(alias IN cleaned_model)+length(alias),1) !~ '[0-9]'))
    ) matched
    WHERE lower(cm.make) = lower(p_make)
      AND matched.alias_length IS NOT NULL
      AND (p_year IS NULL OR ((cm.year_start <= p_year OR (v_repaired_rules AND cm.year_start IS NULL)) AND (cm.year_end IS NULL OR cm.year_end >= p_year)))
    ORDER BY CASE WHEN v_repaired_rules THEN matched.alias_length ELSE length(cm.canonical_model) END DESC,
             length(cm.canonical_model) DESC
    LIMIT 1;
  ELSE
    SELECT cm.canonical_model, cm.canonical_series, cm.generation, 75
    INTO v_canonical_model, v_canonical_series, v_generation, v_confidence
    FROM canonical_models cm
    CROSS JOIN LATERAL (
      SELECT max(length(alias)) AS alias_length FROM unnest(cm.aliases) alias
      WHERE (NOT v_repaired_rules AND cleaned_model LIKE '%' || alias || '%')
         OR (v_repaired_rules AND alias <> '' AND position(alias IN cleaned_model) > 0
           AND (left(alias,1) !~ '[0-9]' OR
                substr(cleaned_model,position(alias IN cleaned_model)-1,1) !~ '[0-9]')
           AND (right(alias,1) !~ '[0-9]' OR
                substr(cleaned_model,position(alias IN cleaned_model)+length(alias),1) !~ '[0-9]'))
    ) matched
    WHERE (cm.make ILIKE p_make OR p_make IS NULL)
      AND matched.alias_length IS NOT NULL
      AND (p_year IS NULL OR ((cm.year_start <= p_year OR (v_repaired_rules AND cm.year_start IS NULL)) AND (cm.year_end IS NULL OR cm.year_end >= p_year)))
    ORDER BY CASE WHEN v_repaired_rules THEN matched.alias_length ELSE length(cm.canonical_model) END DESC,
             length(cm.canonical_model) DESC
    LIMIT 1;
  END IF;

  IF v_canonical_model IS NOT NULL THEN
    RETURN QUERY SELECT v_canonical_model, v_canonical_series, v_generation, v_confidence;
    RETURN;
  END IF;

  -- No match found
  RETURN QUERY SELECT NULL::TEXT, NULL::TEXT, NULL::TEXT, 0;
END;
$function$;
CREATE OR REPLACE FUNCTION public.canonical_models_alias_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE a text;
BEGIN
  IF NEW.aliases IS NULL THEN RETURN NEW; END IF;
  FOREACH a IN ARRAY NEW.aliases LOOP
    IF lower(btrim(a)) <> lower(btrim(coalesce(NEW.canonical_model, ''))) AND EXISTS (
         SELECT 1 FROM public.canonical_generic_words g WHERE g.word = lower(btrim(a))) THEN
      RAISE EXCEPTION 'canonical_models: alias % is a generic word (canonical_generic_words), not a name of model %', a, NEW.id;
    END IF;
    IF TG_OP = 'UPDATE' AND EXISTS (
         SELECT 1 FROM public.canonical_model_alias_retirements r
          WHERE r.model_id = NEW.id AND lower(btrim(r.alias)) = lower(btrim(a)) AND r.restored_at IS NULL) THEN
      RAISE EXCEPTION 'canonical_models: alias % of model % is retired (canonical_model_alias_retirements); restore it with canonical_model_alias_restore', a, NEW.id;
    END IF;
  END LOOP;
  RETURN NEW;
END
$function$;
CREATE OR REPLACE FUNCTION public.canonical_models_name_collision_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE hit text;
BEGIN
  SELECT x INTO hit FROM unnest(coalesce(NEW.aliases, '{}'::text[])) x
   WHERE lower(btrim(x)) <> lower(btrim(NEW.canonical_model))
     AND EXISTS (SELECT 1 FROM public.canonical_models b
                  WHERE b.id <> NEW.id AND lower(btrim(b.make)) = lower(btrim(NEW.make))
                    AND lower(btrim(b.canonical_model)) = lower(btrim(x)))
     AND NOT EXISTS (SELECT 1 FROM public.canonical_model_alias_retirements r
                      WHERE r.model_id = NEW.id AND r.restored_at IS NOT NULL AND r.word = lower(btrim(x)))
   LIMIT 1;
  IF hit IS NOT NULL THEN
    RAISE EXCEPTION 'canonical_models: alias % of % % names another % model row; that model is matched by its own row',
      hit, NEW.make, NEW.canonical_model, NEW.make;
  END IF;
  SELECT a.canonical_model INTO hit FROM public.canonical_models a, unnest(a.aliases) x
   WHERE a.id <> NEW.id AND lower(btrim(a.make)) = lower(btrim(NEW.make))
     AND lower(btrim(x)) = lower(btrim(NEW.canonical_model))
     AND lower(btrim(a.canonical_model)) <> lower(btrim(NEW.canonical_model))
     AND NOT EXISTS (SELECT 1 FROM public.canonical_model_alias_retirements r
                      WHERE r.model_id = a.id AND r.restored_at IS NOT NULL AND r.word = lower(btrim(x)))
   LIMIT 1;
  IF hit IS NOT NULL THEN
    RAISE EXCEPTION 'canonical_models: % % is an alias of % %; retire it there first (canonical_model_alias_retirements)',
      NEW.make, NEW.canonical_model, NEW.make, hit;
  END IF;
  RETURN NEW;
END
$function$;
CREATE TRIGGER canonical_models_alias_guard BEFORE INSERT OR UPDATE OF aliases, canonical_model ON public.canonical_models
  FOR EACH ROW EXECUTE FUNCTION public.canonical_models_alias_guard();
CREATE TRIGGER canonical_models_name_collision_guard BEFORE INSERT OR UPDATE OF aliases, canonical_model, make ON public.canonical_models
  FOR EACH ROW EXECUTE FUNCTION public.canonical_models_name_collision_guard();
CREATE TABLE prior AS SELECT id, aliases FROM public.canonical_models;

CREATE TABLE cases (make text, txt text, y int, before text, after text);
INSERT INTO cases VALUES
  ('Chevrolet','chevette',1981,'Corvette',NULL),
  ('Chevrolet','chevette cs 4-speed',1985,'Corvette',NULL),
  ('Chevrolet','vega gt',null,'Corvair',NULL),
  ('Chevrolet','cosworth vega',null,'Corvair',NULL),
  ('Chevrolet','monza towne coupe',null,'Corvair',NULL),
  ('Chevrolet','deluxe',null,'Bel Air',NULL),
  ('Chevrolet','ae independence sport',null,'Bel Air',NULL),
  ('Chevrolet','brookwood station wagon',null,'Bel Air',NULL),
  ('Chevrolet','yeoman wagon',null,'Bel Air',NULL),
  ('Chevrolet','delray two-door coupe',null,'Bel Air',NULL),
  ('Chevrolet','150 handyman',null,'Bel Air','150'),
  ('Chevrolet','210 handyman wagon',null,'Bel Air','210'),
  ('Chevrolet','3100 deluxe',null,'Bel Air','3100'),
  ('Chevrolet','business coupe',null,'SS',NULL),
  ('Chevrolet','classic',null,'SS',NULL),
  ('Chevrolet','rotating assy',null,'SS',NULL),
  ('Chevrolet','corvette',1967,'Corvette','Corvette'),
  ('Chevrolet','corvette z06',2003,'Corvette','Corvette'),
  ('Chevrolet','corvair monza',null,'Corvair','Corvair'),
  ('Chevrolet','bel air',null,'Bel Air','Bel Air'),
  ('Chevrolet','bel air nomad',null,'Bel Air','Bel Air'),
  ('Chevrolet','special deluxe coupe',1941,'Special Deluxe','Special Deluxe'),
  ('Chevrolet','master deluxe town sedan',1937,'Master Deluxe','Master Deluxe'),
  ('Chevrolet','camaro ss',1969,'Camaro','Camaro'),
  ('Chevrolet','chevelle ss396',1967,'Chevelle','Chevelle'),
  ('Chevrolet','150 handyman',1957,'150','150'),
  ('Chevrolet','vega',1974,NULL,NULL);
CREATE FUNCTION check_cases(is_after boolean) RETURNS void LANGUAGE plpgsql AS $$
DECLARE r record; got text; want text; BEGIN
  FOR r IN SELECT * FROM cases LOOP
    got := (SELECT canonical_model FROM public.normalize_vehicle_model(r.make, r.txt, r.y));
    want := CASE WHEN is_after THEN r.after ELSE r.before END;
    IF got IS DISTINCT FROM want THEN
      RAISE EXCEPTION '% "%" (after=%): got %, want %', r.make, r.txt, is_after, got, want; END IF;
  END LOOP; END $$;

SELECT check_cases(false);
\ir ../migrations/20261231004000_chevrolet_model_aliases.sql
SELECT check_cases(true);
CREATE TABLE once AS SELECT id, aliases FROM public.canonical_models;
\ir ../migrations/20261231004000_chevrolet_model_aliases.sql
SELECT check_cases(true);
DO $$ BEGIN
  IF EXISTS (SELECT FROM public.canonical_models c FULL JOIN once o USING (id) WHERE c.aliases IS DISTINCT FROM o.aliases) THEN
    RAISE EXCEPTION 'a second run changed the catalogue'; END IF;
  BEGIN
    UPDATE public.canonical_models SET aliases = aliases || '{vega}' WHERE canonical_model = 'Corvair';
    RAISE EXCEPTION 'a retired alias came back';
  EXCEPTION WHEN raise_exception THEN IF SQLERRM = 'a retired alias came back' THEN RAISE; END IF; END;
END $$;
\ir revert_20261231004000_chevrolet_model_aliases.sql
SELECT check_cases(false);
DO $$ BEGIN
  IF EXISTS (SELECT FROM public.canonical_models c FULL JOIN prior p USING (id) WHERE c.aliases IS DISTINCT FROM p.aliases) THEN
    RAISE EXCEPTION 'the revert left a different catalogue'; END IF;
END $$;
\echo PASS chevrolet_model_aliases

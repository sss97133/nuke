-- psql -X -v ON_ERROR_STOP=1 -d dm_refinement_ford_truck_aliases -f supabase/sql/test_ford_truck_aliases.sql
-- Proves 20261231003700_ford_truck_aliases.sql on production's own Ford rows for the models it touches and their neighbours
-- (read 2026-12-30) and production's normalizer and guards: a stated F number wins over the trim or body word beside it,
-- text without one keeps its model, a retired name cannot return, a second run changes nothing, the revert restores every list.
-- theirs, a retired name cannot return, a second run changes nothing, and the revert restores every alias list.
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
  ('c9b563cf-e1c9-4cbf-8bf2-4a14df4d4c01', 'Ford', 'Bronco', 1966, NULL, '{"bronco","bronco xlt","bronco custom suv","bronco custom","bronco eddie bauer","bronco 4x4","bronco xlt 4x4","bronco ranger xlt","bronco 5.0"}'),
  ('0e4039f0-f22c-4d48-8e23-534ba1a120cb', 'Ford', 'F-100', NULL, NULL, '{"f100","f-100","f 100","f100 pickup","f-100 pickup","f 100 pickup","f-100 custom pickup","f 100 custom pickup","f100 custom","f-100 custom","f100 stepside","f-100 ranger","f100 ranger"}'),
  ('8f6744af-0c03-4e40-bd85-3cf39a7590a5', 'Ford', 'F-250', 1953, NULL, '{"f250","f-250","f 250","f250 pickup","f-250 pickup","f250 super duty","f-250 super duty","f250 xlt","f250 lariat","super duty"}'),
  ('27ec0503-79d2-4fa7-b8f5-083fba3e5549', 'Ford', 'F-1', NULL, NULL, '{"f1","f-1","f 1","f1 pickup","f-1 pickup","f-1 panel"}'),
  ('c8186c91-b4f7-4ba9-9ee8-ebe2dcec62fa', 'Ford', 'Taurus', NULL, NULL, '{"taurus"}'),
  ('57fd771c-a5d1-47b7-8424-21fa4655ec64', 'Ford', 'Explorer', NULL, NULL, '{"explorer"}'),
  ('6a05ca98-c226-4806-ae5e-860a2579b6c1', 'Ford', 'Ranger', NULL, NULL, '{"ranger"}'),
  ('90660fae-0483-4f84-840f-62daefc9c7cd', 'Ford', 'F-350', NULL, NULL, '{"f-350","f-350 super duty"}'),
  ('25e0f133-784b-49ee-bdff-cbe8b7b7f7a0', 'Ford', 'F-650', NULL, NULL, '{"f-650"}'),
  ('bd4e9817-fdf0-4559-8abd-a22735987d6f', 'Ford', 'F-750', NULL, NULL, '{"f-750"}'),
  ('cda1c4b5-abfb-406e-8a4f-7a4b71d0df49', 'Ford', 'E-450', NULL, NULL, '{"e-450"}'),
  ('a544428b-acfc-4de2-afb3-5dbb81e6f8a6', 'Ford', 'F-550', NULL, NULL, '{"cab over","f-550","f550","f650","f 750","minnie winnie","motor coach"}'),
  ('422eae4a-9722-4691-ae73-adfcf1d5da93', 'Ford', 'F-800', NULL, NULL, '{"f-800"}'),
  ('c0fc3c1d-a479-4106-87cb-dacf4ffa8428', 'Ford', 'F-150 Heritage', NULL, NULL, '{"f-150 heritage"}'),
  ('99eaa3c1-cf8b-4c20-a83e-56f774f59012', 'Ford', 'F-Super Duty', NULL, NULL, '{"f-super duty"}'),
  ('aba3fa36-920d-474a-81fc-d0bd945726ca', 'Ford', 'F-700', NULL, NULL, '{"f-700"}'),
  ('f5051511-0d96-4f41-8de7-9b313941dfba', 'Ford', 'F-600', NULL, NULL, '{"f-600"}'),
  ('6e7b3250-2fc9-4a76-9ab5-e2161d1729dd', 'Ford', 'Deluxe', NULL, NULL, '{"1 2 ton","business","Cabriolet","convertible sedan","deluxe","deluxe convertible","deluxe coupe","deluxe sedan","deluxe tudor","e450","f","f600","flatbed truck","hot rod","jeep","Model 18","Model 48","model 68","model 76","sedan delivery","super deluxe","tow truck"}'),
  ('4452b040-8161-4c4b-a98e-7311ee07584c', 'Ford', 'F-350', 1948, NULL, '{"f350","f-350","f 350","f350 super duty","f-350 super duty"}'),
  ('09ff5ba6-550e-40e3-beeb-d6df30e39de4', 'Ford', 'F-250', 1953, NULL, '{"f250","f-250","f 250","f250 super duty","super duty","f-250 super duty"}'),
  ('a35a7db1-d3ba-4517-8d72-e0bd2fefe3fe', 'Ford', 'F-100', NULL, NULL, '{"f100","f-100","f 100","f100 pickup"}'),
  ('d21850ce-09c0-4144-853f-5e3b528bd0cc', 'Ford', 'F-150', NULL, NULL, '{"f 150","f-150","f150","f150 raptor","hennessey venom 775","raptor","raptor r","svt lightning"}'),
  ('b9229824-468a-4ec9-a667-2bc33063a5c2', 'Ford', 'Pickup', 1903, NULL, '{"pickup"}'),
  ('0599e6d3-e5f1-44af-ae3b-71cbcbd1f1f1', 'Ford', 'E-350', NULL, NULL, '{"e-350","e350","e 350","econoline 350"}'),
  ('c524f303-6928-415f-abe9-8ffce948e82d', 'Ford', 'Roadster', 1903, NULL, '{"roadster","custom roadster","hi-boy","highboy","hi boy","hi-boy roadster","roadster hi-boy"}'),
  ('8a8271f8-d299-4b55-837a-35ca919f8937', 'Ford', 'Mustang', 1964, NULL, '{"boss 302","boss 429","gt350","mach 1","mustang","mustang boss 302","mustang boss 302 fastback","mustang boss 429","mustang boss 429 fastback","mustang bullitt","mustang california special","mustang cobra","mustang convertible","mustang coupe","mustang custom fastback","mustang ecoboost","mustang fastback","mustang grande","mustang gt","mustang gt350","mustang gt convertible","mustang gt coupe","mustang gt fastback","mustang ii","mustang lx","mustang lx 5.0","mustang mach 1","mustang mach 1 fastback","mustang shelby gt500","mustang shelby super snake","mustang svo","mustang svt cobra","shelby","shelby gt350","shelby gt350h","shelby gt350r","shelby gt500","shelby gt500kr","shelby super snake","super snake"}'),
  ('00000000-0000-4000-f000-000000000027', 'Ford', 'Econoline', 1961, NULL, '{"econoline","e100","e150","e250","e350","club wagon"}'),
  ('2fb1b341-4d56-4064-b24b-171b86ecca89', 'Ford', 'Custom', NULL, NULL, '{"300","anglia","coe","crestliner","custom","custom 300","custom 500","customline","dearborn deuce","gpw","model 40","parklane","pinto","ranch","standard","xl"}'),
  ('9a9384bd-4ffb-436b-bbc9-6ffd6903690a', 'Ford', 'F-450', NULL, NULL, '{"f 450","f-450","f450","f-450 super duty"}'),
  ('8e5762d2-f4b6-475c-a97f-12185f4688e9', 'Ford', 'F-150', NULL, NULL, '{"f 150","f-150","f150","f150 king ranch","f-150 lariat","f150 lariat","f-150 lightning","f150 lightning","f-150 pickup","f150 pickup","f-150 raptor","f150 raptor","f-150 xlt","f150 xlt","hennessey venom 775","raptor","raptor r","svt lightning"}');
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
  ('Ford','f-250 ranger camper special',1977,'Ranger','F-250'),
  ('Ford','f-250 custom 4×4 4-speed',1978,'Custom','F-250'),
  ('Ford','f-250 highboy 4×4',1976,'Roadster','F-250'),
  ('Ford','f550 super duty',2005,'F-250','F-550'),
  ('Ford','super duty f-450',2008,'F-250','F-450'),
  ('Ford','f 550 super',2005,'Deluxe','F-550'),
  ('Ford','f600',1978,'Deluxe','F-600'),
  ('Ford','f650',2005,'F-550','F-650'),
  ('Ford','f-150 · xlt pickup 2d 8 ft',1995,'Pickup','F-150'),
  ('Ford','f150 shelby super snake',2020,'Mustang','F-150'),
  ('Ford','f-150 shelby',2018,'Mustang','F-150'),
  ('Ford','f-350 ranger xlt super camper special',1975,'Ranger','F-350'),
  ('Ford','f-100 sport custom',1970,'Custom','F-100'),
  ('Ford','f-250 explorer',1978,'Explorer','F-250'),
  ('Ford','e450',2008,'Deluxe','E-450'),
  ('Ford','f-150',2015,'F-150','F-150'),
  ('Ford','f-250',1978,'F-250','F-250'),
  ('Ford','f-1 pickup',1950,'F-1','F-1'),
  ('Ford','f-150 heritage',2004,'F-150 Heritage','F-150 Heritage'),
  ('Ford','ranger xlt',1994,'Ranger','Ranger'),
  ('Ford','custom 300',1957,'Custom','Custom'),
  ('Ford','highboy roadster',1932,'Roadster','Roadster'),
  ('Ford','pickup',1936,'Pickup','Pickup'),
  ('Ford','explorer limited',2008,'Explorer','Explorer'),
  ('Ford','bronco ranger xlt',1978,'Bronco','Bronco'),
  ('Ford','deluxe coupe',1940,'Deluxe','Deluxe'),
  ('Ford','super duty',2008,'F-250','F-250'),
  ('Ford','gt350',1966,'Mustang','Mustang'),
  ('Ford','f-series',1980,'Deluxe',NULL);
CREATE FUNCTION check_cases(is_after boolean) RETURNS void LANGUAGE plpgsql AS $$
DECLARE r record; got text; want text; BEGIN
  FOR r IN SELECT * FROM cases LOOP
    got := (SELECT canonical_model FROM public.normalize_vehicle_model(r.make, r.txt, r.y));
    want := CASE WHEN is_after THEN r.after ELSE r.before END;
    IF got IS DISTINCT FROM want THEN
      RAISE EXCEPTION '% "%" (after=%): got %, want %', r.make, r.txt, is_after, got, want; END IF;
  END LOOP; END $$;

SELECT check_cases(false);
\ir ../migrations/20261231003700_ford_truck_aliases.sql
SELECT check_cases(true);
CREATE TABLE once AS SELECT id, aliases FROM public.canonical_models;
\ir ../migrations/20261231003700_ford_truck_aliases.sql
SELECT check_cases(true);
DO $$ BEGIN
  IF EXISTS (SELECT FROM public.canonical_models c FULL JOIN once o USING (id) WHERE c.aliases IS DISTINCT FROM o.aliases) THEN
    RAISE EXCEPTION 'a second run changed the catalogue'; END IF;
  BEGIN
    UPDATE public.canonical_models SET aliases = aliases || '{f}' WHERE canonical_model = 'Deluxe';
    RAISE EXCEPTION 'a retired alias came back';
  EXCEPTION WHEN raise_exception THEN IF SQLERRM = 'a retired alias came back' THEN RAISE; END IF; END;
END $$;
\ir revert_20261231003700_ford_truck_aliases.sql
SELECT check_cases(false);
DO $$ BEGIN
  IF EXISTS (SELECT FROM public.canonical_models c FULL JOIN prior p USING (id) WHERE c.aliases IS DISTINCT FROM p.aliases) THEN
    RAISE EXCEPTION 'the revert left a different catalogue'; END IF;
END $$;
\echo PASS ford_truck_aliases

-- Contract for 20261230235850_card_headline_cylinders.sql: a card leads with a stated cylinder count, reads "3.0-Liter", and
-- otherwise keeps its year. The two face readers are stand-ins that hold production's text at the places the migration
-- edits (read 2026-12-30); the parser is the real one. Synthetic rows only.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.cars') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
END $$;
CREATE TABLE public.cars (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), name text, year integer DEFAULT 1995, row_hp integer, desc_hp integer,
  engine_liters numeric, engine_size text, engine_type text, model text, k_cylinders smallint, sp jsonb DEFAULT '{}');
CREATE OR REPLACE FUNCTION public.card_listing_engine_phrase(p_text text, p_model text DEFAULT NULL)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO 'pg_catalog'
AS $function$
  WITH m AS (
    SELECT n, btrim(regexp_replace(x[1], '\s+', ' ', 'g')) AS phrase
      FROM regexp_matches(left(p_text, 32000),
             '(?:^|[^0-9.$-])((?:[1-9]\.[0-9])\s?(?:l|liter|litre|ltr)\y(?:\s?v-?(?:6|8|10|12)\y|\s?i-?[46]\y)?|(?:[1-9]\.[0-9])\s?v-?(?:6|8|10|12)\y|[2-4][0-9]{2}\s?(?:ci|cid)\y|[2-4][0-9]{2}\s?v-?8\y)',
             'gi') WITH ORDINALITY AS r(x, n)
  ), l AS (
    SELECT n, phrase,
           CASE WHEN phrase ~ '^[1-9]\.[0-9]' THEN substring(phrase FROM '^([1-9]\.[0-9])')::numeric
                ELSE round(substring(phrase FROM '^([2-4][0-9]{2})')::numeric * 0.016387, 1) END AS liters
      FROM m
     -- A three-digit number that is the model's own ("LS 400", "F-350", "3500") is a model name, not cubic inches.
     WHERE NOT (phrase ~ '^[2-4][0-9]{2}' AND coalesce(p_model, '') LIKE '%' || substring(phrase FROM '^([2-4][0-9]{2})') || '%')
  )
  SELECT CASE WHEN count(*) > 0 AND max(liters) - min(liters) <= 0.15
              THEN jsonb_build_object('phrase', (array_agg(phrase ORDER BY n))[1],
                                      'liters', (array_agg(liters ORDER BY n))[1]) END
    FROM l;
$function$;
CREATE FUNCTION public.vehicle_card_face_fold_compute(p_vehicle_ids uuid[])
RETURNS TABLE(id uuid, value text, label text, basis text, horsepower integer) LANGUAGE plpgsql STABLE AS $function$
BEGIN
  RETURN QUERY
  WITH v0 AS (
    SELECT r.*, public.card_listing_engine_phrase(r.engine_size, r.model) AS rowp FROM public.cars r WHERE r.id = ANY (p_vehicle_ids)
  ), v AS (
    SELECT v0.*,
           coalesce(v0.row_hp, v0.desc_hp) AS horsepower,
           (v0.row_hp IS NULL AND v0.desc_hp IS NOT NULL) AS hp_listed
      FROM v0
  )
  SELECT v.id,
         CASE WHEN v.horsepower > 0 THEN v.horsepower::text
              WHEN v.engine_liters > 0 THEN to_char(v.engine_liters, 'FM90.0')
              WHEN (v.rowp->>'liters')::numeric > 0 THEN to_char((v.rowp->>'liters')::numeric, 'FM90.0')
              WHEN v.k_cylinders > 0 THEN v.k_cylinders::text
              ELSE v.year::text END,
         CASE WHEN v.horsepower > 0 THEN 'HP'
              WHEN v.engine_liters > 0 THEN 'L'
              WHEN (v.rowp->>'liters')::numeric > 0 THEN 'L'
              WHEN v.k_cylinders > 0 THEN 'CYL'
              WHEN v.year IS NOT NULL THEN 'YR' END,
         CASE WHEN v.horsepower > 0 THEN 'vehicles.horsepower'
              WHEN v.engine_liters > 0 THEN 'vehicles.engine_liters'
              WHEN (v.rowp->>'liters')::numeric > 0 THEN 'vehicles.engine_size'
              WHEN v.k_cylinders > 0 THEN 'listing.cylinders'
              WHEN v.year IS NOT NULL THEN 'vehicles.year' END,
         nullif(v.horsepower, 0)
    FROM v;
END
$function$;
CREATE FUNCTION public.vehicle_card_face_live(p_vehicle_ids uuid[])
RETURNS TABLE(id uuid, value text, label text, basis text, horsepower integer) LANGUAGE plpgsql STABLE AS $function$
BEGIN
  RETURN QUERY
  WITH v0 AS (
    SELECT r.*, public.card_listing_engine_phrase(r.engine_size, r.model) AS rowp FROM public.cars r WHERE r.id = ANY (p_vehicle_ids)
  ), v AS (
    SELECT v0.*,
           coalesce(v0.row_hp, v0.desc_hp) AS horsepower,
           (v0.row_hp IS NULL AND v0.desc_hp IS NOT NULL) AS hp_listed
      FROM v0
  )
  SELECT v.id,
         CASE WHEN v.horsepower > 0 THEN v.horsepower::text
              WHEN v.engine_liters > 0 THEN to_char(v.engine_liters, 'FM90.0')
              WHEN (v.rowp->>'liters')::numeric > 0 THEN to_char((v.rowp->>'liters')::numeric, 'FM90.0')
              WHEN v.k_cylinders > 0 THEN v.k_cylinders::text
              ELSE v.year::text END,
         CASE WHEN v.horsepower > 0 THEN 'HP'
              WHEN v.engine_liters > 0 THEN 'L'
              WHEN (v.rowp->>'liters')::numeric > 0 THEN 'L'
              WHEN v.k_cylinders > 0 THEN 'CYL'
              WHEN v.year IS NOT NULL THEN 'YR' END,
         CASE WHEN v.horsepower > 0 THEN 'vehicles.horsepower'
              WHEN v.engine_liters > 0 THEN 'vehicles.engine_liters'
              WHEN (v.rowp->>'liters')::numeric > 0 THEN 'vehicles.engine_size'
              WHEN v.k_cylinders > 0 THEN 'listing.cylinders'
              WHEN v.year IS NOT NULL THEN 'vehicles.year' END,
         nullif(v.horsepower, 0)
    FROM v;
END
$function$;

CREATE TEMP TABLE was AS SELECT oid, prosrc FROM pg_proc WHERE proname IN ('vehicle_card_face_fold_compute', 'vehicle_card_face_live', 'card_listing_engine_phrase');
\ir ../migrations/20261230235850_card_headline_cylinders.sql
\ir ../migrations/20261230235850_card_headline_cylinders.sql

INSERT INTO public.cars (name, row_hp, engine_liters, engine_size, engine_type, k_cylinders, sp) VALUES
  ('nothing',   NULL, NULL, NULL, NULL, NULL, '{}'),
  ('type cyl',  NULL, NULL, NULL, '6-Cylinder', NULL, '{}'),
  ('type vee',  NULL, NULL, NULL, 'V8', NULL, '{}'),
  ('described', NULL, NULL, NULL, NULL, NULL, '{"cylinders": 4}'),
  ('listed',    NULL, NULL, NULL, 'V8', 6, '{"cylinders": 4}'),
  ('hyphen',    NULL, NULL, 'Turbocharged 3.0-Liter Diesel V6', 'V6', NULL, '{}'),
  ('power',     300,  NULL, NULL, 'V8', NULL, '{}'),
  ('no count',  NULL, NULL, NULL, 'Electric', NULL, '{"cylinders": 0}');
DO $t$
DECLARE r record;
BEGIN
  FOR r IN
    SELECT c.name, f.fn, concat_ws('/', f.value, f.label, f.basis) AS got, w.want
      FROM public.cars c
      JOIN (VALUES ('nothing', '1995/YR/vehicles.year'), ('type cyl', '6/CYL/vehicles.engine_type'), ('type vee', '8/CYL/vehicles.engine_type'),
        ('described', '4/CYL/listing.description (stated)'), ('listed', '6/CYL/listing.cylinders'), ('hyphen', '3.0/L/vehicles.engine_size'),
        ('power', '300/HP/vehicles.horsepower'), ('no count', '1995/YR/vehicles.year')) w(name, want) USING (name)
      CROSS JOIN LATERAL (SELECT 'fold' AS fn, x.* FROM public.vehicle_card_face_fold_compute(ARRAY[c.id]) x
        UNION ALL SELECT 'live', x.* FROM public.vehicle_card_face_live(ARRAY[c.id]) x) f
  LOOP
    IF r.got IS DISTINCT FROM r.want THEN RAISE EXCEPTION '% (%): got %, want %', r.name, r.fn, r.got, r.want; END IF;
  END LOOP;
  FOR r IN SELECT t.txt, public.card_listing_engine_phrase(t.txt, t.model)->>'liters' AS got, t.want
    FROM (VALUES ('3.0-Liter V6', NULL, '3.0'), ('4.3 L V6', NULL, '4.3'), ('5.7L V8', NULL, '5.7'), ('350 V8', NULL, '5.7'),
      ('LS 400 V8', 'LS 400', NULL), ('a 4.3-Liter in place of the 5.7 L', NULL, NULL), ('2.5-inch exhaust', NULL, NULL),
      ('1990-1995 brochure', NULL, NULL)) t(txt, model, want)
  LOOP
    IF r.got IS DISTINCT FROM r.want THEN RAISE EXCEPTION '"%": got %, want %', r.txt, r.got, r.want; END IF;
  END LOOP;
END $t$;

\ir ../rollbacks/20261230235850_card_headline_cylinders_down.sql
\ir ../rollbacks/20261230235850_card_headline_cylinders_down.sql
DO $$ BEGIN
  IF EXISTS (SELECT FROM was JOIN pg_proc p USING (oid) WHERE p.prosrc <> was.prosrc) THEN RAISE EXCEPTION 'the undo must restore all three functions'; END IF;
END $$;
SELECT 'ok' AS card_headline_cylinders;

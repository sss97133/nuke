-- psql -X -v ON_ERROR_STOP=1 -d dm_refinement_chevelle_end -f supabase/sql/test_chevelle_end_malibu_start.sql
-- Proves 20261231004300_chevelle_end_malibu_start.sql on production's catalogue rows (read 2026-12-30), with the lookup of 20261231004200: a Malibu is a
-- Chevelle until 1977 and a Malibu from 1978, in two stored orders, before and after, a second run, the revert.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.canonical_models') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable database'; END IF;
END $$;
CREATE TABLE public.canonical_models (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), make text NOT NULL, canonical_model text NOT NULL,
  canonical_series text, generation text, year_start int, year_end int, generation_from int, generation_to int, generation_wording text,
  generation_wording_to int, aliases text[] NOT NULL, notes text);
CREATE TABLE public.canonical_model_alias_retirements (id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  model_id uuid NOT NULL REFERENCES public.canonical_models(id) ON DELETE CASCADE, alias text NOT NULL,
  word text NOT NULL, basis text NOT NULL, retired_at timestamptz NOT NULL DEFAULT now(), retired_by text NOT NULL,
  restored_at timestamptz, restored_by text, restore_basis text);
INSERT INTO public.canonical_models (id, make, canonical_model, canonical_series, generation, year_start, year_end, generation_from, generation_to, generation_wording, generation_wording_to, aliases) VALUES
  ('aebc65e7-9760-4936-b6c3-b5233d079df4', 'Chevrolet', 'Chevelle', 'Chevelle', NULL, 1963, NULL, NULL, NULL, NULL, NULL, '{chevelle,"chevelle convertible","chevelle custom","chevelle custom coupe","Chevelle Laguna S3","chevelle malibu","chevelle ss","chevelle ss 396","chevelle ss 454","chevelle wagon","Laguna S3",malibu}'),
  ('8da5acff-f1f1-46b9-89aa-581f1e731023', 'Chevrolet', 'Malibu', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{malibu}'),
  ('00000000-0000-4000-b000-000000001928', 'Chevrolet', 'Pickup', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"1 2 ton",3200,"3 window",3-window,5700,"5 window",5-window,6400,c50,c5500,c60,coe,cst,"cst 10",cst10,"custom pickup",k2500,k3500,napco,panel,pickup,scottsdale,thriftmaster}'),
  ('73934014-80a9-49e4-9b22-f14330a12184', 'Chevrolet', 'Malibu Classic', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"malibu classic"}'),
  ('1f09c870-18e8-4458-8d5e-2ddaf6eb46b1', 'Chevrolet', 'Malibu Limited', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"malibu limited"}');
CREATE TABLE public.model_year_rules (make text, model text, year_start int, year_end int, model_line_from int, citation text);
INSERT INTO public.model_year_rules VALUES ('CHEVROLET', 'Silverado', 1975, 2099, 1999, 'https://en.wikipedia.org/wiki/Chevrolet_C/K'),
  ('GMC', 'Sierra', 1972, 2099, 1988, 'https://en.wikipedia.org/wiki/Chevrolet_C/K'), ('CHEVROLET', 'Corvair', 1960, 1969, NULL, NULL);

CREATE TABLE public.vehicle_decode_rules (rule_key text, make text, code text, year_min int, qualifiers jsonb, citation_url text, superseded_at timestamptz);
INSERT INTO public.vehicle_decode_rules VALUES
  ('model_group_member', 'Chevrolet', 'gm_ck_gmt400', 1988, '{"name_pattern": "\\m[ck][- /]?(?:1500|2500|3500)\\M"}', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', NULL),
  ('model_group_member', 'Chevrolet', 'gm_ck_gmt400', 1992, '{"name_pattern": "."}', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', NULL);

CREATE TABLE expected (n serial, make text, model text, y int, before text, after text, label text, why text);
INSERT INTO expected (make, model, y, before, after, label, why) VALUES
  ('Chevrolet', 'malibu', 1968, 'Chevelle', 'Chevelle', NULL, 'a trim of the Chevelle'),
  ('Chevrolet', 'malibu classic', 1977, 'Chevelle', 'Chevelle', NULL, 'the last Chevelle year'),
  ('Chevrolet', 'chevelle ss 396', 1970, 'Chevelle', 'Chevelle', NULL, 'not changed'),
  ('Chevrolet', 'chevelle laguna s3', 1975, 'Chevelle', 'Chevelle', NULL, 'not changed'),
  ('Chevrolet', 'malibu', 1978, 'Chevelle', 'Malibu', NULL, 'its first year as a model'),
  ('Chevrolet', 'malibu', 1983, 'Chevelle', 'Malibu', NULL, 'the same'),
  ('Chevrolet', 'malibu classic estate', 1979, 'Chevelle', 'Malibu Classic', NULL, 'the longer name in the text'),
  ('Chevrolet', 'malibu limited', 1980, 'Chevelle', 'Malibu', NULL, 'Malibu Limited was 2016 only'),
  ('Chevrolet', 'malibu · lt sedan 4d', 2016, 'Chevelle', 'Malibu', NULL, 'a Malibu'),
  ('Chevrolet', 'malibu limited · lt sedan 4d', 2016, 'Chevelle', 'Malibu Limited', NULL, '2016 only'),
  ('Chevrolet', 'malibu limited', 2018, 'Chevelle', 'Malibu', NULL, 'not 2016'),
  ('Chevrolet', 'chevelle', 2005, 'Chevelle', NULL, NULL, 'no Chevelle was made after 1977'),
  ('Chevrolet', 'malibu', 1955, 'Malibu', NULL, NULL, 'no Malibu before 1964');

CREATE PROCEDURE restore_order(rev boolean) LANGUAGE plpgsql AS $$
BEGIN
  DROP TABLE IF EXISTS held; CREATE TEMP TABLE held AS SELECT row_number() OVER (ORDER BY id) n, to_jsonb(c) r FROM public.canonical_models c;
  DROP TABLE IF EXISTS held_r; CREATE TEMP TABLE held_r AS SELECT * FROM public.canonical_model_alias_retirements;
  DELETE FROM public.canonical_models; -- guardrail-allow: a disposable database's copy
  INSERT INTO public.canonical_models SELECT p.* FROM held, jsonb_populate_record(NULL::public.canonical_models, r) p ORDER BY CASE WHEN rev THEN -n ELSE n END;
  INSERT INTO public.canonical_model_alias_retirements SELECT * FROM held_r;
END $$;
CREATE PROCEDURE check_names(side text) LANGUAGE plpgsql AS $$
DECLARE bad text; turn boolean;
BEGIN
  FOREACH turn IN ARRAY '{t,f}'::boolean[] LOOP
    CALL restore_order(turn);
    SELECT string_agg(format('%s %s %s: %s %s, expected %s (%s)', e.make, e.model, e.y, g.canonical_model, g.generation, CASE side WHEN 'before' THEN before ELSE after END, why), E'\n')
      INTO bad FROM expected e LEFT JOIN LATERAL public.normalize_vehicle_model(e.make, e.model, e.y) g ON true
     WHERE g.canonical_model IS DISTINCT FROM CASE side WHEN 'before' THEN before ELSE after END
        OR (side = 'after' AND g.generation IS DISTINCT FROM e.label);
    IF bad IS NOT NULL THEN RAISE EXCEPTION E'% (stored backwards: %):\n%', side, turn, bad; END IF;
  END LOOP;
END $$;

-- The lookup this migration builds on: the revert of 20261231004200 carries the body before it, the migration its own.
\ir revert_20261231004200_undated_gm_model_rows.sql
\ir ../migrations/20261231004200_undated_gm_model_rows.sql
CREATE TABLE start AS SELECT * FROM public.canonical_models;
CALL check_names('before');
\ir ../migrations/20261231004300_chevelle_end_malibu_start.sql
CALL check_names('after');
CREATE TABLE once AS SELECT * FROM public.canonical_models;
\ir ../migrations/20261231004300_chevelle_end_malibu_start.sql
CALL check_names('after');
DO $$ BEGIN
  IF EXISTS (SELECT * FROM once EXCEPT SELECT * FROM public.canonical_models) THEN RAISE EXCEPTION 'a second run changed a row'; END IF;
END $$;
\ir revert_20261231004300_chevelle_end_malibu_start.sql
CALL check_names('before');
DO $$ BEGIN
  IF EXISTS (SELECT * FROM start EXCEPT SELECT * FROM public.canonical_models) THEN RAISE EXCEPTION 'the revert left a row changed'; END IF;
END $$;
\echo Chevelle ends and Malibu starts: contract holds

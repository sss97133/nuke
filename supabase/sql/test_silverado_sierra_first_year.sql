-- psql -X -v ON_ERROR_STOP=1 -d dm_refinement_silverado_sierra -f supabase/sql/test_silverado_sierra_first_year.sql
-- Proves 20261231004400_silverado_sierra_first_year.sql on production's catalogue rows (read 2026-12-30), after 20261231004200: a truck is named
-- as it was sold, a text that says C1500 or K1500 keeps that name, no van or Yukon becomes a Sierra, a second run changes
-- nothing, the revert restores the old answers and rows.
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
('fe31605e-5932-4c20-aa3b-d7e95bbd417a', 'Chevrolet', '3500', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{3500}'),
  ('c445ebf4-59d4-4538-aac3-f180ff971a8c', 'Chevrolet', '3500HD', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{3500hd}'),
  ('0cee353d-4df2-4634-b9ca-b9dce6cbec0e', 'Chevrolet', 'C1500', 'C/K Series', 'OBS', 1947, NULL, 1988, 1998, E'\\m[ck][- /]?(?:1500|2500|3500)\\M|^(?!.*(?:\\m[rv][- /]?(?:10|20|30|1500|2500|3500)\\M|suburban|blazer|crew))', 1991, '{c1500,c-1500,"c 1500",1500,"c1500 custom pickup","1500 custom pickup"}'),
  ('bb87e2e1-d14c-45ff-8cc4-46e98cf71f38', 'Chevrolet', 'C2500', 'C/K Series', 'OBS', 1960, NULL, 1988, 1998, E'\\m[ck][- /]?(?:1500|2500|3500)\\M|\\mext(?:ended|\\.)?[- ]?cab\\M', 1991, '{c2500,c-2500,"c 2500",2500}'),
  ('0b5386d6-be3a-4da7-b6ef-ff4eacc1c7c4', 'Chevrolet', 'C3500', 'C/K Series', 'OBS', 1988, 1998, 1988, 1998, E'\\m[ck][- /]?(?:1500|2500|3500)\\M|\\mext(?:ended|\\.)?[- ]?cab\\M', 1991, '{c3500,c-3500,"c 3500",3500}'),
  ('00000000-0000-4000-f000-000000000209', 'Chevrolet', 'Custom', NULL, NULL, 1915, NULL, NULL, NULL, NULL, NULL, '{custom,confederate,eagle,standard}'),
  ('f47e0e1d-a8fd-4c1b-a3ff-ad2b7863f0c8', 'Chevrolet', 'K1500', 'C/K Series', 'OBS', 1960, NULL, 1988, 1998, E'\\m[ck][- /]?(?:1500|2500|3500)\\M|^(?!.*(?:\\m[rv][- /]?(?:10|20|30|1500|2500|3500)\\M|suburban|blazer|crew))', 1991, '{k1500,k-1500,"k 1500","1500 4x4","k1500 custom pickup"}'),
  ('00000000-0000-4000-b000-000000001928', 'Chevrolet', 'Pickup', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"1 2 ton",3200,"3 window",3-window,5700,"5 window",5-window,6400,c50,c5500,c60,coe,cst,"cst 10",cst10,"custom pickup",k2500,k3500,napco,panel,pickup,scottsdale,thriftmaster}'),
  ('fad04462-dcfd-433a-9cb6-2c19f6a3b973', 'Chevrolet', 'Silverado', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{silverado,"silverado 1500","silverado 2500","silverado 2500hd","silverado 3500","silverado 3500hd","silverado pickup"}'),
  ('0ee991fd-6577-4843-bb1d-8faf0c9727bd', 'Chevrolet', 'Silverado HD', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"silverado hd"}'),
  ('b85c80b6-8785-4b7f-9fb7-5748cb18c52a', 'Chevrolet', 'Silverado LD', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"silverado ld"}'),
  ('754dc3ce-99ac-4851-8e64-eb49d1c66178', 'Chevrolet', 'Styleline', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{styleline,"styleline deluxe","styleline special"}'),
  ('aa8c2885-0603-4ee3-a4c6-87651249e301', 'Chevrolet', 'Suburban', 'Suburban', NULL, 1935, NULL, NULL, NULL, NULL, NULL, '{burban,sub,suburban,Surburban}'),
  ('c9abc887-a446-4fb5-a43c-5636b41f6c96', 'CHEVROLET', 'C1500', 'C/K', NULL, 1947, NULL, NULL, NULL, NULL, NULL, '{c1500,C-1500,1500,"c/k 1500"}'),
  ('fd8e9087-23c3-49f7-8ef8-67d56b3317be', 'CHEVROLET', 'K1500', 'C/K', NULL, 1960, NULL, NULL, NULL, NULL, NULL, '{k1500,K-1500}'),
  ('8448e775-15cf-43e2-a93a-8b754ddcd0d0', 'CHEVROLET', 'Suburban', 'Suburban', NULL, 1935, NULL, NULL, NULL, NULL, NULL, '{suburban,SUBURBAN,burb,burban}'),
  ('0ad28a5e-0e45-4280-935c-f6cff2154c28', 'GMC', 'C1500', 'C/K', NULL, 1960, NULL, NULL, NULL, NULL, NULL, '{1500,"1500 sierra","1500 sierra classic",c10,c-15,c15,c1500,C-1500,"c1500 sierra","c15 sierra",r-1500,r1500,"r1500 sierra"}'),
  ('17159bff-0fb2-4a66-8237-c38a6c0367b3', 'GMC', 'Envoy', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{envoy}'),
  ('94cb5799-c901-41a5-a6ea-0ebaa87260f8', 'GMC', 'Jimmy', 'Jimmy', NULL, 1970, 2001, NULL, NULL, NULL, NULL, '{jimmy,JIMMY}'),
  ('e982bd2c-d8f5-484b-91ac-850f21d764f3', 'GMC', 'Jimmy', 'Jimmy', 'Squarebody', 1970, 1991, 1973, 1991, NULL, NULL, '{jimmy,"full size jimmy","k5 jimmy"}'),
  ('ca121299-c4e4-4175-b705-0002d458b7d0', 'GMC', 'K1500', 'C/K', NULL, 1960, NULL, NULL, NULL, NULL, NULL, '{k10,k-15,k15,k1500,K-1500,"k1500 sierra","k1500 sierra classic","k15 sierra",v-1500,v1500,"v1500 sierra"}'),
  ('9206d319-8ad4-4bd9-89a2-7a249d30d862', 'GMC', 'Savana', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{savana}'),
  ('041a628a-b9c3-45ba-b2a8-68eeb0c297f5', 'GMC', 'Sierra', 'Sierra', NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{2500,"2500 hd",2500hd,3500,denali,"denali ultimate","denali xl",sierra,SIERRA}'),
  ('4479e82f-16a3-4986-8842-f6c24a8e4284', 'GMC', 'Sierra HD', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"sierra hd"}'),
  ('af7e7596-b0d9-49ce-ac8d-e81ff48f2b0c', 'GMC', 'Sierra Limited', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"sierra limited"}'),
  ('f5c8985f-2a6b-43c1-868a-169a4981ad71', 'GMC', 'Vandura', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{vandura}'),
  ('dbba5e0a-19d6-429f-b1b6-3b51626ae8bf', 'GMC', 'Yukon', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{yukon}'),
  ('00000000-0000-4000-f000-000000000002', 'Nissan', 'Figaro', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{figaro,"be 1",pao,"s cargo",march}'),
  ('c977e218-cd4d-4e83-bb29-09fd7b846485', 'Toyota', 'Land Cruiser', 'Land Cruiser 80', 'J80', NULL, NULL, NULL, NULL, NULL, NULL, '{"80 series land cruiser",bandeirante,"bandeirante bj55 5-speed","bandeirante oj50","bandeirante oj55",bj-40,fj-40,fj-43,fj-45,"fj 45lv",fj-55,fj-60,fj-62,fj80,fzj-80,fzj80,hj-45,hj-47,hj-60,hj-61,landcruiser,"land cruiser 80","land cruiser fzj80","mega cruiser",uzj-100,fj,hj45,"fj 75","fj 80",blizzard}'),
  ('e0859ab3-bcd2-4ab2-9637-0b331f148bfd', 'Toyota', 'Land Cruiser', 'Land Cruiser', NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{bandeirante,"bandeirante bj55 5-speed","bandeirante oj50","bandeirante oj55",bj-40,bj40,fj-40,fj40,"fj 40 land","fj 40 land cruiser","fj-40 land cruiser","fj40 land cruiser",fj-43,fj43,fj-45,fj45,"fj 45lv",fj-55,fj55,fj-60,fj60,fj-62,fj62,fzj75,fzj-80,fzj80,hdj80,hj-45,hj-47,hj47,hj-60,hj60,hj-61,hj61,hzj75,"land cruiser",landcruiser,"land cruiser fj40","land cruiser fj43","land cruiser fj45 pickup","land cruiser fj55","land cruiser fj60","land cruiser fj62","land cruiser fzj80","land cruiser uzj100","mega cruiser",uzj-100,uzj100,fj,hj45,"fj 75","fj 80",blizzard}');
CREATE TABLE public.model_year_rules (make text, model text, year_start int, year_end int, model_line_from int, citation text);
INSERT INTO public.model_year_rules VALUES ('CHEVROLET', 'Silverado', 1975, 2099, 1999, 'https://en.wikipedia.org/wiki/Chevrolet_C/K'),
  ('GMC', 'Sierra', 1972, 2099, 1988, 'https://en.wikipedia.org/wiki/Chevrolet_C/K'), ('CHEVROLET', 'Corvair', 1960, 1969, NULL, NULL);

CREATE TABLE public.vehicle_decode_rules (rule_key text, make text, code text, year_min int, qualifiers jsonb, citation_url text, superseded_at timestamptz);
INSERT INTO public.vehicle_decode_rules VALUES
  ('model_group_member', 'Chevrolet', 'gm_ck_gmt400', 1988, '{"name_pattern": "\\m[ck][- /]?(?:1500|2500|3500)\\M"}', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', NULL),
  ('model_group_member', 'Chevrolet', 'gm_ck_gmt400', 1992, '{"name_pattern": "."}', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', NULL);

\ir revert_20261231004200_undated_gm_model_rows.sql
\ir ../migrations/20261231004200_undated_gm_model_rows.sql
CREATE TABLE held AS SELECT * FROM public.canonical_models;
CREATE TABLE expected (make text, model text, y int, before text, after text, why text);
INSERT INTO expected VALUES
  ('Chevrolet', 'silverado 1500', 2024, 'C1500', 'Silverado', 'the name Chevrolet sold it under'),
  ('Chevrolet', 'silverado 2500hd', 2019, 'C2500', 'Silverado', 'the same'),
  ('GMC', 'sierra 1500', 2024, 'C1500', 'Sierra', 'the same at GMC'),
  ('GMC', 'sierra 2500hd', 2024, 'Sierra', 'Sierra', 'the same'),
  ('Chevrolet', 'c1500 silverado', 1998, 'C1500', 'C1500', 'Silverado was a trim until 1999'),
  ('Chevrolet', 'silverado 1500', 1998, 'C1500', 'C1500', 'the same'),
  ('Chevrolet', 'c2500 silverado', 1999, 'C2500', 'C2500', 'the old body, still sold: the text says C2500'),
  ('Chevrolet', 'silverado c1500 ls', 2005, 'C1500', 'C1500', 'the text says C1500: kept in every year'),
  ('Chevrolet', 'silverado k1500 lt', 2011, 'K1500', 'K1500', 'the text says K1500'),
  ('Chevrolet', 'silverado k2500', 2000, 'C2500', 'C2500', 'unchanged: K2500 has no row, C2500 carries 2500'),
  ('Chevrolet', 'k3500', 2000, NULL, NULL, 'unchanged: no row names it'),
  ('Chevrolet', 'silverado k3500', 2006, 'Silverado', 'Silverado', 'no K3500 row: the name stays'),
  ('GMC', 'sierra classic', 1999, 'Sierra', 'Sierra', 'GMC sold it as Sierra'),
  ('Chevrolet', 'silverado classic', 2007, 'Silverado', 'Silverado', 'the name in the text'),
  ('GMC', 'sierra 1500', 1995, 'C1500', 'Sierra', 'every GMC pickup was a Sierra from 1988'),
  ('GMC', 'sierra 1500', 1987, 'C1500', 'C1500', 'a trim until 1988'),
  ('GMC', 'c1500 sierra', 1995, 'C1500', 'C1500', 'the text says C1500'),
  ('GMC', 'sierra k2500', 1997, 'Sierra', 'Sierra', 'no K2500 row: the name stays'),
  ('GMC', 'yukon denali', 2004, 'Yukon', 'Yukon', 'denali is a trim'),
  ('GMC', 'savana 3500', 2004, 'Savana', 'Savana', '3500 is a weight class'),
  ('GMC', 'vandura 2500', 1995, 'Vandura', 'Vandura', 'the same'),
  ('GMC', 'envoy denali', 2006, 'Envoy', 'Envoy', 'denali is a trim'),
  ('GMC', '2500 hd', 2005, NULL, NULL, 'the text names no model'),
  ('GMC', 'jimmy sierra classic', 1988, 'Jimmy', 'Jimmy', 'a trim on a Jimmy'),
  ('GMC', 'sierra hd at4', 2025, 'Sierra HD', 'Sierra HD', 'the narrower name stays'),
  ('Chevrolet', 'silverado hd ltz', 2018, 'Silverado HD', 'Silverado HD', 'the narrower name stays'),
  ('Chevrolet', 'silverado ld 4x4', 2019, 'Silverado LD', 'Silverado LD', 'the narrower name stays'),
  ('GMC', 'sierra limited', 2019, 'Sierra Limited', 'Sierra Limited', 'the narrower name stays'),
  ('Chevrolet', 'silverado 1500 custom', 2022, 'Custom', 'Silverado', 'Custom is a trim'),
  ('Chevrolet', 'suburban 1500', 2015, 'Suburban', 'Suburban', 'unchanged');
CREATE PROCEDURE check_names(side text) LANGUAGE plpgsql AS $$
DECLARE bad text;
BEGIN
  SELECT string_agg(format('%s %s %s: %s, expected %s (%s)', make, model, y, g.canonical_model, CASE side WHEN 'before' THEN before ELSE after END, why), E'\n')
    INTO bad FROM expected e LEFT JOIN LATERAL public.normalize_vehicle_model(e.make, e.model, e.y) g ON true
   WHERE g.canonical_model IS DISTINCT FROM CASE side WHEN 'before' THEN before ELSE after END;
  IF bad IS NOT NULL THEN RAISE EXCEPTION E'%:\n%', side, bad; END IF;
END $$;
CALL check_names('before');
\ir ../migrations/20261231004400_silverado_sierra_first_year.sql
CALL check_names('after');
CREATE TABLE once AS SELECT * FROM public.canonical_models;
\ir ../migrations/20261231004400_silverado_sierra_first_year.sql
CALL check_names('after');
DO $$ BEGIN
  IF EXISTS (SELECT * FROM once EXCEPT SELECT * FROM public.canonical_models) THEN RAISE EXCEPTION 'a second run changed a row'; END IF;
  IF (SELECT count(*) FROM public.canonical_model_alias_retirements WHERE retired_by = 'agent:silverado-sierra-first-year') <> 7 THEN RAISE EXCEPTION 'seven aliases leave, once'; END IF;
END $$;
\ir revert_20261231004400_silverado_sierra_first_year.sql
CALL check_names('before');
DO $$ BEGIN
  IF EXISTS (SELECT to_jsonb(h) - 'aliases', ARRAY(SELECT unnest(h.aliases) ORDER BY 1) FROM held h EXCEPT
             SELECT to_jsonb(c) - 'aliases', ARRAY(SELECT unnest(c.aliases) ORDER BY 1) FROM public.canonical_models c) THEN RAISE EXCEPTION 'the revert left a row different'; END IF;
END $$;
\echo silverado and sierra first years: contract holds

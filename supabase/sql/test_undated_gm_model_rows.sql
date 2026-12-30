-- psql -X -v ON_ERROR_STOP=1 -d dm_refinement_undated_gm_rows -f supabase/sql/test_undated_gm_model_rows.sql
-- Proves 20261231004200_undated_gm_model_rows.sql on production's catalogue rows (read 2026-12-30) and three made-up ones: a row with no start year names
-- a car when its name is in the text, a stated year always wins, a tie and a bare number still give no name, storage order does
-- not matter, a second run changes nothing, the revert restores the old answers.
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
  ('00000000-0000-4000-f000-000000000177', 'BMW', '6 Series', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{633csi,"633csi 5-speed","635 csi","635csi 5-speed",645,650ci,l6,m635csi,"6 series",6-series,6series}'),
  ('e9050d46-5257-4362-97d7-7eb185d9c0a4', 'Chevrolet', '150', '150', NULL, 1953, 1957, NULL, NULL, NULL, NULL, '{150,"150 sedan",one-fifty}'),
  ('2c2f5a0f-7424-49d8-830c-3b5ffa43d0f5', 'Chevrolet', '210', '210', NULL, 1953, 1957, NULL, NULL, NULL, NULL, '{210,"210 sedan","210 coupe","210 wagon",two-ten}'),
  ('fe31605e-5932-4c20-aa3b-d7e95bbd417a', 'Chevrolet', 3500, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{3500}'),
  ('c445ebf4-59d4-4538-aac3-f180ff971a8c', 'Chevrolet', '3500HD', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{3500hd}'),
  ('b71b5de0-b2d0-473e-8200-622a725cedd0', 'Chevrolet', 4500, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{4500}'),
  ('af3eac23-02a6-47d3-8776-4288afdbe97e', 'Chevrolet', 'Bel Air', 'Bel Air', NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"bel air",belair,"bel air convertible","bel air coupe","bel air hardtop","bel air nomad","bel air sedan","bel air wagon","el morocco",townsman}'),
  ('b542d53a-23ce-4f29-a05e-85b2c2e95ad2', 'Chevrolet', 'Bolt', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{bolt}'),
  ('32205598-0803-466f-9567-8e595748c31a', 'Chevrolet', 'Bolt EV', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"bolt ev"}'),
  ('0cee353d-4df2-4634-b9ca-b9dce6cbec0e', 'Chevrolet', 'C1500', 'C/K Series', 'OBS', 1947, NULL, 1988, 1998, E'\\m[ck][- /]?(?:1500|2500|3500)\\M|^(?!.*(?:\\m[rv][- /]?(?:10|20|30|1500|2500|3500)\\M|suburban|blazer|crew))', 1991, '{c1500,c-1500,"c 1500",1500,"c1500 custom pickup","1500 custom pickup"}'),
  ('0b5386d6-be3a-4da7-b6ef-ff4eacc1c7c4', 'Chevrolet', 'C3500', 'C/K Series', 'OBS', 1988, 1998, 1988, 1998, E'\\m[ck][- /]?(?:1500|2500|3500)\\M|\\mext(?:ended|\\.)?[- ]?cab\\M', 1991, '{c3500,c-3500,"c 3500",3500}'),
  ('684b4be7-f08a-4dda-affd-7d5149b42ddb', 'Chevrolet', 'C4', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{c4}'),
  ('aebc65e7-9760-4936-b6c3-b5233d079df4', 'Chevrolet', 'Chevelle', 'Chevelle', NULL, 1963, NULL, NULL, NULL, NULL, NULL, '{chevelle,"chevelle convertible","chevelle custom","chevelle custom coupe","Chevelle Laguna S3","chevelle malibu","chevelle ss","chevelle ss 396","chevelle ss 454","chevelle wagon","Laguna S3",malibu}'),
  ('59a2ef49-c5f1-4d8f-93f5-f335051796a1', 'Chevrolet', 'Corvair', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{corvair}'),
  ('8da5acff-f1f1-46b9-89aa-581f1e731023', 'Chevrolet', 'Malibu', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{malibu}'),
  ('00000000-0000-4000-b000-000000001928', 'Chevrolet', 'Pickup', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"1 2 ton",3200,"3 window",3-window,5700,"5 window",5-window,6400,c50,c5500,c60,coe,cst,"cst 10",cst10,"custom pickup",k2500,k3500,napco,panel,pickup,scottsdale,thriftmaster}'),
  ('fad04462-dcfd-433a-9cb6-2c19f6a3b973', 'Chevrolet', 'Silverado', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{silverado,"silverado 1500","silverado 2500","silverado 2500hd","silverado 3500","silverado 3500hd","silverado pickup"}'),
  ('4f544675-ae4c-4d84-bee7-988d0cb52c77', 'Chevrolet', 'SSR', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{ssr}'),
  ('754dc3ce-99ac-4851-8e64-eb49d1c66178', 'Chevrolet', 'Styleline', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{styleline,"styleline deluxe","styleline special"}'),
  ('0ad28a5e-0e45-4280-935c-f6cff2154c28', 'GMC', 'C1500', 'C/K', NULL, 1960, NULL, NULL, NULL, NULL, NULL, '{1500,"1500 sierra","1500 sierra classic",c10,c-15,c15,c1500,C-1500,"c1500 sierra","c15 sierra",r-1500,r1500,"r1500 sierra"}'),
  ('1c1e269b-76b9-4601-ab0f-3ec650cac3f0', 'GMC', 'Canyon', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{canyon}'),
  ('7fb39b95-f3e6-4937-b08d-89f8bde41639', 'GMC', 'Pickup', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{100,1000,150,250,3100,3800,4108,4500,"5 window",birchaven,"c 10",c7500,carryall,"coe hauler",custom,dukw,"eleganza ii",g3500,"k 20",kodiak,motorhome,napco,p100,pb2500,pickup,r15,s15,"stakeside truck","stake truck",topkick,v3500,fleetside,"armored truck","tow truck","handi van",b4000,"conversion van",hummer,"wrecker truck",370,4000,453,"5000 series",5500,650,9300,"ac 101","a team replica",c100,c6500}'),
  ('041a628a-b9c3-45ba-b2a8-68eeb0c297f5', 'GMC', 'Sierra', 'Sierra', NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{2500,"2500 hd",2500hd,3500,denali,"denali ultimate","denali xl",sierra,SIERRA}'),
  ('dbba5e0a-19d6-429f-b1b6-3b51626ae8bf', 'GMC', 'Yukon', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{yukon}'),
  ('00000000-0000-4000-f000-000000000002', 'Nissan', 'Figaro', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{figaro,"be 1",pao,"s cargo",march}'),
  ('1831ac74-64b2-4284-abdc-012ee166c3a1', 'Nissan', 'GT-R', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{"1000 l210",gt-r,gtr,nv2500,nv3500,pao,president}'),
  ('e0859ab3-bcd2-4ab2-9637-0b331f148bfd', 'Toyota', 'Land Cruiser', 'Land Cruiser', NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{bandeirante,"bandeirante bj55 5-speed","bandeirante oj50","bandeirante oj55",bj-40,bj40,fj-40,fj40,"fj 40 land","fj 40 land cruiser","fj-40 land cruiser","fj40 land cruiser",fj-43,fj43,fj-45,fj45,"fj 45lv",fj-55,fj55,fj-60,fj60,fj-62,fj62,fzj75,fzj-80,fzj80,hdj80,hj-45,hj-47,hj47,hj-60,hj60,hj-61,hj61,hzj75,"land cruiser",landcruiser,"land cruiser fj40","land cruiser fj43","land cruiser fj45 pickup","land cruiser fj55","land cruiser fj60","land cruiser fj62","land cruiser fzj80","land cruiser uzj100","mega cruiser",uzj-100,uzj100,fj,hj45,"fj 75","fj 80",blizzard}'),
  ('c977e218-cd4d-4e83-bb29-09fd7b846485', 'Toyota', 'Land Cruiser', 'Land Cruiser 80', 'J80', NULL, NULL, NULL, NULL, NULL, NULL, '{"80 series land cruiser",bandeirante,"bandeirante bj55 5-speed","bandeirante oj50","bandeirante oj55",bj-40,fj-40,fj-43,fj-45,"fj 45lv",fj-55,fj-60,fj-62,fj80,fzj-80,fzj80,hj-45,hj-47,hj-60,hj-61,landcruiser,"land cruiser 80","land cruiser fzj80","mega cruiser",uzj-100,fj,hj45,"fj 75","fj 80",blizzard}'),
  -- made up: one name on a dated row with a generation and on an undated row; and a row whose end alone is known
  ('00000000-0000-4000-a000-000000000001', 'Chevrolet', 'Testcar', NULL, 'First', 1970, 1975, 1970, 1975, NULL, NULL, '{testcar}'),
  ('00000000-0000-4000-a000-000000000002', 'Chevrolet', 'Testcar', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, '{testcar}'),
  ('00000000-0000-4000-a000-000000000003', 'Chevrolet', 'Endcar', NULL, NULL, NULL, 1970, NULL, NULL, NULL, NULL, '{endcar}');
CREATE TABLE public.model_year_rules (make text, model text, year_start int, year_end int, model_line_from int, citation text);
INSERT INTO public.model_year_rules VALUES ('CHEVROLET', 'Silverado', 1975, 2099, 1999, 'https://en.wikipedia.org/wiki/Chevrolet_C/K'),
  ('GMC', 'Sierra', 1972, 2099, 1988, 'https://en.wikipedia.org/wiki/Chevrolet_C/K'), ('CHEVROLET', 'Corvair', 1960, 1969, NULL, NULL);

CREATE TABLE public.vehicle_decode_rules (rule_key text, make text, code text, year_min int, qualifiers jsonb, citation_url text, superseded_at timestamptz);
INSERT INTO public.vehicle_decode_rules VALUES
  ('model_group_member', 'Chevrolet', 'gm_ck_gmt400', 1988, '{"name_pattern": "\\m[ck][- /]?(?:1500|2500|3500)\\M"}', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', NULL),
  ('model_group_member', 'Chevrolet', 'gm_ck_gmt400', 1992, '{"name_pattern": "."}', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)', NULL);

CREATE TABLE expected (n serial, make text, model text, y int, before text, after text, label text, why text);
INSERT INTO expected (make, model, y, before, after, label, why) VALUES
  ('Chevrolet', 'Corvair', 1964, NULL, 'Corvair', NULL, 'no start year: eligible'),
  ('Chevrolet', 'corvair monza', 1964, NULL, 'Corvair', NULL, 'the name is in the text'),
  ('Chevrolet', 'Bel Air', 1957, NULL, 'Bel Air', NULL, 'no start year: eligible'),
  ('chevrolet', 'belair', 1957, NULL, 'Bel Air', NULL, 'one spelling of the name'),
  ('Chevrolet', 'testcar', 1972, 'Testcar', 'Testcar', 'First', 'the dated generation row wins in its years'),
  ('Chevrolet', 'testcar', 1980, NULL, 'Testcar', NULL, 'outside them the undated row names it, with no generation'),
  ('Chevrolet', '3500', 1992, 'C3500', 'C3500', 'OBS', 'C3500 states 1988-1998, the row 3500 states nothing'),
  ('Chevrolet', '3500 crew cab', 2021, NULL, '3500', NULL, 'no dated row fits'),
  ('Chevrolet', '3500 crew', 1983, NULL, NULL, NULL, 'Chevrolet had no 3500 before 1988: a one-ton was C30 or K30, and the text does not say which'),
  ('Chevrolet', '3500 hd regular cab · long bed', 1979, NULL, NULL, NULL, 'the same'),
  ('Chevrolet', 'styleline', 1934, NULL, NULL, NULL, 'Styleline was new in 1949'),
  ('Chevrolet', 'styleline deluxe', 1951, NULL, 'Styleline', NULL, 'a Styleline year'),
  ('Chevrolet', 'styleline', 1955, NULL, NULL, NULL, '1952 was its last year'),
  ('Chevrolet', '3500hd', 2015, NULL, '3500HD', NULL, 'a 3500 of 1988 or later'),
  ('Chevrolet', '4500', 2003, NULL, NULL, NULL, 'a bare number with no cited first year'),
  ('Chevrolet', 'c4', 1985, NULL, NULL, NULL, 'a Corvette, not a C4 truck'),
  ('Chevrolet', 'malibu', 1968, 'Chevelle', 'Chevelle', NULL, 'a stated start wins over the undated Malibu'),
  ('Chevrolet', 'bel air/150/210', 1955, '150', '150', NULL, 'dated names win; a separate open item'),
  ('Chevrolet', 'endcar', 1969, NULL, 'Endcar', NULL, 'only the end is known, and it fits'),
  ('Chevrolet', 'endcar', 1971, NULL, NULL, NULL, 'a stated end still refuses'),
  ('GMC', 'sierra canyon', 2005, NULL, NULL, NULL, 'two undated names tie: refused'),
  ('Chevrolet', 'business coupe', 1941, NULL, NULL, NULL, 'no row names it: refused'),
  ('GMC', '3500 regular cab', 1983, NULL, NULL, NULL, 'a bare number does not make it a Sierra'),
  ('GMC', 'topkick', 2005, NULL, NULL, NULL, 'an alias without the row''s name'),
  ('Chevrolet', '10bolt', 2006, NULL, NULL, NULL, 'whole words only'),
  ('Chevrolet', 'c4500 kodiak', 2006, NULL, NULL, NULL, 'c4 is not in c4500'),
  ('Chevrolet', 'silverado', 1985, NULL, NULL, NULL, 'a trim until 1999 (model_year_rules)'),
  ('Chevrolet', 'silverado', 1999, NULL, 'Silverado', NULL, 'a model from 1999'),
  ('GMC', 'sierra', 1987, NULL, NULL, NULL, 'a trim until 1988 (model_year_rules)'),
  ('GMC', 'sierra', 1995, NULL, 'Sierra', NULL, 'a model from 1988'),
  ('Chevrolet', 'silverado 1500', 1999, 'C1500', 'C1500', NULL, 'unchanged: the C1500 row states a start and no end'),
  ('Chevrolet', 'ssr pickup', 2004, NULL, 'SSR', NULL, 'pickup is a body first'),
  ('GMC', 'canyon pickup', 2004, NULL, 'Canyon', NULL, 'pickup is a body first'),
  ('Chevrolet', 'pickup', 1955, NULL, 'Pickup', NULL, 'nothing else is said'),
  ('Chevrolet', 'bolt ev lt', 2021, NULL, 'Bolt EV', NULL, 'the longer name'),
  ('Chevrolet', 'corvair', NULL, 'Corvair', 'Corvair', NULL, 'a car with no year: unchanged'),
  ('Nissan', 'pao', 1989, 'Figaro', 'Pao', NULL, 'its own row, not GT-R or Figaro'),
  ('Nissan', 'pao 5-speed', 1989, 'Figaro', 'Pao', NULL, 'its own row'),
  ('Nissan', 'figaro', 1991, 'Figaro', 'Figaro', NULL, 'unchanged'),
  ('Toyota', 'mega cruiser', 1996, 'Land Cruiser', 'Mega Cruiser', NULL, 'its own row, not a Land Cruiser'),
  ('Toyota', 'land cruiser fzj80', 1995, 'Land Cruiser', 'Land Cruiser', 'J80', 'unchanged'),
  ('BMW', '633csi', 1980, '6 Series', '6 Series', NULL, 'other makes: unchanged');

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

-- The revert carries the body this migration builds on.
\ir revert_20261231004200_undated_gm_model_rows.sql
CALL check_names('before');
\ir ../migrations/20261231004200_undated_gm_model_rows.sql
CALL check_names('after');
CREATE TABLE once AS SELECT * FROM public.canonical_models;
\ir ../migrations/20261231004200_undated_gm_model_rows.sql
CALL check_names('after');
DO $$ BEGIN
  IF EXISTS (SELECT * FROM once EXCEPT SELECT * FROM public.canonical_models) THEN RAISE EXCEPTION 'a second run changed a row'; END IF;
  IF (SELECT count(*) FROM public.canonical_models WHERE name_from IS NOT NULL) <> 5 THEN RAISE EXCEPTION 'only cited first years may be written'; END IF;
  IF (SELECT count(*) FROM public.canonical_model_alias_retirements WHERE restored_at IS NULL) <> 4 THEN RAISE EXCEPTION 'four aliases leave, once'; END IF;
END $$;
\ir revert_20261231004200_undated_gm_model_rows.sql
CALL check_names('before');
\echo undated GM model rows: contract holds

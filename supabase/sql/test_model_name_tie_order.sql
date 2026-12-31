-- psql -X -v ON_ERROR_STOP=1 -d dm_refinement_model_name_tie_order -f supabase/sql/test_model_name_tie_order.sql
-- Proves 20261231004100_model_name_tie_order.sql on production's own catalogue rows (read 2026-12-30): one catalogue stored in two orders
-- gives different names before and the same names after, a tie goes to the name in the text, a generation is said only in its cited years, a second run changes nothing, the
-- revert restores the old answers.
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
CREATE TABLE seed (n serial, id uuid, make text, canonical_model text, canonical_series text, generation text, year_start int, year_end int, aliases text[]);
INSERT INTO seed (id, make, canonical_model, canonical_series, generation, year_start, year_end, aliases) VALUES
('00000000-0000-4000-f000-000000000177', 'BMW', '6 Series', NULL, NULL, NULL, NULL, '{633csi,"633csi 5-speed","635 csi","635csi 5-speed",645,650ci,l6,m635csi}'),
  ('e939611a-472a-4a49-80c9-19b2f16e6cd8', 'BMW', 'M6', 'M6', NULL, 1983, NULL, '{m6,"m635 csi",m635csi,"m6 competition","m6 convertible","m6 coupe","m6 gran coupe"}'),
  ('00000000-0000-4000-f000-000000000736', 'BMW', 'R100', NULL, NULL, NULL, NULL, '{r100s,r100rt,r100cs,r100r,r100t,r100rs,r100gs,r100,r80rt,r80st,r80gs,r65,r65ls,r60us,"r 60 2",r68,r67,r50s,"r51 3",r51,r25,r11}'),
  ('00000000-0000-4000-f000-000000000178', 'BMW', 'R90S', NULL, NULL, NULL, NULL, '{r100gs,r100rs,r12,r1200gs,r1250gs,r17,r26,r27,r32,r37,r42,r50,r50/2,r60,r60/2,r60/5,r62,r63,r69,r75,r75/5,r75/6,r80,r80g/s,r90/6,r90s,"rs 54"}'),
  ('e9050d46-5257-4362-97d7-7eb185d9c0a4', 'Chevrolet', '150', '150', NULL, 1953, 1957, '{150,"150 sedan",one-fifty}'),
  ('2c2f5a0f-7424-49d8-830c-3b5ffa43d0f5', 'Chevrolet', '210', '210', NULL, 1953, 1957, '{210,"210 sedan","210 coupe","210 wagon",two-ten}'),
  ('5d4192f0-9d02-497f-b4a9-c890c42414fa', 'Chevrolet', 'C10', 'C/K Series', 'Squarebody', 1947, NULL, '{"c 10",c-10,c/10,c10,"c10 cheyenne","c10 custom","c-10 pickup","c10 pickup","c-10 silverado","c10 silverado",r-10,r10,"r-10 silverado","r10 silverado","c10 custom pickup","c10 scottsdale","c10 custom deluxe"}'),
  ('0cee353d-4df2-4634-b9ca-b9dce6cbec0e', 'Chevrolet', 'C1500', 'C/K Series', 'OBS', 1947, NULL, '{c1500,c-1500,"c 1500",1500,"c1500 custom pickup","1500 custom pickup"}'),
  ('0b5386d6-be3a-4da7-b6ef-ff4eacc1c7c4', 'Chevrolet', 'C3500', 'C/K Series', 'OBS', 1988, 1998, '{c3500,c-3500,"c 3500",3500}'),
  ('00000000-0000-4000-f000-000000000209', 'Chevrolet', 'Custom', NULL, NULL, 1915, NULL, '{custom,confederate,eagle,standard}'),
  ('f47e0e1d-a8fd-4c1b-a3ff-ad2b7863f0c8', 'Chevrolet', 'K1500', 'C/K Series', 'OBS', 1960, NULL, '{k1500,k-1500,"k 1500","1500 4x4","k1500 custom pickup"}'),
  ('c9f4d39f-b79b-4c15-b00e-1ddde0df9be5', 'Chevrolet', 'K5 Blazer', 'Blazer', 'Squarebody', 1969, 1991, '{k5,"k5 blazer",k-5,"k 5 blazer","full size blazer"}'),
  ('e77674fe-01b1-4088-af38-74297d057136', 'CHEVROLET', 'Blazer', 'Blazer', NULL, 1965, NULL, '{blazer,BLAZER}'),
  ('022cef91-1b4b-406d-9f39-d08072175cbd', 'CHEVROLET', 'C10', 'C/K', NULL, 1947, NULL, '{c/10,c10,"C 10",C-10,"c10 cheyenne","c10 custom","c-10 silverado","c10 silverado","c/k 10",ck10,r-10,r10,"r-10 silverado","r10 silverado"}'),
  ('2fb1b341-4d56-4064-b24b-171b86ecca89', 'Ford', 'Custom', NULL, NULL, NULL, NULL, '{300,anglia,coe,crestliner,custom,"custom 300","custom 500",customline,"dearborn deuce",gpw,"model 40",parklane,pinto,ranch,standard,xl}'),
  ('0599e6d3-e5f1-44af-ae3b-71cbcbd1f1f1', 'Ford', 'E-350', NULL, NULL, NULL, NULL, '{e-350,e350,"e 350","econoline 350"}'),
  ('00000000-0000-4000-f000-000000000027', 'Ford', 'Econoline', NULL, NULL, 1961, NULL, '{econoline,e100,e150,e250,e350,"club wagon"}'),
  ('b9229824-468a-4ec9-a667-2bc33063a5c2', 'Ford', 'Pickup', NULL, NULL, 1903, NULL, '{pickup}'),
  ('6a05ca98-c226-4806-ae5e-860a2579b6c1', 'Ford', 'Ranger', NULL, NULL, NULL, NULL, '{ranger}'),
  ('0ad28a5e-0e45-4280-935c-f6cff2154c28', 'GMC', 'C1500', 'C/K', NULL, 1960, NULL, '{1500,"1500 sierra","1500 sierra classic",c10,c-15,c15,c1500,C-1500,"c1500 sierra","c15 sierra",r-1500,r1500,"r1500 sierra"}'),
  ('94cb5799-c901-41a5-a6ea-0ebaa87260f8', 'GMC', 'Jimmy', 'Jimmy', NULL, 1970, 2001, '{jimmy,JIMMY}'),
  ('e982bd2c-d8f5-484b-91ac-850f21d764f3', 'GMC', 'Jimmy', 'Jimmy', 'Squarebody', 1970, 1991, '{jimmy,"full size jimmy","k5 jimmy"}'),
  ('ca121299-c4e4-4175-b705-0002d458b7d0', 'GMC', 'K1500', 'C/K', NULL, 1960, NULL, '{k10,k-15,k15,k1500,K-1500,"k1500 sierra","k1500 sierra classic","k15 sierra",v-1500,v1500,"v1500 sierra"}'),
  ('7fb39b95-f3e6-4937-b08d-89f8bde41639', 'GMC', 'Pickup', NULL, NULL, NULL, NULL, '{100,1000,150,250,3100,3800,4108,4500,"5 window",birchaven,"c 10",c7500,carryall,"coe hauler",custom,dukw,"eleganza ii",g3500,"k 20",kodiak,motorhome,napco,p100,pb2500,pickup,r15,s15,"stakeside truck","stake truck",topkick,v3500,fleetside,"armored truck","tow truck","handi van",b4000,"conversion van",hummer,"wrecker truck",370,4000,453,"5000 series",5500,650,9300,"ac 101","a team replica",c100,c6500}'),
  ('041a628a-b9c3-45ba-b2a8-68eeb0c297f5', 'GMC', 'Sierra', 'Sierra', NULL, NULL, NULL, '{2500,"2500 hd",2500hd,3500,denali,"denali ultimate","denali xl",sierra,SIERRA}'),
  ('0ae3406b-fea7-4bda-a383-5e95e7e1a775', 'Mercedes-Benz', '300', NULL, NULL, NULL, NULL, '{300,300b,300c,300cd,300ce,"300 d","300 d cabriolet",300e,300s,300sc,300sd,300td,"300td turbo",300te}'),
  ('947b10e0-2c3c-422a-8636-d8e5ffe1a72e', 'Mercedes-Benz', '300D', NULL, NULL, 1950, NULL, '{300d,"300d turbo","300 d","300d diesel"}'),
  ('00000000-0000-4000-f000-000000000101', 'Mercedes-Benz', '540K', NULL, NULL, 1886, NULL, '{"24 100 140",26/180,28/95,290,"290 cabriolet a",320,320b,"320 cabriolet",320n,36/220,380k,"38/70 hp","40/50 hp",45hp,500/540k,"500 k",500k,"50 hp","50 hp tourer","540 k",540k,"630 k",630k,770k,"ideal 7hp","model k","patent motorwagen",patent-motorwagen,simplex,"typ s","typ s 26 120",w196r}'),
  ('00000000-0000-4000-f000-000000000102', 'Mercedes-Benz', '680S', NULL, NULL, 1926, NULL, '{680s,"680 s",s-type,ss,ssk,sskl}'),
  ('e011d88f-3e38-4a14-a94c-34b0ad7bed06', 'Mercedes-Benz', 'E-Class', 'E-Class', NULL, NULL, NULL, '{170,"170 s",170s,170v,230,230ce,240d,"240d 4-speed",250c,250ce,280c,280ce,280e,300cd,300ce,300e,300td,300te,400e,"500 e",500e,"amg e63 s","amg e63 s wagon","benz e320","benz e350",e250,e300,e320,"e320 cabriolet","e320 wagon",e350,"e350 cabriolet","e350 wagon",e400,e420,e430,e450,"e450 4matic wagon",e500,"e500 limited",e55,e550,"e55 amg","e55 amg wagon",e60,"e60 amg",e63,"e63 amg","e63 amg s","e63 amg wagon","e63 s",e63s,"e63 s 4matic","e63 s 4matic wagon","e63 s amg wagon","e63 s wagon",230e,230c,230te,280te,260e,200e,200,e290,e300d,e280,e220,e,slc300,"glc 43",240td,replica,benz,230a,230slk,"240 d",250d,250t,280cew,300sl,309d,"310 tn",319,320ce,320ml}'),
  ('096b4744-499c-40d6-8c17-a7b4064f66c4', 'Mercedes-Benz', 'SL', 'SL-Class', NULL, NULL, NULL, '{"190 sl",190sl,"190sl roadster","230 sl",230sl,"250 sl",250sl,280sl,280slc,"280sl roadster",300sl,"300 sl roadster","300sl roadster",350sl,350slc,380sl,380slc,"380sl convertible",450sl,"450 slc",450slc,"450sl convertible",500sl,500slc,"500sl convertible",560sl,"560sl convertible","560sl roadster",600sl,"amg slc43","-benz 560sl","benz 560sl","benz 560sl convertible","-benz sl500","benz sl500","benz sl500 convertible","benz sl500 roadster","benz sl550","benz sl550 convertible",sl280,sl320,sl400,sl43,sl450,"sl 500",sl500,"sl500 convertible","sl500 roadster",sl55,"sl 550",sl550,"sl550 convertible","sl55 amg","sl 600",sl600,sl63,"sl63 amg",sl65,"sl65 amg",sl680,320sl,sl500r,sl560,sl72,sl73}'),
('c1e5e193-8ac9-4156-bce7-10f4b91176a7', 'Dodge', 'D-Series', NULL, NULL, NULL, NULL, '{100,"1/2 ton",2500,"5 window","b 100","b 108",b1500,"b 1 b",b1b,"b1b 108","b 2","b-3b custom pickup","b-3-b pickup",business,"c 3 d8","custom pickup",d100,"d-100 custom pickup","d-100 pickup","D100 Pickup",d150,d1500,"D150 Pickup",d200,"D200 Pickup",d250,d300,d350,d-series,"half-ton pickup","hot rod","li l red express","lil red express",Pickup,shelby,"suburban wagon","sweptside pickup","W100 Pickup","W150 Pickup","W200 Pickup",w400,wd-15,wd-21}'),
  ('9bb6c6ed-2d59-4aca-b8ff-83d27d87b0e6', 'Dodge', 'Ram', 'Ram', NULL, 1970, NULL, '{1500,"1500 trx",2500,3500,ram,"ram 1500","ram 1500 trx","ram 2500","ram 2500 cummins","ram 3500","ram charger","ram pickup","ram srt-10",srt-10,trx}'),
  ('0b2818ce-40ca-40fb-92a7-6f172d94220d', 'Jaguar', 'E-Type', 'E-Type', NULL, NULL, NULL, '{"e type",e-type,etype,"e-type coupe","e-type roadster","e types","e-type series 1 3.8-litre roadster","e-type series i coupe","e-type series iii roadster","e-type series iii v12 roadster","e-type series ii roadster","e-type series i roadster","ke series 1 coupe","series 1","type e","v12 2 2","x ke",xke,"xke convertible","xke coupe","xke roadster","xke series i 4.2 roadster","xke series i coupe","xke series ii roadster","xke series i roadster"}'),
  ('9b4b78fb-c20f-47de-81db-35e11c528e7c', 'Jaguar', 'E-Type', 'E-Type', NULL, NULL, NULL, '{"e type",e-type,"e types","ke series 1 coupe","series 1","type e","v12 2 2","x ke",xk-e,xke}'),
  ('45f12c34-bc92-48e3-ac5b-293b0b29f104', 'Jaguar', 'XK', NULL, NULL, NULL, NULL, '{xk}'),
  ('6248de4b-3ed1-4671-bc79-a6667a226e49', 'Jaguar', 'XK', 'XK', NULL, 1948, 2014, '{xk,"xk 120","xk 140","xk 150",xke}'),
  ('c977e218-cd4d-4e83-bb29-09fd7b846485', 'Toyota', 'Land Cruiser', 'Land Cruiser 80', 'J80', NULL, NULL, '{"80 series land cruiser",bandeirante,"bandeirante bj55 5-speed","bandeirante oj50","bandeirante oj55",bj-40,fj-40,fj-43,fj-45,"fj 45lv",fj-55,fj-60,fj-62,fj80,fzj-80,fzj80,hj-45,hj-47,hj-60,hj-61,landcruiser,"land cruiser 80","land cruiser fzj80","mega cruiser",uzj-100,fj,hj45,"fj 75","fj 80",blizzard}'),
  ('e0859ab3-bcd2-4ab2-9637-0b331f148bfd', 'Toyota', 'Land Cruiser', 'Land Cruiser', NULL, NULL, NULL, '{bandeirante,"bandeirante bj55 5-speed","bandeirante oj50","bandeirante oj55",bj-40,bj40,fj-40,fj40,"fj 40 land","fj 40 land cruiser","fj-40 land cruiser","fj40 land cruiser",fj-43,fj43,fj-45,fj45,"fj 45lv",fj-55,fj55,fj-60,fj60,fj-62,fj62,fzj75,fzj-80,fzj80,hdj80,hj-45,hj-47,hj47,hj-60,hj60,hj-61,hj61,hzj75,"land cruiser",landcruiser,"land cruiser fj40","land cruiser fj43","land cruiser fj45 pickup","land cruiser fj55","land cruiser fj60","land cruiser fj62","land cruiser fzj80","land cruiser uzj100","mega cruiser",uzj-100,uzj100,fj,hj45,"fj 75","fj 80",blizzard}');
INSERT INTO public.canonical_models (id, make, canonical_model, canonical_series, generation, year_start, year_end, aliases)
  SELECT id, make, canonical_model, canonical_series, generation, year_start, year_end, aliases FROM seed ORDER BY n;
-- The cited generation rules, as 20261213163700, 20261213174300 and 20261213185300 insert them.
CREATE TABLE public.vehicle_decode_rules (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), rule_key text NOT NULL, make text, code text,
  year_min int, year_max int, qualifiers jsonb NOT NULL DEFAULT '{}', value jsonb NOT NULL, citation_url text NOT NULL,
  superseded_by uuid REFERENCES public.vehicle_decode_rules (id), superseded_at timestamptz);
INSERT INTO public.vehicle_decode_rules (rule_key, make, code, year_min, year_max, qualifiers, value, citation_url) VALUES
('model_group_alias', NULL, 'gm_ck_gen3', NULL, NULL, '{}', '{"aliases": ["73-87", "73-87 chevy", "73-87 gm trucks", "73-87 trucks", "rounded line", "rounded-line", "r/v trucks", "square body", "squarebody", "squarebody chevy", "squarebody trucks"]}', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)'),
  ('model_group_alias', NULL, 'gm_ck_gmt400', NULL, NULL, '{}', '{"aliases": ["88-98 chevy", "88-98 trucks", "gmt-400", "gmt400", "obs", "obs chevy", "obs truck", "obs trucks"]}', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)'),
  ('model_group_member', 'Chevrolet', 'gm_ck_gen3', 1973, 1987, '{"name_pattern": "."}', '{"quoted": "manufactured by General Motors from the 1973 to 1991 model years"}', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)'),
  ('model_group_member', 'Chevrolet', 'gm_ck_gen3', 1988, 1991, E'{"families": ["K5 Blazer", "Suburban", "Blazer", "Jimmy"], "name_pattern": "\\\\m[rv][- /]?(?:10|20|30|1500|2500|3500)\\\\M"}', '{"quoted": "the K5 Blazer, Suburban, and crew-cab trucks retained the earlier platform until 1991"}', 'https://en.wikipedia.org/wiki/Chevrolet_K5_Blazer'),
  ('model_group_member', 'GMC', 'gm_ck_gen3', 1973, 1987, '{"name_pattern": "."}', '{"quoted": "manufactured by General Motors from the 1973 to 1991 model years"}', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(third_generation)'),
  ('model_group_member', 'GMC', 'gm_ck_gen3', 1988, 1991, E'{"families": ["K5 Blazer", "Suburban", "Blazer", "Jimmy"], "name_pattern": "\\\\m[rv][- /]?(?:10|20|30|1500|2500|3500)\\\\M"}', '{"quoted": "the K5 Blazer, Suburban, and crew-cab trucks retained the earlier platform until 1991"}', 'https://en.wikipedia.org/wiki/Chevrolet_K5_Blazer'),
  ('model_group_member', 'Chevrolet', 'gm_ck_gmt400', 1988, 1991, E'{"families": ["GMT-400", "454 SS"], "name_pattern": "\\\\m[ck][- /]?(?:1500|2500|3500)\\\\M"}', '{"quoted": "from the 1988 to the 2002 model years"}', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)'),
  ('model_group_member', 'Chevrolet', 'gm_ck_gmt400', 1992, 1998, '{"name_pattern": "."}', '{"quoted": "Model years 1988-2000 (standard/extended cab); 1992-2000 (crew cab)"}', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)'),
  ('model_group_member', 'Chevrolet', 'gm_ck_gmt400', 1999, 1999, E'{"families": ["Tahoe", "Yukon", "Suburban"], "name_exclude": "\\\\m(?:silverado|sierra)\\\\M", "name_pattern": "\\\\m[ck][- /]?(?:1500|2500|3500)\\\\M"}', '{}', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)'),
  ('model_group_member', 'Chevrolet', 'gm_ck_gmt400', 2000, 2000, E'{"name_exclude": "\\\\m(?:silverado|sierra|tahoe|yukon|suburban)\\\\M", "name_pattern": "\\\\m[ck][- /]?(?:2500|3500)\\\\M"}', '{}', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)'),
  ('model_group_member', 'GMC', 'gm_ck_gmt400', 1988, 1991, E'{"families": ["GMT-400", "454 SS"], "name_pattern": "\\\\m[ck][- /]?(?:1500|2500|3500)\\\\M"}', '{"quoted": "from the 1988 to the 2002 model years"}', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)'),
  ('model_group_member', 'GMC', 'gm_ck_gmt400', 1992, 1998, '{"name_pattern": "."}', '{"quoted": "Model years 1988-2000 (standard/extended cab); 1992-2000 (crew cab)"}', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)'),
  ('model_group_member', 'GMC', 'gm_ck_gmt400', 1999, 1999, E'{"families": ["Tahoe", "Yukon", "Suburban"], "name_exclude": "\\\\m(?:silverado|sierra)\\\\M", "name_pattern": "\\\\m[ck][- /]?(?:1500|2500|3500)\\\\M"}', '{}', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)'),
  ('model_group_member', 'GMC', 'gm_ck_gmt400', 2000, 2000, E'{"name_exclude": "\\\\m(?:silverado|sierra|tahoe|yukon|suburban)\\\\M", "name_pattern": "\\\\m[ck][- /]?(?:2500|3500)\\\\M"}', '{}', 'https://en.wikipedia.org/wiki/Chevrolet_C/K_(fourth_generation)');
-- Production's normalizer, as read 2026-12-30.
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

CREATE TABLE cases (id serial, make text, txt text, y int, want text, gen text);
INSERT INTO cases (make, txt, y, want, gen) VALUES
  ('GMC','sierra k1500 4x4',1976,'K1500',NULL),
  ('GMC','k1500 sierra classic',1985,'K1500',NULL),
  ('GMC','c1500 sierra',1989,'C1500',NULL),
  ('GMC','sierra 1500 pickup',NULL,'Sierra',NULL),
  ('Chevrolet','blazer custom 4x4',1970,'Blazer',NULL),
  ('Chevrolet','custom blazer',1972,'Blazer',NULL),
  ('Chevrolet','150-210',1957,'150',NULL),
  ('Chevrolet','210-150',1957,'210',NULL),
  ('Chevrolet','c10',1968,'C10',NULL),
  ('Chevrolet','c10',1972,'C10',NULL),
  ('Chevrolet','c10',1973,'C10','Squarebody'),
  ('Chevrolet','c10 silverado',1987,'C10','Squarebody'),
  ('Chevrolet','c10',NULL,'C10',NULL),
  ('Chevrolet','k5 blazer',1972,'K5 Blazer',NULL),
  ('Chevrolet','k5 blazer',1991,'K5 Blazer','Squarebody'),
  ('GMC','jimmy',1972,'Jimmy',NULL),
  ('GMC','jimmy',1980,'Jimmy','Squarebody'),
  ('Chevrolet','k1500',1967,'K1500',NULL),
  ('Chevrolet','k1500',1988,'K1500','OBS'),
  ('Chevrolet','k1500 z71',1998,'K1500','OBS'),
  ('Chevrolet','k1500',1999,'K1500',NULL),
  ('Chevrolet','1500 regular cab',1989,'C1500','OBS'),
  ('Chevrolet','r1500',1989,'C1500',NULL),
  ('Chevrolet','3500 crew cab',1989,'C3500',NULL),
  ('Chevrolet','v3500',1991,'C3500',NULL),
  ('Chevrolet','3500 extended cab',1991,'C3500','OBS'),
  ('Chevrolet','3500 crew cab',1994,'C3500','OBS'),
  ('Ford','e350',1986,'E-350',NULL),
  ('Ford','econoline e350',1986,'Econoline',NULL),
  ('Ford','big window custom pickup',1956,'Pickup',NULL),
  ('BMW','r100gs',1989,'R100',NULL),
  ('BMW','r90s',1975,'R90S',NULL),
  ('BMW','m635csi',1985,'M6',NULL),
  ('Mercedes-Benz','300sl',1955,'SL',NULL),
  ('Mercedes-Benz','300 d',1975,'300D',NULL),
  ('Mercedes-Benz','36/220 s-type tourer',1928,'680S',NULL),
  ('Mercedes-Benz','540k special roadster',1937,'540K',NULL),
  ('Jaguar','xke',1967,'E-Type',NULL),
  ('Jaguar','xk',1954,'XK',NULL),
  ('Dodge','2500',1995,'Ram',NULL),
  ('Dodge','d100',1964,'D-Series',NULL),
  ('Toyota','land cruiser fzj80',1995,'Land Cruiser','J80'),
  ('Toyota','fj-40',1977,'Land Cruiser',NULL);
CREATE FUNCTION answers() RETURNS TABLE (id int, got text) LANGUAGE sql AS
  $$ SELECT c.id, n::text FROM cases c LEFT JOIN LATERAL public.normalize_vehicle_model(c.make, c.txt, c.y) n ON true $$;
CREATE FUNCTION store(reversed boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  CREATE TEMP TABLE hold AS SELECT to_jsonb(c) AS r, s.n FROM public.canonical_models c JOIN seed s USING (id);
  CREATE TEMP TABLE hold_r AS SELECT * FROM public.canonical_model_alias_retirements;
  DELETE FROM public.canonical_models;
  EXECUTE 'INSERT INTO public.canonical_models SELECT p.* FROM hold, jsonb_populate_record(NULL::public.canonical_models, r) p
     ORDER BY CASE WHEN $1 THEN -n ELSE n END' USING reversed;
  INSERT INTO public.canonical_model_alias_retirements SELECT * FROM hold_r;
  DROP TABLE hold, hold_r; END $$;
CREATE FUNCTION moved() RETURNS bigint LANGUAGE plpgsql AS $$ DECLARE m bigint; BEGIN
  PERFORM store(false); CREATE TEMP TABLE one AS SELECT * FROM answers();
  PERFORM store(true); m := (SELECT count(*) FROM one JOIN answers() two USING (id) WHERE one.got IS DISTINCT FROM two.got);
  PERFORM store(false); DROP TABLE one; RETURN m; END $$;
CREATE FUNCTION check_after() RETURNS void LANGUAGE plpgsql AS $$ DECLARE r record; n bigint; BEGIN
  FOR r IN SELECT c.*, v.canonical_model AS got, v.generation AS got_gen FROM cases c
             LEFT JOIN LATERAL public.normalize_vehicle_model(c.make, c.txt, c.y) v ON true LOOP
    IF r.got IS DISTINCT FROM r.want OR r.got_gen IS DISTINCT FROM r.gen THEN
      RAISE EXCEPTION '% "%": got % (%), want % (%)', r.make, r.txt, r.got, r.got_gen, r.want, r.gen; END IF;
  END LOOP;
  n := moved();
  IF n <> 0 THEN RAISE EXCEPTION '% answers depend on the stored order', n; END IF; END $$;

DO $$ BEGIN IF moved() < 5 THEN RAISE EXCEPTION 'the old rule should move with the stored order, moved %', moved(); END IF; END $$;
CREATE TABLE before AS SELECT * FROM answers();
\ir ../migrations/20261231004100_model_name_tie_order.sql
SELECT check_after();
-- A labelled Chevrolet or GMC row without years, or years without a source, cannot stand.
DO $$ BEGIN
  IF EXISTS (SELECT FROM public.canonical_models WHERE make ILIKE 'chevrolet' AND generation IS NOT NULL AND generation_from IS NULL) THEN
    RAISE EXCEPTION 'a label has no years'; END IF;
  UPDATE public.canonical_models SET generation_source = NULL WHERE generation_from IS NOT NULL;
  RAISE EXCEPTION 'years without a source were accepted';
EXCEPTION WHEN check_violation THEN NULL; END $$;
CREATE TABLE once AS SELECT id, to_jsonb(m) AS r FROM public.canonical_models m;
\ir ../migrations/20261231004100_model_name_tie_order.sql
SELECT check_after();
DO $$ BEGIN
  IF EXISTS (SELECT FROM public.canonical_models m JOIN once o USING (id) WHERE to_jsonb(m) IS DISTINCT FROM o.r)
     OR (SELECT count(*) FROM public.canonical_model_alias_retirements) <> 2 THEN RAISE EXCEPTION 'a second run changed something'; END IF;
END $$;
\ir revert_20261231004100_model_name_tie_order.sql
SELECT store(false);
DO $$ BEGIN
  IF EXISTS (SELECT FROM before b JOIN answers() a USING (id) WHERE a.got IS DISTINCT FROM b.got) THEN
    RAISE EXCEPTION 'the revert left different answers'; END IF;
END $$;
-- A body this migration was not made from stops it.
CREATE OR REPLACE FUNCTION public.normalize_vehicle_model(p_make text, p_raw_model text, p_year integer DEFAULT NULL::integer)
 RETURNS TABLE(canonical_model text, canonical_series text, generation text, confidence integer) LANGUAGE sql STABLE AS
$$ SELECT NULL::text, NULL::text, NULL::text, 0 $$;
\set ON_ERROR_STOP off
\ir ../migrations/20261231004100_model_name_tie_order.sql
\set ON_ERROR_STOP on
DO $$ BEGIN IF (SELECT confidence FROM public.normalize_vehicle_model('Ford', 'e350', 1986)) <> 0 THEN
  RAISE EXCEPTION 'the migration replaced a body it did not know'; END IF; END $$;
\echo PASS model_name_tie_order

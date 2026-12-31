-- psql -X -v ON_ERROR_STOP=1 -d dm_refinement_bmw_r1200_aliases -f supabase/sql/test_bmw_r1200_aliases.sql
-- Proves 20261231004600_bmw_r1200_aliases.sql on production's own BMW motorcycle rows, normalizer and guards (read 2026-12-31):
-- each advert text that names an R1100, R1150, R1200 version, R nineT, R 18 or HP2 gets that name, every other BMW motorcycle keeps its
-- name, a retired alias cannot return, a second run changes nothing, the revert restores every list.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.canonical_models') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable database'; END IF;
END $$;
CREATE TABLE public.canonical_models (id uuid default gen_random_uuid(), make text, canonical_model text, canonical_series text, year_start integer, year_end integer, body_styles text[], aliases text[], generation text, notes text, created_at timestamp with time zone, platform text, generation_from integer, generation_to integer, generation_wording text, generation_wording_to integer, generation_source text, name_from integer, name_source text, PRIMARY KEY (id));
CREATE TABLE public.canonical_generic_words (word text PRIMARY KEY, basis text);
CREATE TABLE public.canonical_model_alias_retirements (id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  model_id uuid NOT NULL REFERENCES public.canonical_models(id) ON DELETE CASCADE, alias text NOT NULL,
  word text NOT NULL CHECK (word = lower(btrim(word))), basis text NOT NULL CHECK (length(btrim(basis)) >= 12),
  retired_at timestamptz NOT NULL DEFAULT now(), retired_by text NOT NULL CHECK (retired_by ~ '^(agent|job):'),
  restored_at timestamptz, restored_by text CHECK (restored_by ~ '^(agent|job):'), restore_basis text,
  CHECK ((restored_at IS NULL) = (restored_by IS NULL) AND (restored_at IS NULL) = (restore_basis IS NULL)));
CREATE UNIQUE INDEX ON public.canonical_model_alias_retirements (model_id, lower(btrim(alias))) WHERE restored_at IS NULL;
INSERT INTO public.canonical_models (id, make, canonical_model, year_start, year_end, aliases) VALUES
('51092f35-b31f-4cb9-9456-ad30cc2fa4c0','BMW','2002',NULL,NULL,'{1600,1600ti,1602,1800,1802,2000tii,2002,"2002 4-speed","2002 5-speed","2002 automatic",2002ti,"2002 tii",2002tii,"2002 turbo","315 1",ti,tii,1502,2000c,2000cs,"3200 cs",klasse,"02 series",1600-2}'),
  ('7c3f8c6f-392e-4031-8b75-31330f11e2e6','BMW','2002',NULL,NULL,'{1600,1600ti,1602,1800,2000tii,2002,2002ti,"2002 tii",2002tii,"2002 turbo","315 1",1502,2000c,2000cs,"3200 cs",klasse,"02 series",1600-2}'),
  ('93da74b5-56fd-4a81-b495-e436346340db','BMW','C 400 GT',NULL,NULL,'{"c 400 gt"}'),
  ('bf5bfb0f-0413-4c87-a72d-804fa4693f5b','BMW','C 400 X',NULL,NULL,'{"c 400 x"}'),
  ('d3ff8c60-bbe7-49dd-a206-ce64eceef6a8','BMW','C 600',NULL,NULL,'{"c 600"}'),
  ('32723fa3-26d3-4ac7-90a5-ebced03bc722','BMW','C 650',NULL,NULL,'{"c 650"}'),
  ('cc8a6be3-d7fe-4035-af91-babbe8190c35','BMW','C 650 GT',NULL,NULL,'{"c 650 gt"}'),
  ('a18890b6-de7e-4135-a2a7-548bfcce66d3','BMW','F 650',NULL,NULL,'{"f 650"}'),
  ('d5643f17-e06a-472a-9726-cc1c4ee1202e','BMW','F 650 CS',NULL,NULL,'{"f 650 cs"}'),
  ('c9ab2d5e-15a7-4dfc-b4ed-abceba50d86e','BMW','F 650 GS',NULL,NULL,'{"f 650 gs"}'),
  ('f1fec6e8-3d49-4064-a713-6b4b1807e264','BMW','F 650 S',NULL,NULL,'{"f 650 s"}'),
  ('2c8605df-d436-48cc-a1fa-98354a23c416','BMW','F 700 GS',NULL,NULL,'{"f 700 gs"}'),
  ('a8fa6140-882f-40f6-ae5b-be7911ece4c2','BMW','F 750 GS',NULL,NULL,'{"f 750 gs"}'),
  ('d18b3470-95ee-48a2-8453-037699059c6f','BMW','F 800 GS',NULL,NULL,'{"f 800 gs"}'),
  ('1131a7ac-bf47-4621-881c-8b7ebaec70eb','BMW','F 800 GT',NULL,NULL,'{"f 800 gt"}'),
  ('a40aa211-21e6-4002-90d6-f013bc24877b','BMW','F 800 R',NULL,NULL,'{"f 800 r"}'),
  ('8da6e360-fc70-445a-91d4-54c8e98d5f19','BMW','F 800 S',NULL,NULL,'{"f 800 s"}'),
  ('7b325416-7ab8-4792-a765-6b04ea2689f1','BMW','F 800 ST',NULL,NULL,'{"f 800 st"}'),
  ('dbae7d9c-dee0-4c29-9af1-f0c073c08dcf','BMW','F 850 GS',NULL,NULL,'{"f 850 gs"}'),
  ('c8f5418f-4825-4a7a-8813-5f7dc44249d3','BMW','F 900',NULL,NULL,'{"f 900"}'),
  ('d3ff5afb-bc5e-450c-9565-684b012d2589','BMW','F 900 GS',NULL,NULL,'{"f 900 gs"}'),
  ('d2b39b1b-46d0-4382-92d3-1900daf6b40d','BMW','F 900 GS Adventure',NULL,NULL,'{"f 900 gs adventure"}'),
  ('6cf4ff03-0258-4ee2-a114-489d218a5265','BMW','F 900 GS-P',NULL,NULL,'{"f 900 gs-p"}'),
  ('d2da3038-63f7-493a-8e8e-7776cedb499e','BMW','F 900 R',NULL,NULL,'{"f 900 r"}'),
  ('9e42004d-e768-4df7-9168-c5e06cd0ef6b','BMW','F 900 XR',NULL,NULL,'{"f 900 xr"}'),
  ('00000000-0000-4000-f000-000000000739','BMW','F650GS',NULL,NULL,'{f650gs,"f650 gs",f650,f650cs,f700gs,f750gs,f800gs,f800gt,f800r,f800s,f800st,f850gs,f900r,f900xr,g650,g650gs,g450x,g310gs,g310r,s1000rr,s1000xr,"s1000 xr",s1000r,m1000r}'),
  ('e4763695-06db-4b07-a5d7-c848c5240254','BMW','G 310 GS',NULL,NULL,'{"g 310 gs"}'),
  ('1f7d3eb3-a516-4b57-aec9-b1e3c45845cd','BMW','G 310 R',NULL,NULL,'{"g 310 r"}'),
  ('7c3f971a-585c-4bb2-a598-cd400ac570f9','BMW','G 450 X',NULL,NULL,'{"g 450 x"}'),
  ('1e9befd0-6a60-46c1-bb79-1c0d623190e0','BMW','G 650',NULL,NULL,'{"g 650"}'),
  ('0797cc0f-b7ae-4d5b-b926-fd458bc78f85','BMW','G 650 GS',NULL,NULL,'{"g 650 gs"}'),
  ('95333a6e-3109-4776-9ada-0754bd60a890','BMW','HP2',NULL,NULL,'{hp2}'),
  ('540432a1-c19f-44d9-b9a4-154feb24a5aa','BMW','HP4',NULL,NULL,'{hp4}'),
  ('2e24c538-10d0-4703-bc7a-7be6bc14bda0','BMW','K 100 LT',NULL,NULL,'{"k 100 lt"}'),
  ('38d11321-7b57-463e-8522-b5e1f4dc2c35','BMW','K 100 RS',NULL,NULL,'{"k 100 rs"}'),
  ('2b29b464-8a43-4464-83d3-66e5ba8ea1c1','BMW','K 100 RT',NULL,NULL,'{"k 100 rt"}'),
  ('001389d3-25ea-46da-a1bc-afa8ec702af0','BMW','K 1100 LT',NULL,NULL,'{"k 1100 lt"}'),
  ('34fd1c89-0b6a-434d-a3b3-275789a12a7e','BMW','K 1100 RS',NULL,NULL,'{"k 1100 rs"}'),
  ('11ad04b0-f012-4bc3-89d7-0aa543ca9070','BMW','K 1200 GT',NULL,NULL,'{"k 1200 gt"}'),
  ('21b36622-98c8-4afd-86fb-193becdb611a','BMW','K 1200 LT',NULL,NULL,'{"k 1200 lt"}'),
  ('56af3f90-2871-4d0f-8eec-3cb15c92512c','BMW','K 1200 R',NULL,NULL,'{"k 1200 r"}'),
  ('36c12750-438b-4fac-a821-c6c8d32c8676','BMW','K 1200 RS',NULL,NULL,'{"k 1200 rs"}'),
  ('7b4354c7-8171-4a9e-b991-dab6882d402a','BMW','K 1200 S',NULL,NULL,'{"k 1200 s"}'),
  ('f0d7e5f3-bafb-4c09-8ff4-a7ebefc45e3e','BMW','K 1300 GT',NULL,NULL,'{"k 1300 gt"}'),
  ('e64d9e6a-3cb5-4097-b866-0243df6b558b','BMW','K 1300 R',NULL,NULL,'{"k 1300 r"}'),
  ('be1c15de-0846-4951-aa04-e707e211bd34','BMW','K 1300 S',NULL,NULL,'{"k 1300 s"}'),
  ('818d92b2-b8c1-4e0d-9658-8556598cfb33','BMW','K 1600 B',NULL,NULL,'{"k 1600 b"}'),
  ('50cbb4ac-b4be-4452-8e9d-81042e13a1cb','BMW','K 1600 GT',NULL,NULL,'{"k 1600 gt"}'),
  ('65e77e7d-3524-4bff-ad76-a884a20d31c5','BMW','K 1600 GTL',NULL,NULL,'{"k 1600 gtl"}'),
  ('fcf57c8f-ef9b-4bf8-ae0c-dd3c54aa7a1f','BMW','K1',NULL,NULL,'{k1}'),
  ('27676a40-13a7-46bf-be88-cc1d2712c2d1','BMW','K100',NULL,NULL,'{k100}'),
  ('00000000-0000-4000-f000-000000000738','BMW','K1200',NULL,NULL,'{k1200s,k1200rs,k1200gt,k1200lt,k1200r,k1300s,k1300r,k1300gt,k1600,k1600gt,k1600gtl,k100rs,k100rt,k100lt,k1100lt,k1100rs,k1100,k75c}'),
  ('a9fc366a-78c7-4089-81fe-fc87ce3c3223','BMW','K75',NULL,NULL,'{k75}'),
  ('cd6b75c4-1ebe-47ce-be9b-869a1a9622d1','BMW','K75RT',NULL,NULL,'{k75rt}'),
  ('ddbda5dd-ff8a-490e-aaea-8bef21e127fa','BMW','K75S',NULL,NULL,'{k75s}'),
  ('2180fdf6-a02a-42f3-8960-01f7447ed272','BMW','R 100',NULL,NULL,'{"r 100"}'),
  ('16838dca-f945-4314-a930-096f166f75cd','BMW','R 100 CS',NULL,NULL,'{"r 100 cs"}'),
  ('44525ab2-ac91-4a13-b385-6c2ccae2b6e3','BMW','R 100 GS',NULL,NULL,'{"r 100 gs"}'),
  ('457a2605-67cb-4ab8-9db5-f44f9c202392','BMW','R 100 GSPD',NULL,NULL,'{"r 100 gspd"}'),
  ('a1a8d378-aff8-4a1c-8c29-f680b82fe245','BMW','R 100 R',NULL,NULL,'{"r 100 r"}'),
  ('f859db09-c5eb-4482-a695-9048e2aa0f74','BMW','R 100 RS',NULL,NULL,'{"r 100 rs"}'),
  ('764fed5a-b7a3-4293-a28d-e19590b3fdfe','BMW','R 100 RT',NULL,NULL,'{"r 100 rt"}'),
  ('ed0013bb-23b2-40e2-b3c9-a946381ccacc','BMW','R 1100 GS',NULL,NULL,'{"r 1100 gs"}'),
  ('885db760-d1a2-4bf4-9d8f-7dc291620e50','BMW','R 1100 R',NULL,NULL,'{"r 1100 r"}'),
  ('161651ad-c08a-4e49-a29d-39772b5cf3b0','BMW','R 1100 RS',NULL,NULL,'{"r 1100 rs"}'),
  ('d3d90038-a242-4834-bab2-36676ec99d6b','BMW','R 1100 RT',NULL,NULL,'{"r 1100 rt"}'),
  ('1b4c35ef-45f1-44c4-9fde-7119cc00c2e3','BMW','R 1100 S',NULL,NULL,'{"r 1100 s"}'),
  ('c3183be3-8e47-4978-b752-9438da7bd119','BMW','R 1150 GS',NULL,NULL,'{"r 1150 gs"}'),
  ('aa294322-b434-4ce1-bad4-90fb7b746dc7','BMW','R 1150 R',NULL,NULL,'{"r 1150 r"}'),
  ('3654141f-27b6-42e2-9a0a-0446f5a004c8','BMW','R 1150 RS',NULL,NULL,'{"r 1150 rs"}'),
  ('1989da13-0a32-4b4e-aa32-14a6b2c8edfb','BMW','R 1150 RT',NULL,NULL,'{"r 1150 rt"}'),
  ('3e1b7ceb-71d0-475a-9d9e-622b577ff179','BMW','R 12',NULL,NULL,'{"r 12"}'),
  ('861d7bbe-3af7-4a31-9ce0-5047de85de66','BMW','R 12 G/S',NULL,NULL,'{"r 12 g/s"}'),
  ('09c5e960-f5bf-4b02-b310-7149e7abacb3','BMW','R 12 nineT',NULL,NULL,'{"r 12 ninet"}'),
  ('50c22aa5-5f46-4446-be60-7821c4f83eab','BMW','R 1200 C',NULL,NULL,'{"r 1200 c"}'),
  ('85cbc9a8-5cec-42f3-b458-f200ec7523a7','BMW','R 1200 CL',NULL,NULL,'{"r 1200 cl"}'),
  ('35dc9e12-a3d7-456f-adcf-c25831069c24','BMW','R 1200 GS',NULL,NULL,'{"r 1200 gs"}'),
  ('67c06bee-3222-4f55-b290-4c49ffe301a6','BMW','R 1200 R',NULL,NULL,'{"r 1200 r"}'),
  ('72b1346e-f8b1-451a-8978-f1fadee34881','BMW','R 1200 RS',NULL,NULL,'{"r 1200 rs"}'),
  ('47f77964-cf52-4cdf-ba55-32ae466f78e6','BMW','R 1200 RT',NULL,NULL,'{"r 1200 rt"}'),
  ('3fe4d4c1-3252-4340-ac82-61a176d17830','BMW','R 1200 S',NULL,NULL,'{"r 1200 s"}'),
  ('5629a60a-2330-4a72-8bc2-ae5f4c12b369','BMW','R 1200 ST',NULL,NULL,'{"r 1200 st"}'),
  ('f3954cf6-a659-4fe5-8e53-7fd26c76b17e','BMW','R 1250 GS',NULL,NULL,'{"r 1250 gs"}'),
  ('888c94df-73ac-4f62-8365-e36f7e9eae3f','BMW','R 1250 GS Adventure',NULL,NULL,'{"r 1250 gs adventure"}'),
  ('3efa8327-4cbc-44ce-b1e0-b50e1433258f','BMW','R 1250 R',NULL,NULL,'{"r 1250 r"}'),
  ('f9453e08-8abb-4e23-b0ac-e217ff29f855','BMW','R 1250 RS',NULL,NULL,'{"r 1250 rs"}'),
  ('059691bd-75f2-4751-9964-3395394e555b','BMW','R 1250 RT',NULL,NULL,'{"r 1250 rt"}'),
  ('e62e6e89-4e33-4228-bcf9-d2a08b902303','BMW','R 1300 GS',NULL,NULL,'{"r 1300 gs"}'),
  ('fd2fef96-5a34-4025-b76f-171d0688f537','BMW','R 1300 GS Adventure',NULL,NULL,'{"r 1300 gs adventure"}'),
  ('245bdda9-8943-43a8-a1dd-a2a0503f38bd','BMW','R 1300 R',NULL,NULL,'{"r 1300 r"}'),
  ('ed6cc9ba-13a5-43bf-a572-4c6ad09db932','BMW','R 1300 RS',NULL,NULL,'{"r 1300 rs"}'),
  ('af149978-28d7-4813-b37a-9721c90cbe5e','BMW','R 1300 RT',NULL,NULL,'{"r 1300 rt"}'),
  ('99351d14-1c2f-43f8-ba2c-f03d719eb2e1','BMW','R 18',NULL,NULL,'{"r 18"}'),
  ('e8ac2afe-5d26-4f21-978a-4df74173419b','BMW','R 18 B',NULL,NULL,'{"r 18 b"}'),
  ('0ffc9155-642d-42df-8425-7893251860c1','BMW','R 18 Classic',NULL,NULL,'{"r 18 classic"}'),
  ('dad9faa8-615c-41bd-8f02-59fb20a7aa82','BMW','R 18 Roctane',NULL,NULL,'{"r 18 roctane"}'),
  ('cb44d4e6-26d3-449e-8818-62564f254c21','BMW','R 18 Transcontinental',NULL,NULL,'{"r 18 transcontinental"}'),
  ('9d9db70f-a760-4391-b1f7-e6cb3cf731de','BMW','R 65',NULL,NULL,'{"r 65"}'),
  ('4ac1c3d1-9558-4b60-8fa6-a872093d67bf','BMW','R 65 LS',NULL,NULL,'{"r 65 ls"}'),
  ('5bb07c39-b3ac-4299-9c21-2b1059ea1123','BMW','R 80',NULL,NULL,'{"r 80"}'),
  ('c8179a67-4a19-4579-9aa9-ed6224c056fa','BMW','R 80 GS',NULL,NULL,'{"r 80 gs"}'),
  ('38e047de-e888-4df7-8410-37a0dc1e37eb','BMW','R 80 RT',NULL,NULL,'{"r 80 rt"}'),
  ('6d916caf-2f63-4952-8d17-7cdf48d44f6f','BMW','R 80 ST',NULL,NULL,'{"r 80 st"}'),
  ('e4740ca0-c7ea-4a05-90d2-118bf8cade99','BMW','R 850 R',NULL,NULL,'{"r 850 r"}'),
  ('e0a1a2eb-b4d3-4148-bad0-5ca50b7f186e','BMW','R 900 RT',NULL,NULL,'{"r 900 rt"}'),
  ('4b0980b9-ee1d-4131-9ae9-6e2a9847e522','BMW','R nineT',NULL,NULL,'{"r ninet"}'),
  ('00000000-0000-4000-f000-000000000736','BMW','R100',NULL,NULL,'{r100s,r100rt,r100cs,r100r,r100t,r100rs,r100gs,r100,r80rt,r80st,r80gs,r65,r65ls,r60us,"r 60 2",r68,r67,r50s,"r51 3",r51,r25,r11}'),
  ('00000000-0000-4000-f000-000000000737','BMW','R1200',NULL,NULL,'{r1200s,r1200rt,r1200c,r1200cl,r1200r,r1200rs,r1200st,r1200gs,r1100s,r1100rt,r1100rs,r1100r,r1100gs,r1150gs,r1150rt,r1150r,r1150rs,r18,"r nine t",rninet,r1200}'),
  ('00000000-0000-4000-f000-000000000032','BMW','R69S',1960,NULL,'{r69s,r69,r69us}'),
  ('00000000-0000-4000-f000-000000000178','BMW','R90S',NULL,NULL,'{r100gs,r100rs,r12,r1200gs,r1250gs,r17,r26,r27,r32,r37,r42,r50,r50/2,r60,r60/2,r60/5,r62,r63,r69,r75,r75/5,r75/6,r80,r80g/s,r90/6,r90s,"rs 54"}'),
  ('30c120a9-c630-4107-8f1e-e360311f2d08','BMW','S 1000 R',NULL,NULL,'{"s 1000 r"}'),
  ('a1814362-5de3-4933-adfd-d9415ba6c52c','BMW','S 1000 RR',NULL,NULL,'{"s 1000 rr"}'),
  ('5fbd3eaa-8342-4d97-9400-b28fcfa05cb9','BMW','S 1000 XR',NULL,NULL,'{"s 1000 xr"}');
CREATE OR REPLACE FUNCTION public.normalize_vehicle_model(p_make text, p_raw_model text, p_year integer DEFAULT NULL::integer)
 RETURNS TABLE(canonical_model text, canonical_series text, generation text, confidence integer)
 LANGUAGE plpgsql
 STABLE
AS $function$
DECLARE
  cleaned_model TEXT;
  bare_model TEXT;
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
  bare_model := REGEXP_REPLACE(cleaned_model, '[^a-z0-9]', '', 'g');

  -- No LIMIT 1 below leaves a tie to the order rows are stored in. Equal matches go to the row whose own name is written
  -- in the text ("e350" is E-350, not Econoline; "custom" is a trim word, so it never counts as a name), then to the
  -- name whose alias is longest, then written first. Of several rows with one name: one whose generation has known years, one
  -- that claims no generation, one with a series. A generation with known years is given only to a car of those years; where
  -- an older one was still sold (through generation_wording_to), only if the text fits generation_wording.
  -- Try exact alias match first (sargable lower(make) when p_make has no LIKE wildcards)
  IF v_exact_make THEN
    SELECT cm.canonical_model, cm.canonical_series, CASE WHEN cm.generation_from IS NULL OR (p_year BETWEEN cm.generation_from AND cm.generation_to
      AND (cm.generation_wording_to IS NULL OR p_year > cm.generation_wording_to OR cleaned_model ~ cm.generation_wording)) THEN cm.generation END, 100
    INTO v_canonical_model, v_canonical_series, v_generation, v_confidence
    FROM canonical_models cm
    WHERE lower(cm.make) = lower(p_make)
      AND cleaned_model = ANY(cm.aliases)
      AND (p_year IS NULL OR ((cm.year_start <= p_year OR (v_repaired_rules AND cm.year_start IS NULL)) AND (cm.year_end IS NULL OR cm.year_end >= p_year)))
    ORDER BY (cm.canonical_model !~* '^custom$' AND position(regexp_replace(lower(cm.canonical_model), '[^a-z0-9]', '', 'g') IN bare_model) > 0) DESC,
             cm.year_start IS NULL, length(cm.canonical_model) DESC, coalesce(position(lower(cm.generation) IN bare_model) > 0, false) DESC, CASE WHEN cm.generation_from IS NOT NULL THEN 0 WHEN cm.generation IS NULL THEN 1 ELSE 2 END,
             cm.canonical_series IS NULL, cm.id
    LIMIT 1;
  ELSE
    SELECT cm.canonical_model, cm.canonical_series, CASE WHEN cm.generation_from IS NULL OR (p_year BETWEEN cm.generation_from AND cm.generation_to
      AND (cm.generation_wording_to IS NULL OR p_year > cm.generation_wording_to OR cleaned_model ~ cm.generation_wording)) THEN cm.generation END, 100
    INTO v_canonical_model, v_canonical_series, v_generation, v_confidence
    FROM canonical_models cm
    WHERE (cm.make ILIKE p_make OR p_make IS NULL)
      AND cleaned_model = ANY(cm.aliases)
      AND (p_year IS NULL OR ((cm.year_start <= p_year OR (v_repaired_rules AND cm.year_start IS NULL)) AND (cm.year_end IS NULL OR cm.year_end >= p_year)))
    ORDER BY (cm.canonical_model !~* '^custom$' AND position(regexp_replace(lower(cm.canonical_model), '[^a-z0-9]', '', 'g') IN bare_model) > 0) DESC,
             cm.year_start IS NULL, length(cm.canonical_model) DESC, coalesce(position(lower(cm.generation) IN bare_model) > 0, false) DESC, CASE WHEN cm.generation_from IS NOT NULL THEN 0 WHEN cm.generation IS NULL THEN 1 ELSE 2 END,
             cm.canonical_series IS NULL, cm.id
    LIMIT 1;
  END IF;

  IF v_canonical_model IS NOT NULL THEN
    RETURN QUERY SELECT v_canonical_model, v_canonical_series, v_generation, v_confidence;
    RETURN;
  END IF;

  -- Partial aliases are literal; adjacent digits cannot turn130 into1300 or911 into9110.
  -- Rank what actually matched, rather than an unrelated display-name length.
  IF v_exact_make THEN
    SELECT cm.canonical_model, cm.canonical_series, CASE WHEN cm.generation_from IS NULL OR (p_year BETWEEN cm.generation_from AND cm.generation_to
      AND (cm.generation_wording_to IS NULL OR p_year > cm.generation_wording_to OR cleaned_model ~ cm.generation_wording)) THEN cm.generation END, 75
    INTO v_canonical_model, v_canonical_series, v_generation, v_confidence
    FROM canonical_models cm
    CROSS JOIN LATERAL (
      SELECT max(length(alias)) AS alias_length,
        (array_agg(position(alias IN cleaned_model) ORDER BY length(alias) DESC, position(alias IN cleaned_model)))[1] AS alias_at
      FROM unnest(cm.aliases) alias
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
             length(cm.canonical_model) DESC,
             (cm.canonical_model !~* '^custom$' AND position(regexp_replace(lower(cm.canonical_model), '[^a-z0-9]', '', 'g') IN bare_model) > 0) DESC,
             max(matched.alias_length) OVER (PARTITION BY cm.canonical_model) DESC,
             min(matched.alias_at) OVER (PARTITION BY cm.canonical_model), coalesce(position(lower(cm.generation) IN bare_model) > 0, false) DESC, CASE WHEN cm.generation_from IS NOT NULL THEN 0 WHEN cm.generation IS NULL THEN 1 ELSE 2 END,
             cm.canonical_series IS NULL, cm.id
    LIMIT 1;
  ELSE
    SELECT cm.canonical_model, cm.canonical_series, CASE WHEN cm.generation_from IS NULL OR (p_year BETWEEN cm.generation_from AND cm.generation_to
      AND (cm.generation_wording_to IS NULL OR p_year > cm.generation_wording_to OR cleaned_model ~ cm.generation_wording)) THEN cm.generation END, 75
    INTO v_canonical_model, v_canonical_series, v_generation, v_confidence
    FROM canonical_models cm
    CROSS JOIN LATERAL (
      SELECT max(length(alias)) AS alias_length,
        (array_agg(position(alias IN cleaned_model) ORDER BY length(alias) DESC, position(alias IN cleaned_model)))[1] AS alias_at
      FROM unnest(cm.aliases) alias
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
             length(cm.canonical_model) DESC,
             (cm.canonical_model !~* '^custom$' AND position(regexp_replace(lower(cm.canonical_model), '[^a-z0-9]', '', 'g') IN bare_model) > 0) DESC,
             max(matched.alias_length) OVER (PARTITION BY cm.canonical_model) DESC,
             min(matched.alias_at) OVER (PARTITION BY cm.canonical_model), coalesce(position(lower(cm.generation) IN bare_model) > 0, false) DESC, CASE WHEN cm.generation_from IS NOT NULL THEN 0 WHEN cm.generation IS NULL THEN 1 ELSE 2 END,
             cm.canonical_series IS NULL, cm.id
    LIMIT 1;
  END IF;

  IF v_canonical_model IS NOT NULL THEN
    RETURN QUERY SELECT v_canonical_model, v_canonical_series, v_generation, v_confidence;
    RETURN;
  END IF;

  -- Chevrolet and GMC rows with no year_start are skipped above. No year_start means the years are unknown, not that the
  -- car is outside them, so those rows are read here, once no row with a stated start fits. Their years cannot be checked,
  -- so they answer only to an alias that carries their own name, as whole words, and from name_from when that is known.
  -- A name that is only a number or a code ("3500", "C4") says too little without one. "Pickup" is also a body, so it comes last. Two different names that match equally well give no name.
  IF p_year IS NOT NULL AND lower(p_make) IN ('chevrolet','gmc') THEN
    WITH hit AS (
      SELECT cm.canonical_model AS m, cm.canonical_series AS s, cm.id, matched.whole,
        CASE WHEN p_year BETWEEN cm.generation_from AND cm.generation_to THEN cm.generation END AS g,
        rank() OVER (ORDER BY matched.whole DESC, cm.canonical_model ~* '^pickup$', length(cm.canonical_model) DESC, matched.alias_length DESC) AS place
      FROM canonical_models cm
      CROSS JOIN LATERAL (
        SELECT max(length(alias)) AS alias_length, bool_or(alias = cleaned_model) AS whole FROM unnest(cm.aliases) alias
        WHERE alias <> '' AND position(alias IN cleaned_model) > 0
          AND position(regexp_replace(lower(cm.canonical_model), '[^a-z0-9]', '', 'g') IN regexp_replace(alias, '[^a-z0-9]', '', 'g')) > 0
          AND cleaned_model ~ ('(?<![a-z0-9])' || regexp_replace(alias, '([^a-z0-9 ])', '\\\1', 'g') || '(?![a-z0-9])')
      ) matched
      WHERE lower(cm.make) = lower(p_make) AND cm.year_start IS NULL AND matched.alias_length IS NOT NULL
        AND (cm.year_end IS NULL OR cm.year_end >= p_year) AND CASE WHEN cm.name_from IS NULL THEN cm.canonical_model !~* '^[a-z]?[0-9][0-9a-z/]*$' ELSE cm.name_from <= p_year END
    )
    SELECT min(m), (array_agg(s ORDER BY s IS NULL, id))[1], (array_agg(g ORDER BY g IS NULL, id))[1], CASE WHEN bool_or(whole) THEN 100 ELSE 75 END
    INTO v_canonical_model, v_canonical_series, v_generation, v_confidence
    FROM hit WHERE place = 1 HAVING count(DISTINCT m) = 1;
    IF v_canonical_model IS NOT NULL THEN
      RETURN QUERY SELECT v_canonical_model, v_canonical_series, v_generation, v_confidence;
      RETURN;
    END IF;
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
$function$
;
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
$function$
;
CREATE TRIGGER canonical_models_alias_guard BEFORE INSERT OR UPDATE OF aliases, canonical_model ON public.canonical_models FOR EACH ROW EXECUTE FUNCTION canonical_models_alias_guard();
CREATE TRIGGER canonical_models_name_collision_guard BEFORE INSERT OR UPDATE OF aliases, canonical_model, make ON public.canonical_models FOR EACH ROW EXECUTE FUNCTION canonical_models_name_collision_guard();
CREATE TEMP TABLE before_rows AS SELECT id, aliases FROM public.canonical_models;
-- Every distinct advert text that changes, with its name before and after (all BMW adverts read 2026-12-31).
CREATE TEMP TABLE cases(t text, y int, was text, want text);
INSERT INTO cases VALUES
  ('Boxer Cup Bike R1100s',2003,'R1200','R 1100 S'),
  ('Motorcycle R1100rt',1996,'R1200','R 1100 RT'),
  ('r 1100s',2001,'-','R 1100 S'),
  ('R 1200GS Adventure',2007,'-','R 1200 GS'),
  ('R Nine T',2015,'R1200','R nineT'),
  ('R NINE T',2021,'R1200','R nineT'),
  ('r1100 gs',1998,'-','R 1100 GS'),
  ('R1100 RS',1994,'-','R 1100 RS'),
  ('R1100 RS Battle of the Legends',1994,'-','R 1100 RS'),
  ('r1100 rt',2000,'-','R 1100 RT'),
  ('r1100gs',1996,'R1200','R 1100 GS'),
  ('R1100GS',1995,'R1200','R 1100 GS'),
  ('r1100r',1997,'R1200','R 1100 R'),
  ('R1100r',1996,'R1200','R 1100 R'),
  ('R1100R',1996,'R1200','R 1100 R'),
  ('r1100rs',1994,'R1200','R 1100 RS'),
  ('R1100RS',1994,'R1200','R 1100 RS'),
  ('R1100RS Battle of the Legends',1994,'R1200','R 1100 RS'),
  ('R1100RS Motorcycle',1994,'R1200','R 1100 RS'),
  ('R1100RSL',1994,'R1200','R 1100 RS'),
  ('R1100RSL/ABS',1994,'R1200','R 1100 RS'),
  ('r1100rt',1998,'R1200','R 1100 RT'),
  ('R1100rt',1996,'R1200','R 1100 RT'),
  ('R1100RT',1996,'R1200','R 1100 RT'),
  ('r1100rt abs',1997,'R1200','R 1100 RT'),
  ('r1100s',1994,'R1200','R 1100 S'),
  ('R1100S',1999,'R1200','R 1100 S'),
  ('R1100S Boxer Cup Prep',2002,'R1200','R 1100 S'),
  ('R1100S Boxer Cup Replica',2003,'R1200','R 1100 S'),
  ('R1100S Boxer Cup Replika',2004,'R1200','R 1100 S'),
  ('R1100S BoxerCup Replika',2003,'R1200','R 1100 S'),
  ('R1100S Motorrad Boxer Cup Replica',2004,'R1200','R 1100 S'),
  ('r1150 gs',2001,'-','R 1150 GS'),
  ('R1150 GS Adventure',2004,'-','R 1150 GS'),
  ('R1150 GS Adventure Special Edition',2006,'2002','R 1150 GS'),
  ('R1150 R',2002,'-','R 1150 R'),
  ('r1150 rt-p',2006,'-','R 1150 RT'),
  ('r1150gs',2000,'R1200','R 1150 GS'),
  ('R1150GS',2000,'R1200','R 1150 GS'),
  ('R1150GS Adventure',2002,'R1200','R 1150 GS'),
  ('R1150gsa',2003,'R1200','R 1150 GS'),
  ('R1150GSA Adventure',2002,'R1200','R 1150 GS'),
  ('r1150r',2002,'R1200','R 1150 R'),
  ('R1150R',2002,'R1200','R 1150 R'),
  ('r1150rs',2002,'R1200','R 1150 RS'),
  ('R1150RS',2002,'R1200','R 1150 RS'),
  ('R1150RT',2002,'R1200','R 1150 RT'),
  ('r1200 c',1998,'R1200','R 1200 C'),
  ('R1200 C',1999,'R1200','R 1200 C'),
  ('R1200 GS',2018,'R1200','R 1200 GS'),
  ('R1200 GS ADVENTURE',2011,'R1200','R 1200 GS'),
  ('R1200 GS Rallye',2012,'R1200','R 1200 GS'),
  ('R1200 HP2 Enduro',2006,'R1200','HP2'),
  ('R1200 RT',2008,'R1200','R 1200 RT'),
  ('R1200 S',2007,'R1200','R 1200 S'),
  ('r1200c',2000,'R1200','R 1200 C'),
  ('R1200C',1998,'R1200','R 1200 C'),
  ('R1200C MONTAUK',2004,'R1200','R 1200 C'),
  ('R1200C Project',1998,'R1200','R 1200 C'),
  ('R1200C w/Custom Sidecar',2000,'R1200','R 1200 C'),
  ('R1200CL',2003,'R1200','R 1200 CL'),
  ('R1200CLC',2004,'R1200','R 1200 CL'),
  ('R1200GS',2004,'R1200','R 1200 GS'),
  ('R1200GS Adventure',2006,'R1200','R 1200 GS'),
  ('R1200GS Adventure 90th Anniversary',2013,'R1200','R 1200 GS'),
  ('R1200GS Adventure w/DMC Sidecar',2016,'R1200','R 1200 GS'),
  ('R1200GS Adventure w/EZS Sidecar',2008,'R1200','R 1200 GS'),
  ('R1200GS HP2 Sport',2008,'R1200','HP2'),
  ('R1200GS Motorcycle',2005,'R1200','R 1200 GS'),
  ('R1200GS Rallye',2012,'R1200','R 1200 GS'),
  ('R1200GS Rallye w/CSM Sidecar',2012,'R1200','R 1200 GS'),
  ('R1200R',2007,'R1200','R 1200 R'),
  ('r1200rt',2006,'R1200','R 1200 RT'),
  ('R1200RT',2005,'R1200','R 1200 RT'),
  ('R1200S',2007,'R1200','R 1200 S'),
  ('r1200s - hp2',2008,'R1200','R 1200 S'),
  ('r1200st',2005,'R1200','R 1200 ST'),
  ('R1200ST',2005,'R1200','R 1200 ST'),
  ('R18',2021,'R1200','R 18'),
  ('R18 100 Years',2023,'R1200','R 18'),
  ('R18 First Edition',2021,'R1200','R 18'),
  ('R18 First Edition w/LBS Boxer Sidecar',2021,'R1200','R 18'),
  ('rninet 719 option',2019,'R1200','R nineT');
CREATE TEMP TABLE others AS SELECT a.x AS t, (public.normalize_vehicle_model('BMW', a.x, 2005)).canonical_model AS was
  FROM public.canonical_models cm, unnest(cm.aliases) a(x) WHERE cm.id <> '00000000-0000-4000-f000-000000000737' AND a.x <> 'r1200gs';
DO $$ DECLARE r record; BEGIN
  FOR r IN SELECT c.*, coalesce(f.canonical_model, '-') got FROM cases c LEFT JOIN LATERAL public.normalize_vehicle_model('BMW', c.t, c.y) f ON true LOOP
    IF r.got <> r.was THEN RAISE EXCEPTION 'before: % % gives %, not %', r.t, r.y, r.got, r.was; END IF; END LOOP;
END $$;
\ir ../migrations/20261231004600_bmw_r1200_aliases.sql
CREATE TEMP TABLE after_rows AS SELECT id, aliases FROM public.canonical_models;
DO $$ DECLARE r record; BEGIN
  FOR r IN SELECT c.*, coalesce(f.canonical_model, '-') got FROM cases c LEFT JOIN LATERAL public.normalize_vehicle_model('BMW', c.t, c.y) f ON true LOOP
    IF r.got <> r.want THEN RAISE EXCEPTION 'after: % % gives %, not %', r.t, r.y, r.got, r.want; END IF; END LOOP;
  FOR r IN SELECT o.*, (public.normalize_vehicle_model('BMW', o.t, 2005)).canonical_model now FROM others o LOOP
    IF r.now IS DISTINCT FROM r.was THEN RAISE EXCEPTION 'another motorcycle changed: % was %, now %', r.t, r.was, r.now; END IF; END LOOP;
  IF (SELECT aliases FROM public.canonical_models WHERE id = '00000000-0000-4000-f000-000000000737') <> '{r1200}' THEN RAISE EXCEPTION 'R1200 keeps more than its own name'; END IF;
  IF (SELECT count(*) FROM public.canonical_model_alias_retirements WHERE retired_by = 'agent:bmw-r1200-aliases') <> 20 THEN RAISE EXCEPTION 'expected 20 retirements'; END IF;
  BEGIN
    UPDATE public.canonical_models SET aliases = aliases || '{r1100rt}' WHERE id = '00000000-0000-4000-f000-000000000737';
    RAISE EXCEPTION 'a retired alias came back' USING ERRCODE = 'ZZ001';
  EXCEPTION WHEN raise_exception THEN NULL; END;
END $$;
\ir ../migrations/20261231004600_bmw_r1200_aliases.sql
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM public.canonical_models c JOIN after_rows a USING (id) WHERE a.aliases IS DISTINCT FROM c.aliases) THEN RAISE EXCEPTION 'a second run changed a row'; END IF;
  IF (SELECT count(*) FROM public.canonical_model_alias_retirements) <> 20 THEN RAISE EXCEPTION 'a second run retired again'; END IF;
END $$;
\ir revert_20261231004600_bmw_r1200_aliases.sql
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM public.canonical_models c JOIN before_rows b USING (id) WHERE b.aliases IS DISTINCT FROM c.aliases) THEN RAISE EXCEPTION 'the revert did not restore a row'; END IF;
END $$;
\ir ../migrations/20261231004600_bmw_r1200_aliases.sql
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM public.canonical_models c JOIN after_rows a USING (id) WHERE a.aliases IS DISTINCT FROM c.aliases) THEN RAISE EXCEPTION 'applying after the revert differs'; END IF;
END $$;
\echo CONTRACT PASSED

-- psql -X -v ON_ERROR_STOP=1 -d dm_refinement_bmw_r90s_r100_rows -f supabase/sql/test_bmw_r90s_r100_rows.sql
-- Proves 20261231004800_bmw_r90s_r100_rows.sql on production's own BMW rows, normalizer and guards (read 2026-12-31): each advert text
-- that names another BMW motorcycle than the R90S or R100 gets that name, two motorcycles of one number stay apart, a motorcycle
-- outside the years it was built falls back to its plain number, every other spelling keeps its name, a retired alias cannot return, a
-- second run changes nothing, the revert restores every row.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.canonical_models') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable database'; END IF;
END $$;
CREATE TABLE public.canonical_models (id uuid default gen_random_uuid(), make text, canonical_model text, canonical_series text, year_start integer, year_end integer, body_styles text[], aliases text[], generation text, notes text, created_at timestamp with time zone, platform text, generation_from integer, generation_to integer, generation_wording text, generation_wording_to integer, generation_source text, name_from integer, name_source text, yields_to text, PRIMARY KEY (id), CHECK ((name_from IS NULL) = (name_source IS NULL)));
CREATE TABLE public.canonical_generic_words (word text PRIMARY KEY, basis text);
CREATE TABLE public.canonical_model_alias_retirements (id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  model_id uuid NOT NULL REFERENCES public.canonical_models(id) ON DELETE CASCADE, alias text NOT NULL,
  word text NOT NULL CHECK (word = lower(btrim(word))), basis text NOT NULL CHECK (length(btrim(basis)) >= 12),
  retired_at timestamptz NOT NULL DEFAULT now(), retired_by text NOT NULL CHECK (retired_by ~ '^(agent|job):'),
  restored_at timestamptz, restored_by text CHECK (restored_by ~ '^(agent|job):'), restore_basis text,
  CHECK ((restored_at IS NULL) = (restored_by IS NULL) AND (restored_at IS NULL) = (restore_basis IS NULL)));
CREATE UNIQUE INDEX ON public.canonical_model_alias_retirements (model_id, lower(btrim(alias))) WHERE restored_at IS NULL;
INSERT INTO public.canonical_models (id, make, canonical_model, canonical_series, year_start, year_end, name_from, name_source, aliases) VALUES
('51092f35-b31f-4cb9-9456-ad30cc2fa4c0','BMW','2002','02 Series',NULL,NULL,NULL,NULL,'{1600,1600ti,1602,1800,1802,2000tii,2002,"2002 4-speed","2002 5-speed","2002 automatic",2002ti,"2002 tii",2002tii,"2002 turbo","315 1",ti,tii,1502,2000c,2000cs,"3200 cs",klasse,"02 series",1600-2}'),
  ('7c3f8c6f-392e-4031-8b75-31330f11e2e6','BMW','2002','02 Series',NULL,NULL,NULL,NULL,'{1600,1600ti,1602,1800,2000tii,2002,2002ti,"2002 tii",2002tii,"2002 turbo","315 1",1502,2000c,2000cs,"3200 cs",klasse,"02 series",1600-2}'),
  ('93da74b5-56fd-4a81-b495-e436346340db','BMW','C 400 GT',NULL,NULL,NULL,NULL,NULL,'{"c 400 gt"}'),
  ('bf5bfb0f-0413-4c87-a72d-804fa4693f5b','BMW','C 400 X',NULL,NULL,NULL,NULL,NULL,'{"c 400 x"}'),
  ('d3ff8c60-bbe7-49dd-a206-ce64eceef6a8','BMW','C 600',NULL,NULL,NULL,NULL,NULL,'{"c 600"}'),
  ('32723fa3-26d3-4ac7-90a5-ebced03bc722','BMW','C 650',NULL,NULL,NULL,NULL,NULL,'{"c 650"}'),
  ('cc8a6be3-d7fe-4035-af91-babbe8190c35','BMW','C 650 GT',NULL,NULL,NULL,NULL,NULL,'{"c 650 gt"}'),
  ('a18890b6-de7e-4135-a2a7-548bfcce66d3','BMW','F 650',NULL,NULL,NULL,NULL,NULL,'{"f 650"}'),
  ('d5643f17-e06a-472a-9726-cc1c4ee1202e','BMW','F 650 CS',NULL,NULL,NULL,NULL,NULL,'{"f 650 cs"}'),
  ('c9ab2d5e-15a7-4dfc-b4ed-abceba50d86e','BMW','F 650 GS',NULL,NULL,NULL,NULL,NULL,'{"f 650 gs"}'),
  ('f1fec6e8-3d49-4064-a713-6b4b1807e264','BMW','F 650 S',NULL,NULL,NULL,NULL,NULL,'{"f 650 s"}'),
  ('2c8605df-d436-48cc-a1fa-98354a23c416','BMW','F 700 GS',NULL,NULL,NULL,NULL,NULL,'{"f 700 gs"}'),
  ('a8fa6140-882f-40f6-ae5b-be7911ece4c2','BMW','F 750 GS',NULL,NULL,NULL,NULL,NULL,'{"f 750 gs"}'),
  ('d18b3470-95ee-48a2-8453-037699059c6f','BMW','F 800 GS',NULL,NULL,NULL,NULL,NULL,'{"f 800 gs"}'),
  ('1131a7ac-bf47-4621-881c-8b7ebaec70eb','BMW','F 800 GT',NULL,NULL,NULL,NULL,NULL,'{"f 800 gt"}'),
  ('a40aa211-21e6-4002-90d6-f013bc24877b','BMW','F 800 R',NULL,NULL,NULL,NULL,NULL,'{"f 800 r"}'),
  ('8da6e360-fc70-445a-91d4-54c8e98d5f19','BMW','F 800 S',NULL,NULL,NULL,NULL,NULL,'{"f 800 s"}'),
  ('7b325416-7ab8-4792-a765-6b04ea2689f1','BMW','F 800 ST',NULL,NULL,NULL,NULL,NULL,'{"f 800 st"}'),
  ('dbae7d9c-dee0-4c29-9af1-f0c073c08dcf','BMW','F 850 GS',NULL,NULL,NULL,NULL,NULL,'{"f 850 gs"}'),
  ('c8f5418f-4825-4a7a-8813-5f7dc44249d3','BMW','F 900',NULL,NULL,NULL,NULL,NULL,'{"f 900"}'),
  ('d3ff5afb-bc5e-450c-9565-684b012d2589','BMW','F 900 GS',NULL,NULL,NULL,NULL,NULL,'{"f 900 gs"}'),
  ('d2b39b1b-46d0-4382-92d3-1900daf6b40d','BMW','F 900 GS Adventure',NULL,NULL,NULL,NULL,NULL,'{"f 900 gs adventure"}'),
  ('6cf4ff03-0258-4ee2-a114-489d218a5265','BMW','F 900 GS-P',NULL,NULL,NULL,NULL,NULL,'{"f 900 gs-p"}'),
  ('d2da3038-63f7-493a-8e8e-7776cedb499e','BMW','F 900 R',NULL,NULL,NULL,NULL,NULL,'{"f 900 r"}'),
  ('9e42004d-e768-4df7-9168-c5e06cd0ef6b','BMW','F 900 XR',NULL,NULL,NULL,NULL,NULL,'{"f 900 xr"}'),
  ('00000000-0000-4000-f000-000000000739','BMW','F650GS',NULL,NULL,NULL,NULL,NULL,'{f650gs,"f650 gs",f650,f650cs,f700gs,f750gs,f800gs,f800gt,f800r,f800s,f800st,f850gs,f900r,f900xr,g650,g650gs,g450x,g310gs,g310r,s1000rr,s1000xr,"s1000 xr",s1000r,m1000r}'),
  ('e4763695-06db-4b07-a5d7-c848c5240254','BMW','G 310 GS',NULL,NULL,NULL,NULL,NULL,'{"g 310 gs"}'),
  ('1f7d3eb3-a516-4b57-aec9-b1e3c45845cd','BMW','G 310 R',NULL,NULL,NULL,NULL,NULL,'{"g 310 r"}'),
  ('7c3f971a-585c-4bb2-a598-cd400ac570f9','BMW','G 450 X',NULL,NULL,NULL,NULL,NULL,'{"g 450 x"}'),
  ('1e9befd0-6a60-46c1-bb79-1c0d623190e0','BMW','G 650',NULL,NULL,NULL,NULL,NULL,'{"g 650"}'),
  ('0797cc0f-b7ae-4d5b-b926-fd458bc78f85','BMW','G 650 GS',NULL,NULL,NULL,NULL,NULL,'{"g 650 gs"}'),
  ('95333a6e-3109-4776-9ada-0754bd60a890','BMW','HP2',NULL,NULL,NULL,NULL,NULL,'{hp2,"hp2 enduro","hp2 sport"}'),
  ('540432a1-c19f-44d9-b9a4-154feb24a5aa','BMW','HP4',NULL,NULL,NULL,NULL,NULL,'{hp4}'),
  ('2e24c538-10d0-4703-bc7a-7be6bc14bda0','BMW','K 100 LT',NULL,NULL,NULL,NULL,NULL,'{"k 100 lt"}'),
  ('38d11321-7b57-463e-8522-b5e1f4dc2c35','BMW','K 100 RS',NULL,NULL,NULL,NULL,NULL,'{"k 100 rs"}'),
  ('2b29b464-8a43-4464-83d3-66e5ba8ea1c1','BMW','K 100 RT',NULL,NULL,NULL,NULL,NULL,'{"k 100 rt"}'),
  ('001389d3-25ea-46da-a1bc-afa8ec702af0','BMW','K 1100 LT',NULL,NULL,NULL,NULL,NULL,'{"k 1100 lt"}'),
  ('34fd1c89-0b6a-434d-a3b3-275789a12a7e','BMW','K 1100 RS',NULL,NULL,NULL,NULL,NULL,'{"k 1100 rs"}'),
  ('11ad04b0-f012-4bc3-89d7-0aa543ca9070','BMW','K 1200 GT',NULL,NULL,NULL,NULL,NULL,'{"k 1200 gt"}'),
  ('21b36622-98c8-4afd-86fb-193becdb611a','BMW','K 1200 LT',NULL,NULL,NULL,NULL,NULL,'{"k 1200 lt"}'),
  ('56af3f90-2871-4d0f-8eec-3cb15c92512c','BMW','K 1200 R',NULL,NULL,NULL,NULL,NULL,'{"k 1200 r"}'),
  ('36c12750-438b-4fac-a821-c6c8d32c8676','BMW','K 1200 RS',NULL,NULL,NULL,NULL,NULL,'{"k 1200 rs"}'),
  ('7b4354c7-8171-4a9e-b991-dab6882d402a','BMW','K 1200 S',NULL,NULL,NULL,NULL,NULL,'{"k 1200 s"}'),
  ('f0d7e5f3-bafb-4c09-8ff4-a7ebefc45e3e','BMW','K 1300 GT',NULL,NULL,NULL,NULL,NULL,'{"k 1300 gt"}'),
  ('e64d9e6a-3cb5-4097-b866-0243df6b558b','BMW','K 1300 R',NULL,NULL,NULL,NULL,NULL,'{"k 1300 r"}'),
  ('be1c15de-0846-4951-aa04-e707e211bd34','BMW','K 1300 S',NULL,NULL,NULL,NULL,NULL,'{"k 1300 s"}'),
  ('818d92b2-b8c1-4e0d-9658-8556598cfb33','BMW','K 1600 B',NULL,NULL,NULL,NULL,NULL,'{"k 1600 b"}'),
  ('50cbb4ac-b4be-4452-8e9d-81042e13a1cb','BMW','K 1600 GT',NULL,NULL,NULL,NULL,NULL,'{"k 1600 gt"}'),
  ('65e77e7d-3524-4bff-ad76-a884a20d31c5','BMW','K 1600 GTL',NULL,NULL,NULL,NULL,NULL,'{"k 1600 gtl"}'),
  ('fcf57c8f-ef9b-4bf8-ae0c-dd3c54aa7a1f','BMW','K1',NULL,NULL,NULL,NULL,NULL,'{k1}'),
  ('27676a40-13a7-46bf-be88-cc1d2712c2d1','BMW','K100',NULL,NULL,NULL,NULL,NULL,'{k100}'),
  ('00000000-0000-4000-f000-000000000738','BMW','K1200',NULL,NULL,NULL,NULL,NULL,'{k1200s,k1200rs,k1200gt,k1200lt,k1200r,k1300s,k1300r,k1300gt,k1600,k1600gt,k1600gtl,k100rs,k100rt,k100lt,k1100lt,k1100rs,k1100,k75c}'),
  ('a9fc366a-78c7-4089-81fe-fc87ce3c3223','BMW','K75',NULL,NULL,NULL,NULL,NULL,'{k75}'),
  ('cd6b75c4-1ebe-47ce-be9b-869a1a9622d1','BMW','K75RT',NULL,NULL,NULL,NULL,NULL,'{k75rt}'),
  ('ddbda5dd-ff8a-490e-aaea-8bef21e127fa','BMW','K75S',NULL,NULL,NULL,NULL,NULL,'{k75s}'),
  ('58aa4301-290a-455b-b219-2d6661abfd02','BMW','M 1000',NULL,NULL,NULL,NULL,NULL,'{"m 1000"}'),
  ('74bbe5cd-0f65-4710-a118-923870f816ae','BMW','M 1000 R',NULL,NULL,NULL,NULL,NULL,'{"m 1000 r"}'),
  ('4aa4d590-04ba-415a-a960-a9ef3e2c549d','BMW','M 1000 RR',NULL,NULL,NULL,NULL,NULL,'{"m 1000 rr"}'),
  ('2f7e982c-804f-45c5-9b94-de6341ac63aa','BMW','M 1000 XR',NULL,NULL,NULL,NULL,NULL,'{"m 1000 xr"}'),
  ('00a5f233-6d4e-4034-9566-6d66d829b2fd','BMW','M1',NULL,NULL,NULL,NULL,NULL,'{m1}'),
  ('a3811029-2faa-4648-b532-b22aed0dc2ff','BMW','M2',NULL,NULL,NULL,NULL,NULL,'{m2}'),
  ('4be3e608-eb49-4e4d-b88f-638753ef0cf2','BMW','M235',NULL,NULL,NULL,NULL,NULL,'{m235}'),
  ('5f223e9b-b4b5-4198-bd42-a6b52f8415c0','BMW','M235i',NULL,NULL,NULL,NULL,NULL,'{m235i}'),
  ('dd43b045-4d5a-4949-96f0-c93907bd75c5','BMW','M240i',NULL,NULL,NULL,NULL,NULL,'{m240i}'),
  ('a1c8c750-9613-4b8d-97d0-cbef8870597c','BMW','M3','M3',1986,NULL,NULL,NULL,'{m3,"m3 coupe","m3 coupe 5-speed","m3 coupe 6-speed","m3 convertible","m3 convertible 6-speed","m3 sedan","m3 sedan 5-speed","m3 sedan 6-speed","m3 coupe competition package","m3 competition","m3 coupe smg","m3 gts"}'),
  ('fbcfe7db-c4b4-4260-b84b-a5b47b09a380','BMW','M340i',NULL,NULL,NULL,NULL,NULL,'{m340i}'),
  ('cc4a6882-d5cb-49a1-b97d-e3ebe80f7f75','BMW','M3Ci',NULL,NULL,NULL,NULL,NULL,'{m3ci}'),
  ('d80059ce-7fdc-4bd9-ad9c-6d25f6e72815','BMW','M4',NULL,NULL,NULL,NULL,NULL,'{m4}'),
  ('7d4edf5e-09d2-4f7d-b1f6-adea0397dee9','BMW','M440i',NULL,NULL,NULL,NULL,NULL,'{m440i}'),
  ('04661ed1-acc9-486c-8f0e-d04a723aefe3','BMW','M5','M5',1984,NULL,NULL,NULL,'{m5,"m5 sedan","m5 competition","m5 6-speed"}'),
  ('9aefd376-ae97-4844-85dc-af103477a603','BMW','M550i',NULL,NULL,NULL,NULL,NULL,'{m550i}'),
  ('e939611a-472a-4a49-80c9-19b2f16e6cd8','BMW','M6','M6',1983,NULL,NULL,NULL,'{m6,"m635 csi",m635csi,"m6 competition","m6 convertible","m6 coupe","m6 gran coupe"}'),
  ('c6919da6-e974-4522-b6e7-08db3cd0ed91','BMW','M760i',NULL,NULL,NULL,NULL,NULL,'{m760i}'),
  ('946ef6c2-b114-4f4b-b5ec-943815f0d1a3','BMW','M760Li',NULL,NULL,NULL,NULL,NULL,'{m760li}'),
  ('032cd4a9-1582-4316-8efa-3a38fd4c8572','BMW','M8',NULL,NULL,NULL,NULL,NULL,'{m8}'),
  ('f89d6f46-523d-4f28-8d86-1d63591e2620','BMW','M850i',NULL,NULL,NULL,NULL,NULL,'{m850i}'),
  ('2180fdf6-a02a-42f3-8960-01f7447ed272','BMW','R 100',NULL,NULL,NULL,NULL,NULL,'{"r 100"}'),
  ('16838dca-f945-4314-a930-096f166f75cd','BMW','R 100 CS',NULL,NULL,NULL,NULL,NULL,'{"r 100 cs"}'),
  ('44525ab2-ac91-4a13-b385-6c2ccae2b6e3','BMW','R 100 GS',NULL,NULL,NULL,NULL,NULL,'{"r 100 gs"}'),
  ('457a2605-67cb-4ab8-9db5-f44f9c202392','BMW','R 100 GSPD',NULL,NULL,NULL,NULL,NULL,'{"r 100 gspd"}'),
  ('a1a8d378-aff8-4a1c-8c29-f680b82fe245','BMW','R 100 R',NULL,NULL,NULL,NULL,NULL,'{"r 100 r"}'),
  ('f859db09-c5eb-4482-a695-9048e2aa0f74','BMW','R 100 RS',NULL,NULL,NULL,NULL,NULL,'{"r 100 rs"}'),
  ('764fed5a-b7a3-4293-a28d-e19590b3fdfe','BMW','R 100 RT',NULL,NULL,NULL,NULL,NULL,'{"r 100 rt"}'),
  ('ed0013bb-23b2-40e2-b3c9-a946381ccacc','BMW','R 1100 GS',NULL,NULL,NULL,NULL,NULL,'{"r 1100 gs","r 1100gs","r1100 gs",r1100gs}'),
  ('885db760-d1a2-4bf4-9d8f-7dc291620e50','BMW','R 1100 R',NULL,NULL,NULL,NULL,NULL,'{"r 1100 r","r 1100r","r1100 r",r1100r}'),
  ('161651ad-c08a-4e49-a29d-39772b5cf3b0','BMW','R 1100 RS',NULL,NULL,NULL,NULL,NULL,'{"r 1100 rs","r 1100rs","r1100 rs",r1100rs}'),
  ('d3d90038-a242-4834-bab2-36676ec99d6b','BMW','R 1100 RT',NULL,NULL,NULL,NULL,NULL,'{"r 1100 rt","r 1100rt","r1100 rt",r1100rt}'),
  ('1b4c35ef-45f1-44c4-9fde-7119cc00c2e3','BMW','R 1100 S',NULL,NULL,NULL,NULL,NULL,'{"r 1100 s","r 1100s","r1100 s",r1100s}'),
  ('c3183be3-8e47-4978-b752-9438da7bd119','BMW','R 1150 GS',NULL,NULL,NULL,NULL,NULL,'{"r 1150 gs","r 1150gs","r1150 gs",r1150gs,r1150gsa}'),
  ('aa294322-b434-4ce1-bad4-90fb7b746dc7','BMW','R 1150 R',NULL,NULL,NULL,NULL,NULL,'{"r 1150 r","r 1150r","r1150 r",r1150r}'),
  ('3654141f-27b6-42e2-9a0a-0446f5a004c8','BMW','R 1150 RS',NULL,NULL,NULL,NULL,NULL,'{"r 1150 rs","r 1150rs","r1150 rs",r1150rs}'),
  ('1989da13-0a32-4b4e-aa32-14a6b2c8edfb','BMW','R 1150 RT',NULL,NULL,NULL,NULL,NULL,'{"r 1150 rt","r 1150rt","r1150 rt",r1150rt}'),
  ('3e1b7ceb-71d0-475a-9d9e-622b577ff179','BMW','R 12',NULL,NULL,NULL,NULL,NULL,'{"r 12"}'),
  ('861d7bbe-3af7-4a31-9ce0-5047de85de66','BMW','R 12 G/S',NULL,NULL,NULL,NULL,NULL,'{"r 12 g/s"}'),
  ('09c5e960-f5bf-4b02-b310-7149e7abacb3','BMW','R 12 nineT',NULL,NULL,NULL,NULL,NULL,'{"r 12 ninet"}'),
  ('50c22aa5-5f46-4446-be60-7821c4f83eab','BMW','R 1200 C',NULL,NULL,NULL,NULL,NULL,'{"r 1200 c","r 1200c","r1200 c",r1200c}'),
  ('85cbc9a8-5cec-42f3-b458-f200ec7523a7','BMW','R 1200 CL',NULL,NULL,NULL,NULL,NULL,'{"r 1200 cl","r 1200cl","r1200 cl",r1200cl}'),
  ('35dc9e12-a3d7-456f-adcf-c25831069c24','BMW','R 1200 GS',NULL,NULL,NULL,NULL,NULL,'{"r 1200 gs","r 1200gs","r1200 gs",r1200gs,r1200gsa}'),
  ('67c06bee-3222-4f55-b290-4c49ffe301a6','BMW','R 1200 R',NULL,NULL,NULL,NULL,NULL,'{"r 1200 r","r 1200r","r1200 r",r1200r}'),
  ('72b1346e-f8b1-451a-8978-f1fadee34881','BMW','R 1200 RS',NULL,NULL,NULL,NULL,NULL,'{"r 1200 rs","r 1200rs","r1200 rs",r1200rs}'),
  ('47f77964-cf52-4cdf-ba55-32ae466f78e6','BMW','R 1200 RT',NULL,NULL,NULL,NULL,NULL,'{"r 1200 rt","r 1200rt","r1200 rt",r1200rt}'),
  ('3fe4d4c1-3252-4340-ac82-61a176d17830','BMW','R 1200 S',NULL,NULL,NULL,NULL,NULL,'{"r 1200 s","r 1200s","r1200 s",r1200s}'),
  ('5629a60a-2330-4a72-8bc2-ae5f4c12b369','BMW','R 1200 ST',NULL,NULL,NULL,NULL,NULL,'{"r 1200 st","r 1200st","r1200 st",r1200st}'),
  ('f3954cf6-a659-4fe5-8e53-7fd26c76b17e','BMW','R 1250 GS',NULL,NULL,NULL,NULL,NULL,'{"r 1250 gs"}'),
  ('888c94df-73ac-4f62-8365-e36f7e9eae3f','BMW','R 1250 GS Adventure',NULL,NULL,NULL,NULL,NULL,'{"r 1250 gs adventure"}'),
  ('3efa8327-4cbc-44ce-b1e0-b50e1433258f','BMW','R 1250 R',NULL,NULL,NULL,NULL,NULL,'{"r 1250 r"}'),
  ('f9453e08-8abb-4e23-b0ac-e217ff29f855','BMW','R 1250 RS',NULL,NULL,NULL,NULL,NULL,'{"r 1250 rs"}'),
  ('059691bd-75f2-4751-9964-3395394e555b','BMW','R 1250 RT',NULL,NULL,NULL,NULL,NULL,'{"r 1250 rt"}'),
  ('e62e6e89-4e33-4228-bcf9-d2a08b902303','BMW','R 1300 GS',NULL,NULL,NULL,NULL,NULL,'{"r 1300 gs"}'),
  ('fd2fef96-5a34-4025-b76f-171d0688f537','BMW','R 1300 GS Adventure',NULL,NULL,NULL,NULL,NULL,'{"r 1300 gs adventure"}'),
  ('245bdda9-8943-43a8-a1dd-a2a0503f38bd','BMW','R 1300 R',NULL,NULL,NULL,NULL,NULL,'{"r 1300 r"}'),
  ('ed6cc9ba-13a5-43bf-a572-4c6ad09db932','BMW','R 1300 RS',NULL,NULL,NULL,NULL,NULL,'{"r 1300 rs"}'),
  ('af149978-28d7-4813-b37a-9721c90cbe5e','BMW','R 1300 RT',NULL,NULL,NULL,NULL,NULL,'{"r 1300 rt"}'),
  ('99351d14-1c2f-43f8-ba2c-f03d719eb2e1','BMW','R 18',NULL,NULL,NULL,NULL,NULL,'{"r 18",r18}'),
  ('e8ac2afe-5d26-4f21-978a-4df74173419b','BMW','R 18 B',NULL,NULL,NULL,NULL,NULL,'{"r 18 b","r18 b"}'),
  ('0ffc9155-642d-42df-8425-7893251860c1','BMW','R 18 Classic',NULL,NULL,NULL,NULL,NULL,'{"r 18 classic","r18 classic"}'),
  ('dad9faa8-615c-41bd-8f02-59fb20a7aa82','BMW','R 18 Roctane',NULL,NULL,NULL,NULL,NULL,'{"r 18 roctane","r18 roctane"}'),
  ('cb44d4e6-26d3-449e-8818-62564f254c21','BMW','R 18 Transcontinental',NULL,NULL,NULL,NULL,NULL,'{"r 18 transcontinental","r18 transcontinental"}'),
  ('9d9db70f-a760-4391-b1f7-e6cb3cf731de','BMW','R 65',NULL,NULL,NULL,NULL,NULL,'{"r 65"}'),
  ('4ac1c3d1-9558-4b60-8fa6-a872093d67bf','BMW','R 65 LS',NULL,NULL,NULL,NULL,NULL,'{"r 65 ls"}'),
  ('5bb07c39-b3ac-4299-9c21-2b1059ea1123','BMW','R 80',NULL,NULL,NULL,NULL,NULL,'{"r 80"}'),
  ('c8179a67-4a19-4579-9aa9-ed6224c056fa','BMW','R 80 GS',NULL,NULL,NULL,NULL,NULL,'{"r 80 gs"}'),
  ('38e047de-e888-4df7-8410-37a0dc1e37eb','BMW','R 80 RT',NULL,NULL,NULL,NULL,NULL,'{"r 80 rt"}'),
  ('6d916caf-2f63-4952-8d17-7cdf48d44f6f','BMW','R 80 ST',NULL,NULL,NULL,NULL,NULL,'{"r 80 st"}'),
  ('e4740ca0-c7ea-4a05-90d2-118bf8cade99','BMW','R 850 R',NULL,NULL,NULL,NULL,NULL,'{"r 850 r"}'),
  ('e0a1a2eb-b4d3-4148-bad0-5ca50b7f186e','BMW','R 900 RT',NULL,NULL,NULL,NULL,NULL,'{"r 900 rt"}'),
  ('4b0980b9-ee1d-4131-9ae9-6e2a9847e522','BMW','R nineT',NULL,NULL,NULL,NULL,NULL,'{"r ninet","r nine t",rninet}'),
  ('00000000-0000-4000-f000-000000000736','BMW','R100',NULL,NULL,NULL,NULL,NULL,'{r100s,r100rt,r100cs,r100r,r100t,r100rs,r100gs,r100,r80rt,r80st,r80gs,r65,r65ls,r60us,"r 60 2",r68,r67,r50s,"r51 3",r51,r25,r11}'),
  ('00000000-0000-4000-f000-000000000737','BMW','R1200',NULL,NULL,NULL,NULL,NULL,'{r1200}'),
  ('00000000-0000-4000-f000-000000000032','BMW','R69S',NULL,1960,NULL,NULL,NULL,'{r69s,r69,r69us}'),
  ('00000000-0000-4000-f000-000000000178','BMW','R90S',NULL,NULL,NULL,NULL,NULL,'{r100gs,r100rs,r12,r1200gs,r1250gs,r17,r26,r27,r32,r37,r42,r50,r50/2,r60,r60/2,r60/5,r62,r63,r69,r75,r75/5,r75/6,r80,r80g/s,r90/6,r90s,"rs 54"}'),
  ('30c120a9-c630-4107-8f1e-e360311f2d08','BMW','S 1000 R',NULL,NULL,NULL,NULL,NULL,'{"s 1000 r"}'),
  ('a1814362-5de3-4933-adfd-d9415ba6c52c','BMW','S 1000 RR',NULL,NULL,NULL,NULL,NULL,'{"s 1000 rr"}'),
  ('5fbd3eaa-8342-4d97-9400-b28fcfa05cb9','BMW','S 1000 XR',NULL,NULL,NULL,NULL,NULL,'{"s 1000 xr"}');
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
      AND (cm.yields_to IS NULL OR cleaned_model !~ cm.yields_to)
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
      AND (cm.yields_to IS NULL OR cleaned_model !~ cm.yields_to)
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
      -- An alias is a word: "ti" is not in Competition, nor "cr" in CRF. One that holds the model's own name of 3 or more characters may run on (Continental GTC).
      WHERE alias <> '' AND position(alias IN cleaned_model) > 0
        AND ((length(cm.canonical_model) > 2 AND position(lower(cm.canonical_model) IN alias) > 0) OR cleaned_model ~ (CASE WHEN left(alias,1) ~ '[a-z]' THEN '(?<![a-z])' ELSE '' END
             || regexp_replace(alias, '([^a-z0-9 ])', '\\\1', 'g') || CASE WHEN right(alias,1) ~ '[a-z]' THEN '(?![a-z])' ELSE '' END))
        AND (NOT v_repaired_rules OR ((left(alias,1) !~ '[0-9]' OR
                substr(cleaned_model,position(alias IN cleaned_model)-1,1) !~ '[0-9]')
           AND (right(alias,1) !~ '[0-9]' OR
                substr(cleaned_model,position(alias IN cleaned_model)+length(alias),1) !~ '[0-9]')))
    ) matched
    WHERE lower(cm.make) = lower(p_make)
      AND matched.alias_length IS NOT NULL
      AND (p_year IS NULL OR ((cm.year_start <= p_year OR (v_repaired_rules AND cm.year_start IS NULL)) AND (cm.year_end IS NULL OR cm.year_end >= p_year)))
      AND (cm.yields_to IS NULL OR cleaned_model !~ cm.yields_to)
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
      -- An alias is a word: "ti" is not in Competition, nor "cr" in CRF. One that holds the model's own name of 3 or more characters may run on (Continental GTC).
      WHERE alias <> '' AND position(alias IN cleaned_model) > 0
        AND ((length(cm.canonical_model) > 2 AND position(lower(cm.canonical_model) IN alias) > 0) OR cleaned_model ~ (CASE WHEN left(alias,1) ~ '[a-z]' THEN '(?<![a-z])' ELSE '' END
             || regexp_replace(alias, '([^a-z0-9 ])', '\\\1', 'g') || CASE WHEN right(alias,1) ~ '[a-z]' THEN '(?![a-z])' ELSE '' END))
        AND (NOT v_repaired_rules OR ((left(alias,1) !~ '[0-9]' OR
                substr(cleaned_model,position(alias IN cleaned_model)-1,1) !~ '[0-9]')
           AND (right(alias,1) !~ '[0-9]' OR
                substr(cleaned_model,position(alias IN cleaned_model)+length(alias),1) !~ '[0-9]')))
    ) matched
    WHERE (cm.make ILIKE p_make OR p_make IS NULL)
      AND matched.alias_length IS NOT NULL
      AND (p_year IS NULL OR ((cm.year_start <= p_year OR (v_repaired_rules AND cm.year_start IS NULL)) AND (cm.year_end IS NULL OR cm.year_end >= p_year)))
      AND (cm.yields_to IS NULL OR cleaned_model !~ cm.yields_to)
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
CREATE TEMP TABLE before_rows AS SELECT * FROM public.canonical_models;
-- Every distinct advert text that changes, with its name before and after (all BMW adverts read 2026-12-31).
CREATE TEMP TABLE cases(t text, y int, was text, want text);
INSERT INTO cases VALUES
('R100CS',1981,'R100','R 100 CS'),
  ('R100CS Last Edition',1984,'R100','R 100 CS'),
  ('R100GS',1988,'R100','R 100 GS'),
  ('R100GS Bumblebee',1992,'R100','R 100 GS'),
  ('R100GS Motorcycle',1989,'R100','R 100 GS'),
  ('r100gs paris',1991,'R100','R 100 GS'),
  ('1995 R100gs Pd Classic',1995,'R100','R 100 GSPD'),
  ('R100 GS Paris Dakar',1993,'R100','R 100 GSPD'),
  ('R100 GS Pd',1992,'R100','R 100 GSPD'),
  ('R100 GS PD Classic',1995,'R100','R 100 GSPD'),
  ('R100GS Paris Dakar',1993,'R100','R 100 GSPD'),
  ('R100GS Paris Dakar Classic',1995,'R100','R 100 GSPD'),
  ('R100GS Paris-Dakar',1990,'R100','R 100 GSPD'),
  ('R100GS PD',1991,'R100','R 100 GSPD'),
  ('R100GS PD Classic',1995,'R100','R 100 GSPD'),
  ('r100gspd',1992,'R100','R 100 GSPD'),
  ('Custom R100r',1993,'R100','R 100 R'),
  ('R100r',1992,'R100','R 100 R'),
  ('R100R',1981,'R100','R 100 R'),
  ('R100R Cafe Racer by Diamond Atelier',1994,'R100','R 100 R'),
  ('R100r Mystic',1994,'R100','R 100 R'),
  ('R100R Mystic',1994,'R100','R 100 R'),
  ('Last Edition R100RS',1984,'R100','R 100 RS'),
  ('R 100RS',1978,'R 100','R 100 RS'),
  ('R100 RS',1979,'R100','R 100 RS'),
  ('r100rs',1979,'R100','R 100 RS'),
  ('R100rs',1977,'R100','R 100 RS'),
  ('R100RS',1977,'R100','R 100 RS'),
  ('R100RS Last Edition',1984,'R100','R 100 RS'),
  ('R100RS M Motorsport',1978,'R100','R 100 RS'),
  ('R100RS Monolever',1988,'R100','R 100 RS'),
  ('R100RS Motorcycle',1992,'R100','R 100 RS'),
  ('R100rs Motorsport',1978,'R100','R 100 RS'),
  ('R100RS Motorsport',1978,'R100','R 100 RS'),
  ('R100RS Motorsport Edition',1978,'R100','R 100 RS'),
  ('R100RS Motorsport Motorcycle',1978,'R100','R 100 RS'),
  ('R100RS Motosport',1978,'R100','R 100 RS'),
  ('1995 R100 RT Classic',1995,'R100','R 100 RT'),
  ('R100 RT',1979,'R100','R 100 RT'),
  ('r100rt',1994,'R100','R 100 RT'),
  ('R100RT',1979,'R100','R 100 RT'),
  ('R100RT by CJ Motorrad',1984,'R100','R 100 RT'),
  ('R100RT Cafe Racer',1982,'R100','R 100 RT'),
  ('R100RT Classic',1995,'R100','R 100 RT'),
  ('R100RT w/Watsonian Monaco Sidecar',1991,'R100','R 100 RT'),
  ('R1250GS',2019,'R90S','R 1250 GS'),
  ('R1250GS Adventure',2019,'R90S','R 1250 GS Adventure'),
  ('R1250GS Adventure 40 Years',2021,'R90S','R 1250 GS Adventure'),
  ('R1250GS Adventure HP',2019,'R90S','R 1250 GS Adventure'),
  ('R1250GS Adventure Trophy',2023,'R90S','R 1250 GS Adventure'),
  ('R1250gsa Hp',2019,'-','R 1250 GS Adventure'),
  ('R65',1979,'R100','R 65'),
  ('R65 Dutch Police Motorcycle',1986,'R100','R 65'),
  ('Reed Titan R65 Cafe',1980,'R100','R 65'),
  ('r65ls',1982,'R100','R 65 LS'),
  ('R65LS',1982,'R100','R 65 LS'),
  ('R65LS Motorcycle',1983,'R100','R 65 LS'),
  ('r80',1983,'R90S','R 80'),
  ('R80',1978,'R90S','R 80'),
  ('R80 Paris Dakar',1981,'R90S','R 80'),
  ('r80/100',1983,'R90S','R 80'),
  ('R80/7',1984,'R90S','R 80'),
  ('R80T',1987,'R90S','R 80'),
  ('R80 RT Touring',1983,'R90S','R 80 RT'),
  ('R80RT',1983,'R100','R 80 RT'),
  ('R80RT EML Touring w/Sidecar',1983,'R100','R 80 RT'),
  ('R80RT Scrambler',1986,'R100','R 80 RT'),
  ('R80 ST',1984,'R90S','R 80 ST'),
  ('r80st',1983,'R100','R 80 ST'),
  ('R80ST',1983,'R100','R 80 ST'),
  ('R80ST Motorcycle',1984,'R100','R 80 ST'),
  ('R80ST Scrambler',1983,'R100','R 80 ST'),
  ('R 100 7',1977,'R 100','R100/7'),
  ('R100 7',1977,'R100','R100/7'),
  ('R100 7 Hotrod',1978,'R100','R100/7'),
  ('R100 7 Modified TO 100S Specs',1978,'R100','R100/7'),
  ('R100 7 MOTORCYCLE',1977,'R100','R100/7'),
  ('r100/7',1977,'R100','R100/7'),
  ('R100/7',1976,'R100','R100/7'),
  ('R100/7 by Magnum Opus Customs',1977,'R100','R100/7'),
  ('R100/7 w/Squire Sidecar',1977,'R100','R100/7'),
  ('R100S',1977,'R100','R100S'),
  ('R100S Last Edition',1984,'R100','R100S'),
  ('R100S Motorsport Edition',1978,'R100','R100S'),
  ('R100T',1980,'R100','R100T'),
  ('R11',1931,'R100','R11'),
  ('R12',1938,'R90S','R12'),
  ('R12 Motorcycle',1941,'R90S','R12'),
  ('R 17',1937,'-','R17'),
  ('R17',1935,'R90S','R17'),
  ('r25',1956,'R100','R25'),
  ('R25',1953,'R100','R25'),
  ('R25/3',1952,'R100','R25'),
  ('R25/2',1952,'R100','R25/2'),
  ('R25 3 Motorcycle',1954,'R100','R25/3'),
  ('R25/3',1954,'R100','R25/3'),
  ('R25/3 with Steib LS 200',1953,'R100','R25/3'),
  ('R26',1956,'R90S','R26'),
  ('R26 German Police Motorcycle',1959,'R90S','R26'),
  ('R26 Sport',1958,'R90S','R26'),
  ('R26 with Sidecar',1959,'R90S','R26'),
  ('r27',1962,'R90S','R27'),
  ('R27',1960,'R90S','R27'),
  ('R27 Motorcycle',1961,'R90S','R27'),
  ('R27 Motorcycle With Steib Sidecar',1966,'R90S','R27'),
  ('R32',1924,'R90S','R32'),
  ('R37',1925,'R90S','R37'),
  ('494cc r42',1928,'R90S','R42'),
  ('r42',1927,'R90S','R42'),
  ('R42',1926,'R90S','R42'),
  ('R 50',1959,'-','R50'),
  ('R 50 Motorcycle',1959,'-','R50'),
  ('R50',1955,'R90S','R50'),
  ('R50 Project',1956,'R90S','R50'),
  ('R50 Road Racer',1965,'R90S','R50'),
  ('R50 w/Steib Sidecar',1958,'R90S','R50'),
  ('R50/2',1957,'R90S','R50'),
  ('R50 2',1960,'R90S','R50/2'),
  ('R50/2',1960,'R90S','R50/2'),
  ('R50/2 Chopper',1968,'R90S','R50/2'),
  ('r50/2 us',1969,'R90S','R50/2'),
  ('R50/2 w/1954 Steib S500 Sidecar',1960,'R90S','R50/2'),
  ('R50/2 w/Duna Sidecar',1962,'R90S','R50/2'),
  ('R50/2 w/Steib Sidecar',1965,'R90S','R50/2'),
  ('R50/2 with Steib S350 Sidecar',1964,'R90S','R50/2'),
  ('496cc R50/5',1970,'R90S','R50/5'),
  ('R50 5',1971,'R90S','R50/5'),
  ('R50/5',1970,'R90S','R50/5'),
  ('R 50 S',1962,'-','R50S'),
  ('R50S',1960,'R100','R50S'),
  ('R50S Project',1961,'R100','R50S'),
  ('R50 US',1969,'R90S','R50US'),
  ('R50US',1968,'R90S','R50US'),
  ('R 51',1938,'-','R51'),
  ('r 51 rs replica',1939,'-','R51'),
  ('R 51 SS',1938,'-','R51'),
  ('R51',1938,'R100','R51'),
  ('R51 Twin Cam Racer',1938,'R100','R51'),
  ('R51RS',1938,'R100','R51'),
  ('R51 2 Betjemann Spezial',1950,'R100','R51/2'),
  ('R51/2',1950,'R100','R51/2'),
  ('R 51/3',1952,'-','R51/3'),
  ('R51 3',1951,'R100','R51/3'),
  ('R51 3 5',1954,'R100','R51/3'),
  ('R51 3 W Sidecar',1954,'R100','R51/3'),
  ('R51/3',1951,'R100','R51/3'),
  ('R 60',1964,'-','R60'),
  ('R60',1956,'R90S','R60'),
  ('R60 Motorcycle',1969,'R90S','R60'),
  ('R60 w/Sidecar',1957,'R90S','R60'),
  ('R60 w/Steib Sidecar',1959,'R90S','R60'),
  ('R60 with Sidecar',1970,'R90S','R60'),
  ('R60 With TR500 Steib Sidecar',1959,'R90S','R60'),
  ('R60/5',1960,'R90S','R60'),
  ('1961 BMW R60 2 Motorcycle',1961,'R90S','R60/2'),
  ('R 60 2',1964,'R100','R60/2'),
  ('R 60/2',1966,'-','R60/2'),
  ('R60 2',1963,'R90S','R60/2'),
  ('R60 2 Motorcycle',1968,'R90S','R60/2'),
  ('R60 2 With Steib LS 200 Sidecar',1966,'R90S','R60/2'),
  ('r60/2',1961,'R90S','R60/2'),
  ('R60/2',1960,'R90S','R60/2'),
  ('R60/2 Barn Find Project',1960,'R90S','R60/2'),
  ('R60/2 Bristol Grey',1966,'R90S','R60/2'),
  ('R60/2 Motorcycle',1967,'R90S','R60/2'),
  ('R60/2 Project',1966,'R90S','R60/2'),
  ('r60/2 rennsport replica',1963,'R90S','R60/2'),
  ('R60/2 w/Sidecar',1964,'R90S','R60/2'),
  ('R60/2 w/Steib Sidecar',1964,'R90S','R60/2'),
  ('R60/2 w/Ural Sidecar',1966,'R90S','R60/2'),
  ('R60/2 w/Velorex Sidecar',1961,'R90S','R60/2'),
  ('R60/2 with Hollandia Sidecar',1969,'R90S','R60/2'),
  ('R60/2 With Sidecar',1966,'R90S','R60/2'),
  ('R60/2 With Steib Sidecar',1966,'R90S','R60/2'),
  ('R60/2 With Stieb Sidecar',1968,'R90S','R60/2'),
  ('R 60/5',1973,'-','R60/5'),
  ('R60 5',1971,'R90S','R60/5'),
  ('r60/5',1972,'R90S','R60/5'),
  ('R60/5',1970,'R90S','R60/5'),
  ('R60/5 LWB',1973,'R90S','R60/5'),
  ('R60/5 SWB',1972,'R90S','R60/5'),
  ('R60/5 w/Sidecar',1973,'R90S','R60/5'),
  ('R60/5 With Kozi Sidecar',1970,'R90S','R60/5'),
  ('R60 6',1975,'R90S','R60/6'),
  ('r60/6',1974,'R90S','R60/6'),
  ('R60/6',1974,'R90S','R60/6'),
  ('r60/7',1977,'R90S','R60/7'),
  ('R60/7 Police',1978,'R90S','R60/7'),
  ('R 60 Us',1968,'-','R60US'),
  ('R 60 US',1968,'-','R60US'),
  ('R60 US',1969,'R90S','R60US'),
  ('R60US',1968,'R100','R60US'),
  ('R60US w/Steib Sidecar',1969,'R100','R60US'),
  ('R60US w/Velorex Sidecar',1968,'R100','R60US'),
  ('R61',1939,'-','R61'),
  ('R62',1928,'R90S','R62'),
  ('R63',1929,'R90S','R63'),
  ('R63 Sport',1929,'R90S','R63'),
  ('Type R63',1929,'R90S','R63'),
  ('R66',1938,'-','R66'),
  ('R 67 3 With Sidecar',1954,'-','R67'),
  ('R67',1951,'R100','R67'),
  ('R67/2',1953,'R100','R67/2'),
  ('R67/2 Motorcycle',1952,'R100','R67/2'),
  ('R67/2 w/Sidecar',1952,'R100','R67/2'),
  ('R67/3',1955,'R100','R67/3'),
  ('R68',1952,'R100','R68'),
  ('R68 ISDT',1952,'R100','R68'),
  ('R 69',1967,'-','R69'),
  ('R69',1955,'R90S','R69'),
  ('R69 Motorcycle',1956,'R90S','R69'),
  ('R69 W Sidecar',1957,'R90S','R69'),
  ('R 69S',1967,'-','R69S'),
  ('R 75',1970,'-','R75'),
  ('r75',1971,'R90S','R75'),
  ('R75',1943,'R90S','R75'),
  ('R75 Gespanne',1943,'R90S','R75'),
  ('R75 w/Royal-Seitenwagen Sidecar',1943,'R90S','R75'),
  ('R75 with Sidecar',1977,'R90S','R75'),
  ('R75-750',1973,'R90S','R75'),
  ('R75/5',1977,'R90S','R75'),
  ('R 75/5',1972,'-','R75/5'),
  ('R75 5',1970,'R90S','R75/5'),
  ('R75 5 Lwb',1973,'R90S','R75/5'),
  ('R75 5 Motorcycle',1970,'R90S','R75/5'),
  ('R75 5 Swb Toaster Tank',1972,'R90S','R75/5'),
  ('r75/5',1972,'R90S','R75/5'),
  ('R75/5',1970,'R90S','R75/5'),
  ('R75/5 LWB',1973,'R90S','R75/5'),
  ('R75/5 LWB w/Velorex Sidecar',1973,'R90S','R75/5'),
  ('R75/5 Project',1971,'R90S','R75/5'),
  ('R75/5 S',1973,'R90S','R75/5'),
  ('r75/5 swb',1973,'R90S','R75/5'),
  ('R75/5 Toaster Tank',1973,'R90S','R75/5'),
  ('R75/5 w/Sidecar',1973,'R90S','R75/5'),
  ('R75/5 With Sidecar',1971,'R90S','R75/5'),
  ('2002 Car R75 6 Motorcycle Trailer',1975,'2002','R75/6'),
  ('r 75/6',1975,'-','R75/6'),
  ('r75 6',1975,'R90S','R75/6'),
  ('R75 6',1974,'R90S','R75/6'),
  ('r75/6',1975,'R90S','R75/6'),
  ('R75/6',1974,'R90S','R75/6'),
  ('R75/6 Café',1975,'R90S','R75/6'),
  ('R75/6 Cafe Racer',1975,'R90S','R75/6'),
  ('R75/6 w/Pop Dreyer Sidecar',1975,'R90S','R75/6'),
  ('R75 7',1977,'R90S','R75/7'),
  ('R75/7',1977,'R90S','R75/7'),
  ('R75/7 Cafe Racer',1977,'R90S','R75/7'),
  ('R80 7',1979,'R90S','R80/7'),
  ('R80 7 Motorcycle',1978,'R90S','R80/7'),
  ('r80/7',1978,'R90S','R80/7'),
  ('R80/7',1978,'R90S','R80/7'),
  ('R 80/GS',1981,'R 80','R80G/S'),
  ('R80 G S',1981,'R90S','R80G/S'),
  ('R80 G/S',1981,'R90S','R80G/S'),
  ('R80 G/S Paris Dakar Kit',1986,'R90S','R80G/S'),
  ('R80-GS',1981,'R90S','R80G/S'),
  ('R80G S',1984,'R90S','R80G/S'),
  ('R80G/S',1981,'R90S','R80G/S'),
  ('R80G/S Paris-Dakar',1984,'R90S','R80G/S'),
  ('R80GS',1984,'R100','R80G/S'),
  ('R80GS Paris Dakar',1981,'R100','R80G/S'),
  ('Motorcycle R90',1974,'-','R90'),
  ('R 90',1975,'-','R90'),
  ('R90',1974,'-','R90'),
  ('R 90/6',1975,'-','R90/6'),
  ('R90 6',1974,'-','R90/6'),
  ('R90 6 14',1976,'-','R90/6'),
  ('R90 6 6',1975,'-','R90/6'),
  ('R90-6 Enduro',1975,'-','R90/6'),
  ('r90/6',1976,'R90S','R90/6'),
  ('R90/6',1974,'R90S','R90/6'),
  ('R90/6 4-Speed',1976,'R90S','R90/6'),
  ('R90/6 Project',1974,'R90S','R90/6'),
  ('R90/6 w/Watsonian Sidecar',1976,'R90S','R90/6'),
  ('R90/6 with Sidecar',1974,'R90S','R90/6'),
  ('R90/6 with Velorex 560 Sidecar',1974,'R90S','R90/6'),
  ('R 90 S',1975,'-','R90S'),
  ('rs 54',1955,'R90S','RS54'),
  ('RS 54',1954,'R90S','RS54'),
  ('rs 54 custom',1955,'R90S','RS54'),
  ('RS 54 Racer',1954,'R90S','RS54'),
  ('RS 54 Racer with Sidecar',1958,'R90S','RS54'),
  ('rs 54 replica',1955,'R90S','RS54'),
  ('rs 54 with ''kneeler'' racing sidecar',1955,'R90S','RS54'),
  ('R12 Ural Dnepr Clone',1970,'R90S','-'),
  ('R27',1967,'R90S','-'),
  ('R68',1955,'R100','-'),
  ('R75/5',1983,'R90S','-');
-- Written by hand: what must stay apart, and the years.
CREATE TEMP TABLE apart(t text, y int, want text);
INSERT INTO apart VALUES
  ('R12',1938,'R12'), ('R 12',2024,'R 12'), ('R12',2024,'-'), ('R90S',1975,'R90S'), ('R90S',1995,'-'), ('R90/6',1975,'R90/6'), ('R90',1974,'R90'),
  ('R75',1943,'R75'), ('R75/5',1972,'R75/5'), ('R75/5',1976,'R75'), ('R50/2',1957,'R50'), ('R60/5',1960,'R60'), ('R69',1957,'R69'), ('R69',1967,'R69'), ('R69US',1968,'R69S'),
  ('R69S',1965,'R69S'), ('R80G/S',1984,'R80G/S'), ('R80GS',1984,'R80G/S'), ('R80GS',1990,'R 80 GS'), ('R 80 GS',1990,'R 80 GS'), ('R80RT',1985,'R 80 RT'),
  ('R100',1981,'R100'), ('R100RS',1980,'R 100 RS'), ('R100/7',1977,'R100/7'), ('R100/7',1980,'R100'), ('R65LS',1982,'R 65 LS'), ('R1250GS Adventure',2021,'R 1250 GS Adventure');
CREATE TEMP TABLE others AS SELECT DISTINCT a.x AS t, y, (public.normalize_vehicle_model('BMW', a.x, y)).canonical_model AS was
  FROM public.canonical_models cm, unnest(cm.aliases) a(x), (VALUES (1965), (1990), (2010)) v(y)
 WHERE cm.canonical_model NOT IN ('R90S', 'R100', 'R69S', 'R 80 GS');
DO $$ DECLARE r record; BEGIN
  FOR r IN SELECT c.*, coalesce(f.canonical_model, '-') got FROM cases c LEFT JOIN LATERAL public.normalize_vehicle_model('BMW', c.t, c.y) f ON true LOOP
    IF r.got <> r.was THEN RAISE EXCEPTION 'before: % % gives %, not %', r.t, r.y, r.got, r.was; END IF; END LOOP;
END $$;
\ir ../migrations/20261231004800_bmw_r90s_r100_rows.sql
CREATE TEMP TABLE after_rows AS SELECT * FROM public.canonical_models;
DO $$ DECLARE r record; BEGIN
  FOR r IN SELECT c.t, c.y, c.want, coalesce(f.canonical_model, '-') got FROM (SELECT t, y, want FROM cases UNION ALL SELECT * FROM apart) c
           LEFT JOIN LATERAL public.normalize_vehicle_model('BMW', c.t, c.y) f ON true LOOP
    IF r.got <> r.want THEN RAISE EXCEPTION 'after: % % gives %, not %', r.t, r.y, r.got, r.want; END IF; END LOOP;
  FOR r IN SELECT o.*, (public.normalize_vehicle_model('BMW', o.t, o.y)).canonical_model now FROM others o LOOP
    IF r.now IS DISTINCT FROM r.was THEN RAISE EXCEPTION 'another name changed: % % was %, now %', r.t, r.y, r.was, r.now; END IF; END LOOP;
  IF (SELECT aliases FROM public.canonical_models WHERE id = '00000000-0000-4000-f000-000000000736') <> '{r100}' THEN RAISE EXCEPTION 'R100 keeps more than its own name'; END IF;
  IF EXISTS (SELECT 1 FROM public.canonical_models c, unnest(c.aliases) a WHERE c.id = '00000000-0000-4000-f000-000000000178' AND replace(a, ' ', '') <> 'r90s') THEN RAISE EXCEPTION 'R90S keeps another motorcycle'; END IF;
  IF (SELECT count(*) FROM public.canonical_model_alias_retirements) <> 48 THEN RAISE EXCEPTION 'expected 48 retirements'; END IF;
  IF (SELECT count(*) FROM public.canonical_models) - (SELECT count(*) FROM before_rows) <> 46 THEN RAISE EXCEPTION 'expected 46 new rows'; END IF;
  IF EXISTS (SELECT 1 FROM public.canonical_models c WHERE NOT EXISTS (SELECT 1 FROM before_rows b WHERE b.id = c.id) AND (c.year_start IS NULL OR c.name_source !~ '^https://')) THEN RAISE EXCEPTION 'a new row without a year or a source'; END IF;
  BEGIN
    UPDATE public.canonical_models SET aliases = aliases || '{r75/5}' WHERE id = '00000000-0000-4000-f000-000000000178';
    RAISE EXCEPTION 'a retired alias came back' USING ERRCODE = 'ZZ001';
  EXCEPTION WHEN raise_exception THEN NULL; END;
END $$;
\ir ../migrations/20261231004800_bmw_r90s_r100_rows.sql
DO $$ BEGIN
  IF EXISTS (SELECT * FROM public.canonical_models EXCEPT SELECT * FROM after_rows) THEN RAISE EXCEPTION 'a second run changed a row'; END IF;
  IF (SELECT count(*) FROM public.canonical_model_alias_retirements) <> 48 THEN RAISE EXCEPTION 'a second run retired again'; END IF;
END $$;
\ir revert_20261231004800_bmw_r90s_r100_rows.sql
DO $$ BEGIN
  IF EXISTS (SELECT * FROM public.canonical_models EXCEPT SELECT * FROM before_rows) OR EXISTS (SELECT * FROM before_rows EXCEPT SELECT * FROM public.canonical_models) THEN RAISE EXCEPTION 'the revert did not restore the rows'; END IF;
END $$;
\ir ../migrations/20261231004800_bmw_r90s_r100_rows.sql
DO $$ BEGIN
  IF EXISTS (SELECT id, canonical_model, year_start, year_end, name_source, aliases FROM public.canonical_models EXCEPT SELECT id, canonical_model, year_start, year_end, name_source, aliases FROM after_rows) THEN RAISE EXCEPTION 'applying after the revert differs'; END IF;
END $$;
\echo CONTRACT PASSED

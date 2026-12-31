-- Reverts 20261231004800_bmw_r90s_r100_rows.sql: takes out the 46 rows it added, stamps its retirements restored, puts each touched
-- BMW row's alias list back as read on 2026-12-31 and clears the years it gave the R90S and the R 80 GS.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';
DELETE FROM public.canonical_models WHERE lower(make) = 'bmw' AND id IN (
'b482f717-2489-f69e-e9b5-15615b911b19',
  'd3e2243f-ed98-c68a-2803-70b80a1f73dc',
  '870b1bc9-7585-f6ae-fc05-36690e16f6ef',
  '61cc6019-8b43-9e0e-6811-ad1a11807f0a',
  '0ffe8b66-5589-cc2a-b86c-e3a4e9b99973',
  'f7eac3ee-6970-def3-33fd-bf01b64d7ae2',
  'df3642af-1567-d46f-3628-00ef2e9e9244',
  '5bffed44-da38-234b-95b1-529337e4563c',
  '4d5c568f-4a9a-2b33-92f8-0e880576c26b',
  '252c72f5-ddc9-aa44-acbc-3b5b8c8129e2',
  '62f9b510-6fb5-4f71-b066-27cc9709f49f',
  '3c2eea73-dd4e-486d-8cdf-6ba8ef2e6d2e',
  'e3127c8b-75f2-bf87-7381-9db3f2774a8b',
  'f658b303-8779-42c8-ef1c-b590890428bb',
  '1e1f8672-6b14-44e3-499f-884b96614eaf',
  '888f3c3b-6b23-205c-6f23-ffb76206a3ef',
  '16a6042d-6cf4-e9b2-1b77-63c5a4709589',
  'cedca73c-007a-652b-54e9-bb790cf3b8aa',
  'd5d82545-cf4f-0095-9d16-9d6d329cdad8',
  '67d8e1f4-6186-3061-dc05-4543038d61f9',
  '616606c2-95c3-efb0-6a16-b3c5f80a750a',
  'd150aa0b-4191-54a7-8d3c-b0396e7e48ff',
  'b0ba8923-6d44-78f3-583b-be32f6dcaa73',
  '0b24d160-eb51-0206-db45-ed4e645b22b0',
  '96f501d1-3ff2-4e20-829f-1172dc39a0a9',
  'df4e32ef-3160-440d-2e16-b8eba5a63c76',
  '6bb9761c-568e-a828-b2cd-86427cb73f1c',
  'c9d8f6ce-2206-da93-7643-d90fcf114436',
  'abac24f3-a4f2-3651-b5b4-a6d86bc57425',
  '9d3cc6a6-1430-866c-598a-b519e9ac1cab',
  '777db346-28fd-7072-510d-c01a67453466',
  '88ca3d5f-28e8-872a-a69a-4744b5476ff8',
  'db07a819-425d-224c-46c6-98b6e2c7d726',
  'c0a263b4-01d8-4207-3304-8a9b2e3da509',
  'f471ec8c-aa5a-9cad-50f8-4d56050208ff',
  '5f627478-54a2-4c14-6934-72d307d4de0f',
  '488edfc7-9d61-d262-b49a-cf3407134ed9',
  '86d8f848-f851-916a-f874-377922c7d1ed',
  'f7f63833-0e77-94cb-710c-5e2a13410ff7',
  '1d2cc05a-03dd-b918-0189-6c82d9f9429c',
  'cb3be10b-09e8-041a-424c-d817b1e17831',
  '9d092d1a-a391-b87c-c403-15b9861915b1',
  'bc48ee98-2480-f66d-15e2-3887634b927b',
  '2238bf2f-b1c8-0300-90eb-0b177f7609d3',
  'a8b0d249-c37f-c64c-cb2a-c08cef5a437d',
  '7a777e75-1d83-59c9-440d-eac218d21b71');
UPDATE public.canonical_model_alias_retirements
   SET restored_at = now(), restored_by = 'agent:bmw-r90s-r100-rows', restore_basis = 'revert of 20261231004800_bmw_r90s_r100_rows'
 WHERE retired_by = 'agent:bmw-r90s-r100-rows' AND restored_at IS NULL;
UPDATE public.canonical_models cm SET aliases = v.aliases::text[]
  FROM (VALUES
('16838dca-f945-4314-a930-096f166f75cd', '{"r 100 cs"}'),
  ('44525ab2-ac91-4a13-b385-6c2ccae2b6e3', '{"r 100 gs"}'),
  ('457a2605-67cb-4ab8-9db5-f44f9c202392', '{"r 100 gspd"}'),
  ('a1a8d378-aff8-4a1c-8c29-f680b82fe245', '{"r 100 r"}'),
  ('f859db09-c5eb-4482-a695-9048e2aa0f74', '{"r 100 rs"}'),
  ('764fed5a-b7a3-4293-a28d-e19590b3fdfe', '{"r 100 rt"}'),
  ('f3954cf6-a659-4fe5-8e53-7fd26c76b17e', '{"r 1250 gs"}'),
  ('888c94df-73ac-4f62-8365-e36f7e9eae3f', '{"r 1250 gs adventure"}'),
  ('9d9db70f-a760-4391-b1f7-e6cb3cf731de', '{"r 65"}'),
  ('4ac1c3d1-9558-4b60-8fa6-a872093d67bf', '{"r 65 ls"}'),
  ('5bb07c39-b3ac-4299-9c21-2b1059ea1123', '{"r 80"}'),
  ('c8179a67-4a19-4579-9aa9-ed6224c056fa', '{"r 80 gs"}'),
  ('38e047de-e888-4df7-8410-37a0dc1e37eb', '{"r 80 rt"}'),
  ('6d916caf-2f63-4952-8d17-7cdf48d44f6f', '{"r 80 st"}'),
  ('00000000-0000-4000-f000-000000000736', '{r100s,r100rt,r100cs,r100r,r100t,r100rs,r100gs,r100,r80rt,r80st,r80gs,r65,r65ls,r60us,"r 60 2",r68,r67,r50s,"r51 3",r51,r25,r11}'),
  ('00000000-0000-4000-f000-000000000032', '{r69s,r69,r69us}'),
  ('00000000-0000-4000-f000-000000000178', '{r100gs,r100rs,r12,r1200gs,r1250gs,r17,r26,r27,r32,r37,r42,r50,r50/2,r60,r60/2,r60/5,r62,r63,r69,r75,r75/5,r75/6,r80,r80g/s,r90/6,r90s,"rs 54"}')
  ) v(id, aliases)
 WHERE cm.id = v.id::uuid;
UPDATE public.canonical_models SET year_start = NULL, year_end = NULL, name_from = NULL, name_source = NULL
 WHERE lower(make) = 'bmw' AND canonical_model IN ('R90S', 'R 80 GS');
COMMIT;

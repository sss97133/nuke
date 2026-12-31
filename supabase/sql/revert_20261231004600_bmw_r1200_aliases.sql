-- Reverts 20261231004600_bmw_r1200_aliases.sql: stamps its retirements restored and puts each touched BMW row's alias list back as
-- read on 2026-12-31.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';
UPDATE public.canonical_model_alias_retirements
   SET restored_at = now(), restored_by = 'agent:bmw-r1200-aliases', restore_basis = 'revert of 20261231004600_bmw_r1200_aliases'
 WHERE retired_by = 'agent:bmw-r1200-aliases' AND restored_at IS NULL;
UPDATE public.canonical_models cm SET aliases = v.aliases::text[]
  FROM (VALUES
('95333a6e-3109-4776-9ada-0754bd60a890', '{hp2}'),
  ('ed0013bb-23b2-40e2-b3c9-a946381ccacc', '{"r 1100 gs"}'),
  ('885db760-d1a2-4bf4-9d8f-7dc291620e50', '{"r 1100 r"}'),
  ('161651ad-c08a-4e49-a29d-39772b5cf3b0', '{"r 1100 rs"}'),
  ('d3d90038-a242-4834-bab2-36676ec99d6b', '{"r 1100 rt"}'),
  ('1b4c35ef-45f1-44c4-9fde-7119cc00c2e3', '{"r 1100 s"}'),
  ('c3183be3-8e47-4978-b752-9438da7bd119', '{"r 1150 gs"}'),
  ('aa294322-b434-4ce1-bad4-90fb7b746dc7', '{"r 1150 r"}'),
  ('3654141f-27b6-42e2-9a0a-0446f5a004c8', '{"r 1150 rs"}'),
  ('1989da13-0a32-4b4e-aa32-14a6b2c8edfb', '{"r 1150 rt"}'),
  ('50c22aa5-5f46-4446-be60-7821c4f83eab', '{"r 1200 c"}'),
  ('85cbc9a8-5cec-42f3-b458-f200ec7523a7', '{"r 1200 cl"}'),
  ('35dc9e12-a3d7-456f-adcf-c25831069c24', '{"r 1200 gs"}'),
  ('67c06bee-3222-4f55-b290-4c49ffe301a6', '{"r 1200 r"}'),
  ('72b1346e-f8b1-451a-8978-f1fadee34881', '{"r 1200 rs"}'),
  ('47f77964-cf52-4cdf-ba55-32ae466f78e6', '{"r 1200 rt"}'),
  ('3fe4d4c1-3252-4340-ac82-61a176d17830', '{"r 1200 s"}'),
  ('5629a60a-2330-4a72-8bc2-ae5f4c12b369', '{"r 1200 st"}'),
  ('99351d14-1c2f-43f8-ba2c-f03d719eb2e1', '{"r 18"}'),
  ('e8ac2afe-5d26-4f21-978a-4df74173419b', '{"r 18 b"}'),
  ('0ffc9155-642d-42df-8425-7893251860c1', '{"r 18 classic"}'),
  ('dad9faa8-615c-41bd-8f02-59fb20a7aa82', '{"r 18 roctane"}'),
  ('cb44d4e6-26d3-449e-8818-62564f254c21', '{"r 18 transcontinental"}'),
  ('4b0980b9-ee1d-4131-9ae9-6e2a9847e522', '{"r ninet"}'),
  ('00000000-0000-4000-f000-000000000737', '{r1200s,r1200rt,r1200c,r1200cl,r1200r,r1200rs,r1200st,r1200gs,r1100s,r1100rt,r1100rs,r1100r,r1100gs,r1150gs,r1150rt,r1150r,r1150rs,r18,"r nine t",rninet,r1200}')
  ) v(id, aliases)
 WHERE cm.id = v.id::uuid;
COMMIT;

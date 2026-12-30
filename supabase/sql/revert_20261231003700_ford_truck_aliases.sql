-- Reverts 20261231003700_ford_truck_aliases.sql: stamps its retirements restored and puts each touched Ford row's alias list
-- back as read on 2026-12-30. Vehicles refolded since keep their prior value in superseded_rows.
BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';
UPDATE public.canonical_model_alias_retirements
   SET restored_at = now(), restored_by = 'agent:ford-truck-aliases', restore_basis = 'revert of 20261231003700_ford_truck_aliases'
 WHERE retired_by = 'agent:ford-truck-aliases' AND restored_at IS NULL;
UPDATE public.canonical_models cm SET aliases = v.aliases::text[]
  FROM (VALUES
  ('0e4039f0-f22c-4d48-8e23-534ba1a120cb', '{"f100","f-100","f 100","f100 pickup","f-100 pickup","f 100 pickup","f-100 custom pickup","f 100 custom pickup","f100 custom","f-100 custom","f100 stepside","f-100 ranger","f100 ranger"}'),
  ('8f6744af-0c03-4e40-bd85-3cf39a7590a5', '{"f250","f-250","f 250","f250 pickup","f-250 pickup","f250 super duty","f-250 super duty","f250 xlt","f250 lariat","super duty"}'),
  ('90660fae-0483-4f84-840f-62daefc9c7cd', '{"f-350","f-350 super duty"}'),
  ('25e0f133-784b-49ee-bdff-cbe8b7b7f7a0', '{"f-650"}'),
  ('bd4e9817-fdf0-4559-8abd-a22735987d6f', '{"f-750"}'),
  ('cda1c4b5-abfb-406e-8a4f-7a4b71d0df49', '{"e-450"}'),
  ('a544428b-acfc-4de2-afb3-5dbb81e6f8a6', '{"cab over","f-550","f550","f650","f 750","minnie winnie","motor coach"}'),
  ('422eae4a-9722-4691-ae73-adfcf1d5da93', '{"f-800"}'),
  ('aba3fa36-920d-474a-81fc-d0bd945726ca', '{"f-700"}'),
  ('f5051511-0d96-4f41-8de7-9b313941dfba', '{"f-600"}'),
  ('6e7b3250-2fc9-4a76-9ab5-e2161d1729dd', '{"1 2 ton","business","Cabriolet","convertible sedan","deluxe","deluxe convertible","deluxe coupe","deluxe sedan","deluxe tudor","e450","f","f600","flatbed truck","hot rod","jeep","Model 18","Model 48","model 68","model 76","sedan delivery","super deluxe","tow truck"}'),
  ('4452b040-8161-4c4b-a98e-7311ee07584c', '{"f350","f-350","f 350","f350 super duty","f-350 super duty"}'),
  ('09ff5ba6-550e-40e3-beeb-d6df30e39de4', '{"f250","f-250","f 250","f250 super duty","super duty","f-250 super duty"}'),
  ('a35a7db1-d3ba-4517-8d72-e0bd2fefe3fe', '{"f100","f-100","f 100","f100 pickup"}'),
  ('d21850ce-09c0-4144-853f-5e3b528bd0cc', '{"f 150","f-150","f150","f150 raptor","hennessey venom 775","raptor","raptor r","svt lightning"}'),
  ('9a9384bd-4ffb-436b-bbc9-6ffd6903690a', '{"f 450","f-450","f450","f-450 super duty"}'),
  ('8e5762d2-f4b6-475c-a97f-12185f4688e9', '{"f 150","f-150","f150","f150 king ranch","f-150 lariat","f150 lariat","f-150 lightning","f150 lightning","f-150 pickup","f150 pickup","f-150 raptor","f150 raptor","f-150 xlt","f150 xlt","hennessey venom 775","raptor","raptor r","svt lightning"}')
  ) v(id, aliases)
 WHERE cm.id = v.id::uuid;
COMMIT;

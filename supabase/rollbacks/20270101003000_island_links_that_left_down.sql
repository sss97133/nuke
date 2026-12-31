-- Undo of 20270101003000_island_links_that_left.sql: every row it changed gets back what it held, unless somebody changed it since.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
UPDATE public.organizations o
   SET website = o.metadata -> k.key ->> 'was', metadata = o.metadata - k.key, updated_at = now()
  FROM (VALUES ('website_gone'), ('website_moved')) k(key)
 WHERE o.id IN ('ad796691-fbc8-478a-b25a-b7177acd5803', 'bfd4e989-4598-4d75-a593-14dd21d617cd', '526c28c4-6942-4013-a7dd-81e9a639e1fb',
   '006c61fa-2203-4f7e-96dc-803d17c8e44c', '2558d800-125d-4bf8-b089-f48866a1a95c', '97b59b8e-fd47-451c-9eec-66f557a7a8bf',
   'f4dd205b-6f7c-4bc5-963f-16400430e0ad', 'f32d272d-7887-4eb8-b0f8-f4ee33e02450', 'c658b2e4-4d43-4ac6-bcde-e0e59ae89d19',
   '9177d233-cd26-4e89-a416-f4ee88306aac', 'f8bcccc7-d452-40f4-b4aa-dc5b5c210704')
   AND o.metadata -> k.key ->> 'seen' = '2026-12-31' AND o.website IS NOT DISTINCT FROM o.metadata -> k.key ->> 'now';
UPDATE public.organizations o
   SET business_name = o.metadata -> 'name_changed' ->> 'was', metadata = o.metadata - 'name_changed', updated_at = now()
 WHERE o.id = '9177d233-cd26-4e89-a416-f4ee88306aac' AND o.business_name = 'AIRELLES LE GUANAHANI ST. BARTH' AND o.metadata ? 'name_changed';
COMMIT;

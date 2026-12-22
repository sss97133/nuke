-- These captured listings arrived between the first manifest and the
-- deployment of automatic short chassis citation. Keep each claim on its
-- own source. The existing writer rechecks identity, age, integrity and
-- ownership, and skips changed receipts and previously cited vehicles.
BEGIN;
SET LOCAL statement_timeout = '8s';
SET LOCAL lock_timeout = '1s';

DO $guard$
BEGIN
  IF md5(pg_get_functiondef('public.land_cab_retained_chassis(uuid,uuid,uuid,uuid,text)'::regprocedure))
     <> 'a9d1454d01027e0787a5c2c2c3fe32f2' THEN
    RAISE EXCEPTION 'Review changed chassis intake before citing these listings';
  END IF;
END $guard$;

SELECT lot,public.land_cab_retained_chassis(q,v,o,s,h) AS cited
FROM (VALUES
  ('9A46JRge','df24652d-d725-49c3-8974-96f0f478b462'::uuid,'4000dc8f-df4c-41f8-ad1f-c9be636c322d'::uuid,
   '92ba65f9-edb9-4911-870c-567a7928488e'::uuid,'cdb06b8d-1282-47a4-8b22-ca44761b6024'::uuid,
   'fe8efb944dbec121a8683ca25e351279fbeb63789fca2603ed93419bd6f06a2e'),
  ('3gD0Ykko','09e42cf3-2df3-435b-938b-5f3cc1381dcd'::uuid,'5d4b8d5f-71f9-4ea4-92c4-f7e1cba2bf96'::uuid,
   '14b8b844-8509-424b-a0b4-e7107089acbe'::uuid,'ded75a2d-c34d-47c1-ab8a-d3b31c9f7153'::uuid,
   'b8d6a8d8d380596d16069dd4d6a1aa0d6e2f7122c444ccb8ba3f5c2efee5dce2'),
  ('rJoYwmNw','466dae77-4c07-40dc-8b1f-d8f5f8157f9f'::uuid,'e9ad0397-548d-43c0-bcf3-c9718b073556'::uuid,
   '07e9c981-8ac5-47cf-b84c-7d1789917b4d'::uuid,'9bdc0af1-b31c-474b-ba6b-a7d7c1b5bfb9'::uuid,
   'b9ba2b966d6212a130b86e435af056fa32a58a350371a7092d05a2ebf8289feb')
) AS manifest(lot,q,v,o,s,h);

COMMIT;

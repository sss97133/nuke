-- Undo of 20270101003500_island_hotel_name_follows.sql. Run it before the undo of 20270101003000, which drops the name it reads.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
UPDATE public.organizations o
   SET name = o.metadata -> 'name_changed' ->> 'was', updated_at = now()
 WHERE o.id = '9177d233-cd26-4e89-a416-f4ee88306aac' AND o.name = o.business_name AND o.metadata ? 'name_changed';
UPDATE public.organizations o
   SET website = o.metadata -> 'website_moved' ->> 'was', metadata = o.metadata - 'website_moved', updated_at = now()
 WHERE o.id = '566b9be3-f707-43ab-a85c-224e851a1061' AND o.website = o.metadata -> 'website_moved' ->> 'now';
COMMIT;

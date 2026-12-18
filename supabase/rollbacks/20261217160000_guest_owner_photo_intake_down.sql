-- Reverts 20261217160000_guest_owner_photo_intake.sql. Cars and filings made through it stay; they are the person's records.
SET lock_timeout = '5s';
DROP FUNCTION IF EXISTS public.file_my_photos(uuid, uuid[]);
DROP FUNCTION IF EXISTS public.owner_confirmed_photo(uuid, uuid, uuid);
DROP FUNCTION IF EXISTS public.start_my_vehicle(text);
DROP FUNCTION IF EXISTS public.set_photo_sharing(text);
DROP FUNCTION IF EXISTS public.my_photo_sharing();
DROP TABLE IF EXISTS public.photo_sharing_choices;
DROP TABLE IF EXISTS public.photo_intake_ways;

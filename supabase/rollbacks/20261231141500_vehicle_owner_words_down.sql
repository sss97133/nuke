-- Undo of 20261231141500_vehicle_owner_words.sql. The car page then shows no owner's words; it asks and carries on without an answer.
SET lock_timeout = '5s';
DROP FUNCTION IF EXISTS public.vehicle_owner_words(uuid);

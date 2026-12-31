-- Reverts 20261217084000: removes the conflict-check function and the cited-conflict table.
-- WARNING: dropping the table deletes its rows (411 cited conflicts on prod as of 2026-12-17). Export them first if
-- the cited conflicts must be kept.
SET lock_timeout = '20s';
SET statement_timeout = '30s';

DROP FUNCTION IF EXISTS public.vehicle_listing_url_is_conflicted(uuid, text);
DROP TABLE IF EXISTS public.vehicle_listing_identity_conflicts;

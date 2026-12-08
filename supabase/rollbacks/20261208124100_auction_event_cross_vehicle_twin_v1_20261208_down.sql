-- Rollback of 20261208124100: remove the marking function. The scope/holder_vehicle_id/basis columns and the marks
-- already written are left in place on purpose (removing them would delete review data); retire marks by run_id instead.
DROP FUNCTION IF EXISTS public.mark_cross_vehicle_listing_twin_v1(text, jsonb);

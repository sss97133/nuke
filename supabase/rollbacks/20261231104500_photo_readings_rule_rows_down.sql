-- Undoes 20261231104500_photo_readings_rule_rows.sql: takes out its two watch lines and its daily count. The six rule rows were live before the file and stay; to open one route's readings
-- again: UPDATE public.vehicle_observation_private_shapes SET active = false WHERE shape_key = '...'. Run it as a reviewed migration, never by hand. Safe to run twice.
SET statement_timeout = '30s';
SET lock_timeout = '5s';
DELETE FROM public.private_row_probes WHERE owner_lane = 'photo-readings';
DELETE FROM public.done_check_runs WHERE key = 'photo-readings-follow-photo';
DELETE FROM public.done_checks WHERE key = 'photo-readings-follow-photo';

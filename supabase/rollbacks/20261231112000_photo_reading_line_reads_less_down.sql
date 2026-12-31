-- Undo of 20261231112000: the line on the photo pipeline's newest readings asks every row of the last five hours again.
SET lock_timeout = '5s';
UPDATE public.private_row_probes
   SET sample_filter = $q$x.id IN (SELECT r.id FROM (SELECT o.id, o.structured_data FROM public.vehicle_observations o WHERE o.ingested_at > now() - interval '5 hours' OFFSET 0) r WHERE r.structured_data ? 'route_handler')$q$
 WHERE relation = 'vehicle_observations' AND subject_kind = 'user' AND subject_column = 'source_url' AND reader = '' AND owner_lane = 'photo-readings';

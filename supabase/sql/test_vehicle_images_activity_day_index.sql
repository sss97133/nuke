-- Contract for 20261224235925: the index builds, holds only photos that count as activity, a second run changes nothing,
-- and a wrong index of the same name is refused.
-- The rows below go into a stub table in the contract runner's own throwaway database, never production.
-- ALLOW_RAW_TESTIMONY_WRITE
\set ON_ERROR_STOP on
CREATE TABLE public.vehicles (id uuid PRIMARY KEY DEFAULT gen_random_uuid());
INSERT INTO public.vehicles DEFAULT VALUES;
SELECT id AS car FROM public.vehicles \gset
CREATE TABLE public.vehicle_images (id int PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), taken_at timestamptz, created_at timestamptz,
  vision_gate_status text, is_duplicate boolean, is_superseded boolean, image_vehicle_match_status text, exif_data jsonb);
INSERT INTO public.vehicle_images VALUES
  (1, :'car', now()-interval '9 days', now(), 'passed', NULL, NULL, NULL, NULL),               -- counts
  (2, :'car', now(), now(), 'passed', false, false, 'match', '{"Make":"Apple"}'),               -- counts: camera data
  (3, :'car', now(), now(), 'passed', false, false, NULL, NULL),                                -- dated by its load
  (4, :'car', now(), now(), 'passed', false, false, NULL, '{"Make":"A","date_source":"created_at_fallback"}'),
  (5, :'car', now()-interval '9 days', now(), 'passed', true, false, NULL, NULL),               -- duplicate
  (6, :'car', now()-interval '9 days', now(), 'passed', false, true, NULL, NULL),               -- superseded
  (7, :'car', now()-interval '9 days', now(), 'passed', false, false, 'mismatch', NULL),        -- another car
  (8, :'car', NULL, now(), 'passed', false, false, NULL, NULL);                                 -- undated
\ir ../migrations/20261224235925_vehicle_images_activity_day_index.sql
ANALYZE public.vehicle_images;
DO $$ BEGIN
  IF (SELECT reltuples FROM pg_class WHERE oid='public.idx_vehicle_images_activity_day'::regclass) <> 2 THEN
    RAISE EXCEPTION 'expected photos 1 and 2 in the index, found %',
      (SELECT reltuples FROM pg_class WHERE oid='public.idx_vehicle_images_activity_day'::regclass);
  END IF;
END $$;
\ir ../migrations/20261224235925_vehicle_images_activity_day_index.sql
DROP INDEX public.idx_vehicle_images_activity_day;
CREATE INDEX idx_vehicle_images_activity_day ON public.vehicle_images (vehicle_id, taken_at);
\set ON_ERROR_STOP off
\ir ../migrations/20261224235925_vehicle_images_activity_day_index.sql
\set ON_ERROR_STOP on
SELECT :'LAST_ERROR_MESSAGE' LIKE 'idx_vehicle_images_activity_day not as intended%' AS refused \gset
\if :refused
\echo 'PASS vehicle_images activity day index'
\else
\echo 'FAIL a wrong index of the same name was accepted'
SELECT 1/0;
\endif

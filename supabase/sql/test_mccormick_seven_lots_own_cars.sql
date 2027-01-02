\set ON_ERROR_STOP on
-- 20270102004000 and 20270102004500 on synthetic rows: a reading with an identifier moves, a moved row keeps its source, and the seven
-- McCormick's lots leave the Corvette while its own episode, reading and photo stay. Run on an empty disposable database named dm_refinement_*.
-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in a disposable database.
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' THEN RAISE EXCEPTION 'disposable database only'; END IF;
END $$;
CREATE TABLE public.vehicles (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), year integer, make text, model text, vin text, status text, sale_status text DEFAULT 'available',
  source text, platform_source text, listing_source text, listing_url text, is_public boolean DEFAULT true, deleted_at timestamptz, merged_into_vehicle_id uuid REFERENCES public.vehicles,
  created_at timestamptz DEFAULT now());
CREATE TABLE public.vehicle_images (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles, user_id uuid, image_url text, image_type text,
  image_category text, category text, position int, caption text, is_primary boolean, created_at timestamptz DEFAULT now(),
  updated_at timestamptz, file_name text, source text, exif_data jsonb, file_hash text, file_size bigint, taken_at timestamptz,
  latitude numeric, longitude numeric, location_name text, apple_ml_labels jsonb, photographer_attribution text,
  documented_by_device text, documented_by_user_id uuid, storage_path text, thumbnail_url text, medium_url text,
  large_url text, merged_from_vehicle_id uuid REFERENCES public.vehicles, is_superseded boolean DEFAULT false, superseded_by uuid,
  superseded_at timestamptz, vision_gate_status text, source_url text, is_external boolean DEFAULT false, ai_processing_status text DEFAULT 'pending');
CREATE TABLE public.vehicle_observations (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles, kind text, source_id uuid, source_identifier text,
  source_url text, content_text text, content_hash text, structured_data jsonb, confidence numeric, observed_at timestamptz,
  ingested_at timestamptz, observer_id uuid, observer_raw jsonb, submitted_by_user_id uuid, agent_tier text, agent_model text,
  extraction_method text, rank int, merged_from_vehicle_id uuid REFERENCES public.vehicles, is_superseded boolean DEFAULT false, superseded_by uuid,
  superseded_at timestamptz, raw_source_ref text, extraction_metadata jsonb,
  confidence_score numeric(3,2), confidence_factors jsonb, observed_at_confidence numeric(3,2) DEFAULT 1, analysis_deferred boolean NOT NULL DEFAULT false);
CREATE UNIQUE INDEX unique_observation ON public.vehicle_observations (source_id, source_identifier, kind, content_hash);
-- An audit row names an image or an observation by observation_type, as the live table does, so no one key fits.
-- guardrail-allow(center-key-fk): reattribution_audit.old_observation_id: names an image or an observation, by observation_type
-- guardrail-allow(center-key-fk): reattribution_audit.new_observation_id: names an image or an observation, by observation_type
CREATE TABLE public.reattribution_audit (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), observation_type text, old_observation_id uuid, old_vehicle_id uuid REFERENCES public.vehicles,
  new_observation_id uuid, new_vehicle_id uuid REFERENCES public.vehicles, reason text, actor_user_id uuid, created_at timestamptz DEFAULT now());
CREATE TABLE public.vehicle_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles, source_platform text, source_listing_id text, source_url text);
CREATE TABLE public.import_queue (listing_url text PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles);
-- The live writer's answer and move, without its audit (20261008 series).
CREATE FUNCTION public.correct_vehicle_event_link(p_rows jsonb, p_asserted_by text) RETURNS jsonb LANGUAGE plpgsql AS $f$
BEGIN
  IF coalesce(p_rows -> 0 -> 'source' ->> 'ref', '') = '' THEN RAISE EXCEPTION 'no cited source'; END IF;
  UPDATE public.vehicle_events SET vehicle_id = (p_rows -> 0 ->> 'to_vehicle_id')::uuid
   WHERE id = (p_rows -> 0 ->> 'event_id')::uuid AND vehicle_id = (p_rows -> 0 ->> 'expected_vehicle_id')::uuid;
  RETURN jsonb_build_object('moved', CASE WHEN FOUND THEN 1 ELSE 0 END, 'retired_duplicates', 0);
END $f$;
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
END $$;
-- The live body of 2026-10-18, by the migration that made it.
\ir helpers/reattribute_observation_live_20261018.sql
\ir ../migrations/20270102004000_reattribute_keeps_source.sql
\ir ../migrations/20270102004000_reattribute_keeps_source.sql

-- Five lots have a car already: by photo files (15572), by VIN (15562, 15565, 15553) and by the house's words (15546). 15554's car holds its address.
INSERT INTO public.vehicles (id, year, make, model, vin, listing_url) VALUES
  ('e37cce1f-fc9b-47c1-81c4-62eec9413bce', 2015, 'Chevrolet', 'Corvette', NULL, 'https://www.classic-carauction.com/auction-cars?auctionid=15112'),
  ('b8ddfefa-db36-497d-9810-efe138a68190', 1951, 'Crosley', 'Station Wagon', 'CD304703', 'https://www.classic-carauction.com/auction-cars?auctionid=15294'),
  ('124c1dff-add0-468e-a571-ffa472043ce7', 1951, 'Nash', 'Metropolitan', 'V15562', 'https://www.classic-carauction.com/auction-cars?auctionid=15283'),
  ('bd97b2fb-a693-4a3c-9f74-7d47a3cd5471', 1951, 'Mercedes-Benz', '380SL', 'V15565', 'https://www.classic-carauction.com/Showroom-Inventory?sp=1&id=2770'),
  ('3fe322b5-c133-44f4-8d3b-c18ce9f5bf17', 1951, 'Ford', 'F1', 'V15553', 'https://www.classic-carauction.com/Showroom-Inventory?sp=1&id=2766'),
  ('5e93559d-f461-4ab1-a970-4cc4d95c1069', 1951, 'Ford', 'Customline', NULL, 'https://www.classic-carauction.com/auction-cars?auctionid=15355'),
  ('00000000-0000-4000-8000-000000000001', 1951, 'Mercedes-Benz', 'CLK55 AMG', NULL, 'https://www.classic-carauction.com/auction-cars?auctionid=15554');
CREATE TEMP TABLE lots (n integer, make text);
INSERT INTO lots VALUES (15572, 'CROSLEY'), (15562, 'NASH'), (15565, 'MERCEDES BENZ'), (15554, 'MERCEDES BENZ'), (15546, 'FORD'), (15553, 'FORD'),
  (15563, 'CHRYSLER'), (15112, 'CHEVROLET');
INSERT INTO public.vehicle_events (vehicle_id, source_platform, source_listing_id, source_url)
  SELECT 'e37cce1f-fc9b-47c1-81c4-62eec9413bce', 'mccormicks', 'mccormicks-82:' || n, 'https://www.classic-carauction.com/auction-cars?auctionid=' || n FROM lots;
INSERT INTO public.vehicle_observations (vehicle_id, kind, source_id, source_identifier, source_url, content_text, content_hash, structured_data, raw_source_ref, extraction_metadata,
  confidence_score, confidence_factors, observed_at_confidence, analysis_deferred)
  SELECT 'e37cce1f-fc9b-47c1-81c4-62eec9413bce', 'listing', '00000000-0000-4000-8000-00000000000a', 'auctionid:' || n || ':x',
         'https://www.classic-carauction.com/auction-cars?auctionid=' || n, n || repeat(' the words of the house', 5), md5(n::text),
         jsonb_build_object('year', 1951, 'make', make, 'model', 'MODEL', 'vin', CASE n WHEN 15546 THEN NULL ELSE 'V' || n END),
         'listing_page_snapshots:' || n, jsonb_build_object('snapshot_id', n), 0.65, '{"has_source_url": 0.05}', 0.9, true FROM lots;
INSERT INTO public.vehicle_observations (vehicle_id, kind, source_identifier, source_url, content_text, content_hash)
  VALUES ('5e93559d-f461-4ab1-a970-4cc4d95c1069', 'listing', 'auctionid:15355:x', 'https://www.classic-carauction.com/auction-cars?auctionid=15355',
          15546 || repeat(' the words of the house', 5), 'older');
INSERT INTO public.vehicle_images (vehicle_id, image_url, source, source_url, is_external, ai_processing_status, position)
  SELECT 'e37cce1f-fc9b-47c1-81c4-62eec9413bce', 'https://example.invalid/' || n || '/' || i, 'mccormicks',
         'https://www.classic-carauction.com/auction-cars?auctionid=' || n, true, 'skipped', i FROM lots, generate_series(1, 5) i;
INSERT INTO public.vehicle_images (vehicle_id, image_url, source, source_url, is_external, position)
  SELECT 'b8ddfefa-db36-497d-9810-efe138a68190', 'https://example.invalid/15572/' || i, 'mccormicks',
         'https://www.classic-carauction.com/auction-cars?auctionid=15294', true, i FROM generate_series(1, 5) i;
INSERT INTO public.import_queue SELECT source_url, vehicle_id FROM public.vehicle_events;

-- A known car whose VIN no longer agrees stops the whole move.
UPDATE public.vehicles SET vin = 'OTHER' WHERE id = '124c1dff-add0-468e-a571-ffa472043ce7';
\set ON_ERROR_STOP off
\ir ../migrations/20270102004500_mccormick_seven_lots_own_cars.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT pg_temp.ok('a car that no longer matches stops the move',
  (SELECT count(*) FROM public.vehicle_events WHERE vehicle_id = 'e37cce1f-fc9b-47c1-81c4-62eec9413bce') = 8 AND (SELECT count(*) FROM public.reattribution_audit) = 0);
UPDATE public.vehicles SET vin = 'V15562' WHERE id = '124c1dff-add0-468e-a571-ffa472043ce7';

\ir ../migrations/20270102004500_mccormick_seven_lots_own_cars.sql
\ir ../migrations/20270102004500_mccormick_seven_lots_own_cars.sql
SELECT pg_temp.ok('only its own lot is left on the Corvette',
  (SELECT array_agg(source_listing_id) FROM public.vehicle_events WHERE vehicle_id = 'e37cce1f-fc9b-47c1-81c4-62eec9413bce') = ARRAY['mccormicks-82:15112']
  AND (SELECT count(*) FROM public.vehicle_observations WHERE vehicle_id = 'e37cce1f-fc9b-47c1-81c4-62eec9413bce' AND NOT is_superseded) = 1
  AND (SELECT count(*) FROM public.vehicle_images WHERE vehicle_id = 'e37cce1f-fc9b-47c1-81c4-62eec9413bce' AND NOT is_superseded) = 5);
SELECT pg_temp.ok('one car made, for the lot that had none', (SELECT count(*) FROM public.vehicles) = 8
  AND (SELECT make = 'Chrysler' AND sale_status IS NULL FROM public.vehicles WHERE listing_url LIKE '%auctionid=15563'));
SELECT pg_temp.ok('the lots with a car went to it',
  (SELECT count(*) = 6 FROM public.vehicle_events e JOIN (VALUES (15572, 'b8ddfefa'), (15562, '124c1dff'), (15565, 'bd97b2fb'), (15553, '3fe322b5'),
     (15546, '5e93559d'), (15554, '00000000')) k(n, car) ON e.source_listing_id = 'mccormicks-82:' || k.n AND left(e.vehicle_id::text, 8) = k.car));
SELECT pg_temp.ok('photo files the car already shows are not written twice',
  (SELECT count(*) = 5 AND bool_and(n.source_url LIKE '%=15294' AND n.image_url = o.image_url)
     FROM public.vehicle_images o JOIN public.vehicle_images n ON n.id = o.superseded_by WHERE o.is_superseded AND o.source_url LIKE '%=15572')
  AND (SELECT count(*) FROM public.vehicle_images WHERE vehicle_id = 'b8ddfefa-db36-497d-9810-efe138a68190') = 5);
SELECT pg_temp.ok('each lot, its reading, its photos and its queue row are on one car',
  (SELECT count(*) = 7 AND bool_and(q.vehicle_id = e.vehicle_id
            AND (SELECT count(*) FROM public.vehicle_observations o WHERE o.vehicle_id = v.id AND o.source_url = e.source_url AND NOT o.is_superseded
                  AND o.raw_source_ref IS NOT NULL AND o.extraction_metadata ? 'snapshot_id' AND o.confidence_score = 0.65
                  AND o.confidence_factors ? 'has_source_url' AND o.observed_at_confidence = 0.9 AND o.analysis_deferred) = 1
            AND (SELECT count(*) FROM public.vehicle_images i WHERE i.vehicle_id = v.id AND i.is_external AND NOT i.is_superseded) = 5)
     FROM public.vehicle_events e JOIN public.vehicles v ON v.id = e.vehicle_id JOIN public.import_queue q ON q.listing_url = e.source_url
    WHERE e.vehicle_id <> 'e37cce1f-fc9b-47c1-81c4-62eec9413bce'));
SELECT pg_temp.ok('a photo whose analysis was skipped stays skipped', NOT EXISTS (SELECT 1 FROM public.vehicle_images
  WHERE merged_from_vehicle_id IS NOT NULL AND ai_processing_status <> 'skipped'));
SELECT pg_temp.ok('no row is deleted and every old one names its successor',
  (SELECT count(*) FROM public.vehicle_images) = 45 + 30 AND (SELECT count(*) FROM public.vehicle_observations) = 9 + 7
  AND NOT EXISTS (SELECT 1 FROM public.vehicle_images WHERE is_superseded AND superseded_by IS NULL)
  AND NOT EXISTS (SELECT 1 FROM public.vehicle_observations WHERE is_superseded AND superseded_by IS NULL)
  AND (SELECT count(*) FROM public.reattribution_audit) = 42);
\echo mccormick_seven_lots: ok

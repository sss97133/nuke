-- Contract for 20261210094100_vehicle_model_text_decode in a fresh dm_refinement_* database: the 20261210093100 contract
-- builds its stubs and applies it; then the sale-level stubs, this migration, the tick and the reader's trim element.
\ir test_model_text_decode.sql
ALTER TABLE public.vehicles ADD COLUMN series text, ADD COLUMN trim text, ADD COLUMN body_style text,
  ADD COLUMN listing_title text, ADD COLUMN title text, ADD COLUMN primary_image_url text;
-- guardrail-allow(center-key-fk): mv_family_sales.vehicle_id: contract stub of the materialized view of the same name
CREATE TABLE public.mv_family_sales (vehicle_id uuid, brand text, family_key text, model text, sale_date date, usd bigint,
  source text, year int);
INSERT INTO public.vehicles (id, make, model, year, listing_title) VALUES
  ('00000000-0000-0000-0000-000000000011', 'Ford', 'Mustang Coupe', 1968, '1968 Ford Mustang GT Coupe 4-Speed'),
  ('00000000-0000-0000-0000-000000000012', 'Ford', 'Mustang Coupe', 1967, '1967 Ford Mustang Coupe Shelby GT500 Tribute'),
  ('00000000-0000-0000-0000-000000000013', 'Ford', 'Shelby GT500', 2008, '2008 Ford Shelby GT500 Convertible'),
  ('00000000-0000-0000-0000-000000000014', 'Ford', 'Mustang Coupe', 1966, NULL);
INSERT INTO public.mv_family_sales VALUES
  ('00000000-0000-0000-0000-000000000011', 'Ford', 'mustang', 'Mustang Coupe', current_date - 10, 40000, 'Bring a Trailer', 1968),
  ('00000000-0000-0000-0000-000000000012', 'Ford', 'mustang', 'Mustang Coupe', current_date - 20, 30000, 'Bring a Trailer', 1967),
  ('00000000-0000-0000-0000-000000000013', 'Ford', 'mustang', 'Shelby GT500', current_date - 30, 50000, 'Bring a Trailer', 2008),
  ('00000000-0000-0000-0000-000000000014', 'Ford', 'mustang', 'Mustang Coupe', current_date - 40, 20000, 'Mecum', 1966),
  ('00000000-0000-0000-0000-000000000015', 'Chevrolet', 'bel air', 'Bel Air 2-Door Hardtop', current_date - 5, 30000, 'Mecum', 1957);

\ir ../migrations/20261210094100_vehicle_model_text_decode.sql

DO $vt$
DECLARE r jsonb; rows jsonb; got jsonb;
BEGIN
  r := public.vehicle_model_text_decode_tick_v1(100);
  IF (r->>'decoded')::int <> 4 THEN RAISE EXCEPTION 'tick decoded %, expected the 4 Mustang sales (Bel Air has no trim vocabulary): %', r->>'decoded', r; END IF;
  IF (public.vehicle_model_text_decode_tick_v1(100)->>'decoded')::int <> 0 THEN RAISE EXCEPTION 'second tick re-decoded'; END IF;
  rows := public.treemap_family_sales('Ford', 'mustang', 100);
  rows := CASE WHEN jsonb_typeof(rows) = 'array' THEN rows ELSE rows->'rows' END;
  SELECT jsonb_object_agg(e->>0, e->6) INTO got FROM jsonb_array_elements(rows) e;
  -- name unbadged, listing says GT -> GT; listing says tribute -> held (''); name badge stays; no text -> ''
  IF got->>'00000000-0000-0000-0000-000000000011' IS DISTINCT FROM 'GT'
     OR got->>'00000000-0000-0000-0000-000000000012' IS DISTINCT FROM ''
     OR got->>'00000000-0000-0000-0000-000000000013' IS DISTINCT FROM 'Shelby GT500'
     OR got->>'00000000-0000-0000-0000-000000000014' IS DISTINCT FROM '' THEN
    RAISE EXCEPTION 'treemap_family_sales trim elements: %', got;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'vehicle-model-text-decode' AND command LIKE 'SET client_min_messages = error;%') THEN
    RAISE EXCEPTION 'cron vehicle-model-text-decode not scheduled with the notice prefix';
  END IF;
  RAISE NOTICE 'vehicle_model_text_decode: tick, idempotence and reader trim pass';
END $vt$;

-- 20261213131100: the job runs every 10 minutes on an odd minute, never beside the even-minute model-fold-tick.
\ir ../migrations/20261213131100_vehicle_model_text_decode_cadence.sql
DO $cad$
BEGIN
  IF (SELECT count(*) FROM cron.job WHERE jobname = 'vehicle-model-text-decode' AND schedule = '7-59/10 * * * *'
         AND command LIKE 'SET client_min_messages = error;%vehicle_model_text_decode_tick_v1(1200);') <> 1 THEN
    RAISE EXCEPTION 'vehicle-model-text-decode cadence: %', (SELECT string_agg(schedule, ',') FROM cron.job WHERE jobname = 'vehicle-model-text-decode');
  END IF;
END $cad$;

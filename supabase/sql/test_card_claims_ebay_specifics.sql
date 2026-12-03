-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_card_face_fold -f this-file.sql
-- Contract for 20261203124500_card_claims_ebay_specifics.sql (on 20261203120500_card_face_fold.sql). Synthetic rows only.
-- Proves: card_claims_run folds eBay's "Vehicle Title", "Number of Cylinders" and "For Sale By" item specifics from the
-- getItem observation (extraction_metadata.raw.specifics) with that observation's citation; UNSPECIFIED and "-" stay
-- blank; a Craigslist claim is unchanged; the card's Title falls back to the listing's claim (basis listing) only when
-- the row has none; seller_type reaches the face; the face fold picks the new claims up on its next run and, as anon,
-- still equals vehicle_card_face_live; the walk was rewound.
-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixtures in an empty disposable PG17 database only.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
    OR current_setting('server_version_num')::int / 10000 <> 17
    OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
  RAISE NOTICE 'PASS %', label;
END $$;

CREATE SCHEMA IF NOT EXISTS cron;
CREATE TABLE cron.job (jobname text, schedule text, command text, jobid bigint GENERATED ALWAYS AS IDENTITY);
CREATE FUNCTION cron.alter_job(job_id bigint, schedule text DEFAULT NULL, command text DEFAULT NULL) RETURNS void
LANGUAGE sql AS $$ UPDATE cron.job SET command = coalesce(alter_job.command, job.command) WHERE jobid = job_id $$;
CREATE FUNCTION cron.schedule(p_name text, p_schedule text, p_command text) RETURNS bigint LANGUAGE sql AS
$$ INSERT INTO cron.job VALUES (p_name, p_schedule, p_command); SELECT 1::bigint $$;

-- The shapes the face reads, as production holds them (the columns it touches).
-- guardrail-allow(center-key-fk): vehicles: disposable fixture with the live columns the face reads
-- guardrail-allow(center-key-fk): vehicle_events: disposable fixture with the live columns the face reads
-- guardrail-allow(center-key-fk): vehicle_card_claims: disposable fixture with the live columns the face reads
-- guardrail-allow(center-key-fk): vehicle_card_numbers: disposable fixture with the live columns the face reads
-- guardrail-allow(center-key-fk): classified_asks_live: disposable fixture with the live columns the face reads
-- guardrail-allow(center-key-fk): vehicle_observations: disposable fixture with the live columns the claims walk reads
CREATE TABLE public.vehicles (
  id uuid PRIMARY KEY, year integer, make text, model text, horsepower integer, torque integer, engine_liters numeric,
  engine_size text, transmission text, drivetrain text, mileage integer, color text, interior_color text,
  body_style text, weight_lbs integer, "trim" text, canonical_body_style text, fuel_type text, title_status text,
  vin text, vin_confidence integer, image_count integer, is_public boolean, deleted_at timestamptz,
  merged_into_vehicle_id uuid, user_id uuid);
CREATE TABLE public.vehicle_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid,
  source_platform text, metadata jsonb, created_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE public.vehicle_observations (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid, kind text,
  ingested_at timestamptz, observed_at timestamptz, source_url text, confidence_score numeric, extraction_method text,
  is_superseded boolean, structured_data jsonb, content_text text, extraction_metadata jsonb);
CREATE TABLE public.vehicle_observation_private_shapes (structured_match jsonb, active boolean);
CREATE TABLE public.card_claim_state (id boolean PRIMARY KEY, watermark_at timestamptz NOT NULL,
  watermark_id uuid NOT NULL, walked bigint NOT NULL DEFAULT 0, folded bigint NOT NULL DEFAULT 0,
  caught_up_at timestamptz, last_run_at timestamptz);
CREATE TABLE public.card_frame_zones (frame_key text, zone_key text, conversion text, reader text, reasoning text,
  run_id text);
CREATE TABLE public.vehicle_card_claims (vehicle_id uuid PRIMARY KEY, observation_id uuid NOT NULL, source_url text,
  observed_at timestamptz NOT NULL, trust numeric, cylinders smallint, condition text, engine_text text,
  engine_text_liters numeric(3,1), folded_at timestamptz NOT NULL DEFAULT now(), checked_at timestamptz,
  CONSTRAINT vehicle_card_claims_check CHECK (cylinders IS NOT NULL OR condition IS NOT NULL OR engine_text IS NOT NULL));
CREATE TABLE public.vehicle_card_numbers (vehicle_id uuid PRIMARY KEY, make_key text, model_key text, n integer,
  numbered_at timestamptz);
CREATE TABLE public.card_number_families (make_key text, model_key text, total integer, updated_at timestamptz,
  PRIMARY KEY (make_key, model_key));
CREATE TABLE public.card_number_state (id boolean PRIMARY KEY, caught_up_at timestamptz);
CREATE TABLE public.card_frames (key text PRIMARY KEY, name text, rule text, weight smallint, retired_at timestamptz);
CREATE TABLE public.classified_asks_live (vehicle_id uuid PRIMARY KEY, seen_at timestamptz, folded_at timestamptz,
  source_platform text NOT NULL DEFAULT 'ebay_motors');
CREATE FUNCTION public.vehicle_publicly_readable(p_is_public boolean, p_deleted_at timestamptz, p_merged uuid)
RETURNS boolean LANGUAGE sql IMMUTABLE AS
$$ SELECT coalesce(p_is_public, false) AND (p_deleted_at IS NULL OR p_merged IS NOT NULL) $$;
CREATE FUNCTION public.card_listing_engine_phrase(p_text text, p_model text DEFAULT NULL) RETURNS jsonb
LANGUAGE sql IMMUTABLE AS
$$ SELECT CASE WHEN p_text ~ '^[0-9]\.[0-9]L' THEN jsonb_build_object('phrase', p_text,
                                                   'liters', substring(p_text FROM '^([0-9]\.[0-9])')::numeric) END $$;

ALTER TABLE public.vehicles ENABLE ROW LEVEL SECURITY;
CREATE POLICY vehicles_anon_public_only ON public.vehicles AS RESTRICTIVE FOR SELECT TO anon USING (is_public = true);
CREATE POLICY vehicles_public_select ON public.vehicles FOR SELECT
  USING (public.vehicle_publicly_readable(is_public, deleted_at, merged_into_vehicle_id));
ALTER TABLE public.vehicle_card_claims ENABLE ROW LEVEL SECURITY;
CREATE POLICY vehicle_card_claims_read ON public.vehicle_card_claims FOR SELECT USING (
  EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = vehicle_card_claims.vehicle_id AND v.is_public));
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
GRANT SELECT ON ALL TABLES IN SCHEMA public TO anon, authenticated;

INSERT INTO public.card_frames VALUES ('battle', 'Battle', 'r1', 2, NULL), ('house', 'Nuke', 'r2', 3, NULL),
  ('tech', 'Tech', 'r3', 1, NULL);
INSERT INTO public.card_number_state VALUES (true, NULL);
INSERT INTO public.card_number_families VALUES ('ford', 'f100', 40, now());

-- 30 public board cars (seen newest = 1), a private board car, a deleted board car, a public car off the board.
INSERT INTO public.vehicles (id, year, make, model, horsepower, engine_size, transmission, mileage, color, image_count,
                             vin, is_public, deleted_at)
SELECT ('00000000-0000-0000-0000-' || lpad(g::text, 12, '0'))::uuid, 1950 + g, 'Ford', 'F100',
       CASE WHEN g % 3 = 0 THEN 150 + g END, CASE WHEN g % 4 = 0 THEN '5.0L V8' END,
       CASE WHEN g % 2 = 0 THEN 'Manual' END, CASE WHEN g % 5 = 0 THEN 1000 * g END, 'Red', g,
       CASE WHEN g % 2 = 1 THEN 'VIN' || g END,
       g <> 31, CASE WHEN g = 32 THEN now() END
  FROM generate_series(1, 33) g;
INSERT INTO public.classified_asks_live
SELECT ('00000000-0000-0000-0000-' || lpad(g::text, 12, '0'))::uuid, now() - g * interval '1 minute', now() - interval '1 hour'
  FROM generate_series(1, 32) g;
INSERT INTO public.vehicle_events (vehicle_id, created_at)
SELECT ('00000000-0000-0000-0000-' || lpad((1 + g % 20)::text, 12, '0'))::uuid, now() - interval '2 hours'
  FROM generate_series(1, 50) g;
INSERT INTO public.vehicle_card_claims (vehicle_id, observation_id, source_url, observed_at, trust, cylinders, condition,
                                        engine_text, engine_text_liters, folded_at)
VALUES ('00000000-0000-0000-0000-000000000002', gen_random_uuid(), 'https://example.org/2', now() - interval '1 day',
        0.6, 8, 'good', '5.7L V8', 5.7, now() - interval '1 hour'),
       ('00000000-0000-0000-0000-000000000031', gen_random_uuid(), 'https://example.org/31', now() - interval '1 day',
        0.6, 6, 'fair', NULL, NULL, now() - interval '1 hour');
INSERT INTO public.vehicle_card_numbers VALUES ('00000000-0000-0000-0000-000000000001', 'ford', 'f100', 7, now());

\ir ../migrations/20261203120500_card_face_fold.sql
INSERT INTO public.card_claim_state VALUES (true, now() - interval '1 hour', '00000000-0000-0000-0000-000000000000', 0, 0, now(), now());
INSERT INTO public.card_frame_zones (frame_key, zone_key) VALUES ('*', 'bar'), ('*', 'state');
SELECT public.card_face_fold_run(1000, 0);
\ir ../migrations/20261203124500_card_claims_ebay_specifics.sql

SELECT pg_temp.ok('the fill is resumed and the job fills 3,000 a run',
  (SELECT filled_at IS NULL FROM public.card_face_fold_state)
  AND (SELECT command LIKE '%card_face_fold_run(1000, 300, 3000)%' FROM cron.job WHERE jobname = 'card-face-fold'));
-- Regression: every fill candidate is also a signal (all asks just refolded). The fill must not call itself done.
TRUNCATE public.vehicle_card_face_fold;
UPDATE public.card_face_fold_state SET fill_cursor = 'infinity', filled_at = NULL, asks_at = now();
UPDATE public.classified_asks_live SET folded_at = clock_timestamp();
SELECT public.card_face_fold_run(5, 0, 10);
SELECT pg_temp.ok('a fill whose candidates were all signals is not done, and its cursor moved past them',
  (SELECT filled_at IS NULL AND fill_cursor < now() FROM public.card_face_fold_state));
SELECT public.card_face_fold_run(1000, 0, 10);
SELECT public.card_face_fold_run(1000, 0, 10);
SELECT public.card_face_fold_run(1000, 0, 10);
SELECT pg_temp.ok('the fill completes with every public board car folded',
  (SELECT filled_at IS NOT NULL FROM public.card_face_fold_state)
  AND (SELECT count(*) FROM public.vehicle_card_face_fold) = 30);
SELECT pg_temp.ok('the bar zone row names the listing title',
  (SELECT count(*) FROM public.card_frame_zones WHERE run_id = 'card-claims-ebay-specifics-20261203') = 1);

-- Car 4: eBay getItem capture stating title, cylinders and seller. Car 6: UNSPECIFIED title, "-" cylinders, private.
-- Car 8: row already has a title; the listing says salvage. Car 10: a Craigslist claim (html_parse), unchanged.
-- The eBay captures were ingested a day ago, behind the walk's watermark: only the targeted refold reads them; the
-- Craigslist row is past the watermark and arrives through the walk.
UPDATE public.vehicles SET title_status = 'clean' WHERE id = '00000000-0000-0000-0000-000000000008';
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, ingested_at, observed_at, source_url, confidence_score,
                                         extraction_method, is_superseded, structured_data, content_text, extraction_metadata)
VALUES
 ('10000000-0000-0000-0000-000000000004', '00000000-0000-0000-0000-000000000004', 'listing', now() - interval '1 day',
  now() - interval '1 day', 'https://www.ebay.com/itm/4', 0.7, 'ebay_browse_api_v1', false, '{"make":"Ford"}',
  'Runs and drives.', '{"raw":{"condition":"Used","specifics":[{"name":"Vehicle Title","value":"CLEAN"},
    {"name":"Number of Cylinders","value":"8"},{"name":"For Sale By","value":"Dealer"}]}}'),
 ('10000000-0000-0000-0000-000000000006', '00000000-0000-0000-0000-000000000006', 'listing', now() - interval '1 day',
  now() - interval '1 day', 'https://www.ebay.com/itm/6', 0.7, 'ebay_browse_api_v1', false, '{"make":"Ford"}',
  'Barn find.', '{"raw":{"condition":"Used","specifics":[{"name":"Vehicle Title","value":"UNSPECIFIED"},
    {"name":"Number of Cylinders","value":"-"},{"name":"For Sale By","value":"Private Seller"}]}}'),
 ('10000000-0000-0000-0000-000000000008', '00000000-0000-0000-0000-000000000008', 'listing', now() - interval '1 day',
  now() - interval '1 day', 'https://www.ebay.com/itm/8', 0.7, 'ebay_browse_api_v1', false, '{"make":"Ford"}',
  'Nice truck.', '{"raw":{"condition":"Used","specifics":[{"name":"Vehicle Title","value":"Salvage"}]}}'),
 ('10000000-0000-0000-0000-000000000010', '00000000-0000-0000-0000-000000000010', 'listing', now() - interval '30 minutes',
  now() - interval '1 day', 'https://example.org/cl/10', 0.6, 'html_parse', false,
  '{"cylinders":6,"condition":"good","title_status":"clean"}', 'Clean truck.', '{}');

SELECT public.card_claims_run(100);
SELECT pg_temp.ok('the eBay refold walked the board once and read the 3 getItem captures, the watermark walk read 1',
  (SELECT ebay_refold_done_at IS NOT NULL AND ebay_refolded = 3 AND walked = 1
     FROM public.card_claim_state));
SELECT pg_temp.ok('eBay specifics fold with their observation',
  (SELECT title_status = 'clean' AND cylinders = 8 AND seller_type = 'dealer' AND condition IS NULL
          AND observation_id = '10000000-0000-0000-0000-000000000004' AND source_url = 'https://www.ebay.com/itm/4'
     FROM public.vehicle_card_claims WHERE vehicle_id = '00000000-0000-0000-0000-000000000004'));
SELECT pg_temp.ok('UNSPECIFIED and "-" stay blank; the seller still folds',
  (SELECT title_status IS NULL AND cylinders IS NULL AND seller_type = 'private seller'
     FROM public.vehicle_card_claims WHERE vehicle_id = '00000000-0000-0000-0000-000000000006'));
SELECT pg_temp.ok('a Craigslist claim folds as before, with no title or seller',
  (SELECT cylinders = 6 AND condition = 'good' AND title_status IS NULL AND seller_type IS NULL
     FROM public.vehicle_card_claims WHERE vehicle_id = '00000000-0000-0000-0000-000000000010'));

CREATE TEMP TABLE all_ids AS SELECT array_agg(id) a FROM public.vehicles;
GRANT SELECT ON all_ids TO anon;
CREATE FUNCTION pg_temp.same_as_live() RETURNS bigint LANGUAGE sql AS $$
  WITH n AS (SELECT * FROM public.vehicle_card_face((SELECT a FROM all_ids))),
       l AS (SELECT * FROM public.vehicle_card_face_live((SELECT a FROM all_ids)))
  SELECT (SELECT count(*) FROM (SELECT * FROM n EXCEPT SELECT * FROM l) x)
       + (SELECT count(*) FROM (SELECT * FROM l EXCEPT SELECT * FROM n) y)
       + abs((SELECT count(*) FROM n) - (SELECT count(*) FROM l))
$$;
GRANT EXECUTE ON FUNCTION pg_temp.same_as_live() TO anon;

SET ROLE anon;
SELECT pg_temp.ok('before the face fold runs, its rows are stale for the new claims', pg_temp.same_as_live() > 0);
RESET ROLE;
SELECT public.card_face_fold_run(1000, 0);
SET ROLE anon;
SELECT pg_temp.ok('the face prints the listing title (basis listing), the cylinders and the seller',
  (SELECT title_status = 'clean' AND seller_type = 'dealer' AND cylinders = 8
          AND stats @> '[{"label":"Title","value":"clean","basis":"listing"}]'
          AND claim_url = 'https://www.ebay.com/itm/4'
     FROM public.vehicle_card_face(ARRAY['00000000-0000-0000-0000-000000000004'::uuid])));
SELECT pg_temp.ok('the row''s own title wins over the listing''s (basis record)',
  (SELECT title_status = 'clean' AND stats @> '[{"label":"Title","value":"clean","basis":"record"}]'
     FROM public.vehicle_card_face(ARRAY['00000000-0000-0000-0000-000000000008'::uuid])));
SELECT pg_temp.ok('a car whose listing states no title prints none',
  (SELECT title_status IS NULL AND NOT stats @> '[{"label":"Title"}]'
     FROM public.vehicle_card_face(ARRAY['00000000-0000-0000-0000-000000000006'::uuid])));
SELECT pg_temp.ok('anon: after one run the folded faces equal the live faces', pg_temp.same_as_live() = 0);
RESET ROLE;

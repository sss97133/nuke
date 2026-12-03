-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_card_face_fold -f this-file.sql
-- Contract for 20261203120500_card_face_fold.sql. Synthetic rows only; never production.
-- Proves: as anon, vehicle_card_face returns exactly what vehicle_card_face_live returns (EXCEPT both ways) for folded
-- cars, never-folded cars, a private car, a deleted car and a car off the board; the fold holds only publicly readable
-- board cars; the card-number gate and family total stay live; a car turned private leaves the fold at once (trigger);
-- a new event, a changed claim and a refolded ask are picked up by the next run; the fill walks newest seen first.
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
CREATE TABLE cron.job (jobname text, schedule text, command text);
CREATE FUNCTION cron.schedule(p_name text, p_schedule text, p_command text) RETURNS bigint LANGUAGE sql AS
$$ INSERT INTO cron.job VALUES (p_name, p_schedule, p_command); SELECT 1::bigint $$;

-- The shapes the face reads, as production holds them (the columns it touches).
-- guardrail-allow(center-key-fk): vehicles: disposable fixture with the live columns the face reads
-- guardrail-allow(center-key-fk): vehicle_events: disposable fixture with the live columns the face reads
-- guardrail-allow(center-key-fk): vehicle_card_claims: disposable fixture with the live columns the face reads
-- guardrail-allow(center-key-fk): vehicle_card_numbers: disposable fixture with the live columns the face reads
-- guardrail-allow(center-key-fk): classified_asks_live: disposable fixture with the live columns the face reads
CREATE TABLE public.vehicles (
  id uuid PRIMARY KEY, year integer, make text, model text, horsepower integer, torque integer, engine_liters numeric,
  engine_size text, transmission text, drivetrain text, mileage integer, color text, interior_color text,
  body_style text, weight_lbs integer, "trim" text, canonical_body_style text, fuel_type text, title_status text,
  vin text, vin_confidence integer, image_count integer, is_public boolean, deleted_at timestamptz,
  merged_into_vehicle_id uuid, user_id uuid);
CREATE TABLE public.vehicle_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid,
  created_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE public.vehicle_card_claims (vehicle_id uuid PRIMARY KEY, observation_id uuid NOT NULL, source_url text,
  observed_at timestamptz NOT NULL, trust numeric, cylinders smallint, condition text, engine_text text,
  engine_text_liters numeric(3,1), folded_at timestamptz NOT NULL DEFAULT now(), checked_at timestamptz);
CREATE TABLE public.vehicle_card_numbers (vehicle_id uuid PRIMARY KEY, make_key text, model_key text, n integer,
  numbered_at timestamptz);
CREATE TABLE public.card_number_families (make_key text, model_key text, total integer, updated_at timestamptz,
  PRIMARY KEY (make_key, model_key));
CREATE TABLE public.card_number_state (id boolean PRIMARY KEY, caught_up_at timestamptz);
CREATE TABLE public.card_frames (key text PRIMARY KEY, name text, rule text, weight smallint, retired_at timestamptz);
CREATE TABLE public.classified_asks_live (vehicle_id uuid PRIMARY KEY, seen_at timestamptz, folded_at timestamptz);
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

SELECT pg_temp.ok('the job is scheduled every 5 minutes',
  EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'card-face-fold' AND schedule = '1-59/5 * * * *'));
SELECT pg_temp.ok('anon cannot run the writer',
  NOT has_function_privilege('anon', 'public.card_face_fold_run(integer, integer)', 'execute'));

-- First run folds only the 10 newest (batch 10, no sweep): the fill walks newest seen first.
SELECT public.card_face_fold_run(10, 0);
SELECT pg_temp.ok('fill takes the 10 newest seen asks',
  (SELECT array_agg(vehicle_id ORDER BY vehicle_id) FROM public.vehicle_card_face_fold)
  = (SELECT array_agg(vehicle_id ORDER BY vehicle_id) FROM (SELECT vehicle_id FROM public.classified_asks_live
                                                             ORDER BY seen_at DESC LIMIT 10) s));
SELECT public.card_face_fold_run(1000, 0);
SELECT pg_temp.ok('the fill completes', (SELECT filled_at IS NOT NULL FROM public.card_face_fold_state));
SELECT pg_temp.ok('the fold holds the 30 public board cars and no private, deleted or off-board car',
  (SELECT count(*) FROM public.vehicle_card_face_fold) = 30
  AND NOT EXISTS (SELECT 1 FROM public.vehicle_card_face_fold
                   WHERE vehicle_id IN ('00000000-0000-0000-0000-000000000031', '00000000-0000-0000-0000-000000000032',
                                        '00000000-0000-0000-0000-000000000033')));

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
SELECT pg_temp.ok('anon: the fold reader equals the live face for every id (31 visible rows)',
  pg_temp.same_as_live() = 0 AND (SELECT count(*) FROM public.vehicle_card_face((SELECT a FROM all_ids))) = 31);
SELECT pg_temp.ok('anon never sees the private or deleted car',
  NOT EXISTS (SELECT 1 FROM public.vehicle_card_face((SELECT a FROM all_ids))
               WHERE vehicle_id IN ('00000000-0000-0000-0000-000000000031', '00000000-0000-0000-0000-000000000032')));
SELECT pg_temp.ok('the off-board public car is served live',
  EXISTS (SELECT 1 FROM public.vehicle_card_face(ARRAY['00000000-0000-0000-0000-000000000033'::uuid])));
SELECT pg_temp.ok('card number gated while numbering is not caught up',
  (SELECT card_no IS NULL AND card_total IS NULL FROM public.vehicle_card_face(ARRAY['00000000-0000-0000-0000-000000000001'::uuid])));
RESET ROLE;

UPDATE public.card_number_state SET caught_up_at = now();
UPDATE public.card_number_families SET total = 41;
SET ROLE anon;
SELECT pg_temp.ok('the number gate and the family total are live, not folded',
  (SELECT card_no = 7 AND card_total = 41 FROM public.vehicle_card_face(ARRAY['00000000-0000-0000-0000-000000000001'::uuid]))
  AND pg_temp.same_as_live() = 0);
RESET ROLE;

-- Signals: a new event, a changed claim, a refolded ask.
INSERT INTO public.vehicle_events (vehicle_id) VALUES ('00000000-0000-0000-0000-000000000005');
UPDATE public.vehicle_card_claims SET condition = 'excellent', folded_at = clock_timestamp()
 WHERE vehicle_id = '00000000-0000-0000-0000-000000000002';
UPDATE public.vehicles SET mileage = 4242 WHERE id = '00000000-0000-0000-0000-000000000007';
UPDATE public.classified_asks_live SET folded_at = clock_timestamp() WHERE vehicle_id = '00000000-0000-0000-0000-000000000007';
SET ROLE anon;
SELECT pg_temp.ok('before the run the folded faces are stale (the fold is a cache)', pg_temp.same_as_live() > 0);
RESET ROLE;
SELECT public.card_face_fold_run(1000, 0);
SET ROLE anon;
SELECT pg_temp.ok('after one run, with no sweep, the event, the claim and the refolded ask are current',
  pg_temp.same_as_live() = 0);
RESET ROLE;

-- A car turned private leaves the fold at once.
UPDATE public.vehicles SET is_public = false WHERE id = '00000000-0000-0000-0000-000000000003';
SELECT pg_temp.ok('the trigger drops a car the moment it turns private',
  NOT EXISTS (SELECT 1 FROM public.vehicle_card_face_fold WHERE vehicle_id = '00000000-0000-0000-0000-000000000003'));
SET ROLE anon;
SELECT pg_temp.ok('anon no longer reads it', NOT EXISTS (
  SELECT 1 FROM public.vehicle_card_face(ARRAY['00000000-0000-0000-0000-000000000003'::uuid])));
RESET ROLE;
-- A claim that leaves the claims fold leaves the face on the next run.
DELETE FROM public.vehicle_card_claims WHERE vehicle_id = '00000000-0000-0000-0000-000000000002';
SELECT public.card_face_fold_run(1000, 0);
SELECT pg_temp.ok('a dropped claim leaves the face',
  (SELECT claim_observation_id IS NULL FROM public.vehicle_card_face_fold WHERE vehicle_id = '00000000-0000-0000-0000-000000000002'));
-- A car that leaves the board leaves the fold when swept.
DELETE FROM public.classified_asks_live WHERE vehicle_id = '00000000-0000-0000-0000-000000000030';
SELECT public.card_face_fold_run(1000, 1000);
SELECT pg_temp.ok('the sweep drops a car that left the board',
  NOT EXISTS (SELECT 1 FROM public.vehicle_card_face_fold WHERE vehicle_id = '00000000-0000-0000-0000-000000000030'));
SET ROLE anon;
SELECT pg_temp.ok('and the reader still equals the live face', pg_temp.same_as_live() = 0);
RESET ROLE;

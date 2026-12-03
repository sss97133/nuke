-- Contract for 20261203115500_capture_review_sweep_photo_map.sql, on a fresh disposable database.
-- The sweep reads its photo rows once into pg_temp.csr_photo and tests coverage with a hashed anti-join. Proves, on one
-- fixture that exercises every branch, that the parent body (live 2026-12-03, md5 e569895d...) and the new body return
-- the same counts and leave the same review rows and re-arm queue, for p_user NULL and for one user:
--   superseded (covered by a newer open review), uncovered noted (a photo only the older review holds), nothing left
--   unfiled (filed photo; linked photo), a review holding another user's unfiled photo (the primary-key fallback), and
--   re-arm (a gated filing onto the proposed vehicle after the newest open row; a filing in the same capture day; a day
--   with a pending queue row is skipped; an ungated filing does not count; another user's filing does not count).
-- Also: the temp table is gone after the call, a second call in one transaction works, the guard refuses another body,
-- replay is a no-op, and the revert restores the parent by md5.
-- Synthetic rows only. -- ALLOW_RAW_TESTIMONY_WRITE (local fixture, never production)
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_%' OR to_regclass('public.vehicle_images') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_* database';
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon; END IF;
  IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated; END IF;
  IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role; END IF;
END $$;

-- guardrail-allow(center-key-fk): vehicle_images.vehicle_id: disposable PG17 stand-in of a live table; only the columns the sweep reads
-- guardrail-allow(center-key-fk): capture_set_review.to_vehicle_id: disposable PG17 stand-in of a live table; only the columns the sweep reads
-- guardrail-allow(center-key-fk): capture_set_links.image_id: disposable PG17 stand-in of a live table; only the columns the sweep reads
-- guardrail-allow(center-key-fk): capture_set_links.vehicle_id: disposable PG17 stand-in of a live table; only the columns the sweep reads
-- guardrail-allow(center-key-fk): capture_document_pages.image_id: disposable PG17 stand-in of a live table; only the columns the sweep reads
CREATE TABLE public.vehicle_images(id uuid PRIMARY KEY, user_id uuid, vehicle_id uuid, taken_at timestamptz);
CREATE INDEX ON public.vehicle_images (user_id, taken_at);
CREATE TABLE public.capture_set_review(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), run_id uuid, user_id uuid, set_key text,
  image_ids uuid[], to_vehicle_id uuid, evidence jsonb DEFAULT '{}', status text NOT NULL DEFAULT 'open', created_at timestamptz DEFAULT now());
CREATE TABLE public.capture_set_links(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), run_id uuid, image_id uuid, vehicle_id uuid,
  set_key text, created_at timestamptz DEFAULT now(), reverted_at timestamptz);
CREATE TABLE public.filing_run_gate(run_id text PRIMARY KEY, passed boolean);
CREATE TABLE public.capture_document_pages(image_id uuid, revoked_at timestamptz);
CREATE TABLE public.capture_set_rescore_queue(user_id uuid, day date, requested_at timestamptz, not_before date, reasons jsonb,
  done_run_id uuid, done_at timestamptz, PRIMARY KEY (user_id, day));
CREATE FUNCTION public.capture_sets_enqueue(p_user uuid, p_day date, p_reason jsonb) RETURNS void LANGUAGE sql AS $$
  INSERT INTO capture_set_rescore_queue AS q (user_id, day, requested_at, not_before, reasons)
  VALUES (p_user, p_day, now(), current_date, jsonb_build_array(p_reason))
  ON CONFLICT (user_id, day) DO UPDATE SET requested_at = now(), done_at = NULL, reasons = q.reasons || jsonb_build_array(p_reason) $$;
-- day 2026-03-09 is blocked (a plan waiting on the gate): it must not be re-armed by either body
CREATE FUNCTION public.capture_day_replan_state(p_user uuid, p_day date) RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT jsonb_build_object('blocked', p_day = date '2026-03-09') $$;

CREATE FUNCTION pg_temp.ok(c boolean, label text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF c IS DISTINCT FROM true THEN RAISE EXCEPTION 'FAILED: %', label; END IF; END $$;
CREATE FUNCTION pg_temp.img(n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('00000000-0000-4000-8000-0000000d' || lpad(n::text, 4, '0'))::uuid $$;
-- the state a sweep leaves, without its clocks
CREATE FUNCTION pg_temp.state() RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_build_object(
    'reviews', (SELECT jsonb_agg(jsonb_build_object('set', set_key, 'created', created_at, 'status', status,
                  'evidence', evidence #- '{resolved,at}' #- '{uncovered_after_newer_run,at}') ORDER BY set_key, created_at)
                FROM capture_set_review),
    'queue', (SELECT coalesce(jsonb_agg(jsonb_build_object('user', user_id, 'day', day, 'open', done_at IS NULL,
                  'reasons', jsonb_array_length(reasons)) ORDER BY user_id, day), '[]') FROM capture_set_rescore_queue)) $$;

-- user A = ...aa, user B = ...bb; photos taken at 18:00 UTC (10:00 Pacific) on 2026-03-<day>
INSERT INTO vehicle_images(id, user_id, vehicle_id, taken_at)
SELECT pg_temp.img(n), u::uuid, v::uuid, ('2026-03-' || lpad(d::text, 2, '0') || ' 18:00+00')::timestamptz
FROM (VALUES
  (1, '00000000-0000-4000-8000-0000000000aa', NULL, 1), (2, '00000000-0000-4000-8000-0000000000aa', NULL, 1),
  (3, '00000000-0000-4000-8000-0000000000aa', '00000000-0000-4000-8000-0000000000c1', 2),
  (4, '00000000-0000-4000-8000-0000000000aa', NULL, 3), (5, '00000000-0000-4000-8000-0000000000aa', NULL, 3),
  (6, '00000000-0000-4000-8000-0000000000aa', NULL, 4), (7, '00000000-0000-4000-8000-0000000000aa', NULL, 5),
  (8, '00000000-0000-4000-8000-0000000000bb', NULL, 6), (9, '00000000-0000-4000-8000-0000000000aa', '00000000-0000-4000-8000-0000000000c1', 7),
  (10, '00000000-0000-4000-8000-0000000000aa', NULL, 8), (11, '00000000-0000-4000-8000-0000000000aa', NULL, 9),
  (12, '00000000-0000-4000-8000-0000000000aa', NULL, 10), (13, '00000000-0000-4000-8000-0000000000aa', NULL, 11),
  (14, '00000000-0000-4000-8000-0000000000bb', '00000000-0000-4000-8000-0000000000c3', 11),
  (15, '00000000-0000-4000-8000-0000000000bb', NULL, 12), (16, '00000000-0000-4000-8000-0000000000aa', NULL, 13),
  (17, '00000000-0000-4000-8000-0000000000aa', NULL, 13),
  -- photos the filings land on, beside the reviews' own (still unfiled) photos
  (18, '00000000-0000-4000-8000-0000000000aa', NULL, 9), (19, '00000000-0000-4000-8000-0000000000aa', NULL, 10),
  (20, '00000000-0000-4000-8000-0000000000aa', NULL, 11)) x(n, u, v, d);
-- an unrelated photo row per user, so the per-user map holds rows no review names
INSERT INTO vehicle_images SELECT pg_temp.img(100 + g), '00000000-0000-4000-8000-0000000000aa', NULL, now() FROM generate_series(1, 50) g;

INSERT INTO capture_set_review(user_id, set_key, image_ids, to_vehicle_id, created_at) VALUES
 -- superseded: the older k1 row is covered by the newer one
 ('00000000-0000-4000-8000-0000000000aa', 'k1', ARRAY[pg_temp.img(1), pg_temp.img(2)], NULL, now() - interval '3 days'),
 ('00000000-0000-4000-8000-0000000000aa', 'k1', ARRAY[pg_temp.img(1), pg_temp.img(2)], NULL, now() - interval '2 days'),
 -- uncovered: photo 5 is held only by the older k2 row
 ('00000000-0000-4000-8000-0000000000aa', 'k2', ARRAY[pg_temp.img(4), pg_temp.img(5)], NULL, now() - interval '3 days'),
 ('00000000-0000-4000-8000-0000000000aa', 'k2', ARRAY[pg_temp.img(4)], NULL, now() - interval '2 days'),
 -- nothing left unfiled: a filed photo; a linked photo
 ('00000000-0000-4000-8000-0000000000aa', 'k3', ARRAY[pg_temp.img(3)], NULL, now() - interval '2 days'),
 ('00000000-0000-4000-8000-0000000000aa', 'k4', ARRAY[pg_temp.img(7)], NULL, now() - interval '2 days'),
 -- another user's unfiled photo in A's review, older and newer: the newer one covers it (fallback read)
 ('00000000-0000-4000-8000-0000000000aa', 'k5', ARRAY[pg_temp.img(8)], NULL, now() - interval '3 days'),
 ('00000000-0000-4000-8000-0000000000aa', 'k5', ARRAY[pg_temp.img(8)], NULL, now() - interval '2 days'),
 -- re-arm by vehicle: proposes c1, a gated filing onto c1 lands after it
 ('00000000-0000-4000-8000-0000000000aa', 'k6', ARRAY[pg_temp.img(6)], '00000000-0000-4000-8000-0000000000c1', now() - interval '2 days'),
 -- blocked day (2026-03-09) with a gated filing that day: not re-armed
 ('00000000-0000-4000-8000-0000000000aa', 'k7', ARRAY[pg_temp.img(11)], NULL, now() - interval '2 days'),
 -- re-arm by capture day (2026-03-10): a gated filing of a photo taken that day
 ('00000000-0000-4000-8000-0000000000aa', 'k8', ARRAY[pg_temp.img(12)], NULL, now() - interval '2 days'),
 -- day 2026-03-11: only another user's filing (photo 14, user B) and an ungated one: not re-armed
 ('00000000-0000-4000-8000-0000000000aa', 'k9', ARRAY[pg_temp.img(13)], NULL, now() - interval '2 days'),
 -- user B's own day 2026-03-12: a pending queue row: not re-armed
 ('00000000-0000-4000-8000-0000000000bb', 'kb', ARRAY[pg_temp.img(15)], NULL, now() - interval '2 days'),
 -- day 2026-03-13: a filing older than the day's last completed plan does not re-arm
 ('00000000-0000-4000-8000-0000000000aa', 'kc', ARRAY[pg_temp.img(16)], NULL, now() - interval '2 days');
INSERT INTO filing_run_gate VALUES ('00000000-0000-4000-8000-00000000f001', true), ('00000000-0000-4000-8000-00000000f002', false);
INSERT INTO capture_set_links(run_id, image_id, vehicle_id, set_key, created_at) VALUES
 ('00000000-0000-4000-8000-00000000f001', pg_temp.img(7), '00000000-0000-4000-8000-0000000000c2', 'other', now() - interval '1 day'),
 ('00000000-0000-4000-8000-00000000f001', pg_temp.img(9), '00000000-0000-4000-8000-0000000000c1', 'other', now() - interval '1 day'),
 ('00000000-0000-4000-8000-00000000f001', pg_temp.img(18), '00000000-0000-4000-8000-0000000000c4', 'other', now() - interval '1 day'),
 ('00000000-0000-4000-8000-00000000f001', pg_temp.img(19), '00000000-0000-4000-8000-0000000000c5', 'other', now() - interval '1 day'),
 ('00000000-0000-4000-8000-00000000f001', pg_temp.img(14), '00000000-0000-4000-8000-0000000000c3', 'other', now() - interval '1 day'),
 ('00000000-0000-4000-8000-00000000f002', pg_temp.img(20), '00000000-0000-4000-8000-0000000000c6', 'other', now() - interval '1 day'),
 ('00000000-0000-4000-8000-00000000f001', pg_temp.img(17), '00000000-0000-4000-8000-0000000000c7', 'other', now() - interval '1 day');
INSERT INTO capture_set_rescore_queue(user_id, day, requested_at, not_before, reasons, done_at) VALUES
 ('00000000-0000-4000-8000-0000000000bb', '2026-03-12', now(), current_date, '[]', NULL),
 ('00000000-0000-4000-8000-0000000000aa', '2026-03-13', now(), current_date, '[]', now() - interval '1 hour');

\i supabase/sql/helpers/capture_set_review_sweep_live_parent_20261203115500.sql
SELECT pg_temp.ok((SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.capture_set_review_sweep(uuid,integer)'::regprocedure)
                  = 'e569895db14709dd55e98b3061dc538e', 'parent: the live 2026-12-03 body (md5)');

-- ===== the parent, for p_user NULL and for user A, each rolled back
BEGIN;
SELECT capture_set_review_sweep(NULL, 200) - 'at' AS p_all \gset
SELECT pg_temp.state() AS p_all_state \gset
ROLLBACK;
BEGIN;
SELECT capture_set_review_sweep('00000000-0000-4000-8000-0000000000aa', 200) - 'at' AS p_a \gset
SELECT pg_temp.state() AS p_a_state \gset
ROLLBACK;
SELECT pg_temp.ok((:'p_all')::jsonb = '{"rearmed": 2, "superseded": 2, "uncovered_images": 1, "uncovered_left_open": 1, "nothing_left_unfiled": 2}'::jsonb,
  'parent: k1 and k5 superseded, k2 noted (photo 5), k3 and k4 nothing left unfiled, days 03-04 and 03-10 re-armed: ' || :'p_all');

-- ===== the guard refuses a body it was not written over
CREATE FUNCTION pg_temp.refused(q text) RETURNS boolean LANGUAGE plpgsql AS $$ BEGIN EXECUTE q; RETURN false; EXCEPTION WHEN OTHERS THEN RETURN true; END $$;
BEGIN;
CREATE OR REPLACE FUNCTION public.capture_set_review_sweep(p_user uuid DEFAULT NULL::uuid, p_rearm_limit integer DEFAULT 200)
  RETURNS jsonb LANGUAGE plpgsql AS $f$ BEGIN RETURN '{}'; END $f$;
SELECT pg_temp.ok(pg_temp.refused($q$DO $$ BEGIN
  IF md5((SELECT p.prosrc FROM pg_proc p WHERE p.oid = 'public.capture_set_review_sweep(uuid, integer)'::regprocedure))
     NOT IN ('e569895db14709dd55e98b3061dc538e') AND position('capture_set_review_sweep_photo_map_v1' IN
     (SELECT p.prosrc FROM pg_proc p WHERE p.oid = 'public.capture_set_review_sweep(uuid, integer)'::regprocedure)) = 0 THEN
    RAISE EXCEPTION 'drifted';
  END IF;
END $$$q$), 'the guard (as written in the migration) refuses a drifted body');
ROLLBACK;

\i supabase/migrations/20261203115500_capture_review_sweep_photo_map.sql
RESET lock_timeout; RESET statement_timeout;
SELECT pg_temp.ok(position('capture_set_review_sweep_photo_map_v1' IN
  (SELECT prosrc FROM pg_proc WHERE oid = 'public.capture_set_review_sweep(uuid,integer)'::regprocedure)) > 0, 'migration lands the photo-map body');

BEGIN;
SELECT capture_set_review_sweep(NULL, 200) - 'at' AS n_all \gset
SELECT pg_temp.state() AS n_all_state \gset
SELECT pg_temp.ok(to_regclass('pg_temp.csr_photo') IS NULL, 'the photo map is dropped at the end of the call');
SELECT pg_temp.ok((capture_set_review_sweep(NULL, 200) - 'at') = '{"rearmed": 0, "superseded": 0, "uncovered_images": 1, "uncovered_left_open": 1, "nothing_left_unfiled": 0}'::jsonb,
  'a second call in the same transaction runs (map rebuilt) and finds nothing new');
ROLLBACK;
BEGIN;
SELECT capture_set_review_sweep('00000000-0000-4000-8000-0000000000aa', 200) - 'at' AS n_a \gset
SELECT pg_temp.state() AS n_a_state \gset
ROLLBACK;
SELECT pg_temp.ok((:'n_all')::jsonb = (:'p_all')::jsonb, 'p_user NULL: same counts as the parent: ' || :'n_all');
SELECT pg_temp.ok((:'n_all_state')::jsonb = (:'p_all_state')::jsonb, 'p_user NULL: same review rows and re-arm queue as the parent');
SELECT pg_temp.ok((:'n_a')::jsonb = (:'p_a')::jsonb, 'user A: same counts as the parent: ' || :'n_a');
SELECT pg_temp.ok((:'n_a_state')::jsonb = (:'p_a_state')::jsonb, 'user A: same review rows and re-arm queue as the parent');
SELECT pg_temp.ok((SELECT count(*) FROM capture_set_review WHERE status = 'open') = 14, 'rolled back: fixture intact');

-- ===== replay, revert
\i supabase/migrations/20261203115500_capture_review_sweep_photo_map.sql
RESET lock_timeout; RESET statement_timeout;
BEGIN;
SELECT pg_temp.ok((capture_set_review_sweep(NULL, 200) - 'at') = (:'p_all')::jsonb, 'replay: same body, same counts');
ROLLBACK;
\i supabase/sql/revert_20261203115500_capture_review_sweep_photo_map.sql
RESET lock_timeout; RESET statement_timeout;
SELECT pg_temp.ok((SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.capture_set_review_sweep(uuid,integer)'::regprocedure)
                  = 'e569895db14709dd55e98b3061dc538e', 'revert: the parent body by md5');
\echo 'capture review sweep photo map contract passed'

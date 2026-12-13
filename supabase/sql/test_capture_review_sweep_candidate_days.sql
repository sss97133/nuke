-- From the repo root: scripts/ci/run-db-contracts.sh test_capture_review_sweep_candidate_days.sql
-- The PG17 harness uses a local socket or, with --ci-service, localhost TCP.
\set ON_ERROR_STOP on
SET client_min_messages = warning;
\set sweep_ci false
\getenv sweep_ci CI
SELECT current_database() = 'dm_refinement_capture_review_sweep_candidate_days'
   AND to_regclass('public.vehicle_images') IS NULL
   AND (inet_server_addr() IS NULL OR (:'sweep_ci' = 'true' AND :'HOST' = 'localhost'))
   AS sweep_disposable \gset
\if :sweep_disposable
\else
  DO $$ BEGIN RAISE EXCEPTION 'requires an empty local capture review sweep contract database'; END $$;
\endif

-- Reuse the coverage, resolution, cross-owner, filing and queue fixture. Its
-- last step reverts the photo map. Restore it and replace its stub day gate.
\i supabase/sql/test_capture_review_sweep_photo_map.sql
\i supabase/migrations/20261203115500_capture_review_sweep_photo_map.sql
RESET lock_timeout;
RESET statement_timeout;
-- Expose the local fixture through a projection of the columns used by both functions.
ALTER TABLE public.vehicle_images RENAME TO fixture_photos;
ALTER TABLE public.fixture_photos
  ADD source text DEFAULT 'capture_relay_ios', ADD exif_data jsonb DEFAULT '{}',
  ADD image_url text DEFAULT 'fixture', ADD created_at timestamptz DEFAULT '-infinity',
  ADD is_duplicate boolean, ADD is_superseded boolean, ADD is_sensitive boolean, ADD vision_gate_status text;
CREATE VIEW public.vehicle_images WITH (security_invoker = true) AS
  SELECT * FROM public.fixture_photos;
REVOKE ALL ON public.vehicle_images FROM PUBLIC, anon, authenticated;
CREATE TABLE public.capture_landing_chunks(id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid,
  t_from timestamptz, t_to timestamptz, run_id uuid DEFAULT gen_random_uuid(), state text, dry boolean,
  created_at timestamptz, updated_at timestamptz);
CREATE TABLE public.capture_set_candidates(run_id uuid, image_ids uuid[]);
CREATE TABLE public.capture_admit_uploads_prev_defs(saved_at timestamptz);
INSERT INTO public.capture_admit_uploads_prev_defs VALUES ('-infinity');
CREATE FUNCTION public.capture_set_photo_sources() RETURNS text[] LANGUAGE sql IMMUTABLE AS
  $$ SELECT ARRAY['capture_relay_ios'] $$;
CREATE FUNCTION public.capture_set_photo_admits(text, uuid, jsonb) RETURNS boolean LANGUAGE sql IMMUTABLE AS
  $$ SELECT $1 = ANY(public.capture_set_photo_sources()) OR ($1 = 'user_upload' AND $3 ? 'DateTimeOriginal') $$;
\i supabase/sql/revert_20261113120900_capture_replan_unseen_admitted.sql
\i supabase/migrations/20261113120900_capture_replan_unseen_admitted.sql
REVOKE ALL ON FUNCTION public.capture_set_review_sweep(uuid,integer), public.capture_day_replan_state(uuid,date)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.capture_set_review_sweep(uuid,integer), public.capture_day_replan_state(uuid,date)
  TO service_role;

\set a '00000000-0000-4000-8000-0000000000aa'
\set b '00000000-0000-4000-8000-0000000000bb'
\set pass '00000000-0000-4000-8000-00000000f001'
\set fail '00000000-0000-4000-8000-00000000f002'
BEGIN;
-- Day 8 ends at 07:00 UTC after spring forward. Non-chronological, mixed
-- timestamps require min(taken_at). Day 18 has no reviews at all.
INSERT INTO fixture_photos(id,user_id,taken_at) VALUES
  (pg_temp.img(30), :'a', '2026-03-09 07:00+00'), (pg_temp.img(31), :'a', '2026-03-09 06:59:59+00'),
  (pg_temp.img(32), :'a', NULL), (pg_temp.img(33), :'b', NULL),
  (pg_temp.img(34), :'a', '2026-03-19 06:59:59+00'),
  (pg_temp.img(35), :'b', NULL), (pg_temp.img(36), :'a', NULL), (pg_temp.img(37), :'a', NULL);
INSERT INTO capture_set_review(user_id,set_key,image_ids,created_at)
VALUES (:'a','dst',ARRAY[pg_temp.img(30),pg_temp.img(32),pg_temp.img(31)],now()-interval '3 days');
INSERT INTO fixture_photos(id,user_id,taken_at)
SELECT pg_temp.img(40+d), :'a', (make_date(2026,3,d) + time '18:00') AT TIME ZONE 'UTC'
FROM unnest(ARRAY[14,15,16,17,19,20]) d;
INSERT INTO capture_set_review(user_id,set_key,image_ids,created_at)
SELECT :'a','set-'||d,ARRAY[pg_temp.img(40+d)],now()-interval '3 days'
FROM unnest(ARRAY[14,15,16,17,19,20]) d;
-- A second open row raises the day 19 watermark exactly to the filing time.
INSERT INTO capture_set_review(user_id,set_key,image_ids,created_at)
VALUES (:'a','later',ARRAY[pg_temp.img(59)],now()-interval '1 day');
INSERT INTO capture_set_rescore_queue(user_id,day,done_at,reasons)
VALUES (:'a','2026-03-20',now()-interval '1 day','[]');

INSERT INTO fixture_photos(id,user_id,taken_at,source,exif_data,is_sensitive,created_at)
SELECT pg_temp.img(60+d), :'a', (make_date(2026,3,d) + time '19:00') AT TIME ZONE 'UTC', 'user_upload',
       jsonb_build_object('DateTimeOriginal','fixture','capture_clock',jsonb_build_object('at',now())),
       d=16, CASE WHEN d=17 THEN now() ELSE '-infinity'::timestamptz END
FROM generate_series(15,17) d;
INSERT INTO capture_landing_chunks(user_id,t_from,t_to,state,created_at,updated_at)
SELECT :'a', dt::timestamp AT TIME ZONE 'America/Los_Angeles', (dt+1)::timestamp AT TIME ZONE 'America/Los_Angeles',
       CASE WHEN d=9 THEN 'awaiting_gate' ELSE 'gate_failed' END, now()-interval '4 days',
       CASE WHEN d BETWEEN 14 AND 17 THEN now()-interval '1 day' END
FROM unnest(ARRAY[4,8,9,10,14,15,16,17,18]) d, LATERAL (SELECT make_date(2026,3,d) dt) x;
INSERT INTO capture_landing_chunks(user_id,t_from,t_to,state,created_at,dry)
VALUES (:'a','2026-03-08 08:00+00','2026-03-09 07:00+00','planned',now(),true);

-- Days 14-17 have a filing newer than the review but exactly at refusal.
-- Only a newly eligible unseen photo (15) or a new arrival (17) unblocks.
INSERT INTO fixture_photos(id,user_id)
SELECT pg_temp.img(80+d), :'a' FROM unnest(ARRAY[14,15,16,17,19,20]) d;
INSERT INTO capture_set_links(run_id,image_id,vehicle_id,set_key,created_at)
SELECT :'pass', pg_temp.img(80+d), pg_temp.img(200+d), 'set-'||d, now()-interval '1 day'
FROM unnest(ARRAY[14,15,16,17,19,20]) d;
INSERT INTO capture_set_links(run_id,image_id,vehicle_id,set_key,created_at,reverted_at) VALUES
  (:'pass',pg_temp.img(32),pg_temp.img(201),'dst',now()-interval '1 day',NULL),
  (:'pass',pg_temp.img(33),pg_temp.img(202),'kb',now(),NULL),
  (:'pass',pg_temp.img(34),pg_temp.img(203),'day-only',now(),NULL),
  (:'pass',pg_temp.img(35),pg_temp.img(204),'set-14',now(),NULL),
  (:'fail',pg_temp.img(36),pg_temp.img(205),'set-14',now(),NULL),
  (:'pass',pg_temp.img(37),pg_temp.img(206),'set-14',now(),now());

-- Unrelated open days must never reach the gate or its photo lookups.
INSERT INTO fixture_photos(id,user_id,taken_at)
SELECT pg_temp.img(1000+i), :'a', '2000-01-01 18:00+00'::timestamptz+i*interval '1 day' FROM generate_series(1,1000) i;
INSERT INTO capture_set_review(user_id,set_key,image_ids,created_at)
SELECT :'a','noise-'||i,ARRAY[pg_temp.img(1000+i)],now()-interval '10 days' FROM generate_series(1,1000) i;
COMMIT;
ANALYZE fixture_photos;
ANALYZE capture_set_review;

-- Count work instead of depending on wall time. Read counters as deltas
-- because the same backend can retain activity after a rollback.
SET track_functions = 'pl';
CREATE FUNCTION pg_temp.probe() RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE n bigint;
BEGIN
  SELECT seq_tup_read + idx_tup_fetch INTO n FROM pg_stat_xact_user_tables WHERE relname='fixture_photos';
  PERFORM pg_temp.ok(public.capture_day_replan_state('00000000-0000-4000-8000-0000000000aa','2026-03-14')
                     ->>'reason' = 'refused_no_new_evidence', 'refusal clock, user, gate and reversion');
  RETURN (SELECT seq_tup_read + idx_tup_fetch - n FROM pg_stat_xact_user_tables WHERE relname='fixture_photos');
END $$;

CREATE FUNCTION pg_temp.gates(u uuid) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_object_agg(d,public.capture_day_replan_state(u,make_date(2026,3,d)))
  FROM generate_series(1,20) d $$;
CREATE FUNCTION pg_temp.calls() RETURNS bigint LANGUAGE sql AS $$
  SELECT coalesce(pg_stat_get_xact_function_calls('public.capture_day_replan_state(uuid,date)'::regprocedure),0) $$;
CREATE FUNCTION pg_temp.permissions() RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_agg(jsonb_build_array(oid,proowner,proacl,prosecdef,provolatile,proconfig) ORDER BY oid)
  FROM pg_proc WHERE oid IN ('public.capture_day_replan_state(uuid,date)'::regprocedure,
                           'public.capture_set_review_sweep(uuid,integer)'::regprocedure) $$;

SELECT pg_temp.permissions() AS perms, pg_temp.gates(:'a') AS gates \gset
SELECT pg_temp.ok(:'gates'::jsonb #>> '{18,new_anchor}'='true','same-day filing with no open review');
SELECT pg_temp.probe() AS old_reads \gset
BEGIN;
SELECT pg_temp.calls() AS n \gset
SELECT public.capture_set_review_sweep(NULL,200) - 'at' AS expected \gset
SELECT pg_temp.calls() - :n AS old_calls, pg_temp.state() AS expected_state \gset
ROLLBACK;
BEGIN;
SELECT public.capture_set_review_sweep(:'a',3) - 'at' AS limited \gset
SELECT pg_temp.state() AS limited_state \gset
ROLLBACK;

\i supabase/migrations/20261213032337_capture_review_sweep_candidate_days.sql
\i supabase/migrations/20261213032337_capture_review_sweep_candidate_days.sql
SELECT pg_temp.ok(pg_temp.permissions()=:'perms'::jsonb,'replay preserves OIDs, owner, ACLs, volatility and search paths');
SELECT pg_temp.ok(pg_temp.gates(:'a')=:'gates'::jsonb,'same full gate results, including evidence flags and refusal clocks');
SELECT pg_temp.probe() AS new_reads \gset
SELECT pg_temp.ok(:new_reads BETWEEN 1 AND 50,'refused day must skip the thousand unrelated review photos');
BEGIN;
SELECT pg_temp.calls() AS n \gset
SELECT public.capture_set_review_sweep(NULL,200) AS actual \gset
SELECT pg_temp.calls() - :n AS new_calls \gset
SELECT pg_temp.ok(:new_calls=8,'only eight days have a fresh related filing and no pending work');
SELECT pg_temp.ok(:'actual'::jsonb - 'at'=:'expected'::jsonb AND (:'actual'::jsonb->>'at')::timestamptz=now()
                  AND pg_temp.state()=:'expected_state'::jsonb,'same resolutions, uncovered evidence, queue and counts');
SELECT pg_temp.ok((SELECT array_agg(day ORDER BY day) FROM capture_set_rescore_queue
                    WHERE user_id=:'a' AND reasons=jsonb_build_array(jsonb_build_object('new_anchors',now())))
                  = ARRAY['2026-03-04','2026-03-08','2026-03-10','2026-03-15','2026-03-17']::date[],
                  'vehicle, session, day, recovered clock, new arrival');
SELECT pg_temp.ok((public.capture_set_review_sweep(NULL,200)->>'rearmed')::int=0,'pending work stays pending');
ROLLBACK;
BEGIN;
SELECT pg_temp.ok(public.capture_set_review_sweep(:'b',200)->>'rearmed'='0','other photographer has pending work');
SELECT pg_temp.ok(public.capture_set_review_sweep(:'a',3)-'at'=:'limited'::jsonb AND :'limited'::jsonb->>'rearmed'='3',
                  'blocked days do not consume the limit');
SELECT pg_temp.ok(pg_temp.state()=:'limited_state'::jsonb,'same scoped oldest-first queue and reviews');
ROLLBACK;
\echo 'Day gate calls' :old_calls '->' :new_calls ', refused-day photo tuples read' :old_reads '->' :new_reads
\echo 'capture review sweep candidate days contract passed'

-- Empty disposable PG17 only. Source fixtures are views; only synthetic
-- predictions and their test receipts are writable.
\set ON_ERROR_STOP on
DO $$ BEGIN
 IF current_database() NOT LIKE 'dm_refinement_%' OR current_setting('server_version_num')::int / 10000<>17
   OR to_regclass('public.hammer_predictions') IS NOT NULL THEN RAISE EXCEPTION 'Requires an empty disposable PG17 database'; END IF;
END $$;
SET statement_timeout='10s';
DO $$ BEGIN
 IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
 IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
 IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;

CREATE VIEW public.vehicles AS SELECT * FROM (VALUES
 ('99999999-0000-4000-8000-000000000101'::uuid,'https://bringatrailer.com/listing/episode-a'),
 ('99999999-0000-4000-8000-000000000103'::uuid,'https://bringatrailer.com/listing/episode-legacy')
) v(id,listing_url);
CREATE VIEW public.auction_events AS SELECT * FROM (VALUES
 ('99999999-0000-4000-8000-000000000201'::uuid,'99999999-0000-4000-8000-000000000101'::uuid,'bat','https://bringatrailer.com/listing/episode-a','2026-10-09 12:00+00'::timestamptz,'sold',40000::numeric,now()),
 ('99999999-0000-4000-8000-000000000202'::uuid,'99999999-0000-4000-8000-000000000101'::uuid,'bat','https://bringatrailer.com/listing/episode-b','2026-10-09 12:00+00'::timestamptz,'sold',50000::numeric,now()),
 ('99999999-0000-4000-8000-000000000203'::uuid,'99999999-0000-4000-8000-000000000103'::uuid,'bat','https://bringatrailer.com/listing/episode-legacy','2026-10-09 12:00+00'::timestamptz,'sold',40000::numeric,now())
) e(id,vehicle_id,source,source_url,auction_end_date,outcome,winning_bid,updated_at);
CREATE VIEW public.vehicle_observations AS SELECT NULL::uuid vehicle_id,NULL::text source_url,NULL::text extraction_method,NULL::jsonb structured_data WHERE false;
CREATE VIEW public.monitored_auctions AS SELECT NULL::text external_auction_id,NULL::uuid vehicle_id,NULL::jsonb stream_state WHERE false;
CREATE TABLE public.hammer_predictions AS SELECT * FROM (VALUES
 ('99999999-0000-4000-8000-000000000301'::uuid,'99999999-0000-4000-8000-000000000101'::uuid,'{"source_event_id":"99999999-0000-4000-8000-000000000201","source_listing_url":"https://bringatrailer.com/listing/episode-a","source_identity_basis":"canonical_event_url_match"}'::text),
 ('99999999-0000-4000-8000-000000000302'::uuid,'99999999-0000-4000-8000-000000000101'::uuid,'{"source_event_id":"99999999-0000-4000-8000-000000000202","source_listing_url":"https://bringatrailer.com/listing/episode-a","source_identity_basis":"canonical_event_url_match"}'::text),
 ('99999999-0000-4000-8000-000000000303'::uuid,'99999999-0000-4000-8000-000000000101'::uuid,'{"source_event_id":"99999999-0000-4000-8000-000000000201","source_listing_url":"https://bringatrailer.com/listing/episode-b","source_identity_basis":"canonical_event_url_match"}'::text),
 ('99999999-0000-4000-8000-000000000304'::uuid,'99999999-0000-4000-8000-000000000101'::uuid,'{"source_event_id":"invalid","source_listing_url":"https://bringatrailer.com/listing/episode-a","source_identity_basis":"canonical_event_url_match"}'::text),
 ('99999999-0000-4000-8000-000000000305'::uuid,'99999999-0000-4000-8000-000000000101'::uuid,'{"source_event_id":"99999999-0000-4000-8000-000000000201","source_listing_url":"https://bringatrailer.com/listing/episode-a","source_identity_basis":"unsupported"}'::text),
 ('99999999-0000-4000-8000-000000000306'::uuid,'99999999-0000-4000-8000-000000000101'::uuid,'{"source_event_id":"99999999-0000-4000-8000-000000000201","source_listing_url":"https://bringatrailer.com/listing/episode-a","source_identity_basis":"retained_native_current_episode"}'::text),
 ('99999999-0000-4000-8000-000000000307'::uuid,'99999999-0000-4000-8000-000000000103'::uuid,'{"grade":"A"}'::text),
 ('99999999-0000-4000-8000-000000000308'::uuid,'99999999-0000-4000-8000-000000000101'::uuid,'{"source_event_id":"invalid"'::text)
) p(id,vehicle_id,notes);
ALTER TABLE public.hammer_predictions
 ADD COLUMN model_version integer NOT NULL DEFAULT 33,
 ADD COLUMN predicted_at timestamptz NOT NULL DEFAULT '2026-10-09 10:00+00',
 ADD COLUMN hours_remaining numeric DEFAULT 2, ADD COLUMN current_bid numeric NOT NULL DEFAULT 30000,
 ADD COLUMN predicted_low numeric DEFAULT 35000, ADD COLUMN predicted_hammer numeric NOT NULL DEFAULT 42000,
 ADD COLUMN predicted_high numeric DEFAULT 55000, ADD COLUMN scored_at timestamptz,
 ADD COLUMN actual_hammer numeric, ADD COLUMN auction_event_id uuid, ADD COLUMN lot_outcome text,
 ADD COLUMN lot_close_at timestamptz, ADD COLUMN lot_close_basis text,
 ADD COLUMN prediction_error_pct numeric, ADD COLUMN prediction_error_usd numeric;
CREATE TABLE public.write_receipts(tbl text,op text,rows integer,writer text,db_role text,app_name text,txid bigint);

\ir fixtures/grade_hammer_predictions_original_function.sql
REVOKE ALL ON FUNCTION public.grade_hammer_predictions_by_lot(integer,bigint) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.grade_hammer_predictions_by_lot(integer,bigint) TO service_role;
\ir ../migrations/20261128160002_grade_source_bound_episodes.sql
DO $$ BEGIN
 IF md5((SELECT prosrc FROM pg_proc WHERE oid='public.grade_hammer_predictions_by_lot(integer,bigint)'::regprocedure))
   IS DISTINCT FROM '4c56d3944ea92eac4c60b886b0385ce5' THEN RAISE EXCEPTION 'Fixture differs from the live grader'; END IF;
END $$;
CREATE TEMP TABLE before_acl AS SELECT proacl,proconfig,prosecdef FROM pg_proc
 WHERE oid='public.grade_hammer_predictions_by_lot(integer,bigint)'::regprocedure;
\ir ../migrations/20261128193001_grade_canonical_episode_inputs.sql
\ir ../migrations/20261128193001_grade_canonical_episode_inputs.sql
DO $$ BEGIN
 IF EXISTS (SELECT * FROM before_acl EXCEPT SELECT proacl,proconfig,prosecdef FROM pg_proc
   WHERE oid='public.grade_hammer_predictions_by_lot(integer,bigint)'::regprocedure)
   OR NOT has_function_privilege('service_role','public.grade_hammer_predictions_by_lot(integer,bigint)','EXECUTE')
   OR has_function_privilege('anon','public.grade_hammer_predictions_by_lot(integer,bigint)','EXECUTE')
   OR has_function_privilege('authenticated','public.grade_hammer_predictions_by_lot(integer,bigint)','EXECUTE')
 THEN RAISE EXCEPTION 'Grader access or execution settings changed'; END IF;
END $$;

SELECT public.grade_hammer_predictions_by_lot(1000,0)->>'written' AS written;
DO $$ BEGIN
 IF NOT EXISTS(SELECT FROM public.hammer_predictions WHERE id='99999999-0000-4000-8000-000000000301'
   AND auction_event_id='99999999-0000-4000-8000-000000000201' AND actual_hammer=40000 AND lot_outcome='sold')
 THEN RAISE EXCEPTION 'Matching canonical receipt did not grade to its exact event'; END IF;
 IF EXISTS(SELECT FROM public.hammer_predictions WHERE id IN
  ('99999999-0000-4000-8000-000000000302','99999999-0000-4000-8000-000000000303','99999999-0000-4000-8000-000000000304',
   '99999999-0000-4000-8000-000000000305','99999999-0000-4000-8000-000000000308')
   AND (auction_event_id IS NOT NULL OR actual_hammer IS NOT NULL OR scored_at IS NOT NULL))
 THEN RAISE EXCEPTION 'Wrong, malformed or unsupported receipt was graded'; END IF;
 IF NOT EXISTS(SELECT FROM public.hammer_predictions WHERE id='99999999-0000-4000-8000-000000000306'
   AND auction_event_id='99999999-0000-4000-8000-000000000201')
   OR NOT EXISTS(SELECT FROM public.hammer_predictions WHERE id='99999999-0000-4000-8000-000000000307'
   AND auction_event_id='99999999-0000-4000-8000-000000000203')
 THEN RAISE EXCEPTION 'Existing source or legacy grading changed'; END IF;
END $$;
SELECT 'canonical event receipt and existing refusal semantics PASS' AS result;

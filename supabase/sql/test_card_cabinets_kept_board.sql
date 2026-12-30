-- scripts/ci/run-db-contracts.sh test_card_cabinets_kept_board.sql
-- Fresh PG17 only. The cases menu answers from the kept board with the answer the count gave, a car made private leaves it
-- at once without a look at any car, and a board nobody refreshed is not believed.
\set ON_ERROR_STOP on
SET client_min_messages = warning;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
CREATE FUNCTION public.ok(what text, passed boolean) RETURNS text LANGUAGE plpgsql AS
$$ BEGIN IF passed IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %', what; END IF; RETURN 'ok: ' || what; END $$;
CREATE FUNCTION public.car(n integer) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT md5(n::text)::uuid $$;

CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigserial PRIMARY KEY, jobname text UNIQUE, schedule text, command text);
CREATE FUNCTION cron.schedule(n text, s text, c text) RETURNS bigint LANGUAGE sql AS
$$ INSERT INTO cron.job (jobname, schedule, command) VALUES (n, s, c) RETURNING jobid $$;
CREATE FUNCTION cron.alter_job(job_id bigint, schedule text DEFAULT NULL) RETURNS void LANGUAGE sql AS
$$ UPDATE cron.job j SET schedule = coalesce(alter_job.schedule, j.schedule) WHERE j.jobid = alter_job.job_id $$;
CREATE FUNCTION cron.unschedule(i bigint) RETURNS boolean LANGUAGE sql AS $$ DELETE FROM cron.job WHERE jobid = i RETURNING true $$;
CREATE TABLE public.registered (jobname text PRIMARY KEY, max_ms integer, per_hour integer, status text NOT NULL DEFAULT 'active',
  paused_at timestamptz, budget_set_at timestamptz DEFAULT clock_timestamp());
CREATE VIEW public.job_registry AS SELECT * FROM public.registered;
CREATE FUNCTION public.job_registry_register(p_jobname text, p_owner text, p_purpose text, p_max_runtime_ms integer,
  p_max_runs_per_hour integer, p_max_failure_rate numeric, p_failure_window interval, p_max_daily_db_share numeric,
  p_budget_basis text, p_actor text, p_failure_is_signal boolean DEFAULT false, p_min_runs_for_rate integer DEFAULT 3,
  p_defined_in text DEFAULT NULL) RETURNS void LANGUAGE sql AS
$$ INSERT INTO public.registered (jobname, max_ms, per_hour) VALUES (p_jobname, p_max_runtime_ms, p_max_runs_per_hour) $$;
CREATE FUNCTION public.job_registry_set_budget(p_jobname text, p_max_runtime_ms integer, p_max_runs_per_hour integer,
  p_max_failure_rate numeric, p_failure_window interval, p_max_daily_db_share numeric, p_budget_basis text, p_actor text,
  p_failure_is_signal boolean DEFAULT NULL, p_min_runs_for_rate integer DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS
$$ BEGIN
  UPDATE public.registered SET max_ms = p_max_runtime_ms, per_hour = p_max_runs_per_hour, budget_set_at = clock_timestamp() WHERE jobname = p_jobname;
  IF NOT FOUND THEN RAISE EXCEPTION 'job % is not registered', p_jobname; END IF;
END $$;

-- As on production: only a paused job resumes, and one the governor paused only with a budget set after the pause.
CREATE FUNCTION public.job_governor_resume(p_jobname text, p_actor text, p_reason text) RETURNS void LANGUAGE plpgsql AS
$$ BEGIN
  IF length(btrim(coalesce(p_reason, ''))) < 10 THEN RAISE EXCEPTION 'a reason is required'; END IF;
  UPDATE public.registered SET status = 'active', paused_at = NULL
   WHERE jobname = p_jobname AND status <> 'active' AND NOT (status = 'paused_by_governor' AND budget_set_at <= paused_at);
  IF NOT FOUND THEN RAISE EXCEPTION 'job % cannot resume', p_jobname; END IF;
END $$;

CREATE TABLE public.vehicles (id uuid PRIMARY KEY, is_public boolean DEFAULT true, deleted_at timestamptz);
CREATE TABLE public.vehicle_card_cohort (vehicle_id uuid REFERENCES public.vehicles, cabinet smallint, as_of timestamptz);
CREATE TABLE public.auction_events (vehicle_id uuid REFERENCES public.vehicles, duplicate_of uuid, auction_end_date timestamptz);
CREATE TABLE public.classified_asks_live (vehicle_id uuid REFERENCES public.vehicles, seen_at timestamptz, live_until timestamptz);
CREATE TABLE public.card_dress_tiers (cabinet smallint, cabinet_label text, tier_key text, min_points smallint);
CREATE TABLE public.vehicle_card_face_fold (vehicle_id uuid PRIMARY KEY);
\set hook `sed -n '/^CREATE OR REPLACE FUNCTION public.card_face_fold_forget()/,/^END $trg$;/p' supabase/migrations/20261203120500_card_face_fold.sql`
:hook
ALTER TABLE public.vehicles ENABLE ROW LEVEL SECURITY;
INSERT INTO public.card_dress_tiers VALUES (1, 'Top case', 'grail', 9), (2, 'Premium case', 'premium', 6), (3, 'Wall', 'standard', 3);
INSERT INTO public.vehicles (id) SELECT car(i) FROM generate_series(1, 9) i;
INSERT INTO public.vehicle_card_face_fold SELECT car(i) FROM generate_series(1, 3) i;
-- Cars 1 and 2 are live in case 1, car 3 is live and not shelved, cars 4 to 7 are asks: 4 and 5 in case 2, 6 unshelved, 7 last seen 5 days ago.
INSERT INTO public.vehicle_card_cohort VALUES (car(1), 1, now()), (car(1), 3, now() - interval '9 days'), (car(2), 1, now()),
  (car(4), 2, now()), (car(5), 2, now()), (car(7), 3, now());
INSERT INTO public.auction_events VALUES (car(1), NULL, now() + interval '1 day'), (car(2), NULL, now() + interval '2 days'),
  (car(3), NULL, now() + interval '3 days'), (car(8), NULL, now() - interval '1 hour');
INSERT INTO public.classified_asks_live SELECT car(i), now() - interval '1 hour', now() + interval '1 day' FROM generate_series(4, 6) i;
INSERT INTO public.classified_asks_live VALUES (car(7), now() - interval '5 days', now() + interval '1 day');

\set before `sed -n '/^CREATE OR REPLACE FUNCTION public.card_cabinets(/,/^\$fn\$;/p' supabase/migrations/20261224100000_auction_events_and_comments_follow_vehicle_visibility.sql`
:before
GRANT EXECUTE ON FUNCTION public.card_cabinets(integer, uuid[]) TO anon;
-- One line a caller can compare: case, label, live lots by car number, asks, in the order given.
CREATE FUNCTION public.menu(p_hours integer, p_ids uuid[]) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(format('%s %s %s[%s] %s', m.cabinet, m.cabinet_label, m.live,
           (SELECT string_agg(i::text, ',' ORDER BY i) FROM generate_series(1, 9) i WHERE car(i) = ANY (m.live_ids)), m.asks), ' | ' ORDER BY m.n)
    FROM public.card_cabinets(p_hours, p_ids) WITH ORDINALITY AS m(cabinet, cabinet_label, tier_key, live, asks, live_ids, n) $$;
GRANT EXECUTE ON FUNCTION public.menu(integer, uuid[]), public.ok(text, boolean), public.car(integer) TO anon;

SET ROLE anon;
SELECT public.menu(720, NULL) AS counted, public.menu(72, NULL) AS counted72, public.menu(720, ARRAY[car(4)]) AS mine \gset
RESET ROLE;
SELECT ok('fixture', :'counted' = '1 Top case 2[1,2] 0 | 2 Premium case 0[] 2 | 3 Wall 0[] 1 | 0 Not shelved yet 1[3] 1');

\ir ../migrations/20261230041500_card_cabinets_kept_board.sql
\ir ../migrations/20261230060000_card_cabinet_board_every_15_minutes.sql
\ir ../migrations/20261230070000_card_cabinets_read_six_rows.sql

SET ROLE anon;
SELECT ok('the ordinary call gives the answer the count gave', public.menu(720, NULL) = :'counted');
SELECT ok('called with nothing it is the same', (SELECT count(*) = 4 AND sum(asks) = 4 FROM public.card_cabinets()));
SELECT ok('another window still counts', public.menu(72, NULL) = :'counted72' AND :'counted72' <> :'counted');
SELECT ok('a caller''s own lots still count', public.menu(720, ARRAY[car(4)]) = :'mine' AND :'mine' LIKE '%2 Premium case 1[4] 2%');
RESET ROLE;

-- The board is what answers: a new ask shows when the job has run, not before.
INSERT INTO public.classified_asks_live VALUES (car(9), now(), now() + interval '1 day');
SET ROLE anon;
SELECT ok('phones read the board, not the asks', public.menu(720, NULL) = :'counted');
RESET ROLE;
SELECT ok('the job rewrites four rows', public.card_cabinet_board_keep() = 4);
SET ROLE anon;
SELECT ok('after the job the ask is in', public.menu(720, NULL) LIKE '%0 Not shelved yet 1[3] 2');
RESET ROLE;

-- A car made private or deleted leaves at once.
UPDATE public.vehicles SET is_public = false WHERE id = car(1);
UPDATE public.vehicles SET deleted_at = now() WHERE id = car(3);
SET ROLE anon;
SELECT ok('a private and a deleted car are gone before the job runs', public.menu(720, NULL) LIKE '1 Top case 1[2] 0 | %0 Not shelved yet 0[] 2');
RESET ROLE;
SELECT ok('and gone from the card fold, as before', (SELECT array_agg(vehicle_id) = ARRAY[car(2)] FROM public.vehicle_card_face_fold));
UPDATE public.vehicles SET is_public = true, deleted_at = NULL;
SELECT ok('public again, back with the next count', public.card_cabinet_board_keep() = 4);

-- The ordinary call looks up no car: it answers with the table of cars out of reach.
ALTER TABLE public.vehicles RENAME TO vehicles_away;
SET ROLE anon;
SELECT ok('the ordinary call looks up no car', public.menu(720, NULL) LIKE '1 Top case 2[1,2] 0 | %0 Not shelved yet 1[3] 2');
RESET ROLE;
ALTER TABLE public.vehicles_away RENAME TO vehicles;

-- Hiding a car does not wait while the job writes the board: this session holds the rows, another hides car 2.
\setenv PGHOST :HOST
\setenv PGPORT :PORT
\setenv PGUSER :USER
\setenv PGDATABASE :DBNAME
BEGIN;
SELECT count(*) FROM (SELECT 1 FROM public.card_cabinet_board FOR UPDATE) held \gset
\! psql -X -q -c "SET lock_timeout = '1s'; UPDATE public.vehicles SET is_public = false WHERE id = md5('2')::uuid" >/dev/null 2>&1
COMMIT;
SELECT ok('hiding a car never waits on the menu', (SELECT is_public = false FROM public.vehicles WHERE id = car(2)));
UPDATE public.vehicles SET is_public = true WHERE id = car(2);
SELECT public.card_cabinet_board_keep() \gset

-- A board nobody refreshed is not believed, and an empty one is counted.
INSERT INTO public.classified_asks_live VALUES (car(8), now(), now() + interval '1 day');
UPDATE public.card_cabinet_board SET as_of = now() - interval '47 minutes';
SET ROLE anon;
SELECT ok('two missed runs and the board still answers', public.menu(720, NULL) LIKE '%0 Not shelved yet 1[3] 2');
RESET ROLE;
UPDATE public.card_cabinet_board SET as_of = now() - interval '51 minutes';
SET ROLE anon;
SELECT ok('after 50 minutes the reader counts for itself', public.menu(720, NULL) LIKE '%0 Not shelved yet 1[3] 3');
RESET ROLE;
DELETE FROM public.card_cabinet_board;
SET ROLE anon;
SELECT ok('so does an empty board', public.menu(720, NULL) LIKE '%0 Not shelved yet 1[3] 3');
RESET ROLE;

-- A case taken out of the ladder leaves the board.
SELECT public.card_cabinet_board_keep();
DELETE FROM public.card_dress_tiers WHERE cabinet = 3;
SELECT ok('three cases are kept', public.card_cabinet_board_keep() = 3);
SELECT ok('a case that is gone leaves', (SELECT array_agg(cabinet ORDER BY cabinet) = '{0,1,2}' FROM public.card_cabinet_board));

-- Who can do what, and the job.
SELECT ok('phones read only card_cabinets',
  has_function_privilege('anon', 'public.card_cabinets(integer,uuid[])', 'EXECUTE')
  AND NOT has_function_privilege('anon', 'public.card_cabinets_count(integer,uuid[])', 'EXECUTE')
  AND NOT has_function_privilege('anon', 'public.card_cabinet_board_keep()', 'EXECUTE')
  AND NOT has_function_privilege('authenticated', 'public.card_cabinet_board_keep()', 'EXECUTE')
  AND NOT has_table_privilege('anon', 'public.card_cabinet_board', 'SELECT')
  AND NOT has_table_privilege('authenticated', 'public.card_cabinet_board', 'SELECT'));
SELECT ok('one job, registered for what it runs', (SELECT count(*) = 1 FROM cron.job WHERE jobname = 'card-cabinet-board'
  AND schedule = '2-59/15 * * * *'
  AND command = 'SET statement_timeout = ''60s''; SELECT public.card_cabinet_board_keep()') AND (SELECT per_hour = 4 FROM public.registered WHERE jobname = 'card-cabinet-board'));

-- The governor paused it for runs of the old schedule; the next migration resumes it. One paused by hand is left alone, and running
-- it again on an active job changes nothing.
UPDATE public.registered SET status = 'paused_by_human', paused_at = clock_timestamp() WHERE jobname = 'card-cabinet-board';
\ir ../migrations/20261230061500_card_cabinet_board_resume.sql
SELECT ok('a job paused by hand stays paused', (SELECT status = 'paused_by_human' FROM public.registered WHERE jobname = 'card-cabinet-board'));
UPDATE public.registered SET status = 'paused_by_governor', paused_at = clock_timestamp() WHERE jobname = 'card-cabinet-board';
\ir ../migrations/20261230061500_card_cabinet_board_resume.sql
SELECT ok('a job the governor paused runs again, on four an hour',
  (SELECT status = 'active' AND paused_at IS NULL AND per_hour = 4 AND max_ms = 45000 FROM public.registered WHERE jobname = 'card-cabinet-board'));
\ir ../migrations/20261230061500_card_cabinet_board_resume.sql
SELECT ok('an active job is left alone', (SELECT status = 'active' FROM public.registered WHERE jobname = 'card-cabinet-board'));

-- A car hidden while the job counts: the count still holds cars 2 and 3, hidden since. Case 3 then has no lot left.
CREATE OR REPLACE FUNCTION public.card_cabinets_count(p_hours integer DEFAULT 720, p_live_ids uuid[] DEFAULT NULL::uuid[])
 RETURNS TABLE(cabinet smallint, cabinet_label text, tier_key text, live integer, asks integer, live_ids uuid[]) LANGUAGE sql STABLE AS
$$ VALUES (1::smallint, 'Top case', 'grail', 2, 0, ARRAY[car(1), car(2)]), (3::smallint, 'Wall', 'standard', 1, 5, ARRAY[car(3)]) $$;
UPDATE public.vehicles SET is_public = false WHERE id IN (car(2), car(3));
SELECT ok('two cases are kept', public.card_cabinet_board_keep() = 2);
SET ROLE anon;
SELECT ok('a car hidden during the count is not on the menu', public.menu(720, NULL) = '1 Top case 1[1] 0 | 3 Wall 0[] 5');
RESET ROLE;

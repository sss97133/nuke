-- Isolated PostgreSQL 17 contract for 20261230095317_work_minutes_by_rule.sql: a work day's minutes follow his rule instead of the time
-- from its first photo to its last, and the row names the rule.
-- Fixture rows only, in a disposable database. The deriver, driver and refusal come from their own migrations, and the rollback file
-- supplies the bodies that were live before this one, so the starting state is production's. -- ALLOW_RAW_TESTIMONY_WRITE
--   psql -X -v ON_ERROR_STOP=1 -d dm_refinement_work_minutes_rule -f supabase/sql/test_work_minutes_rule.sql
-- Sections: the rule; what applying it does to rows; the job fills them; whose photo; growing days; the other writers; the rollback.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
     OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.library_places') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty, disposable PG17 database named dm_refinement_*';
  END IF;
END $$;
SET TimeZone = 'UTC';
SET client_min_messages = notice;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
  RAISE NOTICE 'PASS %', label;
END $$;
CREATE FUNCTION pg_temp.k(n integer) RETURNS uuid LANGUAGE sql IMMUTABLE RETURN md5(n::text)::uuid;
CREATE FUNCTION pg_temp.refusal(statement text) RETURNS text LANGUAGE plpgsql AS $$ BEGIN
  EXECUTE statement; RETURN 'allowed';
EXCEPTION WHEN OTHERS THEN RETURN SQLSTATE; END $$;

\ir fixtures/library_career_map_base.sql
\ir ../migrations/20261230033000_library_place_names.sql

-- Live shapes (prod, 2026-12-30) of what the four writers touch.
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('request.role', true), '') $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
ALTER TABLE public.vehicles ADD COLUMN user_id uuid, ADD COLUMN owner_id uuid, ADD COLUMN uploaded_by uuid, ADD COLUMN deleted_at timestamptz,
  ADD COLUMN status text, ADD COLUMN merged_into_vehicle_id uuid;
ALTER TABLE public.work_sessions
  ADD COLUMN start_time timestamptz NOT NULL, ADD COLUMN end_time timestamptz NOT NULL, ADD COLUMN duration_minutes integer NOT NULL,
  ADD COLUMN image_count integer NOT NULL DEFAULT 0, ADD COLUMN status text DEFAULT 'in_progress', ADD COLUMN session_type text DEFAULT 'auto_detected',
  ADD COLUMN title text, ADD COLUMN work_description text, ADD COLUMN metadata jsonb, ADD COLUMN owner_confirmed_at timestamptz,
  ADD COLUMN owner_confirmed_by uuid, ADD COLUMN created_at timestamptz DEFAULT now(), ADD COLUMN updated_at timestamptz DEFAULT now(),
  ADD COLUMN confidence_score numeric, ADD COLUMN intent text, ADD COLUMN intent_source text,
  ADD COLUMN total_parts_cost numeric, ADD COLUMN total_labor_cost numeric, ADD COLUMN total_job_cost numeric,
  ADD FOREIGN KEY (user_id) REFERENCES auth.users (id) ON DELETE CASCADE;
CREATE UNIQUE INDEX idx_work_sessions_vehicle_start_time ON public.work_sessions (vehicle_id, start_time);
CREATE TABLE public.vehicle_images (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id),
  user_id uuid REFERENCES auth.users (id), documented_by_user_id uuid REFERENCES auth.users (id), source text, taken_at timestamptz,
  created_at timestamptz DEFAULT now(), is_superseded boolean DEFAULT false, is_duplicate boolean DEFAULT false, is_external boolean DEFAULT false,
  vision_gate_status text, ai_scan_metadata jsonb, image_vehicle_match_status text, work_session_id uuid REFERENCES public.work_sessions (id));
CREATE TABLE public.vehicle_contributors (vehicle_id uuid REFERENCES public.vehicles (id), user_id uuid, role text, status text);
CREATE TABLE public.vehicle_activity (vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles (id), last_work_session_at timestamptz, last_activity_at timestamptz, computed_at timestamptz DEFAULT now());
CREATE TABLE public.stack_substrates (substrate text PRIMARY KEY, declared_table text, declared_at timestamptz, declared_by text);
INSERT INTO public.stack_substrates (substrate) VALUES ('work day refused by the person');
CREATE FUNCTION public.vehicle_merge_terminal(p_vehicle_id uuid) RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT coalesce(merged_into_vehicle_id, id) FROM public.vehicles WHERE id = p_vehicle_id $$;
CREATE FUNCTION public.compute_vehicle_activity(p_vehicle uuid) RETURNS timestamptz LANGUAGE sql AS $$ SELECT NULL::timestamptz $$;
CREATE FUNCTION public.enqueue_vehicle_class_price_on_paper() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RETURN NULL; END $$;
SET check_function_bodies = off;
\ir ../migrations/20261204201500_vehicle_work_now.sql
\ir ../migrations/20261230073500_work_day_refusals.sql
\ir ../rollbacks/20261230095317_work_minutes_by_rule_down.sql
SELECT pg_temp.ok('the starting bodies are the live ones', (SELECT array_agg(md5(prosrc) ORDER BY proname) = ARRAY[
    '8f741198d3dd09948caea2cd8091e354', '3155909be280c28703cb7b3291cefe92', 'e6f1005eec1c48501fc3ff1c69ad1a10', 'fa16ed2ea4ad449cc5dfb11ed1d28578']
  FROM pg_proc WHERE pronamespace = 'public'::regnamespace
   AND proname IN ('derive_work_sessions', 'derive_work_sessions_due', 'record_work_session_testimony', 'recompute_worth_minutes')));

-- One line per session of a car: day, minutes, rule, photos.
CREATE FUNCTION pg_temp.car(n integer) RETURNS text LANGUAGE sql AS $$
  SELECT coalesce(string_agg(concat_ws(' ', to_char(w.session_date, 'MM-DD'), w.duration_minutes, coalesce(w.minutes_by, '-'), w.image_count), ', ' ORDER BY w.session_date, w.created_at, w.id), 'none')
    FROM public.work_sessions w WHERE w.vehicle_id = pg_temp.k(n) $$;
CREATE FUNCTION pg_temp.shoot(car integer, person integer, src text, VARIADIC at text[]) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.vehicle_images (vehicle_id, user_id, source, taken_at) SELECT pg_temp.k(car), pg_temp.k(person), src, a::timestamptz FROM unnest(at) a $$;
CREATE FUNCTION pg_temp.due() RETURNS integer LANGUAGE sql AS $$ SELECT (public.derive_work_sessions_due(40) ->> 'vehicles_due')::int $$;

INSERT INTO auth.users VALUES (pg_temp.k(1)), (pg_temp.k(2));
INSERT INTO public.vehicles (id, owner_id) SELECT pg_temp.k(n), pg_temp.k(1) FROM generate_series(101, 108) n;
-- Car 101, one UTC day: an evening in Las Vegas, a night, and the next morning.
SELECT pg_temp.shoot(101, 1, 'iphoto', '2026-03-10 00:10Z', '2026-03-10 00:20Z', '2026-03-10 00:40Z', '2026-03-10 16:00Z', '2026-03-10 16:30Z', '2026-03-10 17:10Z', '2026-03-10 18:00Z');
SELECT pg_temp.shoot(101, 1, 'iphoto', '2026-03-12 15:00Z');
-- Car 102: photos from his archive drive carry no account.
SELECT pg_temp.shoot(102, NULL, 'ssd_blast', '2026-03-10 15:00Z', '2026-03-10 15:20Z');
-- The old writer makes the days, span and all.
SELECT public.derive_work_sessions(pg_temp.k(101)), public.derive_work_sessions(pg_temp.k(102));
SELECT pg_temp.ok('before: the night is counted as work', (SELECT duration_minutes = 1070 FROM public.work_sessions WHERE vehicle_id = pg_temp.k(101) AND session_date = '2026-03-10'));
INSERT INTO public.work_sessions (id, user_id, vehicle_id, session_date, start_time, end_time, duration_minutes, image_count, status, session_type, metadata, owner_confirmed_at, total_labor_cost, created_at)
SELECT pg_temp.k(s.n), pg_temp.k(1), pg_temp.k(s.car), s.d, s.d + interval '1 hour', s.d + interval '1 hour' + make_interval(mins => s.span), s.m, 9, s.st, s.ty, s.meta, s.yes, s.usd, '2026-06-01'::timestamptz + make_interval(secs => s.n)
  FROM (VALUES
    (1, 103, date '2026-03-10', 900, 900, 'derived',       'capture_derived',   NULL::jsonb, NULL::timestamptz, NULL::numeric), -- its photos have left the car
    (2, 104, date '2026-03-10', 900, 900, 'derived',       'capture_derived',   NULL, timestamptz '2026-07-01', NULL),           -- he said yes to the day
    (3, 105, date '2026-03-10', 700, 120, 'completed',     'auto_detected',     '{"labor_minutes_recomputed_at": "x"}', NULL, 170),
    (4, 105, date '2026-03-11', 700, 55,  'auto_inferred', 'baseline_backfill', '{"derived_from": "compute_active_minutes_burst"}', NULL, NULL),
    (5, 105, date '2026-03-12', 700, 288, 'completed',     'auto_detected',     NULL, NULL, 400),                                 -- nobody recorded how
    (6, 106, date '2026-03-10', 840, 840, 'derived',       'capture_derived',   NULL, NULL, NULL),                                -- a merge left two on one day
    (7, 106, date '2026-03-10', 600, 600, 'derived',       'capture_derived',   NULL, NULL, NULL)
  ) s (n, car, d, span, m, st, ty, meta, yes, usd) WHERE s.n <> 7;
INSERT INTO public.work_sessions (id, user_id, vehicle_id, session_date, start_time, end_time, duration_minutes, image_count, status, session_type, created_at)
VALUES (pg_temp.k(7), pg_temp.k(1), pg_temp.k(106), '2026-03-10', '2026-03-10 02:00Z', '2026-03-10 12:00Z', 600, 9, 'derived', 'capture_derived', '2026-06-02');
SELECT pg_temp.shoot(104, 1, 'iphoto', '2026-03-10 15:00Z', '2026-03-10 15:30Z');
SELECT pg_temp.shoot(106, 1, 'iphoto', '2026-03-10 15:00Z', '2026-03-10 15:30Z');
CREATE TEMP TABLE before AS SELECT w.id, to_jsonb(w) - 'updated_at' AS row FROM public.work_sessions w;

\ir ../migrations/20261230095317_work_minutes_by_rule.sql

-- The rule ---------------------------------------------------------------------------------------------------------------
CREATE FUNCTION pg_temp.m(VARIADIC at text[]) RETURNS integer LANGUAGE sql AS $$ SELECT public.photo_burst_minutes(ARRAY(SELECT ('2026-03-10 ' || a || 'Z')::timestamptz FROM unnest(at) a)) $$;
SELECT pg_temp.ok('one photo is 15 minutes', pg_temp.m('15:00') = 15);
SELECT pg_temp.ok('a stretch counts its length plus 10', pg_temp.m('15:00', '15:40', '16:20') = 90);
SELECT pg_temp.ok('many photos in little time count 5 minutes each', pg_temp.m('15:00', '15:01', '15:02', '15:03') = 30);
SELECT pg_temp.ok('45 minutes apart is one stretch, 46 is two', pg_temp.m('15:00', '15:45') = 55 AND pg_temp.m('15:00', '15:46') = 30);
SELECT pg_temp.ok('order does not matter, an unknown time is skipped, no photo is no minutes',
  public.photo_burst_minutes(ARRAY['2026-03-10 15:40Z', NULL, '2026-03-10 15:00Z', '2026-03-10 16:20Z']::timestamptz[]) = 90
  AND public.photo_burst_minutes('{}') = 0 AND public.photo_burst_minutes(NULL) = 0);
SELECT pg_temp.ok('two photos in the same second are two photos', pg_temp.m('15:00', '15:00', '15:00') = 25);
SELECT pg_temp.ok('a day stops at 480', public.photo_burst_minutes(ARRAY(SELECT generate_series('2026-03-10 08:00Z'::timestamptz, '2026-03-10 20:00Z', '10 min'))) = 480);
SELECT pg_temp.ok('another gap can be asked for', public.photo_burst_minutes(ARRAY['2026-03-10 15:00Z', '2026-03-10 15:40Z']::timestamptz[], 30) = 30);

-- What applying it does to rows ------------------------------------------------------------------------------------------
SELECT pg_temp.ok('a span goes to 0 and nothing else on the row moves', (SELECT count(*) = 7 AND bool_and(w.duration_minutes = 0 AND w.minutes_by IS NULL
    AND to_jsonb(w) - 'updated_at' - 'minutes_by' - 'duration_minutes' = b.row - 'duration_minutes')
  FROM public.work_sessions w JOIN before b USING (id) WHERE w.session_type = 'capture_derived' AND w.status = 'derived'));
SELECT pg_temp.ok('other rows keep their minutes and name their rule where they said it',
  pg_temp.car(105) = '03-10 120 labor_photo_bursts 9, 03-11 55 photo_bursts 9, 03-12 288 - 9'
  AND (SELECT bool_and(to_jsonb(w) - 'updated_at' - 'minutes_by' = b.row) FROM public.work_sessions w JOIN before b USING (id) WHERE w.vehicle_id = pg_temp.k(105)));
SELECT pg_temp.ok('the deriver cannot store minutes without their rule', pg_temp.refusal($$UPDATE public.work_sessions SET duration_minutes = 900 WHERE id = md5('1')::uuid$$) = '23514');
SELECT pg_temp.ok('nor name a rule that does not exist', pg_temp.refusal($$UPDATE public.work_sessions SET minutes_by = 'span' WHERE id = md5('1')::uuid$$) = '23514');

-- The job fills them -----------------------------------------------------------------------------------------------------
SELECT pg_temp.ok('four cars are due: a row that does not name its rule, with that day''s photos still on the car', pg_temp.due() = 4);
SELECT pg_temp.ok('the evening and the morning count, the night does not', pg_temp.car(101) = '03-10 135 photo_bursts 7, 03-12 15 photo_bursts 1');
SELECT pg_temp.ok('the row still spans both', (SELECT start_time = '2026-03-10 00:10Z' AND end_time = '2026-03-10 18:00Z' FROM public.work_sessions WHERE vehicle_id = pg_temp.k(101) AND session_date = '2026-03-10'));
SELECT pg_temp.ok('a car with only drive photos is filled too, though they carry no account', pg_temp.car(102) = '03-10 30 photo_bursts 2');
SELECT pg_temp.ok('a day with no photo left stays 0 and is not asked about again', pg_temp.car(103) = '03-10 0 - 9');
SELECT pg_temp.ok('a day he said yes to gets its minutes and keeps the rest', pg_temp.car(104) = '03-10 40 photo_bursts 9'
  AND (SELECT to_jsonb(w) - 'updated_at' - 'minutes_by' - 'duration_minutes' = b.row - 'duration_minutes' FROM public.work_sessions w JOIN before b USING (id) WHERE w.id = pg_temp.k(2)));
SELECT pg_temp.ok('two rows on one day state its minutes once', pg_temp.car(106) = '03-10 40 photo_bursts 2, 03-10 0 - 9');
SELECT pg_temp.ok('nothing is due after that', pg_temp.due() = 0);
SELECT pg_temp.ok('and running a car again changes nothing', (SELECT bool_and((public.derive_work_sessions(pg_temp.k(n)) ->> 'sessions_refreshed')::int = 0
  AND (public.derive_work_sessions(pg_temp.k(n)) ->> 'sessions_created')::int = 0) FROM generate_series(101, 106) n));

-- Whose photo ------------------------------------------------------------------------------------------------------------
SELECT pg_temp.shoot(107, NULL, 'imessage_thread', '2026-03-10 15:00Z', '2026-03-10 15:20Z');
SELECT public.derive_work_sessions(pg_temp.k(107));
SELECT pg_temp.ok('a photo somebody sent him makes no work day for him', pg_temp.car(107) = 'none');
SELECT pg_temp.shoot(107, 1, 'imessage_thread', '2026-03-11 15:00Z');
SELECT pg_temp.shoot(107, NULL, 'imessage_thread', '2026-03-11 22:00Z');
INSERT INTO public.vehicle_images (vehicle_id, documented_by_user_id, source, taken_at) VALUES (pg_temp.k(107), pg_temp.k(2), 'iphoto', '2026-03-13 15:00Z');
SELECT public.derive_work_sessions(pg_temp.k(107));
SELECT pg_temp.ok('his own photo in a thread does, and only his counts', pg_temp.car(107) = '03-11 15 photo_bursts 1, 03-13 15 photo_bursts 1');
SELECT pg_temp.ok('a photo documented by another account is that person''s day', (SELECT user_id = pg_temp.k(2) FROM public.work_sessions WHERE vehicle_id = pg_temp.k(107) AND session_date = '2026-03-13'));

-- Growing days, and minutes made by another rule -------------------------------------------------------------------------
SELECT pg_temp.shoot(101, 1, 'iphoto', '2026-03-12 15:30Z');
SELECT pg_temp.ok('a new photo makes its car due, and the day grows by the rule', pg_temp.due() = 1 AND pg_temp.car(101) = '03-10 135 photo_bursts 7, 03-12 40 photo_bursts 2');
UPDATE public.vehicle_images SET vision_gate_status = 'approved', ai_scan_metadata = CASE WHEN taken_at < '2026-03-10 12:00Z' THEN '{"byok_deep_analysis": {"intent": "labor", "intent_confidence": 0.9}}'::jsonb ELSE '{"byok_deep_analysis": {"intent": "documentation", "intent_confidence": 0.9}}' END
 WHERE vehicle_id = pg_temp.k(101) AND taken_at < '2026-03-11';
SELECT public.recompute_worth_minutes(pg_temp.k(101));
SELECT pg_temp.ok('the reader of labor photos names its own rule', pg_temp.car(101) = '03-10 40 labor_photo_bursts 7, 03-12 40 photo_bursts 2');
SELECT pg_temp.shoot(101, 1, 'iphoto', '2026-03-10 18:20Z');
SELECT pg_temp.ok('the deriver then grows the day and leaves those minutes', pg_temp.due() = 1 AND pg_temp.car(101) = '03-10 40 labor_photo_bursts 8, 03-12 40 photo_bursts 2');
-- Another session already holds the day's first photo as its start.
INSERT INTO public.work_sessions (id, user_id, vehicle_id, session_date, start_time, end_time, duration_minutes, image_count, status, session_type, created_at) VALUES
  (pg_temp.k(8), pg_temp.k(1), pg_temp.k(108), '2026-03-10', '2026-03-10 15:30Z', '2026-03-10 15:30Z', 0, 1, 'derived', 'capture_derived', '2026-06-01'),
  (pg_temp.k(9), pg_temp.k(1), pg_temp.k(108), '2026-03-10', '2026-03-10 15:00Z', '2026-03-10 15:00Z', 0, 1, 'completed', 'auto_detected', '2026-06-02');
SELECT pg_temp.shoot(108, 1, 'iphoto', '2026-03-10 15:00Z', '2026-03-10 15:30Z');
SELECT public.derive_work_sessions(pg_temp.k(108));
SELECT pg_temp.ok('it still gets its minutes, and keeps its own start', pg_temp.car(108) = '03-10 40 photo_bursts 2, 03-10 0 - 1'
  AND (SELECT start_time = '2026-03-10 15:30Z' FROM public.work_sessions WHERE id = pg_temp.k(8)));

-- A person states the time ------------------------------------------------------------------------------------------------
SELECT set_config('request.uid', pg_temp.k(1)::text, false), set_config('request.role', 'authenticated', false);
SELECT pg_temp.ok('a person can state hours', public.record_work_session_testimony(pg_temp.k(101), '2026-03-12', '2026-03-12 16:00Z', '2026-03-12 19:00Z', 'Set the gaps', 2.5) ->> 'status' = 'recorded');
SELECT pg_temp.ok('and they are named as said', (SELECT duration_minutes = 150 AND minutes_by = 'said' FROM public.work_sessions WHERE vehicle_id = pg_temp.k(101) AND session_type = 'owner_testimony'));
SELECT set_config('request.uid', '', false), set_config('request.role', '', false);

-- A refused day comes back with what it held ------------------------------------------------------------------------------
SELECT set_config('request.uid', pg_temp.k(1)::text, false), set_config('request.role', 'authenticated', false);
SELECT pg_temp.ok('a day is refused',
  public.refuse_work_sessions(ARRAY[pg_temp.k(2)], 'work') #>> '{sessions,0,status}' = 'refused');
SELECT pg_temp.ok('taken back', public.refuse_work_sessions(ARRAY[pg_temp.k(2)], NULL) #>> '{sessions,0,status}' = 'taken_back');
SELECT pg_temp.ok('with its minutes and their rule', pg_temp.car(104) = '03-10 40 photo_bursts 9');
SELECT set_config('request.uid', '', false), set_config('request.role', '', false);

-- Who may call it, a second apply, the rollback ---------------------------------------------------------------------------
SELECT pg_temp.ok('only the service runs the rule directly', NOT has_function_privilege('anon', 'public.photo_burst_minutes(timestamptz[],integer)', 'EXECUTE')
  AND NOT has_function_privilege('authenticated', 'public.photo_burst_minutes(timestamptz[],integer)', 'EXECUTE')
  AND has_function_privilege('service_role', 'public.photo_burst_minutes(timestamptz[],integer)', 'EXECUTE'));
CREATE TEMP TABLE filled AS SELECT w.id, to_jsonb(w) - 'updated_at' AS row FROM public.work_sessions w;
\ir ../migrations/20261230095317_work_minutes_by_rule.sql
SELECT pg_temp.ok('a second apply changes no row', NOT EXISTS (SELECT 1 FROM public.work_sessions w JOIN filled f USING (id) WHERE to_jsonb(w) - 'updated_at' <> f.row));
CREATE OR REPLACE FUNCTION public.recompute_worth_minutes(p_vehicle_id uuid) RETURNS integer LANGUAGE sql AS 'SELECT 0';
SELECT pg_temp.ok('it stops when a writer has moved on', (SELECT prosrc !~ 'minutes_by' FROM pg_proc WHERE proname = 'recompute_worth_minutes'));
\set ON_ERROR_STOP off
\ir ../migrations/20261230095317_work_minutes_by_rule.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT pg_temp.ok('and leaves the moved-on writer alone', (SELECT prosrc = 'SELECT 0' FROM pg_proc WHERE proname = 'recompute_worth_minutes'));
\ir ../rollbacks/20261230095317_work_minutes_by_rule_down.sql
SELECT pg_temp.ok('the rollback restores the four writers', (SELECT array_agg(md5(prosrc) ORDER BY proname) = ARRAY[
    '8f741198d3dd09948caea2cd8091e354', '3155909be280c28703cb7b3291cefe92', 'e6f1005eec1c48501fc3ff1c69ad1a10', 'fa16ed2ea4ad449cc5dfb11ed1d28578']
  FROM pg_proc WHERE pronamespace = 'public'::regnamespace
   AND proname IN ('derive_work_sessions', 'derive_work_sessions_due', 'record_work_session_testimony', 'recompute_worth_minutes')));
SELECT pg_temp.ok('the span, and takes the rule away', (SELECT duration_minutes = 1090 FROM public.work_sessions WHERE vehicle_id = pg_temp.k(101) AND session_date = '2026-03-10' AND session_type = 'capture_derived')
  AND to_regproc('public.photo_burst_minutes') IS NULL
  AND NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND column_name IN ('minutes_by', 'taken_by_others')));

-- Isolated PostgreSQL 17 contract for 20261230073500_work_day_refusals.sql: a person says a work day is wrong, it stops counting
-- everywhere, it is not made again, and taking it back restores it whole.
-- Fixture rows only, in a disposable database. The real map, place-name, deriver and driver migrations are applied, so what is
-- tested against them is theirs. -- ALLOW_RAW_TESTIMONY_WRITE
--   psql -X -v ON_ERROR_STOP=1 -d dm_refinement_work_day_refusals -f supabase/sql/test_work_day_refusals.sql
-- Sections: refusing; who and what stays separate; the deriver; saying it again, changing it, an older word; taking it back;
-- a merged car; what cannot be written; access; the last-work stamp; a second apply; the rollback; a deleted account.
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

\ir fixtures/library_career_map_base.sql
\ir ../migrations/20261230033000_library_place_names.sql

-- Live shapes (prod, 2026-12-30) of what the refusal, the deriver and their triggers touch.
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('request.role', true), '') $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
ALTER TABLE public.vehicles ADD COLUMN user_id uuid, ADD COLUMN owner_id uuid, ADD COLUMN uploaded_by uuid, ADD COLUMN deleted_at timestamptz,
  ADD COLUMN status text, ADD COLUMN merged_into_vehicle_id uuid;
ALTER TABLE public.work_sessions
  ADD COLUMN start_time timestamptz NOT NULL, ADD COLUMN end_time timestamptz NOT NULL, ADD COLUMN duration_minutes integer NOT NULL,
  ADD COLUMN image_count integer NOT NULL DEFAULT 0, ADD COLUMN status text DEFAULT 'in_progress', ADD COLUMN session_type text DEFAULT 'auto_detected',
  ADD COLUMN title text, ADD COLUMN work_description text, ADD COLUMN metadata jsonb, ADD COLUMN owner_confirmed_at timestamptz,
  ADD COLUMN owner_confirmed_by uuid, ADD COLUMN created_at timestamptz DEFAULT now(), ADD COLUMN updated_at timestamptz DEFAULT now(),
  ADD FOREIGN KEY (user_id) REFERENCES auth.users (id) ON DELETE CASCADE;
CREATE UNIQUE INDEX idx_work_sessions_vehicle_start_time ON public.work_sessions (vehicle_id, start_time);
COMMENT ON COLUMN public.work_sessions.vehicle_id IS 'Vehicle worked on.';
CREATE POLICY own_update ON public.work_sessions FOR UPDATE TO authenticated USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);
CREATE TABLE public.vehicle_images (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id), user_id uuid,
  source text, taken_at timestamptz, created_at timestamptz DEFAULT now(), is_superseded boolean DEFAULT false, image_vehicle_match_status text,
  work_session_id uuid REFERENCES public.work_sessions (id));
CREATE TABLE public.vehicle_activity (vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles (id), last_work_session_at timestamptz, last_activity_at timestamptz, computed_at timestamptz DEFAULT now());
CREATE TABLE public.vehicle_class_price_recompute_queue (vehicle_id uuid PRIMARY KEY REFERENCES public.vehicles (id), queued_at timestamptz, attempts integer DEFAULT 0, reason text);
CREATE TABLE public.stack_substrates (substrate text PRIMARY KEY, declared_table text, declared_at timestamptz, declared_by text);
INSERT INTO public.stack_substrates (substrate) VALUES ('work day refused by the person'), ('image fold');

CREATE FUNCTION public.vehicle_merge_terminal(p_vehicle_id uuid) RETURNS uuid LANGUAGE plpgsql STABLE SET search_path = public AS $$
DECLARE v uuid := p_vehicle_id; v_next uuid; v_deleted timestamptz; v_status text;
BEGIN
  FOR i IN 1..10 LOOP
    SELECT x.merged_into_vehicle_id, x.deleted_at, x.status INTO v_next, v_deleted, v_status FROM vehicles x WHERE x.id = v;
    IF NOT FOUND THEN RETURN NULL; END IF;
    IF v_next IS NULL THEN RETURN CASE WHEN v_deleted IS NULL AND v_status IS DISTINCT FROM 'merged' THEN v END; END IF;
    v := v_next;
  END LOOP;
  RETURN NULL;
END $$;
-- The stamp's own rule for a work day: a derived day nobody confirmed does not count as activity.
CREATE FUNCTION public.compute_vehicle_activity(p_vehicle uuid) RETURNS timestamptz LANGUAGE sql SECURITY DEFINER SET search_path = public AS $$
  INSERT INTO vehicle_activity AS a (vehicle_id, last_work_session_at)
  SELECT p_vehicle, max(w.end_time) FROM work_sessions w WHERE w.vehicle_id = p_vehicle
     AND NOT (w.status = 'derived' AND w.session_type = 'capture_derived' AND w.owner_confirmed_at IS NULL)
  ON CONFLICT (vehicle_id) DO UPDATE SET last_work_session_at = excluded.last_work_session_at, computed_at = now() RETURNING last_work_session_at $$;
CREATE FUNCTION public.trg_vehicle_activity_work_session() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$ BEGIN
  IF NOT (NEW.status = 'derived' AND NEW.session_type = 'capture_derived' AND NEW.owner_confirmed_at IS NULL) THEN
    INSERT INTO vehicle_activity AS a (vehicle_id, last_work_session_at) VALUES (NEW.vehicle_id, NEW.end_time)
    ON CONFLICT (vehicle_id) DO UPDATE SET last_work_session_at = greatest(a.last_work_session_at, excluded.last_work_session_at);
  END IF;
  RETURN NULL;
END $$;
CREATE TRIGGER z_vehicle_activity_ws AFTER INSERT OR UPDATE OF vehicle_id, start_time, end_time, session_date, status, session_type, owner_confirmed_at
  ON public.work_sessions FOR EACH ROW WHEN (NEW.vehicle_id IS NOT NULL AND NEW.user_id IS NOT NULL) EXECUTE FUNCTION public.trg_vehicle_activity_work_session();
CREATE FUNCTION public.enqueue_vehicle_class_price_on_paper() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$ BEGIN
  INSERT INTO vehicle_class_price_recompute_queue AS q (vehicle_id, queued_at, reason)
  SELECT x.id, now(), 'work_session' FROM (SELECT CASE WHEN TG_OP <> 'DELETE' THEN NEW.vehicle_id END AS id UNION SELECT CASE WHEN TG_OP <> 'INSERT' THEN OLD.vehicle_id END) x
   WHERE x.id IS NOT NULL ON CONFLICT (vehicle_id) DO UPDATE SET queued_at = excluded.queued_at;
  RETURN NULL;
END $$;
CREATE TRIGGER trg_work_sessions_class_price_enqueue AFTER INSERT OR DELETE OR UPDATE OF vehicle_id, session_type ON public.work_sessions
  FOR EACH ROW EXECUTE FUNCTION public.enqueue_vehicle_class_price_on_paper();
CREATE FUNCTION public.touch() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN NEW.updated_at := clock_timestamp(); RETURN NEW; END $$;
CREATE TRIGGER update_work_sessions_updated_at BEFORE UPDATE ON public.work_sessions FOR EACH ROW EXECUTE FUNCTION public.touch();
-- The yes, as live writes it (20261018201500), for a session's own person.
CREATE FUNCTION public.confirm_work_sessions_bulk(p_session_ids uuid[], p_confirm boolean DEFAULT true) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE n integer; BEGIN
  UPDATE work_sessions ws SET owner_confirmed_at = CASE WHEN p_confirm THEN coalesce(ws.owner_confirmed_at, now()) END,
         owner_confirmed_by = CASE WHEN p_confirm THEN auth.uid() END WHERE ws.id = ANY (p_session_ids) AND ws.user_id = auth.uid();
  GET DIAGNOSTICS n = ROW_COUNT; RETURN n;
END $$;
\ir ../migrations/20261204201500_vehicle_work_now.sql

SET check_function_bodies = off;
CREATE FUNCTION pg_temp.sign_in(p integer) RETURNS void LANGUAGE sql AS $$
  SELECT set_config('request.uid', coalesce(pg_temp.k(p)::text, ''), false), set_config('request.role', CASE WHEN p IS NULL THEN '' ELSE 'authenticated' END, false) $$;
-- What the writer answers, one word per session in the order asked.
CREATE FUNCTION pg_temp.say(ids integer[], why text, at timestamptz DEFAULT NULL) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(a ->> 'status', ' ' ORDER BY i.n)
    FROM (SELECT public.refuse_work_sessions(ARRAY(SELECT pg_temp.k(x) FROM unnest(ids) x), why, at) AS r) c,
         unnest(ids) WITH ORDINALITY i (id, n), jsonb_array_elements(c.r -> 'sessions') a WHERE a ->> 'session_id' = pg_temp.k(i.id)::text $$;
CREATE FUNCTION pg_temp.refusal(statement text) RETURNS text LANGUAGE plpgsql AS $$ BEGIN
  EXECUTE statement; RETURN 'allowed';
EXCEPTION WHEN OTHERS THEN RETURN SQLSTATE; END $$;
CREATE FUNCTION pg_temp.plan(q text) RETURNS text LANGUAGE plpgsql AS $$ DECLARE l text; o text := ''; BEGIN
  FOR l IN EXECUTE 'EXPLAIN ' || q LOOP o := o || l; END LOOP; RETURN o; END $$;
CREATE FUNCTION pg_temp.whole(s integer) RETURNS jsonb LANGUAGE sql AS $$ SELECT to_jsonb(w) - 'updated_at' - 'refusal_id' FROM public.work_sessions w WHERE w.id = pg_temp.k(s) $$;
CREATE FUNCTION pg_temp.days_of(p integer, car integer) RETURNS text LANGUAGE sql AS $$
  SELECT coalesce(string_agg(to_char(w.session_date, 'MM-DD'), ' ' ORDER BY w.session_date), 'none') FROM public.work_sessions w WHERE w.user_id = pg_temp.k(p) AND w.vehicle_id = pg_temp.k(car) $$;
CREATE FUNCTION pg_temp.words() RETURNS text LANGUAGE sql AS $$
  SELECT count(*) || ' said, ' || count(*) FILTER (WHERE superseded_at IS NULL) || ' standing' FROM public.work_day_refusals $$;
-- The refusal that stands on a session, read fresh: a query that also writes would read the table as it was before.
CREATE FUNCTION pg_temp.standing(s integer) RETURNS text LANGUAGE sql AS $$
  SELECT coalesce((SELECT concat_ws(' ', r.reason, r.said_via, CASE WHEN w.vehicle_id IS NULL AND w.user_id IS NULL THEN 'emptied' END)
    FROM public.work_sessions w JOIN public.work_day_refusals r ON r.id = w.refusal_id AND r.superseded_at IS NULL WHERE w.id = pg_temp.k(s)), 'none') $$;
SET check_function_bodies = on;

-- Person 1 works on cars 101 and 102; person 2 works on 101 too. Car 103 is car 102's later home. A place for person 1.
INSERT INTO auth.users VALUES (pg_temp.k(1)), (pg_temp.k(2));
INSERT INTO public.vehicles (id, owner_id) VALUES (pg_temp.k(101), pg_temp.k(1)), (pg_temp.k(102), pg_temp.k(1)), (pg_temp.k(103), pg_temp.k(1));
INSERT INTO public.library_places (place_id, user_id, seed_lat, seed_lon, kind) VALUES (pg_temp.k(500), pg_temp.k(1), 10, 20, 'cluster');
-- Sessions 1 to 8: number, person, car, day, minutes, status, type, confirmed.
INSERT INTO public.work_sessions (id, user_id, vehicle_id, session_date, start_time, end_time, duration_minutes, image_count, status, session_type,
  title, metadata, evidence, place_id, owner_confirmed_at, owner_confirmed_by)
SELECT pg_temp.k(s.n), pg_temp.k(s.p), pg_temp.k(s.car), s.d, s.d + interval '15 hours', s.d + interval '15 hours' + make_interval(mins => s.m), s.m, 4, s.st, s.ty,
       'Day ' || s.n, '{"kept": true}', '{"place": {"by": "own_photos"}}', CASE WHEN s.p = 1 THEN pg_temp.k(500) END, s.yes, CASE WHEN s.yes IS NOT NULL THEN pg_temp.k(s.p) END
  FROM (VALUES (1, 1, 101, date '2026-03-02', 60, 'derived', 'capture_derived', NULL::timestamptz),
               (2, 1, 101, date '2026-03-03', 90, 'completed', 'auto_detected', timestamptz '2026-04-01 12:00Z'),
               (3, 1, 101, date '2026-03-04', 30, 'derived', 'capture_derived', NULL),
               (4, 2, 101, date '2026-03-02', 45, 'completed', 'auto_detected', NULL),
               (5, 1, 102, date '2026-03-02', 20, 'completed', 'auto_detected', NULL),
               (6, 1, 102, date '2026-03-05', 25, 'finalized', 'auto_detected', NULL),
               (7, 1, 102, date '2026-03-06', 35, 'completed', 'auto_detected', NULL)) s (n, p, car, d, m, st, ty, yes)
 WHERE s.n <> 4;
INSERT INTO public.work_sessions (id, user_id, vehicle_id, session_date, start_time, end_time, duration_minutes, status) VALUES
  (pg_temp.k(4), pg_temp.k(2), pg_temp.k(101), '2026-03-02', '2026-03-02 18:00Z', '2026-03-02 18:45Z', 45, 'completed');
INSERT INTO public.vehicle_images (vehicle_id, user_id, source, taken_at, work_session_id)
SELECT pg_temp.k(101), pg_temp.k(1), 'iphoto', d + interval '15 hours' + make_interval(mins => m), CASE WHEN d = '2026-03-03' THEN pg_temp.k(2) END
  FROM unnest(ARRAY[date '2026-03-02', '2026-03-03', '2026-03-04']) d, generate_series(0, 30, 10) m;
CREATE TEMP TABLE before AS SELECT w.id, to_jsonb(w) - 'updated_at' AS row FROM public.work_sessions w;

\ir ../migrations/20261230073500_work_day_refusals.sql

SELECT pg_temp.ok('applying it changes no session', NOT EXISTS (
  SELECT 1 FROM before b JOIN public.work_sessions w ON w.id = b.id WHERE b.row IS DISTINCT FROM to_jsonb(w) - 'updated_at' - 'refusal_id'));
SELECT pg_temp.ok('the block S62 waits for names its table, and only that block',
  (SELECT string_agg(substrate, ',') = 'work day refused by the person' FROM public.stack_substrates WHERE declared_table = 'work_day_refusals'));
SELECT pg_temp.ok('the two columns say when they may be empty, once, after what they said before',
  col_description('public.work_sessions'::regclass, 3) LIKE 'Vehicle worked on. Since 20261230073500 %refusal_id%');

SET enable_seqscan = off;
SELECT pg_temp.ok('neither link back to a session needs a read of the whole table',
  pg_temp.plan(format('SELECT 1 FROM public.work_day_refusals WHERE session_id = %L', pg_temp.k(1))) LIKE '%Index Cond: (session_id = %'
  AND pg_temp.plan(format('SELECT 1 FROM public.work_sessions WHERE refusal_id = %L', pg_temp.k(1))) LIKE '%Index Cond: (refusal_id = %');
RESET enable_seqscan;

-- A delayed answer cannot roll a newer one back.
CREATE TEMP TABLE original_writer AS SELECT prosrc FROM pg_proc WHERE oid = 'public.refuse_work_sessions(uuid[],text,timestamptz,uuid)'::regprocedure;
\ir ../migrations/20261230074500_work_day_answer_order.sql
-- Synthetic data from test_work_day_refusals.sql only. Each permutation starts with a whole session.
-- Keep the person, the car, the source photos and the user's stated times distinct.
BEGIN;
SELECT pg_temp.sign_in(1);
DO $replay$
DECLARE
  test record;
  i integer;
  answer text;
  got text;
  failures integer := 0;
  base timestamptz := '2026-01-01 10:00:00+00';
BEGIN
  FOR test IN SELECT * FROM (VALUES
    ('no, undo, original no retried', ARRAY['work',NULL,'work'], ARRAY[0,30,0], 'none'),
    ('undo delivered first', ARRAY[NULL,'car'], ARRAY[30,0], 'none'),
    ('undo repeated later before delayed no', ARRAY['date',NULL,NULL,'work'], ARRAY[0,120,360,240], 'none'),
    ('same reason advances past delayed undo', ARRAY['car','car',NULL], ARRAY[0,240,120], 'car'),
    ('same reason advances past different reason', ARRAY['work','work','date'], ARRAY[0,240,120], 'work'),
    ('latest reason first, older reason 1 second away', ARRAY['date','work'], ARRAY[1,0], 'date'),
    ('latest no first, older undo 1 second away', ARRAY['car',NULL], ARRAY[1,0], 'car'),
    ('new reason after undo survives duplicate undo', ARRAY['work',NULL,'date',NULL], ARRAY[0,10,20,10], 'date'),
    ('same no repeated exactly', ARRAY['work','work'], ARRAY[0,0], 'work'),
    ('same undo repeated exactly', ARRAY['car',NULL,NULL], ARRAY[0,10,10], 'none'),
    ('undo, new no, delayed first no', ARRAY[NULL,'date','car'], ARRAY[10,20,0], 'date'),
    ('no undo no in order', ARRAY['car',NULL,'work'], ARRAY[0,10,20], 'work')
  ) AS t(label, reasons, offsets, expected) LOOP
    BEGIN
      FOR i IN 1..cardinality(test.reasons) LOOP
        answer := pg_temp.say(ARRAY[1], test.reasons[i], base + make_interval(secs => test.offsets[i]));
      END LOOP;
      got := split_part(pg_temp.standing(1), ' ', 1);
      IF got IS DISTINCT FROM test.expected THEN
        failures := failures + 1;
        RAISE NOTICE 'FAIL replay % -> % expected % (last reply %)', test.label, got, test.expected, answer;
      ELSE
        RAISE NOTICE 'PASS replay % -> %', test.label, got;
      END IF;
      -- Roll back just this case. PL/pgSQL variables retain their values.
      RAISE SQLSTATE 'Z0010';
    EXCEPTION WHEN SQLSTATE 'Z0010' THEN NULL;
    END;
  END LOOP;
  IF failures <> 0 THEN RAISE EXCEPTION '% replay cases failed', failures; END IF;
END $replay$;
ROLLBACK;

-- An undo arriving before its refusal protects just this person's session. It cannot
-- manufacture a refusal, erase a different actor's work, or mutate the accepted day.
BEGIN;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA pg_temp TO PUBLIC;
SELECT pg_temp.sign_in(1);
SET LOCAL ROLE authenticated;
SELECT pg_temp.ok('an unmatched undo is scoped to its speaker',
  pg_temp.say(ARRAY[1, 4], NULL, '2026-01-01 10:00:30Z') = 'not_refused not_yours');
SELECT pg_temp.ok('an undo on a finalized job is unchanged and leaves no new receipt',
  pg_temp.say(ARRAY[6], NULL, '2026-01-01 10:00:30Z') = 'not_refused');
SELECT pg_temp.ok('its exact retry is idempotent', pg_temp.say(ARRAY[1], NULL, '2026-01-01 10:00:30Z') = 'not_refused');
SELECT pg_temp.ok('one signed-in receipt, no invented refusal',
  (SELECT count(*) = 1 AND bool_and(session_id = pg_temp.k(1) AND user_id = pg_temp.k(1)
      AND said_at = '2026-01-01 10:00:30Z' AND said_via = 'person' AND recorded_at >= said_at) FROM public.work_day_unpaired_undos)
  AND NOT EXISTS (SELECT 1 FROM public.work_day_refusals));
SELECT pg_temp.ok('a conflicting tie cannot reverse the stored undo',
  pg_temp.say(ARRAY[1], 'date', '2026-01-01 10:00:30Z') = 'older');
SELECT pg_temp.ok('earlier refusal of a different session belonging to this person still counts',
  pg_temp.say(ARRAY[5], 'date', '2026-01-01 10:00:00Z') = 'refused');
SELECT pg_temp.ok('direct changes to unmatched undo evidence are refused',
  pg_temp.refusal('DELETE FROM public.work_day_unpaired_undos') = '42501'
  AND pg_temp.refusal('UPDATE public.work_day_unpaired_undos SET said_at = now()') = '42501'
  AND pg_temp.refusal('INSERT INTO public.work_day_unpaired_undos DEFAULT VALUES') = '42501');
SELECT pg_temp.sign_in(2);
SELECT pg_temp.ok('second person cannot read or alter first receipt',
  NOT EXISTS (SELECT 1 FROM public.work_day_unpaired_undos)
  AND pg_temp.say(ARRAY[1], NULL, '2026-01-01 10:00:31Z') = 'not_yours');
SELECT pg_temp.ok('another person on the same car and day can refuse their own session',
  pg_temp.say(ARRAY[4], 'work', '2026-01-01 10:00:00Z') = 'refused');
RESET ROLE;
SELECT pg_temp.ok('the original session is unchanged', pg_temp.whole(1) = (SELECT row FROM before WHERE id = pg_temp.k(1)));
SELECT pg_temp.sign_in(NULL);
SET LOCAL ROLE anon;
SELECT pg_temp.ok('anonymous reads of undo evidence are refused',
  pg_temp.refusal('SELECT * FROM public.work_day_unpaired_undos') = '42501');
RESET ROLE;
SELECT set_config('request.role','service_role',true);
SET LOCAL ROLE service_role;
SELECT pg_temp.ok('service can record an unmatched undo only under the named person',
  public.refuse_work_sessions(ARRAY[pg_temp.k(3)], NULL, '2026-01-01 10:00:30Z', pg_temp.k(1))
    #>> '{sessions,0,status}' = 'not_refused');
RESET ROLE;
SELECT pg_temp.ok('the service origin survives independently of the signed-in person',
  (SELECT said_via = 'service' AND user_id = pg_temp.k(1) FROM public.work_day_unpaired_undos WHERE session_id = pg_temp.k(3)));
ROLLBACK;

BEGIN;
SELECT pg_temp.sign_in(1);
SELECT pg_temp.ok('a second dated refusal with the same reason advances the clock',
  pg_temp.say(ARRAY[1], 'work', '2026-01-01 10:00:00Z') = 'refused'
  AND pg_temp.say(ARRAY[1], 'work', '2026-01-01 10:00:20Z') = 'changed'
  AND pg_temp.say(ARRAY[1], 'work', '2026-01-01 10:00:20Z') = 'already_refused');
SELECT pg_temp.ok('both original times survive, only the latest stands',
  (SELECT count(*) = 2 AND count(*) FILTER (WHERE superseded_at IS NULL AND said_at = '2026-01-01 10:00:20Z') = 1
     AND count(*) FILTER (WHERE superseded_at IS NOT NULL AND said_at = '2026-01-01 10:00:00Z') = 1
   FROM public.work_day_refusals WHERE session_id = pg_temp.k(1)));
SELECT pg_temp.ok('both delayed and tied undo leave that refusal alone',
  pg_temp.say(ARRAY[1], NULL, '2026-01-01 10:00:19Z') = 'older'
  AND pg_temp.say(ARRAY[1], NULL, '2026-01-01 10:00:20Z') = 'older'
  AND pg_temp.standing(1) = 'work person emptied');
ROLLBACK;

\ir ../rollbacks/20261230074500_work_day_answer_order_down.sql
SELECT pg_temp.ok('empty rollback restores the original writer and leaves no undo table',
  (SELECT prosrc FROM pg_proc WHERE oid = 'public.refuse_work_sessions(uuid[],text,timestamptz,uuid)'::regprocedure)
      = (SELECT prosrc FROM original_writer) AND to_regclass('public.work_day_unpaired_undos') IS NULL);
\ir ../migrations/20261230074500_work_day_answer_order.sql

-- Refusing --------------------------------------------------------------------------------------------------------------
SELECT pg_temp.sign_in(1);
SELECT pg_temp.ok('a derived day and a confirmed one are both refused', pg_temp.say(ARRAY[1, 2], 'car') = 'refused refused');
SELECT pg_temp.ok('neither holds a car or a person any more, and each names its refusal', (SELECT bool_and(w.vehicle_id IS NULL AND w.user_id IS NULL AND r.session_id = w.id
     AND r.user_id = pg_temp.k(1) AND r.vehicle_id = pg_temp.k(101) AND r.session_date = w.session_date AND r.place_id = pg_temp.k(500) AND r.reason = 'car' AND r.said_via = 'person')
  FROM public.work_sessions w JOIN public.work_day_refusals r ON r.id = w.refusal_id WHERE w.id IN (pg_temp.k(1), pg_temp.k(2))));
SELECT pg_temp.ok('nothing else on the session changed', (SELECT bool_and((b.row - 'vehicle_id' - 'user_id') = pg_temp.whole(n) - 'vehicle_id' - 'user_id')
  FROM (VALUES (1), (2)) s (n) JOIN before b ON b.id = pg_temp.k(n)));
SELECT pg_temp.ok('by car and by person the days are gone', pg_temp.days_of(1, 101) = '03-04');
SELECT pg_temp.ok('the career view counts what is left', (SELECT sum(sessions) = 4 AND bool_and(array_position(vehicle_ids, NULL) IS NULL) FROM public.v_library_career_work WHERE user_id = pg_temp.k(1)));
SELECT pg_temp.ok('a photo that pointed at the session still does', (SELECT count(*) = 4 FROM public.vehicle_images WHERE work_session_id = pg_temp.k(2)));
SELECT pg_temp.ok('a yes finds nothing to confirm while the refusal stands', public.confirm_work_sessions_bulk(ARRAY[pg_temp.k(1)]) = 0);
SELECT pg_temp.ok('the car is queued for a new price', EXISTS (SELECT 1 FROM public.vehicle_class_price_recompute_queue WHERE vehicle_id = pg_temp.k(101)));
SELECT pg_temp.sign_in(NULL);
SELECT pg_temp.ok('read with nobody signed in, the career view has no group without a person', NOT EXISTS (SELECT 1 FROM public.v_library_career_work WHERE user_id IS NULL));

-- Who and what stays separate -------------------------------------------------------------------------------------------
SELECT pg_temp.ok('the other person''s day on the same car and date still stands', pg_temp.days_of(2, 101) = '03-02');
SELECT pg_temp.ok('so does the same date on another car', pg_temp.days_of(1, 102) = '03-02 03-05 03-06');
SELECT pg_temp.sign_in(2);
SELECT pg_temp.ok('nobody refuses, or takes back, someone else''s day; an unknown id reads the same',
  pg_temp.say(ARRAY[3, 1, 999], 'work') = 'not_yours not_yours not_yours' AND pg_temp.say(ARRAY[1], NULL) = 'not_yours' AND pg_temp.words() = '2 said, 2 standing');
SELECT pg_temp.sign_in(1);
SELECT pg_temp.ok('one that is not yours does not hold up the rest', pg_temp.say(ARRAY[4, 3], 'work') = 'not_yours refused' AND pg_temp.say(ARRAY[3], NULL) = 'taken_back');

-- The deriver -----------------------------------------------------------------------------------------------------------
SELECT pg_temp.sign_in(NULL);
SELECT pg_temp.ok('a refused day is not due', (public.derive_work_sessions_due(40) ->> 'vehicles_due')::int = 0);
SELECT pg_temp.ok('asked directly, the deriver does not make it again', (public.derive_work_sessions(pg_temp.k(101)) ->> 'sessions_created')::int = 0 AND pg_temp.days_of(1, 101) = '03-04');
SELECT pg_temp.ok('and the refused session''s photos still point at it', (SELECT count(*) = 4 FROM public.vehicle_images WHERE work_session_id = pg_temp.k(2)));
INSERT INTO public.vehicle_images (vehicle_id, user_id, source, taken_at) VALUES (pg_temp.k(101), pg_temp.k(1), 'iphoto', '2026-03-09 15:00Z');
SELECT pg_temp.ok('a new day on the same car is due and made, the refused ones still are not',
  (public.derive_work_sessions_due(40) ->> 'vehicles_due')::int = 1 AND pg_temp.days_of(1, 101) = '03-04 03-09');
-- 2026-03-03 was person 1's and is refused. Person 2 photographed more that day, so the deriver would now call it theirs.
INSERT INTO public.vehicle_images (vehicle_id, user_id, source, taken_at) SELECT pg_temp.k(101), pg_temp.k(2), 'iphoto', '2026-03-03 16:00Z'::timestamptz + make_interval(mins => m) FROM generate_series(1, 6) m;
SELECT pg_temp.ok('another person''s day on that car and date is due, and made for them',
  (public.derive_work_sessions_due(40) ->> 'vehicles_due')::int = 1 AND pg_temp.days_of(2, 101) = '03-02 03-03' AND pg_temp.days_of(1, 101) = '03-04 03-09');
DELETE FROM public.work_sessions WHERE user_id = pg_temp.k(2) AND session_date = '2026-03-03';
DELETE FROM public.vehicle_images WHERE user_id = pg_temp.k(2);
INSERT INTO public.work_sessions (user_id, vehicle_id, session_date, start_time, end_time, duration_minutes, session_type) VALUES
  (pg_temp.k(1), pg_temp.k(101), '2026-03-02', '2026-03-02 08:00Z', '2026-03-02 09:00Z', 60, 'baseline_backfill');
SELECT pg_temp.ok('no other machine writes it back either', pg_temp.days_of(1, 101) = '03-04 03-09');
INSERT INTO public.work_sessions (id, user_id, vehicle_id, session_date, start_time, end_time, duration_minutes, session_type, owner_confirmed_at) VALUES
  (pg_temp.k(8), pg_temp.k(1), pg_temp.k(101), '2026-03-02', '2026-03-02 08:00Z', '2026-03-02 09:00Z', 60, 'owner_testimony', now());
SELECT pg_temp.ok('work the person states themselves that day is written', pg_temp.days_of(1, 101) = '03-02 03-04 03-09');
DELETE FROM public.work_sessions WHERE id = pg_temp.k(8);

-- Saying it again, changing it, an older word ---------------------------------------------------------------------------
SELECT pg_temp.sign_in(1);
SELECT pg_temp.ok('a list sent twice is written once', pg_temp.say(ARRAY[1, 2, 1], 'car') = 'already_refused already_refused already_refused' AND pg_temp.words() = '3 said, 2 standing');
SELECT pg_temp.ok('another reason replaces the first, which is kept', pg_temp.say(ARRAY[1], 'date') = 'changed' AND pg_temp.words() = '4 said, 2 standing'
  AND pg_temp.standing(1) = 'date person emptied');
SELECT pg_temp.ok('the first one is replaced, not taken back', (SELECT superseded_at IS NOT NULL AND taken_back_at IS NULL FROM public.work_day_refusals WHERE session_id = pg_temp.k(1) AND reason = 'car'));
SELECT pg_temp.ok('the new one still knows the car, the day and the place', (SELECT r.vehicle_id = pg_temp.k(101) AND r.session_date = '2026-03-02' AND r.place_id = pg_temp.k(500)
  FROM public.work_sessions w JOIN public.work_day_refusals r ON r.id = w.refusal_id WHERE w.id = pg_temp.k(1)));
SELECT pg_temp.ok('a word from before the standing one changes nothing', pg_temp.say(ARRAY[1], 'work', now() - interval '1 day') = 'older' AND pg_temp.say(ARRAY[1], NULL, now() - interval '1 day') = 'older'
  AND pg_temp.words() = '4 said, 2 standing' AND pg_temp.standing(1) = 'date person emptied');
SELECT public.confirm_work_sessions_bulk(ARRAY[pg_temp.k(3), pg_temp.k(5)]);
SELECT pg_temp.ok('nor does a refusal from before a yes', pg_temp.say(ARRAY[3, 5], 'work', now() - interval '1 day') = 'older older' AND pg_temp.days_of(1, 101) = '03-04 03-09');
-- Session 5 has only a server-stamped yes. Session 3 also has an explicit undo moments ago.
BEGIN;
SELECT pg_temp.ok('a refusal stated thirty seconds before confirmation cannot displace it',
  pg_temp.say(ARRAY[5], 'work', now() - interval '30 seconds') = 'older'
  AND pg_temp.standing(5) = 'none'
  AND EXISTS (SELECT 1 FROM public.work_sessions WHERE id = pg_temp.k(5) AND user_id = pg_temp.k(1)
      AND vehicle_id = pg_temp.k(102) AND owner_confirmed_by = pg_temp.k(1) AND owner_confirmed_at IS NOT NULL));
SELECT pg_temp.ok('confirmation wins a tie with an offline refusal',
  pg_temp.say(ARRAY[5], 'car', (SELECT owner_confirmed_at FROM public.work_sessions WHERE id = pg_temp.k(5))) = 'older');
SELECT pg_temp.ok('a genuine later refusal can still replace the confirmation',
  pg_temp.say(ARRAY[5], 'car', clock_timestamp()) = 'refused' AND pg_temp.standing(5) = 'car person emptied');
ROLLBACK;
SELECT pg_temp.ok('a stale refusal cannot override an explicit undo',
  pg_temp.say(ARRAY[3], 'work', now() - interval '30 seconds') = 'older'
  AND pg_temp.say(ARRAY[3], 'work') = 'refused');
SELECT pg_temp.ok('one ahead is taken as now', pg_temp.say(ARRAY[3], 'car', now() + interval '3 days') = 'changed');
SELECT pg_temp.ok('and never kept as the future', (SELECT count(*) = 6 AND bool_and(said_at <= recorded_at) FROM public.work_day_refusals));
SELECT pg_temp.ok('a phone that was offline', pg_temp.say(ARRAY[7], 'work', '2026-12-01 10:00Z') = 'refused');
SELECT pg_temp.ok('keeps its own time', (SELECT said_at = '2026-12-01 10:00Z' AND recorded_at > said_at FROM public.work_day_refusals WHERE session_id = pg_temp.k(7)));

-- Taking it back --------------------------------------------------------------------------------------------------------
SELECT pg_temp.ok('taken back, each is whole again: car, person, confirmation, place, words',
  pg_temp.say(ARRAY[1, 2, 7], NULL) = 'taken_back taken_back taken_back'
  AND (SELECT bool_and(b.row = pg_temp.whole(n)) FROM (VALUES (1), (2), (7)) s (n) JOIN before b ON b.id = pg_temp.k(n)) AND pg_temp.days_of(1, 101) = '03-02 03-03 03-09');
SELECT pg_temp.ok('there is nothing to take back twice', pg_temp.say(ARRAY[1], NULL) = 'not_refused');
SELECT pg_temp.ok('a list from before it was taken back does not refuse it again', pg_temp.say(ARRAY[1], 'car', now() - interval '1 hour') = 'older');
SELECT pg_temp.ok('a new refusal does', pg_temp.say(ARRAY[1], 'work') = 'refused' AND pg_temp.say(ARRAY[1], NULL) = 'taken_back');
-- A phone that was offline sends no, undo and no again an hour late. They arrive together, so arrival order says nothing about which
-- is the later word: each is judged by when it was said. Session 7 has no yes; its earlier no and undo are put back in time first.
UPDATE public.work_day_refusals SET said_at = said_at - interval '1 year', taken_back_at = taken_back_at - interval '1 year' WHERE session_id = pg_temp.k(7);
SELECT pg_temp.ok('no, undo, no, said offline: the last word stands', pg_temp.say(ARRAY[7], 'work', now() - interval '3 hours') = 'refused'
  AND pg_temp.say(ARRAY[7], NULL, now() - interval '2 hours') = 'taken_back' AND pg_temp.say(ARRAY[7], 'car', now() - interval '1 hour') = 'refused');
SELECT pg_temp.ok('and an undo keeps the time it was said, and the time it arrived', (SELECT count(*) = 1 AND bool_and(superseded_at - taken_back_at BETWEEN interval '119 minutes' AND interval '121 minutes')
  FROM public.work_day_refusals WHERE session_id = pg_temp.k(7) AND taken_back_at > now() - interval '1 day'));
SELECT pg_temp.ok('an undo said before the no it would cancel changes nothing', pg_temp.say(ARRAY[7], NULL, now() - interval '2 hours') = 'older' AND pg_temp.standing(7) = 'car person emptied');
SELECT pg_temp.ok('one said after it does', pg_temp.say(ARRAY[7], NULL, now() - interval '30 minutes') = 'taken_back');

BEGIN;
UPDATE public.work_sessions SET vehicle_id = pg_temp.k(102) WHERE id = pg_temp.k(2);
SELECT pg_temp.sign_in(NULL);
SELECT pg_temp.ok('once taken back and moved to another car, the day on the first car may be due and made again',
  pg_temp.days_of(1, 101) = '03-02 03-09' AND (public.derive_work_sessions_due(40) ->> 'vehicles_due')::int = 1 AND pg_temp.days_of(1, 101) = '03-02 03-03 03-09');
ROLLBACK;

-- A merged car ----------------------------------------------------------------------------------------------------------
SELECT pg_temp.ok('a day on car 102 is refused before the car is merged', pg_temp.say(ARRAY[7], 'work') = 'refused');
SELECT pg_temp.sign_in(NULL);
UPDATE public.vehicles SET merged_into_vehicle_id = pg_temp.k(103), status = 'merged' WHERE id = pg_temp.k(102);
UPDATE public.work_sessions SET vehicle_id = pg_temp.k(103) WHERE vehicle_id = pg_temp.k(102);
INSERT INTO public.vehicle_images (vehicle_id, user_id, source, taken_at) VALUES (pg_temp.k(103), pg_temp.k(1), 'iphoto', '2026-03-06 15:00Z');
SELECT pg_temp.ok('its photos now sit on the car that stands, and the day is still neither due nor made',
  (public.derive_work_sessions_due(40) ->> 'vehicles_due')::int = 0 AND (public.derive_work_sessions(pg_temp.k(103)) ->> 'sessions_created')::int = 0);
SELECT pg_temp.sign_in(1);
SELECT pg_temp.ok('taken back, it belongs to the car that stands', pg_temp.say(ARRAY[7], NULL) = 'taken_back' AND pg_temp.days_of(1, 103) = '03-02 03-05 03-06');
SELECT pg_temp.ok('refused once more', pg_temp.say(ARRAY[7], 'work') = 'refused');
INSERT INTO public.work_sessions (id, user_id, vehicle_id, session_date, start_time, end_time, duration_minutes, owner_confirmed_at) VALUES
  (pg_temp.k(9), pg_temp.k(1), pg_temp.k(103), '2026-03-06', '2026-03-06 15:00Z', '2026-03-06 16:00Z', 60, now());
SELECT pg_temp.ok('if another session has taken its car and hour, taking it back writes nothing', pg_temp.say(ARRAY[7], NULL) = 'replaced'
  AND pg_temp.standing(7) = 'work person emptied');
DELETE FROM public.work_sessions WHERE id = pg_temp.k(9);

-- What cannot be written ------------------------------------------------------------------------------------------------
SELECT pg_temp.ok('a finalized job is not refused in one tap', pg_temp.say(ARRAY[6], 'work') = 'finalized' AND pg_temp.standing(6) = 'none' AND pg_temp.days_of(1, 103) = '03-02 03-05');
SELECT pg_temp.ok('a session cannot lose its car, or its person, without a refusal',
  pg_temp.refusal(format('UPDATE public.work_sessions SET vehicle_id = NULL WHERE id = %L', pg_temp.k(2))) = '23514'
  AND pg_temp.refusal(format('UPDATE public.work_sessions SET user_id = NULL WHERE id = %L', pg_temp.k(2))) = '23514');
SELECT pg_temp.ok('nor keep either with one, nor be finalized under one',
  pg_temp.refusal(format('UPDATE public.work_sessions SET vehicle_id = %L WHERE id = %L', pg_temp.k(101), pg_temp.k(7))) = '23514'
  AND pg_temp.refusal(format('UPDATE public.work_sessions SET user_id = %L WHERE id = %L', pg_temp.k(1), pg_temp.k(7))) = '23514'
  AND pg_temp.refusal(format('UPDATE public.work_sessions SET status = %L WHERE id = %L', 'finalized', pg_temp.k(7))) = '23514');
SELECT pg_temp.ok('a reason is one of three', pg_temp.refusal($$SELECT pg_temp.say(ARRAY[2], 'boring')$$) = '23514');
SELECT pg_temp.ok('a session has one standing refusal', pg_temp.refusal(format(
  'INSERT INTO public.work_day_refusals (session_id, user_id, vehicle_id, session_date, reason, said_at, said_via) VALUES (%L, %L, %L, %L, %L, now(), %L)',
  pg_temp.k(7), pg_temp.k(1), pg_temp.k(103), '2026-03-06', 'car', 'person')) = '23505');
SELECT pg_temp.ok('no more than a thousand at a time', pg_temp.refusal('SELECT public.refuse_work_sessions(ARRAY(SELECT gen_random_uuid() FROM generate_series(1, 1001)), ''car'')') = '22023');
SELECT pg_temp.ok('an empty list is an empty answer', public.refuse_work_sessions('{}', 'car') = '{"sessions": []}' AND public.refuse_work_sessions(NULL, 'car') = '{"sessions": []}');

-- Access ----------------------------------------------------------------------------------------------------------------
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA pg_temp TO PUBLIC;
SET ROLE authenticated;
SELECT pg_temp.ok('a signed-in person refuses their own day', pg_temp.say(ARRAY[5], 'date') = 'refused');
SELECT pg_temp.ok('and reads their own refusals', (SELECT count(*) = 13 AND count(*) FILTER (WHERE superseded_at IS NULL) = 3 FROM public.work_day_refusals));
SELECT pg_temp.ok('but writes none by hand', pg_temp.refusal('INSERT INTO public.work_day_refusals DEFAULT VALUES') = '42501'
  AND pg_temp.refusal('UPDATE public.work_day_refusals SET superseded_at = now()') = '42501' AND pg_temp.refusal('DELETE FROM public.work_day_refusals') = '42501');
SELECT pg_temp.ok('nor empties a session by hand', pg_temp.refusal(format('UPDATE public.work_sessions SET vehicle_id = NULL, user_id = NULL, refusal_id = %L WHERE id = %L',
  (SELECT id FROM public.work_day_refusals LIMIT 1), pg_temp.k(2))) = '42501');
SELECT pg_temp.ok('cannot answer for someone else by naming them', pg_temp.refusal(format('SELECT public.refuse_work_sessions(ARRAY[%L]::uuid[], %L, NULL, %L)', pg_temp.k(4), 'car', pg_temp.k(2))) = '42501');
SELECT pg_temp.sign_in(2);
SELECT pg_temp.ok('someone else sees none of it', (SELECT count(*) = 0 FROM public.work_day_refusals) AND NOT EXISTS (SELECT 1 FROM public.work_sessions WHERE vehicle_id IS NULL));
SELECT pg_temp.sign_in(NULL);
SELECT pg_temp.ok('signed in as nobody, refused', pg_temp.refusal('SELECT public.refuse_work_sessions(''{}'', ''car'')') = '28000');
RESET ROLE;
SET ROLE anon;
SELECT pg_temp.ok('logged out: no call, no read', pg_temp.refusal('SELECT public.refuse_work_sessions(''{}'', ''car'')') = '42501' AND pg_temp.refusal('SELECT * FROM public.work_day_refusals') = '42501');
RESET ROLE;
SELECT set_config('request.role', 'service_role', false);
SET ROLE service_role;
SELECT pg_temp.ok('a tool must say whose word it is', pg_temp.refusal('SELECT public.refuse_work_sessions(''{}'', ''car'')') = '28000');
SELECT pg_temp.ok('and can record it only for the person whose day it is', (SELECT string_agg(a ->> 'status', ' ' ORDER BY a ->> 'status') = 'not_yours refused'
  FROM jsonb_array_elements(public.refuse_work_sessions(ARRAY[pg_temp.k(2), pg_temp.k(4)], 'work', NULL, pg_temp.k(2)) -> 'sessions') a));
RESET ROLE;
SELECT pg_temp.ok('it is kept apart from what the person said signed in', (SELECT said_via = 'service' AND user_id = pg_temp.k(2) FROM public.work_day_refusals WHERE session_id = pg_temp.k(4)));

-- The last-work stamp ---------------------------------------------------------------------------------------------------
SELECT pg_temp.sign_in(1);
SELECT public.compute_vehicle_activity(pg_temp.k(101));
SELECT pg_temp.ok('the stamp is the newest day that counts', (SELECT last_work_session_at = '2026-03-03 16:30Z' FROM public.vehicle_activity WHERE vehicle_id = pg_temp.k(101)));
SELECT pg_temp.say(ARRAY[2], 'work');
SELECT pg_temp.ok('refusing that day moves it back', (SELECT last_work_session_at IS NULL FROM public.vehicle_activity WHERE vehicle_id = pg_temp.k(101)));
SELECT pg_temp.say(ARRAY[2], NULL);
SELECT pg_temp.ok('taking it back moves it forward', (SELECT last_work_session_at = '2026-03-03 16:30Z' FROM public.vehicle_activity WHERE vehicle_id = pg_temp.k(101)));

-- A second apply --------------------------------------------------------------------------------------------------------
-- The session stays whole while we cycle the migration. It has no prior refusal at this timestamp.
SELECT pg_temp.ok('a fresh unmatched undo is stored before reapplying',
  pg_temp.say(ARRAY[2], NULL, clock_timestamp()) = 'not_refused');
CREATE TEMP TABLE saved_undo AS SELECT u.* FROM public.work_day_unpaired_undos u WHERE u.session_id = pg_temp.k(2);
SELECT pg_temp.ok('a receipt predates the next migration pass', (SELECT count(*) = 1 FROM saved_undo));
CREATE TEMP TABLE standing AS SELECT to_jsonb(r) AS row FROM public.work_day_refusals r;
\ir ../migrations/20261230073500_work_day_refusals.sql
\ir ../migrations/20261230074500_work_day_answer_order.sql
SELECT pg_temp.ok('a second apply keeps every answer and every emptied session', (SELECT count(*) FROM standing) = (SELECT count(*) FROM public.work_day_refusals r JOIN standing s ON s.row = to_jsonb(r))
  AND (SELECT count(*) = 4 FROM public.work_sessions WHERE refusal_id IS NOT NULL));
SELECT pg_temp.ok('and says each thing once', col_description('public.work_sessions'::regclass, 3) NOT LIKE '%Since 20261230073500%Since 20261230073500%'
  AND (SELECT count(*) = 1 FROM pg_trigger WHERE tgname = 'skip_refused_day') AND (SELECT count(*) = 3 FROM public.pipeline_registry WHERE owned_by = 'refuse_work_sessions'));

-- A deleted account ---------------------------------------------------------------------------------------------------
BEGIN;
DELETE FROM public.vehicle_images;
DELETE FROM auth.users WHERE id = pg_temp.k(2);
SELECT pg_temp.ok('a deleted account leaves no answer and no emptied session behind', NOT EXISTS (SELECT 1 FROM public.work_day_refusals WHERE user_id = pg_temp.k(2))
  AND NOT EXISTS (SELECT 1 FROM public.work_sessions WHERE id = pg_temp.k(4)) AND (SELECT count(*) = 3 FROM public.work_sessions WHERE refusal_id IS NOT NULL));
ROLLBACK;

-- The rollback ----------------------------------------------------------------------------------------------------------
\ir ../rollbacks/20261230074500_work_day_answer_order_down.sql
SELECT pg_temp.ok('rollback retains private answers when present',
  (SELECT prosrc FROM pg_proc WHERE oid = 'public.refuse_work_sessions(uuid[],text,timestamptz,uuid)'::regprocedure)
      = (SELECT prosrc FROM original_writer)
  AND EXISTS (SELECT 1 FROM public.work_day_unpaired_undos u JOIN saved_undo s ON to_jsonb(s) = to_jsonb(u)));
\ir ../migrations/20261230074500_work_day_answer_order.sql
SELECT pg_temp.ok('reapplying honors retained undos',
  pg_temp.say(ARRAY[2], 'date', (SELECT said_at FROM saved_undo)) = 'older' AND pg_temp.standing(2) = 'none');
\ir ../rollbacks/20261230074500_work_day_answer_order_down.sql
\ir ../rollbacks/20261230073500_work_day_refusals_down.sql
SELECT pg_temp.ok('the rollback gives every refused day its car and its person back', (SELECT count(*) = 7 AND bool_and(w.vehicle_id IS NOT NULL AND w.user_id IS NOT NULL) FROM public.work_sessions w WHERE w.id IN (SELECT id FROM before))
  AND pg_temp.days_of(2, 101) = '03-02' AND pg_temp.days_of(1, 103) = '03-02 03-05 03-06');
SELECT pg_temp.ok('and takes the rest away', to_regclass('public.work_day_refusals') IS NULL AND to_regproc('public.refuse_work_sessions') IS NULL
  AND NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'skip_refused_day') AND NOT EXISTS (SELECT 1 FROM public.stack_substrates WHERE declared_table IS NOT NULL)
  AND NOT EXISTS (SELECT 1 FROM public.pipeline_registry WHERE owned_by = 'refuse_work_sessions' AND table_name IN ('work_sessions','work_day_refusals'))
  AND (SELECT count(*) = 2 FROM pg_attribute WHERE attrelid = 'public.work_sessions'::regclass AND attname IN ('vehicle_id', 'user_id') AND attnotnull)
  AND col_description('public.work_sessions'::regclass, 3) = 'Vehicle worked on.');
SELECT pg_temp.ok('the driver runs as before', (public.derive_work_sessions_due(40) ->> 'vehicles_due')::int >= 0);

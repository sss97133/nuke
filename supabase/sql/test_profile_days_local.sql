-- Isolated PostgreSQL 17 contract for 20261230113327_profile_days_local.sql: the calendar, the day it opens and the latest work are cut where the
-- person was. Fixture: the places, cars and sessions of test_work_days.sql, which this file runs first, then its migration again.
-- Fixture rows only, in a disposable database named dm_refinement_<name>; run from the repo root. -- ALLOW_RAW_TESTIMONY_WRITE
-- Sections: before; each photo's day; one day is a slice of all of them; the calendar; the capped list; the day it opens; the latest work;
-- what other people get; the work left; nothing moved; the plan; a second apply, a moved-on reader, the rollback.
\ir test_work_days.sql
\ir ../migrations/20261230101517_work_days.sql

-- Live shapes (prod, 2026-12-30) of what the four readers read.
ALTER TABLE public.vehicles ADD COLUMN is_public boolean DEFAULT true, ADD COLUMN make text, ADD COLUMN model text;
ALTER TABLE public.work_sessions ADD COLUMN title text, ADD COLUMN work_type text, ADD COLUMN work_description text, ADD COLUMN total_job_cost numeric(10,2) DEFAULT 0,
  ADD COLUMN image_count integer NOT NULL DEFAULT 0;
CREATE TABLE public.vehicle_images (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id), user_id uuid, image_url text NOT NULL, thumbnail_url text, file_name text,
  taken_at timestamptz, created_at timestamptz DEFAULT now(), latitude numeric(10,8), longitude numeric(11,8), exif_data jsonb, is_sensitive boolean NOT NULL DEFAULT false,
  is_document boolean DEFAULT false, doc_flag boolean, is_duplicate boolean DEFAULT false, is_superseded boolean DEFAULT false, vision_gate_status text, image_vehicle_match_status text,
  vehicle_image_gallery_eligible boolean DEFAULT true);  -- a function of the row in production
CREATE INDEX idx_vehicle_images_user_contrib_day ON public.vehicle_images USING btree (user_id, COALESCE(taken_at, created_at));
CREATE INDEX idx_vehicle_images_gps_cover ON public.vehicle_images USING btree (vehicle_id, id) INCLUDE (taken_at, latitude, longitude, is_sensitive, is_superseded, is_duplicate,
  vision_gate_status, image_vehicle_match_status) WHERE ((latitude IS NOT NULL) AND (longitude IS NOT NULL) AND (NULLIF(btrim(image_url), ''::text) IS NOT NULL));
CREATE INDEX idx_vehicle_images_capture_ledger ON public.vehicle_images USING btree (user_id, COALESCE(taken_at, created_at), ((exif_data ->> 'uuid'::text)))
  INCLUDE (id, taken_at, created_at, vehicle_id, vision_gate_status) WHERE (user_id IS NOT NULL);
CREATE TABLE public.vehicle_timeline_events (user_id uuid, vehicle_id uuid REFERENCES public.vehicles (id), event_date date);
CREATE TABLE public.receipts (id uuid DEFAULT gen_random_uuid(), user_id uuid, vendor_name text, total_amount numeric, vehicle_id uuid REFERENCES public.vehicles (id), transaction_date date, purchase_date date, receipt_date date);
-- What the receipt reads about a photo is another contract's (test_definer_readers_scan_rules.sql): here it finds nothing.
CREATE TABLE public.vehicle_observations (vehicle_id uuid REFERENCES public.vehicles (id), kind text, content_text text, structured_data jsonb, observed_at timestamptz, ingested_at timestamptz,
  agent_model text, agent_tier text, is_superseded boolean);
CREATE TYPE public.image_scan_rule AS (path text, tier text);
CREATE TABLE public.image_scan_rules_compiled (surface text, rules public.image_scan_rule[]);
CREATE FUNCTION public.image_scan_rules(p_surface text) RETURNS public.image_scan_rule[] LANGUAGE sql STABLE AS $$ SELECT '{}'::public.image_scan_rule[] $$;
CREATE FUNCTION public.image_scan_metadata_for_viewer(p_meta jsonb, p_user_id uuid, p_vehicle_id uuid, p_rules public.image_scan_rule[]) RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT NULL::jsonb $$;
CREATE FUNCTION public.image_reading_tier_is_automatic(p_tier text) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT false $$;
CREATE TABLE public.done_checks (key text PRIMARY KEY CHECK (key ~ '^[a-z0-9]+(-[a-z0-9]+){1,8}$'), expectation text NOT NULL CHECK (length(btrim(expectation)) BETWEEN 12 AND 200),
  count_sql text NOT NULL CHECK (count_sql ~* '^\s*(select|with)\s' AND position(';' in count_sql) = 0), said_done_in text NOT NULL, stall_days integer NOT NULL DEFAULT 3, closed_at timestamptz,
  closed_reason text CHECK (length(btrim(closed_reason)) >= 20));
\ir ../rollbacks/20261230113327_profile_days_local_down.sql
REVOKE ALL ON FUNCTION public.get_user_contribution_calendar(uuid), public.get_user_contribution_days(uuid), public.get_user_understanding(uuid, integer), public.get_user_day_receipt(uuid, date) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_user_contribution_calendar(uuid), public.get_user_contribution_days(uuid), public.get_user_understanding(uuid, integer) FROM anon;
DROP TABLE start_state, rows_before;
CREATE TEMP TABLE start_state AS SELECT proname, md5(prosrc) AS body, proacl::text AS acl, prosecdef, proconfig::text AS cfg FROM pg_proc
 WHERE proname IN ('get_user_contribution_calendar', 'get_user_contribution_days', 'get_user_understanding', 'get_user_day_receipt', 'day_at_longitude', 'work_visits', 'work_days');

-- Car 101 is public, 103 is not, 105 is deleted (test_work_days.sql says how). The camera stands 7 h 40 min behind UTC at the shop, 40 min ahead on the trip.
UPDATE public.vehicles SET is_public = (id <> pg_temp.k(103)), make = 'Make', model = 'Model';
INSERT INTO public.vehicle_images (id, user_id, vehicle_id, image_url, taken_at, created_at, latitude, longitude, is_duplicate, is_sensitive, is_document, doc_flag, vehicle_image_gallery_eligible)
SELECT pg_temp.k(p.n), pg_temp.k(p.who), pg_temp.k(p.car), CASE WHEN p.kind = 'no file' THEN '' ELSE 'https://fixture.invalid/' || p.n END, p.at, coalesce(p.made, '2026-07-01'), CASE WHEN p.lon IS NOT NULL THEN 36 END, p.lon,
       p.kind = 'duplicate', p.kind = 'sensitive', p.kind = 'document', p.kind = 'flagged',
       p.kind NOT IN ('not eligible', 'duplicate', 'document', 'no file')
  FROM (VALUES
    (601, 1, 101,  timestamptz '2026-03-02 01:30', -115.0, '', NULL::timestamptz),   -- the evening before
    (602, 1, 101,  '2026-03-02 17:00', -115.0, '', NULL),
    (603, 1, 101,  '2026-03-02 18:00', -115.0, 'duplicate', NULL),                     -- counted, and not on the day's receipt
    (604, 1, 101,  '2026-03-05 03:00', NULL, '', NULL),                                -- no place: the last one before it
    (605, 1, 103,  '2026-03-05 20:30', -115.0, '', NULL),                              -- a car that is not public
    (606, 1, NULL, '2026-03-05 21:30', -115.0, '', NULL),                              -- no car
    (607, 1, 101,  '2026-03-05 22:00', -115.0, 'sensitive', NULL),
    (608, 1, 101,  '2026-03-05 22:05', -115.0, 'document', NULL),
    (609, 1, 101,  '2026-03-05 22:10', -115.0, 'flagged', NULL),
    (610, 1, 101,  '2026-03-05 22:15', -115.0, 'not eligible', NULL),
    (611, 1, 105,  '2026-03-05 22:20', -115.0, '', NULL),                              -- a deleted car
    (612, 1, 101,  '2026-03-06 01:30', -115.0, '', NULL),                              -- UTC says the 6th
    (613, 1, 101,  '2026-03-20 00:00', NULL, '', NULL),                                -- a date stored as a time
    (614, 1, 101,  '2026-03-26 16:00', -115.0, '', NULL),
    (615, 1, 101,  '2026-03-26 23:00', -115.0, '', NULL),
    (616, 1, 101,  '2026-04-10 23:50', 10.0, '', NULL),                                -- the trip: already tomorrow
    (617, 1, NULL, '2026-04-20 23:50', NULL, '', NULL),
    (618, 1, 101,  NULL, NULL, '', '2026-05-05 12:00'),                                -- no capture time: the day it arrived
    (619, 1, 101,  '2026-05-06 14:00', 170.0, 'no file', NULL),                        -- its file has not arrived: the last place before it
    (620, 1, 106,  '2026-06-10 23:00', -115.0, '', NULL),
    (621, 1, 106,  '2026-06-11 03:00', -115.0, '', NULL),
    (622, 1, 101,  '1999-12-31 12:00', -115.0, '', NULL),                              -- older than the calendar
    (623, 1, 101,  '1998-06-01 02:00', NULL, '', NULL),                                -- older than any place: the first one known
    (630, 2, 101,  '2026-03-02 23:00', NULL, '', NULL)) AS p (n, who, car, at, lon, kind, made);  -- a person with no place at all
INSERT INTO public.vehicle_timeline_events VALUES (pg_temp.k(1), pg_temp.k(101), '2026-03-01'), (pg_temp.k(1), pg_temp.k(103), '2026-03-01'), (pg_temp.k(1), pg_temp.k(101), '1999-01-01');
INSERT INTO public.receipts (user_id, vendor_name, total_amount, vehicle_id, transaction_date) VALUES (pg_temp.k(1), 'Vendor', 12, pg_temp.k(101), '2026-03-01');
-- Hours stated for an evening whose UTC date is the next day.
INSERT INTO public.work_sessions (id, user_id, vehicle_id, session_date, start_time, end_time, duration_minutes, session_type, place_id, owner_confirmed_at)
VALUES (pg_temp.k(60), pg_temp.k(1), pg_temp.k(106), '2026-06-11', '2026-06-11 01:00', '2026-06-11 02:00', 60, 'owner_testimony', pg_temp.k(501), '2026-07-01');
UPDATE public.work_sessions w SET title = x.title, work_type = x.type, work_description = x.story, total_job_cost = x.cost, image_count = x.frames
  FROM (VALUES (1, 'Evening on the carburetor', 'carburetor', 'Rebuilt it.', 100.00, 12), (3, 'Cleaned the block', NULL, 'Block cleaned.', 70.00, 5), (4, NULL, 'detail', NULL, 0.00, 3),
               (5, NULL, 'detail', NULL, 30.50, 1), (6, 'Private car', 'brakes', 'Private story.', 50.00, 2), (7, 'Private car again', 'brakes', NULL, 50.00, 2)) AS x (n, title, type, story, cost, frames)
 WHERE w.id = pg_temp.k(x.n);
CREATE TEMP TABLE rows_before AS SELECT w.id, to_jsonb(w) AS row FROM public.work_sessions w UNION ALL SELECT i.id, to_jsonb(i) FROM public.vehicle_images i;
CREATE FUNCTION pg_temp.shape(c jsonb) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(concat_ws(' ', CASE WHEN x ->> 'day' ~ '^2026' THEN substr(x ->> 'day', 6) ELSE x ->> 'day' END, x ->> 'photos', x ->> 'events', x ->> 'work', x ->> 'work_minutes', coalesce(x ->> 'work_cost', 'masked')), E'\n' ORDER BY x ->> 'day')
    FROM jsonb_array_elements(c) x $$;
CREATE FUNCTION pg_temp.receipt(d date, who uuid DEFAULT pg_temp.k(1)) RETURNS text LANGUAGE sql AS $$
  SELECT concat_ws(' | ', (SELECT string_agg(n.n::text, ' ' ORDER BY n.n) FROM generate_series(601, 630) n JOIN jsonb_array_elements(r -> 'photos') p ON p ->> 'id' = pg_temp.k(n.n)::text),
                   (SELECT string_agg(concat_ws(' ', w ->> 'title', coalesce(w ->> 'duration_minutes', '-'), coalesce(w ->> 'total_job_cost', '-')), ', ' ORDER BY o) FROM jsonb_array_elements(r -> 'work_sessions') WITH ORDINALITY AS x (w, o)),
                   (SELECT string_agg(concat_ws(' ', 'gap', g ->> 'minutes', (SELECT 'stated by ' || n.n FROM num n WHERE n.id = (g ->> 'testimony_id')::uuid)), ', ') FROM jsonb_array_elements(r -> 'gaps') g))
    FROM public.get_user_day_receipt(who, d) r $$;
CREATE FUNCTION pg_temp.latest(p_limit integer) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(concat_ws(' ', substr(l ->> 'date', 6), n.n, l ->> 'title', l ->> 'frames', coalesce(l ->> 'minutes', '-'), coalesce(l ->> 'cost', '-'), l ->> 'story'), E'\n' ORDER BY o)
    FROM jsonb_array_elements(public.get_user_understanding(pg_temp.k(1), p_limit) -> 'latest') WITH ORDINALITY AS x (l, o) JOIN num n ON n.id = (l ->> 'vehicle_id')::uuid $$;

-- Before ---------------------------------------------------------------------------------------------------------------------
SELECT pg_temp.ok('the readers start from the live bodies', (SELECT array_agg(body ORDER BY proname) @> ARRAY['9d8376b1400e3cab59dd575a0d007e01', '28d1f626dad2fdc150c875747c6c7b9e', '09926873951bb40cd1ee2101d0ed75f0', '52fa6ef6039646f479fb4a3bb341603c'] FROM start_state));
SELECT pg_temp.sign_in(1);
SELECT pg_temp.ok('which put an evening on the next day, twice, and lose the evening it was',
  (SELECT c ~ E'(^|\n)03-02 3 0 1 120 100\n' AND c ~ E'\n03-10 0 0 2 90 100\n' AND c !~ '03-04' FROM pg_temp.shape(public.get_user_contribution_calendar(pg_temp.k(1))) c));
SELECT pg_temp.sign_in(3);
SELECT pg_temp.ok('and tell one signed-in person what another did on a car that is not public',
  (SELECT bool_or(l ->> 'vehicle_id' = pg_temp.k(103)::text) AND bool_or(l ->> 'story' = 'Private story.') FROM jsonb_array_elements(public.get_user_understanding(pg_temp.k(1), 40) -> 'latest') l));
SELECT pg_temp.sign_in(NULL);

\ir ../migrations/20261230113327_profile_days_local.sql

-- Each photo's day --------------------------------------------------------------------------------------------------------------
SELECT pg_temp.ok('a photo is on the day it was where it was taken, and says how that is known', (SELECT string_agg(concat_ws(' ', n.n, d.day, d.day_from), E'\n' ORDER BY n.n)
    FROM generate_series(601, 630) n JOIN public.photo_days(pg_temp.k(1)) d ON d.image_id = pg_temp.k(n.n)) = $$601 2026-03-01 place
602 2026-03-02 place
603 2026-03-02 place
604 2026-03-04 last place
605 2026-03-05 place
606 2026-03-05 place
607 2026-03-05 place
608 2026-03-05 place
609 2026-03-05 place
610 2026-03-05 place
611 2026-03-05 place
612 2026-03-05 place
613 2026-03-20 date
614 2026-03-26 place
615 2026-03-26 place
616 2026-04-11 place
617 2026-04-21 last place
618 2026-05-05 last place
619 2026-05-06 last place
620 2026-06-10 place
621 2026-06-10 place
622 1999-12-31 place
623 1998-05-31 last place$$);
SELECT pg_temp.ok('a person with no place anywhere reads the UTC day', (SELECT array_agg((day, day_from)::text) = ARRAY['(2026-03-02,UTC)'] FROM public.photo_days(pg_temp.k(2))));
SELECT pg_temp.ok('every photo once, with its car', (SELECT count(*) = 23 AND count(DISTINCT d.image_id) = 23 AND bool_and(d.vehicle_id IS NOT DISTINCT FROM i.vehicle_id AND d.at = coalesce(i.taken_at, i.created_at))
  FROM public.photo_days(pg_temp.k(1)) d JOIN public.vehicle_images i ON i.id = d.image_id));

-- One day is a slice of all of them ------------------------------------------------------------------------------------------------
CREATE TEMP TABLE slices AS SELECT p.n AS person, g::date AS asked, d.* FROM (VALUES (1), (2)) p (n)
  CROSS JOIN LATERAL (SELECT min(x.day) - 2 AS a, max(x.day) + 2 AS b FROM public.photo_days(pg_temp.k(p.n)) x) r
  CROSS JOIN LATERAL generate_series(r.a, r.b, interval '1 day') g CROSS JOIN LATERAL public.photo_days(pg_temp.k(p.n), g::date) d;
SELECT pg_temp.ok('asked for one day at a time, every photo is on the same day for the same reason',
  (SELECT count(*) = 24 AND bool_and(asked = day) FROM slices)
  AND NOT EXISTS (SELECT 1, image_id, vehicle_id, at, day, day_from FROM public.photo_days(pg_temp.k(1)) EXCEPT SELECT person, image_id, vehicle_id, at, day, day_from FROM slices)
  AND NOT EXISTS (SELECT 2, image_id, vehicle_id, at, day, day_from FROM public.photo_days(pg_temp.k(2)) EXCEPT SELECT person, image_id, vehicle_id, at, day, day_from FROM slices));

-- The calendar: day, photos, events, work, minutes, cost ------------------------------------------------------------------------------
SELECT pg_temp.sign_in(1);
SELECT pg_temp.ok('the person''s own calendar', pg_temp.shape(public.get_user_contribution_calendar(pg_temp.k(1))) = $$01-31 0 0 1 5 0
03-01 1 2 1 0 0
03-02 2 0 1 120 100
03-04 1 0 1 60 0
03-05 8 0 3 130 101
03-10 0 0 1 50 50
03-12 0 0 1 20 0
03-13 0 0 1 10 0
03-14 0 0 1 10 0
03-20 1 0 1 0 0
03-21 0 0 1 20 0
03-24 0 0 1 15 0
03-25 0 0 1 0 0
03-26 2 0 2 155 0
03-28 0 0 1 12 0
03-30 0 0 1 50 0
04-01 0 0 1 5 0
04-11 1 0 1 9 0
04-21 1 0 1 9 0
05-05 1 0 0 0 0
05-06 1 0 0 0 0
06-02 0 0 1 0 0
06-03 0 0 1 0 0
06-04 0 0 1 110 0
06-10 2 0 1 60 0$$);
SELECT pg_temp.ok('its work days and minutes are those of work_days()', (SELECT count(*) = 23 AND bool_and(w.day IS NOT NULL AND c.day IS NOT NULL AND c.minutes = coalesce(w.minutes, 0)) FROM
    (SELECT (x ->> 'day')::date AS day, (x ->> 'work_minutes')::int AS minutes FROM jsonb_array_elements(public.get_user_contribution_calendar(pg_temp.k(1))) x WHERE (x ->> 'work')::int > 0) c
    FULL JOIN (SELECT day, sum(minutes)::int AS minutes FROM public.work_days(pg_temp.k(1)) GROUP BY 1) w ON w.day = c.day));
SELECT pg_temp.ok('no photo is lost, but the two older than the calendar', (SELECT sum((x ->> 'photos')::int) = 21 FROM jsonb_array_elements(public.get_user_contribution_calendar(pg_temp.k(1))) x));

-- The capped list: the same numbers, newest first ----------------------------------------------------------------------------------------
SELECT pg_temp.ok('the list says what the calendar says', NOT EXISTS (
    SELECT 1 FROM (SELECT (x ->> 'day')::date AS day, k.kind, k.n FROM jsonb_array_elements(public.get_user_contribution_calendar(pg_temp.k(1))) x
                    CROSS JOIN LATERAL (VALUES ('photo', (x ->> 'photos')::int), ('event', (x ->> 'events')::int), ('work', (x ->> 'work')::int)) AS k (kind, n) WHERE k.n > 0) c
      FULL JOIN public.get_user_contribution_days(pg_temp.k(1)) d ON d.day = c.day AND d.kind = c.kind WHERE c.n IS DISTINCT FROM d.n)
  AND (SELECT bool_and(l.said = l.newest) FROM (SELECT d.said, row_number() OVER (ORDER BY d.day DESC, d.kind) AS newest
                                                   FROM public.get_user_contribution_days(pg_temp.k(1)) WITH ORDINALITY AS d (day, kind, n, said)) l));

-- The day it opens --------------------------------------------------------------------------------------------------------------------------
SELECT pg_temp.ok('an evening opens on its own day, with the hours and the cost on the day the work ended',
  pg_temp.receipt('2026-03-01') = '601 | Evening on the carburetor - -' AND pg_temp.receipt('2026-03-02') = '602 | Evening on the carburetor 120 100.00');
SELECT pg_temp.ok('and so does work told twice, once', pg_temp.receipt('2026-03-05') = '605 606 607 608 609 610 611 612 | work session 10 -, Cleaned the block 90 70.00, detail 30 30.50 | gap 190'
  AND pg_temp.receipt('2026-03-10') = 'Private car 50 50.00');
SELECT pg_temp.ok('the UTC day it used to be on is empty', pg_temp.receipt('2026-03-06') = '' AND pg_temp.receipt('2026-04-10') = '' AND pg_temp.receipt('2026-04-11') = '616 | work session 9 -');
SELECT pg_temp.ok('a photo with no capture time is not on it', pg_temp.receipt('2026-05-05') = '');
SELECT pg_temp.ok('hours stated between two photos fill the gap, also when their UTC date is the next day',
  pg_temp.receipt('2026-03-26') = '614 615 | work session 35 -, work session 120 - | gap 420 stated by 20' AND pg_temp.receipt('2026-06-10') = '620 621 | work session 60 - | gap 240 stated by 60');
SELECT pg_temp.ok('receipts stay on the day printed on them', (SELECT jsonb_array_length(public.get_user_day_receipt(pg_temp.k(1), '2026-03-01') -> 'receipts') = 1 AND jsonb_array_length(public.get_user_day_receipt(pg_temp.k(1), '2026-03-02') -> 'receipts') = 0));
SELECT pg_temp.ok('every day of the calendar opens on the same work, minutes and cost, and on its photos', (SELECT count(*) = 25 AND bool_and(
      (r #>> '{facets,work}')::int = (x ->> 'work')::int
      AND (SELECT coalesce(sum((w ->> 'duration_minutes')::int), 0) FROM jsonb_array_elements(r -> 'work_sessions') w) = (x ->> 'work_minutes')::int
      AND (SELECT round(coalesce(sum((w ->> 'total_job_cost')::numeric), 0)) FROM jsonb_array_elements(r -> 'work_sessions') w) = (x ->> 'work_cost')::int
      AND (r #>> '{facets,photos}')::int = (x ->> 'photos')::int - CASE WHEN x ->> 'day' IN ('2026-03-02', '2026-05-05') THEN 1 ELSE 0 END)
  FROM jsonb_array_elements(public.get_user_contribution_calendar(pg_temp.k(1))) x CROSS JOIN LATERAL public.get_user_day_receipt(pg_temp.k(1), (x ->> 'day')::date) r));

-- The latest work --------------------------------------------------------------------------------------------------------------------------------
SELECT pg_temp.ok('Today counts days, not sessions', (SELECT u @> '{"days_understood": 23, "days_today": 23, "frames_understood": 20, "is_owner_view": true}' FROM public.get_user_understanding(pg_temp.k(1)) u));
SELECT pg_temp.ok('one row a car and day, on the day the work ended', pg_temp.latest(40) ~ E'^06-10 106 work session 0 60 -\n06-04 106 work session 0 110 -\n04-21 101 '
  AND pg_temp.latest(40) ~ E'\n03-05 101 Cleaned the block 5 90 70.00 Block cleaned.\n' AND pg_temp.latest(40) ~ E'\n03-02 101 Evening on the carburetor 12 120 100.00 Rebuilt it.\n01-31 101 '
  AND pg_temp.latest(40) !~ '(03-01|06-02|06-03) ' AND (SELECT count(*) = 21 FROM regexp_split_to_table(pg_temp.latest(40), E'\n')));
SELECT pg_temp.ok('as many as asked, the newest', pg_temp.latest(2) = E'06-10 106 work session 0 60 -\n06-04 106 work session 0 110 -' AND pg_temp.latest(0) IS NULL);
CREATE TEMP TABLE own AS SELECT public.get_user_contribution_calendar(pg_temp.k(1)) AS calendar, public.get_user_understanding(pg_temp.k(1), 40) AS u,
  (SELECT jsonb_agg(to_jsonb(d)) FROM public.get_user_contribution_days(pg_temp.k(1)) d) AS days, public.get_user_day_receipt(pg_temp.k(1), '2026-03-05') AS r;

-- What other people get: public cars and gallery photos, no title, no cost ---------------------------------------------------------------------------
SELECT pg_temp.sign_in(3);
SELECT pg_temp.ok('somebody else''s view of the calendar', pg_temp.shape(public.get_user_contribution_calendar(pg_temp.k(1))) = $$01-31 0 0 1 5 masked
03-01 1 1 1 0 masked
03-02 1 0 1 120 masked
03-04 1 0 1 60 masked
03-05 1 0 2 120 masked
03-20 1 0 1 0 masked
03-21 0 0 1 20 masked
03-24 0 0 1 15 masked
03-25 0 0 1 0 masked
03-26 2 0 2 155 masked
03-28 0 0 1 12 masked
03-30 0 0 1 50 masked
04-01 0 0 1 5 masked
04-11 1 0 1 9 masked
04-21 0 0 1 9 masked
05-05 1 0 0 0 masked
06-02 0 0 1 0 masked
06-03 0 0 1 0 masked
06-04 0 0 1 110 masked
06-10 2 0 1 60 masked$$ AND (SELECT bool_and((x ->> 'money_masked')::boolean) FROM jsonb_array_elements(public.get_user_contribution_calendar(pg_temp.k(1))) x));
SELECT pg_temp.ok('and of a day: its public photos, work by type, no cost, no gaps', pg_temp.receipt('2026-03-05') = '612 | detail 90 -, detail 30 -' AND pg_temp.receipt('2026-03-10') = ''
  AND pg_temp.receipt('2026-03-02') = '602 | carburetor 120 -' AND jsonb_array_length(public.get_user_day_receipt(pg_temp.k(1), '2026-03-01') -> 'receipts') = 0);
SELECT pg_temp.ok('and of the latest work: nothing on a car that is not public, no title, no cost', (SELECT u @> '{"days_understood": 19, "frames_understood": 18, "is_owner_view": false}'
    AND u::text !~ 'Private|Evening|Cleaned the block|[0-9]\.[0-9]' AND NOT (u -> 'latest') @> jsonb_build_array(jsonb_build_object('vehicle_id', pg_temp.k(103)))
    AND NOT (u -> 'latest') @> jsonb_build_array(jsonb_build_object('vehicle_id', pg_temp.k(105))) FROM public.get_user_understanding(pg_temp.k(1), 40) u));
SELECT pg_temp.sign_in(NULL);
SET ROLE anon;
SELECT pg_temp.ok('logged out: the day opens as for somebody else, the rest is refused', pg_temp.receipt('2026-03-05') = '612 | detail 90 -, detail 30 -'
  AND pg_temp.refusal(format('SELECT public.get_user_contribution_calendar(%L)', pg_temp.k(1))) = '42501' AND pg_temp.refusal(format('SELECT public.get_user_understanding(%L)', pg_temp.k(1))) = '42501');
RESET ROLE;
GRANT SELECT ON own TO authenticated;
SELECT pg_temp.sign_in(1);
SET ROLE authenticated;
SELECT pg_temp.ok('a signed-in person gets the same under the API''s role', (SELECT o.calendar = public.get_user_contribution_calendar(pg_temp.k(1)) FROM own o));
RESET ROLE;
SELECT pg_temp.ok('nobody but the server calls the folds under the readers, which answer for any person asked', (SELECT count(*) = 8 AND bool_and(NOT has_function_privilege(r, f, 'EXECUTE') AND has_function_privilege('service_role', f, 'EXECUTE'))
  FROM unnest(ARRAY['public.photo_days(uuid, date)', 'public.work_visit_facts(uuid)', 'public.profile_day_counts(uuid, boolean)', 'public.day_at_longitude(timestamptz, numeric)']) f CROSS JOIN unnest(ARRAY['anon', 'authenticated']) r));

-- The work left, counted as done_checks_record() counts it -----------------------------------------------------------------------------------------------
CREATE FUNCTION pg_temp.left_over() RETURNS text LANGUAGE plpgsql AS $$ DECLARE r text; BEGIN
  EXECUTE 'SELECT x.left_n::bigint || '' of '' || x.of_n::bigint FROM (' || (SELECT count_sql FROM public.done_checks) || E'\n) x' INTO STRICT r; RETURN r; END $$;
SELECT pg_temp.ok('the sessions whose stored date is not a day they happened on', (SELECT key = 'work-sessions-dated-where-they-happened' AND stall_days = 3 AND closed_at IS NULL FROM public.done_checks)
  AND pg_temp.left_over() = '9 of 32');
BEGIN;
UPDATE public.work_sessions w SET session_date = v.days[1] FROM public.work_visits(pg_temp.k(1)) v WHERE w.id = ANY (v.session_ids);
SELECT pg_temp.ok('none, once they are dated where they happened, and the readers say the same', pg_temp.left_over() = '0 of 32'
  AND (SELECT o.calendar = public.get_user_contribution_calendar(pg_temp.k(1)) AND o.r = public.get_user_day_receipt(pg_temp.k(1), '2026-03-05') FROM own o));
ROLLBACK;

-- Nothing moved, the plan, a second apply, a moved-on reader, the rollback -----------------------------------------------------------------------------------
SELECT pg_temp.ok('no session and no photo was written', NOT EXISTS (SELECT 1 FROM (SELECT w.id, to_jsonb(w) AS row FROM public.work_sessions w UNION ALL SELECT i.id, to_jsonb(i) FROM public.vehicle_images i) n
  FULL JOIN rows_before b ON b.id = n.id WHERE n.row IS DISTINCT FROM b.row));
-- Opening a photo's row costs seconds on a real library. The predicates have to stay the ones the two indexes were built with.
SET enable_seqscan = off;
CREATE FUNCTION pg_temp.plan(p_day text) RETURNS text LANGUAGE plpgsql AS $$ DECLARE l text; o text := ''; BEGIN
  FOR l IN EXECUTE 'EXPLAIN ' || (SELECT regexp_replace(regexp_replace(prosrc, '\mp_user\M', quote_literal(pg_temp.k(1)) || '::uuid', 'g'), '\mp_day\M', p_day, 'g') FROM pg_proc WHERE proname = 'photo_days') LOOP o := o || l || E'\n'; END LOOP; RETURN o; END $$;
SELECT pg_temp.ok('a library''s days are read from two indexes, without opening a photo', (SELECT p ~ 'Index Only Scan using idx_vehicle_images_capture_ledger' AND p ~ 'Index Only Scan using idx_vehicle_images_gps_cover'
  AND p !~ '(Seq Scan|Index Scan using \S+|Bitmap Heap Scan) on vehicle_images' FROM pg_temp.plan('NULL::date') p));
SELECT pg_temp.ok('and one day opens at most the nearest photo with a place', (SELECT p !~ 'Seq Scan on vehicle_images' AND p !~ 'Index Scan using idx_vehicle_images_gps' FROM pg_temp.plan('DATE ''2026-03-05''') p));
RESET enable_seqscan;
\ir ../migrations/20261230113327_profile_days_local.sql
SELECT pg_temp.ok('a second apply changes nothing', (SELECT o.calendar = public.get_user_contribution_calendar(pg_temp.k(1)) AND o.u = public.get_user_understanding(pg_temp.k(1), 40) AND o.r = public.get_user_day_receipt(pg_temp.k(1), '2026-03-05')
    AND o.days = (SELECT jsonb_agg(to_jsonb(d)) FROM public.get_user_contribution_days(pg_temp.k(1)) d) FROM own o) AND (SELECT count(*) = 1 FROM public.done_checks));
SELECT pg_temp.ok('the readers keep their grants and settings', (SELECT count(*) = 7 AND bool_and(p.proacl::text = s.acl AND p.prosecdef = s.prosecdef AND (p.proconfig::text IS NOT DISTINCT FROM s.cfg) = (s.proname <> 'day_at_longitude')
    AND (md5(p.prosrc) = s.body) = (s.proname LIKE 'work_%')) FROM start_state s JOIN pg_proc p USING (proname)));
CREATE OR REPLACE FUNCTION public.get_user_contribution_days(p_user_id uuid) RETURNS TABLE (day date, kind text, n integer) LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public' AS 'SELECT NULL::date, NULL::text, 0';
\set ON_ERROR_STOP off
\ir ../migrations/20261230113327_profile_days_local.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT pg_temp.ok('it stops at a reader somebody else changed', (SELECT prosrc = 'SELECT NULL::date, NULL::text, 0' FROM pg_proc WHERE proname = 'get_user_contribution_days'));
\ir ../rollbacks/20261230113327_profile_days_local_down.sql
SELECT pg_temp.ok('the rollback restores the readers and the day rule, takes the folds away and ends the count', (SELECT count(*) = 7 AND bool_and(md5(p.prosrc) = s.body AND p.proacl::text = s.acl AND p.proconfig::text IS NOT DISTINCT FROM s.cfg)
    FROM start_state s JOIN pg_proc p USING (proname))
  AND to_regproc('public.photo_days') IS NULL AND to_regproc('public.work_visit_facts') IS NULL AND to_regproc('public.profile_day_counts') IS NULL AND (SELECT closed_at IS NOT NULL FROM public.done_checks));

-- Isolated PostgreSQL 17 contract for 20261230163512_vehicle_day_readers.sql: what a car's page opens by day is the day where the car was.
-- Fixture rows only, in a disposable database. The readers start from their live bodies (helpers/vehicle_day_readers_live_20261230.sql); a photo's day and
-- a session's days come from 20261230133412 itself, and 20261230151220 gave the day receipt its photo rule. -- ALLOW_RAW_TESTIMONY_WRITE
--   psql -X -v ON_ERROR_STOP=1 -d dm_refinement_vehicle_day_readers -f supabase/sql/test_vehicle_day_readers.sql
-- Sections: before; when a day begins; the day receipt; who sees it; the photos counted are the photos listed; the session count; reading depth; receipt lines; the payloads; event rows; a second
-- apply, a reader that moved on, the rollback.
\set ON_ERROR_STOP on
SET TimeZone = 'UTC';
\ir helpers/get_vehicle_profile_data_fixture_20261125.sql
SET client_min_messages = warning;
\ir helpers/contact_redactor_live_20261223.sql
SET client_min_messages = notice;
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
  RAISE NOTICE 'PASS %', label;
END $$;
CREATE FUNCTION pg_temp.is(label text, got text, want text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF got IS DISTINCT FROM want THEN RAISE EXCEPTION E'Contract failed: %\n got: %\nwant: %', label, got, want; END IF;
  RAISE NOTICE 'PASS %', label;
END $$;
CREATE FUNCTION pg_temp.k(n integer) RETURNS uuid LANGUAGE sql IMMUTABLE RETURN md5(n::text)::uuid;
SET check_function_bodies = off;

-- The other tables and helpers these readers touch, with the columns they read.
CREATE TYPE public.receipt_doc_kind AS ENUM ('receipt', 'quote');
CREATE TABLE public.receipts (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id), source_document_id uuid, vendor_name text, vendor_address text, invoice_number text, document_kind public.receipt_doc_kind,
  raw_json jsonb, file_url text, receipt_date date, subtotal numeric, tax numeric, total numeric, total_amount numeric, currency text, payment_method text,
  is_superseded boolean, duplicate_of uuid, vendor_organization_id uuid);
CREATE TABLE public.receipt_items (id uuid PRIMARY KEY, receipt_id uuid REFERENCES public.receipts (id), line_number integer, description text, part_number text, quantity numeric,
  unit_price numeric, total_price numeric, line_date date, hours numeric, performer text);
CREATE TABLE public.receipt_vehicle_links (vehicle_id uuid REFERENCES public.vehicles (id), receipt_id uuid REFERENCES public.receipts (id), status text, retired_at timestamptz,
  page_date date, page_date_source text, basis text, confidence numeric);
CREATE TABLE public.organizations (id uuid PRIMARY KEY, name text, business_name text, logo_url text, website text, is_public boolean);
CREATE TABLE public.supply_vendors (vendor_slug text PRIMARY KEY, organization_id uuid);
CREATE TABLE public.supply_vendor_aliases (alias_key text PRIMARY KEY, vendor_slug text);
CREATE TABLE public.work_orders (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles (id));
CREATE TABLE public.component_events (id uuid PRIMARY KEY, event_type text, event_date date, description text, component_table text, cost_cents integer, work_order_id uuid);
CREATE TABLE public.work_order_line_items (id uuid PRIMARY KEY, component_event_id uuid, line_number integer, task_type text, task_description text, hours_labor numeric,
  parts_cost_cents integer, total_cost_cents integer, status text, notes text);
CREATE TABLE public.image_observations (image_id uuid REFERENCES public.vehicle_images (id), vehicle_id uuid REFERENCES public.vehicles (id), is_active boolean, embedding_clip_vitb32 text);
CREATE VIEW public.vehicle_images_public AS SELECT * FROM public.vehicle_images;
CREATE VIEW public.vehicle_timeline_events AS SELECT id, vehicle_id, user_id, event_type, source, event_date, created_at FROM public.timeline_events;
CREATE FUNCTION public.vehicle_image_gallery_eligible(public.vehicle_images_public) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT true $$;
CREATE FUNCTION public.vehicle_image_scan_metadata(uuid) RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT NULL::jsonb $$;
CREATE SCHEMA private;
CREATE FUNCTION private.org_image_custody_allowed(uuid) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT true $$;
CREATE FUNCTION public.organization_vehicle_link_grants(uuid, uuid) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT false $$;
CREATE FUNCTION public.vehicle_publicly_readable(p_is_public boolean, p_deleted_at timestamptz, p_merged_into_vehicle_id uuid) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$
  SELECT coalesce(p_is_public, false) AND (p_deleted_at IS NULL OR p_merged_into_vehicle_id IS NOT NULL) $$;
CREATE FUNCTION public.receipt_doc_kind_quoted(k public.receipt_doc_kind) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$ SELECT coalesce(k::text = 'quote', false) $$;
CREATE FUNCTION public.jsonb_mask_money(j jsonb) RETURNS jsonb LANGUAGE sql IMMUTABLE AS $$
  SELECT public.jsonb_mask_keys(j, ARRAY['total', 'total_amount', 'unit_price', 'amount', 'subtotal', 'tax', 'shipping', 'discount', 'total_parts_cost', 'total_labor_cost', 'total_job_cost', 'parts_total']) $$;
CREATE FUNCTION public.supply_vendor_key(text) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT lower($1) $$;
CREATE FUNCTION public.receipt_item_product_card(uuid) RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT NULL::jsonb $$;
CREATE FUNCTION public.receipt_line_text_for_viewer(text, boolean) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT $1 $$;
CREATE FUNCTION public.receipt_vendor_label(uuid, text, boolean) RETURNS text LANGUAGE sql STABLE AS $$ SELECT $2 $$;
CREATE FUNCTION public.receipt_line_photo_zone(text) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT CASE WHEN $1 ~* 'intake' THEN 'engine' WHEN $1 ~* 'tire' THEN 'wheel' END $$;
CREATE FUNCTION public.receipt_zone_labels(text) RETURNS text[] LANGUAGE sql IMMUTABLE AS $$ SELECT CASE $1 WHEN 'engine' THEN ARRAY['engine_vehicle', 'engine'] WHEN 'wheel' THEN ARRAY['wheel', 'tire'] END $$;
-- One for a confirmed day, nothing for another: the only part of the score that depends on the day.
CREATE FUNCTION public.nuke_image_depth_score(p_gated boolean, p_seen boolean, p_meta jsonb, p_placed boolean, p_clip boolean, p_connected boolean, p_confirmed boolean, p_stale boolean)
  RETURNS numeric LANGUAGE sql IMMUTABLE AS $$ SELECT CASE WHEN p_confirmed THEN 1 ELSE 0 END $$;
-- Live: 0485378f64faa437e40dc580f40ed865.
CREATE FUNCTION public.day_at_longitude(p_at timestamptz, p_longitude numeric) RETURNS date LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $function$
  SELECT (pg_catalog.timezone('UTC', p_at) + pg_catalog.make_interval(secs => (coalesce(p_longitude, 0) * 240)::double precision))::date
$function$;
-- The rule 20261121213000 made, cut to the clauses the rows below exercise.
CREATE FUNCTION public.timeline_event_is_genuine_activity(p_type text, p_source text, p_data_source text, p_meta jsonb, p_merged_from uuid, p_date date, p_created_at timestamptz) RETURNS boolean
  LANGUAGE sql STABLE AS $$ SELECT p_merged_from IS NULL AND coalesce(p_type, '') NOT IN ('pending_analysis', 'photo_session', 'batch_image_upload', 'profile_merged')
    AND coalesce(p_source, '') !~* '(profile_fix|backfill)' AND coalesce(p_data_source, '') !~* '(profile_fix|backfill)' AND coalesce(p_meta ->> 'entry_type', '') <> 'profile_creation' $$;
CREATE TABLE public.done_checks (key text PRIMARY KEY, expectation text NOT NULL, count_sql text NOT NULL, said_done_in text NOT NULL);
CREATE TABLE public.pipeline_registry (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), table_name text NOT NULL, column_name text, owned_by text NOT NULL, description text NOT NULL,
  do_not_write_directly boolean, write_via text, updated_at timestamptz DEFAULT now(), UNIQUE (table_name, column_name));
\ir fixtures/cron_job_register.sql
SELECT count(*) AS registered FROM (SELECT cron.schedule('place-work-sessions', '22,52 * * * *', 'SELECT 1'), public.job_registry_register('place-work-sessions', 'library', 'Places work sessions.', 9000, 2, 0.2, '1 day', 0.02, 'fixture', 'fixture')) j \gset
\ir ../rollbacks/20261230133412_vehicle_days_down.sql
\ir ../migrations/20261230133412_vehicle_days.sql
\ir helpers/vehicle_day_readers_live_20261230.sql
\ir ../migrations/20261230151220_day_receipt_photo_policy.sql
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA public TO anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.vehicle_photo_days(uuid[], date), public.vehicle_track(uuid[]) FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.work_sessions TO anon, authenticated;

CREATE TEMP TABLE start_state AS SELECT p.oid::regprocedure::text AS fn, md5(p.prosrc) AS body, p.proacl::text AS acl, p.prosecdef, p.provolatile, p.proconfig::text AS cfg FROM pg_proc p
 WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('get_daily_work_receipt', 'get_day_card_context', 'get_vehicle_day_depth', 'get_vehicle_day_documents', 'get_vehicle_profile_data', 'intake_live_state', 'get_vehicle_days');
SELECT pg_temp.is('the readers start from their live bodies', (SELECT string_agg(left(body, 8), ' ' ORDER BY fn) FROM start_state WHERE fn NOT LIKE 'get_vehicle_days%'),
  '32b12074 c01e9a9f 31c7cdd3 e00e8e98 c449c31e 70beab3b');

-- Person 1 owns cars 101 and 103 and works on them in Las Vegas (115.17 west: midnight there is 07:40:40.8 UTC). Car 102 has photos and no place. Car 104
-- has one photo in each state, each on a day of its own. Person 2 is a mechanic on cars 101 and 104. Person 3 is a stranger with an account.
INSERT INTO auth.users SELECT pg_temp.k(n) FROM generate_series(1, 3) n;
INSERT INTO public.profiles SELECT pg_temp.k(n) FROM generate_series(1, 3) n;
INSERT INTO public.vehicles (id, year, make, model, user_id, is_public) VALUES (pg_temp.k(101), 1977, 'Chevrolet', 'K5', pg_temp.k(1), true), (pg_temp.k(102), 1970, 'Ford', 'F100', pg_temp.k(1), true),
  (pg_temp.k(103), 1973, 'Pontiac', 'Firebird', pg_temp.k(1), false), (pg_temp.k(104), 1972, 'Dodge', 'D100', pg_temp.k(1), true);
INSERT INTO public.vehicle_contributors (id, vehicle_id, user_id, role, status) VALUES (pg_temp.k(700), pg_temp.k(101), pg_temp.k(2), 'mechanic', 'active'), (pg_temp.k(701), pg_temp.k(104), pg_temp.k(2), 'mechanic', 'active');
INSERT INTO public.vehicle_images (id, vehicle_id, user_id, image_url, source_url, taken_at, created_at, latitude, longitude, is_external, is_sensitive, is_duplicate, is_superseded, vision_gate_status, apple_ml_labels)
SELECT pg_temp.k(n), pg_temp.k(car), pg_temp.k(1), CASE tag WHEN 'no picture' THEN ' ' ELSE 'https://example.test/' || n || '.jpg' END, 'https://example.test/lot/' || n, at::timestamptz, '2026-03-10 12:00+00', CASE WHEN lon IS NOT NULL THEN 36.1 END, lon, false, tag = 'sensitive', tag = 'duplicate', tag = 'superseded',
       CASE tag WHEN 'rejected' THEN 'rejected_personal' WHEN 'other car' THEN 'rejected_misattributed' WHEN 'unchecked' THEN 'review_needed' WHEN 'pending' THEN 'pending' WHEN 'no gate' THEN NULL ELSE 'approved' END, labels
  FROM (VALUES (1, 101, '2026-03-02 20:00+00', -115.17, '', NULL::text[]),            -- 12:19 on the 2nd
               (2, 101, '2026-03-03 02:00+00', -115.17, '', NULL),                    -- 18:19 on the 2nd, the 3rd in UTC
               (3, 101, '2026-03-03 03:00+00', -115.17, 'sensitive', NULL),           -- 19:19 on the 2nd
               (4, 101, '2026-03-03 03:10+00', -115.17, 'duplicate', NULL),
               (5, 101, '2026-03-03 03:20+00', -115.17, 'superseded', NULL),
               (6, 101, '2026-03-03 03:30+00', -115.17, 'rejected', NULL),
               (7, 101, '2026-03-03 19:00+00', -115.17, '', NULL),                    -- 11:19 on the 3rd
               (8, 101, '2026-03-04 05:00+00', NULL, '', NULL),                       -- no place: read where the car last was, 21:19 on the 3rd
               (9, 101, NULL, NULL, '', NULL),                                        -- no time: known by the day it was added
               (10, 101, '2026-03-06 02:00+00', -115.17, '', ARRAY['engine']),        -- 18:19 on the 5th
               (11, 101, '2026-03-07 03:00+00', -115.17, '', ARRAY['engine']),        -- 19:19 on the 6th
               (12, 101, '2026-03-07 20:00+00', -115.17, '', ARRAY['engine', 'tool']), -- 12:19 on the 7th
               (13, 101, '2026-03-20 20:00+00', -80.19, '', NULL),                    -- the car went to Miami
               (14, 101, '2026-03-06 21:00+00', -115.17, 'duplicate', ARRAY['engine']),
               (15, 101, '2026-03-06 22:00+00', -115.17, 'superseded', ARRAY['engine']),
               (21, 102, '2026-03-03 02:00+00', NULL, '', NULL),
               (31, 103, '2026-03-03 02:00+00', -115.17, '', NULL), (37, 101, '2026-03-07 21:00+00', -115.17, 'no picture', ARRAY['wheel']),
               (32, 101, '2026-03-08 20:00+00', -115.17, 'rejected', ARRAY['wheel']), (33, 101, '2026-03-09 20:00+00', -115.17, 'other car', ARRAY['wheel']),
               (34, 101, '2026-03-10 20:00+00', -115.17, 'sensitive', ARRAY['wheel']), (35, 101, '2026-03-11 20:00+00', -115.17, 'unchecked', ARRAY['wheel']), (36, 101, '2026-03-13 20:00+00', -115.17, 'no gate', ARRAY['wheel']),
               (41, 104, '2026-04-01 20:00+00', -115.17, '', NULL), (42, 104, '2026-04-02 20:00+00', -115.17, 'pending', NULL), (43, 104, '2026-04-03 20:00+00', -115.17, 'no gate', NULL),
               (44, 104, '2026-04-04 20:00+00', -115.17, 'unchecked', NULL), (45, 104, '2026-04-05 20:00+00', -115.17, 'sensitive', NULL), (46, 104, '2026-04-06 20:00+00', -115.17, 'rejected', NULL),
               (47, 104, '2026-04-07 20:00+00', -115.17, 'other car', NULL), (48, 104, '2026-04-08 20:00+00', -115.17, 'superseded', NULL), (49, 104, '2026-04-09 20:00+00', -115.17, 'duplicate', NULL),
               (50, 104, '2026-04-11 02:00+00', -115.17, '', NULL), (51, 104, '2026-04-11 03:00+00', -115.17, 'unchecked', NULL), (52, 104, '2026-04-12 20:00+00', -115.17, 'no picture', NULL)) AS t (n, car, at, lon, tag, labels);
INSERT INTO public.work_sessions (id, user_id, vehicle_id, session_date, start_time, end_time, at_longitude, duration_minutes, total_parts_cost, total_labor_cost, total_job_cost, title, work_description, work_type, status, owner_confirmed_at, created_at)
VALUES (pg_temp.k(201), pg_temp.k(1), pg_temp.k(101), '2026-03-02', '2026-03-02 17:00+00', '2026-03-02 23:00+00', -115.17, 300, 10, 200, 210, 'Day work', 'Harness', 'repair', 'derived', now(), now()),
       (pg_temp.k(202), pg_temp.k(1), pg_temp.k(101), '2026-03-03', '2026-03-03 01:00+00', '2026-03-03 04:00+00', -115.17, 120, NULL, 80, 80, 'Evening work', 'Bracket', 'repair', 'derived', NULL, '2026-03-03'),
       (pg_temp.k(203), pg_temp.k(1), pg_temp.k(101), '2026-03-04', '2026-03-04 02:00+00', '2026-03-04 20:00+00', -115.17, 240, 5, 160, 165, 'Past midnight', 'Exhaust', 'repair', 'derived', NULL, now()),
       (pg_temp.k(204), pg_temp.k(1), pg_temp.k(102), '2026-03-03', '2026-03-03 01:00+00', '2026-03-03 04:00+00', NULL, 60, NULL, 40, 40, 'No place', NULL, 'repair', 'derived', NULL, '2026-03-03');
INSERT INTO public.receipts (id, vehicle_id, vendor_name, receipt_date, total, raw_json) VALUES (pg_temp.k(301), pg_temp.k(101), 'Parts house', '2026-03-05', 650, '{"items": [{"name": "Intake"}]}');
INSERT INTO public.receipt_items (id, receipt_id, line_number, description) VALUES (pg_temp.k(311), pg_temp.k(301), 1, 'Intake manifold'), (pg_temp.k(312), pg_temp.k(301), 2, 'Tire set'), (pg_temp.k(313), pg_temp.k(301), 3, 'Shop rags');
INSERT INTO public.receipt_vehicle_links (vehicle_id, receipt_id, status, page_date, page_date_source, basis) VALUES (pg_temp.k(101), pg_temp.k(301), 'linked', '2026-03-05', 'receipt_date', 'cited_document');
INSERT INTO public.timeline_events (id, vehicle_id, user_id, event_type, source, event_date, metadata, merged_from_vehicle_id, created_at)
SELECT pg_temp.k(400 + n), pg_temp.k(101), pg_temp.k(1), type, source, day::date, meta::jsonb, CASE WHEN merged THEN pg_temp.k(102) END, '2026-03-12'
  FROM (VALUES (1, 'repair', 'user_input', '2026-03-05', '{}', false), (2, 'pending_analysis', 'photo_upload', '2026-03-03', '{}', false), (3, 'maintenance', 'profile_fix', '2026-03-06', '{}', false),
               (4, 'maintenance', 'user_input', '2026-03-07', '{}', true), (5, 'note', 'call_history', '2026-03-08', '{}', false)) AS t (n, type, source, day, meta, merged);

-- One day, as the page reads it: photos in order | the session, its minutes and its money | when the day began and ended.
CREATE FUNCTION pg_temp.day(car integer, d date) RETURNS text LANGUAGE sql AS $$
  SELECT coalesce((SELECT string_agg(coalesce(n.n::text, '?'), '+' ORDER BY e.o) FROM jsonb_array_elements(r.j -> 'photos') WITH ORDINALITY e (p, o) LEFT JOIN LATERAL (SELECT n FROM generate_series(1, 60) n WHERE pg_temp.k(n)::text = e.p ->> 'id') n ON true), 'none')
         || ' | ' || CASE jsonb_typeof(r.j -> 'work_session') WHEN 'object' THEN concat_ws(' ', r.j #>> '{work_session,title}', coalesce(r.j #>> '{work_session,duration_minutes}', 'no') || ' min', coalesce(r.j #>> '{work_session,total_parts_cost}', '-') || '/' || coalesce(r.j #>> '{work_session,total_labor_cost}', '-') || '/' || coalesce(r.j #>> '{work_session,total_job_cost}', '-')) ELSE 'no session' END
         || ' | ' || coalesce(to_char((r.j ->> 'day_start')::timestamptz, 'MM-DD HH24:MI:SS') || ' to ' || to_char((r.j ->> 'day_end')::timestamptz, 'MM-DD HH24:MI:SS'), 'no bounds')
    FROM (SELECT public.get_daily_work_receipt(pg_temp.k(car), d) AS j) r WHERE r.j IS NOT NULL $$;
CREATE FUNCTION pg_temp.depth(car integer) RETURNS text LANGUAGE sql AS $$ SELECT string_agg(to_char(day, 'MM-DD') || ' ' || photos || CASE WHEN depth = 1 THEN ' confirmed' ELSE '' END, ', ' ORDER BY day) FROM public.get_vehicle_day_depth(pg_temp.k(car)) $$;
CREATE FUNCTION pg_temp.lines(car integer, d date) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(concat_ws(' ', l ->> 'line_number', l #>> '{install,status}', l #>> '{install,photo_day}', l #>> '{install,photo_count}',
                              (SELECT 'photo ' || n FROM generate_series(1, 60) n WHERE pg_temp.k(n)::text = l #>> '{install,image_id}')), ' | ' ORDER BY (l ->> 'line_number')::int)
    FROM jsonb_array_elements(public.get_vehicle_day_documents(pg_temp.k(car), d) #> '{documents,0,lines}') l $$;
CREATE FUNCTION pg_temp.lines_open(car integer, d date) RETURNS boolean LANGUAGE sql AS $$
  SELECT count(*) = 2 AND bool_and(EXISTS (SELECT 1 FROM jsonb_array_elements(public.get_daily_work_receipt(pg_temp.k(car), (l #>> '{install,photo_day}')::date) -> 'photos') p WHERE p ->> 'id' = l #>> '{install,image_id}'))
    FROM jsonb_array_elements(public.get_vehicle_day_documents(pg_temp.k(car), d) #> '{documents,0,lines}') l WHERE l #>> '{install,image_id}' IS NOT NULL $$;
CREATE FUNCTION pg_temp.events(car integer) RETURNS text LANGUAGE sql AS $$ SELECT string_agg(to_char(day, 'MM-DD') || ' ' || n, ', ' ORDER BY day) FROM public.get_vehicle_days(pg_temp.k(car)) WHERE kind = 'event' $$;
CREATE FUNCTION pg_temp.other_rows(car integer) RETURNS text LANGUAGE sql AS $$ SELECT string_agg(d::text, ' ' ORDER BY d::text) FROM public.get_vehicle_days(pg_temp.k(car)) d WHERE d.kind NOT IN ('event', 'photo') $$;
-- The photos the calendar counts, and whether each day that can hold one lists as many.
CREATE FUNCTION pg_temp.photos(car integer) RETURNS text LANGUAGE sql AS $$ SELECT string_agg(to_char(day, 'MM-DD') || ' ' || n, ', ' ORDER BY day) FROM public.get_vehicle_days(pg_temp.k(car)) WHERE kind = 'photo' $$;
CREATE FUNCTION pg_temp.listed(car integer) RETURNS boolean LANGUAGE sql AS $$
  SELECT count(*) > 0 AND bool_and(coalesce(d.n, 0) = (public.get_daily_work_receipt(pg_temp.k(car), g::date) ->> 'photo_count')::int)
    FROM generate_series(date '2026-02-25', '2026-04-15', '1 day') g LEFT JOIN public.get_vehicle_days(pg_temp.k(car)) d ON d.day = g::date AND d.kind = 'photo' $$;

-- Before: the day page lists by UTC day. The evening of the 2nd is on the 3rd, and a receipt of the 5th points at the 6th for a photo of the same evening.
SELECT public.t_claims(pg_temp.k(1)::text);
SELECT pg_temp.is('before: the 2nd', pg_temp.day(101, '2026-03-02'), '1 | Day work 300 min 10.00/200.00/210.00 | no bounds');
SELECT pg_temp.is('before: the evening of the 2nd is on the 3rd', pg_temp.day(101, '2026-03-03'), '2+3+7 | Evening work 120 min -/80.00/80.00 | no bounds');
SELECT pg_temp.is('before: reading depth by UTC day', pg_temp.depth(101), '03-02 1 confirmed, 03-03 4, 03-04 1, 03-06 1, 03-07 3, 03-08 1, 03-09 1, 03-10 2, 03-11 1, 03-13 1, 03-20 1');
SELECT pg_temp.is('before: the photo after a receipt is on its UTC day', pg_temp.lines(101, '2026-03-05'), '1 photographed 2026-03-06 3 photo 10 | 2 photographed 2026-03-07 6 photo 37 | 3 no_zone 0');
SELECT pg_temp.is('before: the calendar counts photos the day does not list', pg_temp.photos(104), '04-01 1, 04-02 1, 04-03 1, 04-04 1, 04-05 1, 04-06 1, 04-07 1, 04-08 1, 04-10 2, 04-12 1');
SELECT pg_temp.is('before: a day an import or a photo job wrote about has an event', pg_temp.events(101), '03-03 1, 03-05 1, 03-06 1, 03-07 1, 03-08 1');
CREATE TEMP TABLE before AS SELECT pg_temp.day(102, '2026-03-03') AS no_place, pg_temp.depth(102) AS no_place_depth, pg_temp.other_rows(101) AS days,
  public.get_daily_work_receipt(pg_temp.k(101), '2026-03-02') - 'photos' - 'photo_count' - 'work_session' - 'summary' AS rest, public.get_vehicle_profile_data(pg_temp.k(101))::jsonb AS profile;

\ir ../migrations/20261230163512_vehicle_day_readers.sql

-- When a day begins where the car was.
SELECT pg_temp.is('a day begins at midnight where the car was: Las Vegas, then Miami, and before anything is known its first place',
  (SELECT string_agg(to_char(d, 'MM-DD') || ' ' || to_char(s.starts_at, 'MM-DD HH24:MI:SS') || ' +' || extract(epoch FROM s.ends_at - s.starts_at) / 3600, ' | ' ORDER BY d)
     FROM unnest(ARRAY[date '2026-02-01', '2026-03-02', '2026-03-15', '2026-03-20', '2026-03-25']) d CROSS JOIN LATERAL public.vehicle_day_span(pg_temp.k(101), d) s),
  '02-01 02-01 07:40:40 +24.0000000000000000 | 03-02 03-02 07:40:40 +24.0000000000000000 | 03-15 03-15 07:40:40 +24.0000000000000000 | 03-20 03-20 05:20:45 +24.0000000000000000 | 03-25 03-25 05:20:45 +24.0000000000000000');
SELECT pg_temp.is('with no place at all, UTC', (SELECT starts_at::text || ' ' || ends_at::text FROM public.vehicle_day_span(pg_temp.k(102), '2026-03-03')), '2026-03-03 00:00:00+00 2026-03-04 00:00:00+00');
SELECT pg_temp.ok('its first instant is that day and the instant before is not', (SELECT public.day_at_longitude(s.starts_at, -115.17) = '2026-03-02' AND public.day_at_longitude(s.starts_at - interval '1 microsecond', -115.17) = '2026-03-01'
  AND public.day_at_longitude(s.ends_at - interval '1 microsecond', -115.17) = '2026-03-02' AND public.day_at_longitude(s.ends_at, -115.17) = '2026-03-03' FROM public.vehicle_day_span(pg_temp.k(101), '2026-03-02') s));
SELECT pg_temp.ok('every photo lies inside its day', NOT EXISTS (SELECT 1 FROM public.vehicle_photo_days(ARRAY[pg_temp.k(101), pg_temp.k(102)]) p CROSS JOIN LATERAL public.vehicle_day_span(p.vehicle_id, p.day) s WHERE p.at < s.starts_at OR p.at >= s.ends_at));

-- The day receipt.
SELECT pg_temp.is('the 2nd: its evening photos too, and the minutes and costs of both sessions that ended on it', pg_temp.day(101, '2026-03-02'), '1+2+3 | Day work 420 min 10.00/280.00/290.00 | 03-02 07:40:40 to 03-03 07:40:40');
SELECT pg_temp.is('the 3rd: a photo with no place, and the session that runs on past midnight, whose minutes are the 4th''s', pg_temp.day(101, '2026-03-03'), '7+8 | Past midnight no min -/-/- | 03-03 07:40:40 to 03-04 07:40:40');
SELECT pg_temp.is('the 4th: that session''s minutes and costs, no photo', pg_temp.day(101, '2026-03-04'), 'none | Past midnight 240 min 5.00/160.00/165.00 | 03-04 07:40:40 to 03-05 07:40:40');
SELECT pg_temp.is('the words of every session that ended on a day, in the order they were worked; one session keeps its own as they are',
  (SELECT string_agg(to_char(d, 'MM-DD') || ' ' || coalesce(replace(public.get_daily_work_receipt(pg_temp.k(101), d) #>> '{work_session,work_description}', E'\n', ' / '), 'nothing'), ' | ' ORDER BY d)
     FROM unnest(ARRAY[date '2026-03-02', '2026-03-03', '2026-03-04', '2026-03-12']) d), '03-02 Day work: Harness / Evening work: Bracket | 03-03 Exhaust | 03-04 Exhaust | 03-12 nothing');
SELECT pg_temp.is('a day with nothing', pg_temp.day(101, '2026-03-12'), 'none | no session | 03-12 07:40:40 to 03-13 07:40:40');
SELECT pg_temp.ok('a car with no place reads as it did, with its bounds', pg_temp.day(102, '2026-03-03') = replace((SELECT no_place FROM before), 'no bounds', '03-03 00:00:00 to 03-04 00:00:00'));
SELECT pg_temp.ok('nothing else in the receipt changed', public.get_daily_work_receipt(pg_temp.k(101), '2026-03-02') - 'photos' - 'photo_count' - 'work_session' - 'summary' - 'day_start' - 'day_end' = (SELECT rest FROM before));
SELECT pg_temp.is('the minutes of every day add up to the minutes worked', (SELECT sum((public.get_daily_work_receipt(pg_temp.k(101), d::date) #>> '{work_session,duration_minutes}')::int)::text FROM generate_series(date '2026-02-25', '2026-03-10', '1 day') d),
  (SELECT sum(duration_minutes)::text FROM public.work_sessions WHERE vehicle_id = pg_temp.k(101)));

-- The photos counted are the photos listed, for each caller.
SELECT pg_temp.is('its owner: not a copy, nor one without a picture, nor what moved to another car, turned out personal or is of another car', pg_temp.photos(104), '04-01 1, 04-02 1, 04-03 1, 04-04 1, 04-05 1, 04-10 2');
SELECT pg_temp.is('and says of every photo where it came from', (SELECT string_agg(p ->> 'source_url', ' ' ORDER BY p ->> 'taken_at')
  FROM jsonb_array_elements(public.get_daily_work_receipt(pg_temp.k(104), '2026-04-10') -> 'photos') p), 'https://example.test/lot/50 https://example.test/lot/51');
SELECT pg_temp.ok('and every day lists as many as it counts', pg_temp.listed(101) AND pg_temp.listed(102) AND pg_temp.listed(103) AND pg_temp.listed(104));
SELECT pg_temp.is('the first and last photo of a day are of those', (SELECT string_agg(concat_ws(' ', to_char(day, 'MM-DD'), n, to_char(first_at, 'MM-DD HH24:MI'), to_char(last_at, 'MM-DD HH24:MI')), ', ' ORDER BY day) FROM public.get_vehicle_days(pg_temp.k(101)) WHERE kind = 'photo'
  AND day < '2026-03-07'), '03-02 3 03-02 20:00 03-03 03:00, 03-03 2 03-03 19:00 03-04 05:00, 03-05 1 03-06 02:00 03-06 02:00, 03-06 1 03-07 03:00 03-07 03:00');
SELECT public.t_claims(pg_temp.k(2)::text);
SELECT pg_temp.ok('a mechanic on the car: the same', pg_temp.photos(104) = '04-01 1, 04-02 1, 04-03 1, 04-04 1, 04-05 1, 04-10 2' AND pg_temp.listed(104) AND pg_temp.listed(101));
SELECT public.t_claims(pg_temp.k(3)::text);
SELECT pg_temp.is('a stranger: nothing sensitive, nothing a person still has to check', pg_temp.photos(104), '04-01 1, 04-02 1, 04-03 1, 04-10 1');
SELECT pg_temp.ok('and every day lists as many as it counts for them', pg_temp.listed(101) AND pg_temp.listed(102) AND pg_temp.listed(104));
SELECT public.t_claims('');
SELECT pg_temp.is('a visitor: as the stranger', pg_temp.photos(104), '04-01 1, 04-02 1, 04-03 1, 04-10 1');
SELECT pg_temp.ok('day by day too', pg_temp.listed(101) AND pg_temp.listed(102) AND pg_temp.listed(104));

-- Who sees it: rights and masks as they were.
SELECT public.t_claims('');
SELECT pg_temp.is('logged out: no sensitive photo, no money', pg_temp.day(101, '2026-03-02'), '1+2 | Day work 420 min -/-/- | 03-02 07:40:40 to 03-03 07:40:40');
SELECT pg_temp.ok('logged out: a private car says nothing', pg_temp.day(103, '2026-03-02') IS NULL AND pg_temp.depth(103) IS NULL AND pg_temp.events(103) IS NULL);
SELECT public.t_claims(pg_temp.k(3)::text);
SELECT pg_temp.ok('nor to a stranger with an account', pg_temp.day(103, '2026-03-02') IS NULL AND pg_temp.depth(103) IS NULL);
SELECT public.t_claims(pg_temp.k(1)::text);
SELECT pg_temp.is('its owner sees it, on the local day', pg_temp.day(103, '2026-03-02'), '31 | no session | 03-02 07:40:40 to 03-03 07:40:40');
SELECT pg_temp.ok('nobody but the service role asks for the bounds themselves', NOT has_function_privilege('anon', 'public.vehicle_day_span(uuid, date)', 'EXECUTE') AND NOT has_function_privilege('authenticated', 'public.vehicle_day_span(uuid, date)', 'EXECUTE')
  AND has_function_privilege('service_role', 'public.vehicle_day_span(uuid, date)', 'EXECUTE'));

-- The session count, the reading depth, the receipt lines.
SELECT pg_temp.is('sessions up to each day: one that began the evening before counts from that evening', (SELECT string_agg(to_char(d, 'MM-DD') || ' ' || (public.get_day_card_context(pg_temp.k(101), d::date) ->> 'session_number'), ', ' ORDER BY d) FROM generate_series(date '2026-03-01', '2026-03-04', '1 day') d),
  '03-01 0, 03-02 2, 03-03 3, 03-04 3');
SELECT pg_temp.is('reading depth by local day; a photo without a time on the day it was added; the confirmed day is the 2nd', pg_temp.depth(101), '03-02 4 confirmed, 03-03 2, 03-05 1, 03-06 1, 03-07 2, 03-08 1, 03-09 1, 03-10 2, 03-11 1, 03-13 1, 03-20 1');
SELECT pg_temp.ok('a car with no place has the depth it had', pg_temp.depth(102) = (SELECT no_place_depth FROM before));
SELECT pg_temp.is('a receipt line names the first later day that shows it, by the day where the car was', pg_temp.lines(101, '2026-03-05'), '1 photographed 2026-03-06 2 photo 11 | 2 photographed 2026-03-10 3 photo 34 | 3 no_zone 0');
SELECT pg_temp.ok('and that day lists that photo', pg_temp.lines_open(101, '2026-03-05'));
SELECT public.t_claims('');
SELECT pg_temp.is('for a visitor, among the photos they may open', pg_temp.lines(101, '2026-03-05'), '1 photographed 2026-03-06 2 photo 11 | 2 photographed 2026-03-13 1 photo 36 | 3 no_zone 0');
SELECT pg_temp.ok('and that day lists it for them too', pg_temp.lines_open(101, '2026-03-05'));
SELECT public.t_claims(pg_temp.k(1)::text);

-- The payloads that carry sessions.
SELECT pg_temp.is('the profile payload gives each session its local days', (SELECT string_agg(concat_ws(' ', s ->> 'title', s ->> 'session_date', s ->> 'days'), ' | ' ORDER BY s ->> 'session_date') FROM jsonb_array_elements(public.get_vehicle_profile_data(pg_temp.k(101))::jsonb -> 'work_sessions') s),
  'Day work 2026-03-02 ["2026-03-02"] | Evening work 2026-03-03 ["2026-03-02"] | Past midnight 2026-03-04 ["2026-03-03", "2026-03-04"]');
SELECT pg_temp.ok('and is otherwise what it was', (SELECT jsonb_set(j, '{work_sessions}', (SELECT jsonb_agg(s - 'days' ORDER BY o) FROM jsonb_array_elements(j -> 'work_sessions') WITH ORDINALITY t (s, o))) FROM (SELECT public.get_vehicle_profile_data(pg_temp.k(101))::jsonb AS j) x) = (SELECT profile FROM before));
SELECT pg_temp.is('the intake screen names the day a session ended', (SELECT string_agg(concat_ws(' ', s ->> 'title', s ->> 'session_date', s ->> 'day'), ' | ' ORDER BY s ->> 'session_date') FROM jsonb_array_elements(public.intake_live_state() -> 'sessions_today') s),
  'Day work 2026-03-02 2026-03-02 | Past midnight 2026-03-04 2026-03-04');
SELECT public.t_claims('');
SELECT pg_temp.is('logged out, still without its title', (SELECT string_agg(concat_ws(' ', coalesce(s ->> 'title', 'untitled'), s ->> 'day'), ' | ' ORDER BY s ->> 'day') FROM jsonb_array_elements(public.intake_live_state() -> 'sessions_today') s), 'untitled 2026-03-02 | untitled 2026-03-04');

-- Event rows.
SELECT pg_temp.is('logged out: what was done to the car, and no private source', pg_temp.events(101), '03-05 1');
SELECT public.t_claims(pg_temp.k(2)::text);
SELECT pg_temp.is('a mechanic on the car: the same', pg_temp.events(101), '03-05 1');
SELECT public.t_claims(pg_temp.k(1)::text);
SELECT pg_temp.is('the person whose call it was sees it', pg_temp.events(101), '03-05 1, 03-08 1');
SELECT pg_temp.ok('work and document rows are what they were', pg_temp.other_rows(101) = (SELECT days FROM before));

-- Again, on a reader that moved on, and undone.
SELECT pg_temp.ok('rights, volatility and settings are untouched', NOT EXISTS (SELECT 1 FROM start_state s JOIN pg_proc p ON p.oid = s.fn::regprocedure WHERE (p.proacl::text, p.prosecdef, p.provolatile, p.proconfig::text) IS DISTINCT FROM (s.acl, s.prosecdef, s.provolatile, s.cfg))
  AND NOT EXISTS (SELECT 1 FROM start_state s JOIN pg_proc p ON p.oid = s.fn::regprocedure WHERE md5(p.prosrc) = s.body));
CREATE TEMP TABLE applied AS SELECT string_agg(p.proname || md5(p.prosrc) || coalesce(p.proacl::text, ''), ' ' ORDER BY p.proname, p.prosrc) AS s FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace;
\ir ../migrations/20261230163512_vehicle_day_readers.sql
SELECT pg_temp.ok('a second apply changes nothing', (SELECT string_agg(p.proname || md5(p.prosrc) || coalesce(p.proacl::text, ''), ' ' ORDER BY p.proname, p.prosrc) FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace) = (SELECT s FROM applied));
\ir ../rollbacks/20261230163512_vehicle_day_readers_down.sql
SELECT pg_temp.is('undone: every reader as it was', (SELECT string_agg(s.fn, ', ') FROM start_state s JOIN pg_proc p ON p.oid = s.fn::regprocedure WHERE (md5(p.prosrc), p.proacl::text, p.prosecdef, p.provolatile, p.proconfig::text) IS DISTINCT FROM (s.body, s.acl, s.prosecdef, s.provolatile, s.cfg)), NULL);
SELECT pg_temp.ok('and the bounds gone', to_regprocedure('public.vehicle_day_span(uuid, date)') IS NULL);
\ir ../rollbacks/20261230163512_vehicle_day_readers_down.sql
SELECT pg_temp.ok('undoing twice is harmless', NOT EXISTS (SELECT 1 FROM start_state s JOIN pg_proc p ON p.oid = s.fn::regprocedure WHERE md5(p.prosrc) <> s.body));
BEGIN;
DO $moved$ BEGIN EXECUTE replace(pg_get_functiondef('public.get_day_card_context(uuid,date)'::regprocedure), 'AND session_date <= p_date', 'AND session_date < p_date'); END $moved$;
\set ON_ERROR_STOP off
\ir ../migrations/20261230163512_vehicle_day_readers.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT pg_temp.ok('a reader that moved on stops it whole', to_regprocedure('public.vehicle_day_span(uuid, date)') IS NULL AND NOT EXISTS (SELECT 1 FROM start_state s JOIN pg_proc p ON p.oid = s.fn::regprocedure WHERE md5(p.prosrc) <> s.body));

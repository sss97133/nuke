-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
-- PG17, empty disposable dm_refinement_* database only. Proves 20261225090400_public_readers_skip_deleted_cars.sql: a
-- signed-out visitor gets no deleted car, and no photo of one, from the six readers. A live car answers as before, a
-- merged car keeps its work receipt, a private car stays closed, and the people tied to a car lose nothing.
-- Also 20261230151220_day_receipt_photo_policy.sql: the photos of a day follow the read policy on the photo table.
-- Run: scripts/ci/run-db-contracts.sh test_public_readers_skip_deleted_cars.sql
\set ON_ERROR_STOP on
SET client_min_messages = notice;
DO $$ DECLARE r text; BEGIN
  IF current_database() NOT LIKE 'dm\_refinement\_%' OR current_setting('server_version_num')::int / 10000 <> 17
     OR EXISTS (SELECT 1 FROM pg_class WHERE relnamespace = 'public'::regnamespace) THEN
    RAISE EXCEPTION 'empty disposable PG17 dm_refinement database required';
  END IF;
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated', 'service_role'] LOOP
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I', r); END IF;
  END LOOP;
END $$;
CREATE EXTENSION IF NOT EXISTS pg_trgm;
CREATE FUNCTION public.t_assert(ok boolean, what text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF ok IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %', what; END IF; RAISE NOTICE 'ok: %', what; END $$;
CREATE SCHEMA auth;
GRANT USAGE ON SCHEMA public, auth TO anon, authenticated, service_role;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS
  $$ SELECT (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub')::uuid $$;

-- Only the columns the six readers use. No role below gets a grant on a table: every answer comes from a reader.
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, uploaded_by uuid, user_id uuid GENERATED ALWAYS AS (uploaded_by) STORED, owner_id uuid,
  year integer, make text, model text, trim text, series text, vin text, mileage integer, color text, color_family text, interior_color text,
  transmission text, engine_type text, drivetrain text, body_style text, canonical_vehicle_type text, status text, source text,
  sale_price integer, sold_price integer, canonical_sold_price numeric, canonical_outcome text, canonical_platform text, sale_status text,
  auction_status text, sale_date date, city text, state text, bat_watchers integer, primary_image_url text, discovery_url text,
  search_vector tsvector GENERATED ALWAYS AS (to_tsvector('english', coalesce(make, '') || ' ' || coalesce(model, ''))) STORED,
  is_public boolean, deleted_at timestamptz, merged_into_vehicle_id uuid REFERENCES public.vehicles,
  created_at timestamptz DEFAULT now(), updated_at timestamptz DEFAULT now());
CREATE TABLE public.mv_vehicle_name_dictionary (make_l text, model_l text, name_l text);
CREATE TABLE public.vehicle_contributors (vehicle_id uuid REFERENCES public.vehicles, user_id uuid);
CREATE TYPE public.vision_gate_status AS ENUM ('pending', 'approved', 'rejected_personal', 'rejected_misattributed', 'review_needed');
CREATE TYPE public.receipt_doc_kind AS ENUM ('parts_service', 'quote');
CREATE TABLE public.vehicle_images (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles, image_url text,
  thumbnail_url text, taken_at timestamptz, source text, file_name text, area text, part text, operation text, fabrication_stage text,
  image_type text, category text, caption text, vision_gate_status public.vision_gate_status, is_duplicate boolean, is_superseded boolean,
  is_sensitive boolean);
CREATE TABLE public.work_sessions (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles, title text,
  session_date date, start_time timestamptz, end_time timestamptz, duration_minutes integer, work_type text, work_description text, status text,
  total_parts_cost numeric, total_labor_cost numeric, total_job_cost numeric, image_count integer);
CREATE TABLE public.receipts (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles, vendor_name text,
  receipt_date date, total numeric, total_amount numeric, raw_json jsonb, invoice_number text, payment_method text,
  document_kind public.receipt_doc_kind);
CREATE TABLE public.work_orders (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles);
CREATE TABLE public.component_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), work_order_id uuid REFERENCES public.work_orders,
  event_type text, event_date date, description text, component_table text, cost_cents integer);
CREATE TABLE public.work_order_line_items (component_event_id uuid REFERENCES public.component_events, line_number integer, task_type text,
  task_description text, hours_labor numeric, parts_cost_cents integer, total_cost_cents integer, status text, notes text);

-- The helpers of the work receipt: the first two as they are live, the third cut to its contributor branch.
CREATE FUNCTION public.vehicle_publicly_readable(p_is_public boolean, p_deleted_at timestamp with time zone, p_merged_into_vehicle_id uuid)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
AS $function$
  SELECT coalesce(p_is_public, false) AND (p_deleted_at IS NULL OR p_merged_into_vehicle_id IS NOT NULL)
$function$;
CREATE FUNCTION public.receipt_doc_kind_quoted(k receipt_doc_kind)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
AS $function$
  -- an estimate, quote or agreement: quoted money, never spent money (it stays linked to its car; it is not excluded)
  select coalesce(k::text = 'quote', false)
$function$;
SELECT public.t_assert(string_agg(md5(prosrc), ' ' ORDER BY proname) = '0078a789e622799801f1a11d572bfc07 25e289e7cc2fdd3faee0fe0c40dea79a',
  'the two helpers are the ones production runs')
  FROM pg_proc WHERE oid IN ('public.vehicle_publicly_readable'::regproc, 'public.receipt_doc_kind_quoted'::regproc);
CREATE FUNCTION public.vehicle_user_has_access(p_vehicle_id uuid, p_user_id uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
  SET search_path = '' AS $$ SELECT EXISTS (SELECT 1 FROM public.vehicle_contributors c WHERE c.vehicle_id = p_vehicle_id AND c.user_id = p_user_id) $$;
CREATE FUNCTION public.jsonb_mask_money(j jsonb) RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path = '' AS
  $$ SELECT regexp_replace(j::text, '"(total|total_amount|parts_total|total_job_cost|cost_cents|total_cost_cents)": [0-9.]+', '"\1": null', 'g')::jsonb $$;

-- One name, four fates, each with and without a model. The deleted car is the dearest public one, so a list or a group
-- that still counts it shows its photo first.
INSERT INTO public.vehicles (id, uploaded_by, year, make, model, vin, source, sale_price, sold_price, primary_image_url, is_public, deleted_at, merged_into_vehicle_id)
SELECT ('00000000-0000-4000-8000-0000000000' || c.n || m.n)::uuid, '20000000-0000-4000-8000-000000000001', 1970, 'Alder', m.model,
       'ALD70' || upper(c.car) || m.n, 'mecum', c.price, c.price, 'https://example.invalid/' || c.car || '.jpg', c.is_public,
       CASE WHEN c.car IN ('deleted', 'merged') THEN now() END,
       CASE WHEN c.car = 'merged' THEN ('00000000-0000-4000-8000-00000000001' || m.n)::uuid END
  FROM (VALUES (1, 'live', 10000, true), (2, 'deleted', 90000, true), (3, 'merged', 80000, true), (4, 'private', 95000, false),
               (5, 'unset', 99000, NULL)) c(n, car, price, is_public)
 CROSS JOIN (VALUES (1, 'Touring'), (2, NULL)) m(n, model);
INSERT INTO public.mv_vehicle_name_dictionary VALUES ('alder', 'touring', 'alder touring'), ('alder', '', 'alder');

-- The same day of work on every car: a photo, a session, a receipt and a work order.
INSERT INTO public.vehicle_images (vehicle_id, image_url, taken_at) SELECT id, primary_image_url, '2026-06-01 12:00+00' FROM public.vehicles;
INSERT INTO public.work_sessions (vehicle_id, title, session_date, total_job_cost) SELECT id, 'brakes', '2026-06-01', 300 FROM public.vehicles;
INSERT INTO public.receipts (vehicle_id, vendor_name, receipt_date, total, raw_json, document_kind)
  SELECT id, 'a parts shop', '2026-06-01', 120, '{"items": [{"name": "pads"}]}', 'parts_service' FROM public.vehicles;
INSERT INTO public.work_orders SELECT gen_random_uuid(), id FROM public.vehicles;
INSERT INTO public.component_events (work_order_id, event_type, event_date, cost_cents) SELECT id, 'installed', '2026-06-01', 4500 FROM public.work_orders;
INSERT INTO public.work_order_line_items (component_event_id, line_number, total_cost_cents) SELECT id, 1, 4500 FROM public.component_events;
INSERT INTO public.vehicle_contributors SELECT id, '20000000-0000-4000-8000-000000000002' FROM public.vehicles;

-- The readers as production runs them today: this migration's text with its conditions taken out again. The
-- fingerprints are md5(pg_get_functiondef()) read on production, so they also prove that nothing else changes.
\set readers `sed -n '/^CREATE OR REPLACE FUNCTION /,/^\$function\$;$/p' supabase/migrations/20261225090400_public_readers_skip_deleted_cars.sql`
:readers
DO $$
DECLARE r record;
BEGIN
  FOR r IN
    SELECT * FROM (VALUES
      ('public.search_vehicles_fuzzy(text,integer)', '36e41502ed589fe4a325998743b1bb8a', ' AND v.deleted_at IS NULL', ''),
      ('public.search_vehicles_smart(text,integer,integer)', 'd1ea9bb36cc773e7ccd635d220e94698', ' AND v.deleted_at IS NULL', ''),
      ('public.search_vehicles_by_partial_vin(text,integer)', 'cea3093f5262d76f1cb2059f08c47846', ' AND v.deleted_at IS NULL', ''),
      ('public.vehicles_by_filters(jsonb,integer)', '99d012805c247fc44900b621acbfb1f9', ' AND deleted_at IS NULL', ''),
      ('public.market_pulse_filtered(text,jsonb,integer)', 'f10675beea4bddf2ef4c40f8314192cd', ' AND deleted_at IS NULL', ''),
      ('public.get_daily_work_receipt(uuid,date)', '0190508358daa2fea10e7381d6523c44',
       'public.vehicle_publicly_readable(v.is_public, v.deleted_at, v.merged_into_vehicle_id)', 'coalesce(v.is_public, false)')
    ) x(fn, live, added, was)
  LOOP
    EXECUTE replace(replace(pg_get_functiondef(r.fn::regprocedure), r.added, r.was), 'A private or deleted vehicle', 'A private vehicle');
    PERFORM public.t_assert(md5(pg_get_functiondef(r.fn::regprocedure)) = r.live, 'without its new condition it is what production runs: ' || r.fn);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO anon, authenticated, service_role', r.fn);
  END LOOP;
END $$;
CREATE VIEW public.t_facts AS
  SELECT p.oid::regprocedure::text AS fn, md5(p.prosrc) AS body,
         concat_ws(' | ', pg_get_function_arguments(p.oid), pg_get_function_result(p.oid), p.prolang, p.provolatile, p.prosecdef,
                   p.proparallel, p.proconfig::text, p.proacl::text, p.proowner::regrole) AS shape
    FROM pg_proc p
   WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('search_vehicles_fuzzy', 'search_vehicles_smart',
         'search_vehicles_by_partial_vin', 'vehicles_by_filters', 'market_pulse_filtered', 'get_daily_work_receipt');
CREATE TABLE public.t_facts_before AS SELECT * FROM public.t_facts;

-- Every read of the five lists, by a question only that read answers. The answer is the photos a visitor gets.
CREATE TABLE public.t_list (n integer PRIMARY KEY, what text, ask text, before text, after text);
INSERT INTO public.t_list (n, what, ask) VALUES
  (1, 'search_vehicles_smart, by make', $$SELECT primary_image_url FROM search_vehicles_smart('Alder') WHERE relevance = 0.95$$),
  (2, 'search_vehicles_smart, by make and model', $$SELECT primary_image_url FROM search_vehicles_smart('Alder touring') WHERE relevance = 0.9$$),
  (3, 'search_vehicles_smart, by a word', $$SELECT primary_image_url FROM search_vehicles_smart('touring') WHERE relevance < 0.2$$),
  (4, 'search_vehicles_smart, by a misspelt name', $$SELECT primary_image_url FROM search_vehicles_smart('aldr tourin') WHERE relevance BETWEEN 0.2 AND 0.7$$),
  (5, 'search_vehicles_fuzzy, a car with a model', $$SELECT primary_image_url FROM search_vehicles_fuzzy('aldr tourin', 50) WHERE model = 'Touring'$$),
  (6, 'search_vehicles_fuzzy, a car without a model', $$SELECT primary_image_url FROM search_vehicles_fuzzy('aldr', 50) WHERE model IS NULL$$),
  (7, 'search_vehicles_by_partial_vin', $$SELECT primary_image_url FROM search_vehicles_by_partial_vin('ald70', 50)$$),
  (8, 'vehicles_by_filters', $$SELECT primary_image_url FROM vehicles_by_filters('{"make": "Alder", "year": "1970"}')$$);
CREATE FUNCTION public.t_photos(ask text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE r text;
BEGIN
  SET LOCAL ROLE anon;
  EXECUTE format($q$SELECT string_agg(DISTINCT substring(photo FROM '([a-z]+)\.jpg'), ' ' ORDER BY substring(photo FROM '([a-z]+)\.jpg')) FROM (%s) a(photo)$q$, ask) INTO r;
  RESET ROLE;
  RETURN r;
END $$;
-- The market reader counts and shows one photo per group, the dearest car's.
CREATE FUNCTION public.t_market() RETURNS text LANGUAGE plpgsql AS $$
DECLARE r text;
BEGIN
  SET LOCAL ROLE anon;
  SELECT string_agg(concat_ws(' ', name, count, median_price, substring(image_url FROM '([a-z]+)\.jpg')), ', ') INTO r
    FROM market_pulse_filtered('model', '{"make": "Alder"}');
  RESET ROLE;
  RETURN r;
END $$;

-- The work receipt of every car, asked by a visitor and by three people.
CREATE TABLE public.t_receipt (car text, who text, before jsonb, after jsonb);
INSERT INTO public.t_receipt (car, who)
  SELECT car, who FROM unnest(ARRAY['live', 'deleted', 'merged', 'private', 'unset', 'unknown']) car,
                       unnest(ARRAY['a visitor', 'a stranger', 'its uploader', 'a contributor']) who;
CREATE FUNCTION public.t_receipt_of(p_car text, p_who text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
  v_car uuid := (SELECT id FROM public.vehicles WHERE vin = 'ALD70' || upper(p_car) || 1);
  v_sub text := CASE p_who WHEN 'a stranger' THEN '20000000-0000-4000-8000-000000000009' WHEN 'its uploader' THEN '20000000-0000-4000-8000-000000000001'
                           WHEN 'a contributor' THEN '20000000-0000-4000-8000-000000000002' END;
  r jsonb;
BEGIN
  PERFORM set_config('request.jwt.claims', CASE WHEN v_sub IS NULL THEN '' ELSE jsonb_build_object('sub', v_sub)::text END, true);
  IF v_sub IS NULL THEN SET LOCAL ROLE anon; ELSE SET LOCAL ROLE authenticated; END IF;
  SELECT public.get_daily_work_receipt(coalesce(v_car, '00000000-0000-4000-8000-00000000dead'), '2026-06-01') INTO r;
  RESET ROLE;
  RETURN r;
END $$;

-- Before.
UPDATE public.t_list SET before = public.t_photos(ask);
SELECT public.t_assert(before = 'deleted live merged', 'before, a visitor gets a deleted car: ' || what) FROM public.t_list ORDER BY n;
SELECT public.t_assert(public.t_market() = 'Touring 3 80000 deleted', 'before, the market counts a deleted car and shows its photo');
UPDATE public.t_receipt SET before = public.t_receipt_of(car, who);
SELECT public.t_assert(before -> 'vehicle' ->> 'vin' = 'ALD70DELETED1' AND before -> 'photos' -> 0 ->> 'image_url' LIKE '%/deleted.jpg',
  'before, ' || who || ' gets the work receipt of a deleted car') FROM public.t_receipt WHERE car = 'deleted' AND who IN ('a visitor', 'a stranger');

\ir ../migrations/20261225090400_public_readers_skip_deleted_cars.sql
-- A second application passes its own guard and changes nothing.
\ir ../migrations/20261225090400_public_readers_skip_deleted_cars.sql

-- After.
UPDATE public.t_list SET after = public.t_photos(ask);
SELECT public.t_assert(after = 'live', 'a visitor gets the live car only: ' || what) FROM public.t_list ORDER BY n;
SELECT public.t_assert(public.t_market() = 'Touring 1 10000 live', 'the market counts the live car only and shows its photo');
UPDATE public.t_receipt SET after = public.t_receipt_of(car, who);
SELECT public.t_assert(after IS NULL, who || ' no longer gets the work receipt of a deleted car')
  FROM public.t_receipt WHERE car = 'deleted' AND who IN ('a visitor', 'a stranger');
SELECT public.t_assert(count(*) = 22 AND bool_and(after IS NOT DISTINCT FROM before), 'every other work receipt is word for word what it was')
  FROM public.t_receipt WHERE NOT (car = 'deleted' AND who IN ('a visitor', 'a stranger'));
SELECT public.t_assert(bool_and(after IS NULL), 'a private car, and one never marked public, stay closed to a visitor and a stranger')
  FROM public.t_receipt WHERE car IN ('private', 'unset') AND who IN ('a visitor', 'a stranger');
SELECT public.t_assert(bool_and(after ->> 'money_masked' = 'true' AND after ->> 'parts_total' IS NULL AND after ->> 'photo_count' = '1'),
  'a live or a merged car answers with its photos and without its money') FROM public.t_receipt WHERE car IN ('live', 'merged') AND who IN ('a visitor', 'a stranger');
SELECT public.t_assert(count(*) = 10 AND bool_and(after ->> 'money_masked' = 'false' AND after ->> 'parts_total' = '120'),
  'its uploader and a contributor read every car, a deleted one too, with its money') FROM public.t_receipt
 WHERE car <> 'unknown' AND who IN ('its uploader', 'a contributor');
SELECT public.t_assert(count(*) = 6 AND bool_and(a.shape = b.shape) AND bool_and(a.body <> b.body),
  'names, arguments, columns, settings, owner and grants are what they were') FROM public.t_facts a JOIN public.t_facts_before b USING (fn);

-- 20261230151220: the photos of a day follow the read policy on the photo table. One photo in every state on the live car's day, the policy as it is
-- live, and the two lists side by side for each caller.
INSERT INTO public.vehicle_images (vehicle_id, image_url, taken_at, vision_gate_status, is_sensitive, is_superseded, is_duplicate)
SELECT v.id, 'https://example.invalid/' || p.name || '.jpg', '2026-06-01 13:00+00', p.gate::public.vision_gate_status, p.sensitive, p.superseded, p.dup
  FROM public.vehicles v CROSS JOIN (VALUES ('approved', 'approved', false, false, false), ('pending', 'pending', NULL, NULL, NULL),
         ('unchecked', 'review_needed', false, false, false), ('uncheckedpaper', 'review_needed', true, false, false), ('paper', 'approved', true, false, false),
         ('personal', 'rejected_personal', false, false, false), ('othercar', 'rejected_misattributed', false, false, false),
         ('moved', 'approved', false, true, false), ('copy', 'approved', false, false, true)) p(name, gate, sensitive, superseded, dup)
 WHERE v.vin = 'ALD70LIVE1';
ALTER TABLE public.vehicle_images ENABLE ROW LEVEL SECURITY;
CREATE POLICY "Users can view images for public vehicles" ON public.vehicle_images FOR SELECT USING (
  COALESCE(is_sensitive, false) = false AND COALESCE(is_superseded, false) = false
  AND (vision_gate_status IS NULL OR vision_gate_status <> ALL (ARRAY['rejected_personal'::vision_gate_status, 'rejected_misattributed'::vision_gate_status, 'review_needed'::vision_gate_status]))
  AND EXISTS (SELECT FROM public.vehicles v WHERE v.id = vehicle_images.vehicle_id AND vehicle_publicly_readable(v.is_public, v.deleted_at, v.merged_into_vehicle_id)));
GRANT SELECT ON public.vehicle_images TO anon, authenticated;
GRANT SELECT (id, vin, is_public, deleted_at, merged_into_vehicle_id) ON public.vehicles TO anon, authenticated;
CREATE FUNCTION public.t_names(urls jsonb) RETURNS text LANGUAGE sql AS
  $$ SELECT string_agg(substring(u FROM '([a-z]+)\.jpg'), ' ' ORDER BY substring(u FROM '([a-z]+)\.jpg')) FROM jsonb_array_elements_text(urls) u $$;
CREATE FUNCTION public.t_day(p_who text) RETURNS text LANGUAGE sql AS
  $$ SELECT public.t_names(jsonb_path_query_array(public.t_receipt_of('live', p_who), '$.photos[*].image_url')) $$;
-- What the photo table itself gives a visitor and a signed-in stranger that day. A copy is hidden by every reader, not by the policy.
CREATE FUNCTION public.t_table(p_role text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE r text;
BEGIN
  PERFORM set_config('request.jwt.claims', '', true);
  EXECUTE format('SET LOCAL ROLE %I', p_role);
  SELECT public.t_names(jsonb_agg(i.image_url)) INTO r FROM public.vehicle_images i JOIN public.vehicles v ON v.id = i.vehicle_id
   WHERE v.vin = 'ALD70LIVE1' AND i.taken_at::date = '2026-06-01' AND i.is_duplicate IS NOT TRUE;
  RESET ROLE;
  RETURN r;
END $$;
SELECT public.t_assert(public.t_day('a visitor') <> public.t_table('anon'), 'before, the two lists differ');
CREATE TABLE public.t_day_before AS SELECT who, public.t_day(who) AS photos, md5(pg_get_functiondef('public.get_daily_work_receipt(uuid,date)'::regprocedure)) AS body
  FROM unnest(ARRAY['its uploader', 'a contributor']) who;
\ir ../migrations/20261230151220_day_receipt_photo_policy.sql
SELECT public.t_assert(public.t_table('anon') = 'approved live pending' AND public.t_day('a visitor') = public.t_table('anon'),
  'a visitor gets on the day page the photos the photo table gives them');
SELECT public.t_assert(public.t_day('a stranger') = public.t_table('authenticated'), 'so does a signed-in stranger');
SELECT public.t_assert(public.t_receipt_of('live', 'a visitor') ->> 'photo_count' = '3', 'and the count is the count of that list');
SELECT public.t_assert(count(*) = 2 AND bool_and(photos = 'approved live paper pending unchecked uncheckedpaper' AND public.t_day(who) = photos),
  'its uploader and a contributor still see what waits for a check, and never a photo of something else') FROM public.t_day_before;
SELECT public.t_assert(count(*) = 5 AND bool_and(public.t_receipt_of(r.car, r.who) IS NOT DISTINCT FROM r.after), 'no other car''s receipt changes for a visitor')
  FROM public.t_receipt r WHERE r.who = 'a visitor' AND r.car <> 'live';
\ir ../rollbacks/20261230151220_day_receipt_photo_policy_down.sql
SELECT public.t_assert(count(*) = 2 AND bool_and(md5(pg_get_functiondef('public.get_daily_work_receipt(uuid,date)'::regprocedure)) = body),
  'its rollback puts the function back word for word') FROM public.t_day_before;

-- It refuses to replace a version it was not written from.
CREATE OR REPLACE FUNCTION public.vehicles_by_filters(p_filters jsonb DEFAULT '{}'::jsonb, p_limit integer DEFAULT 60)
 RETURNS TABLE(id uuid, year integer, make text, model text, "trim" text, primary_image_url text, city text, state text)
 LANGUAGE sql AS $$ SELECT NULL::uuid, 1, NULL::text, NULL::text, NULL::text, NULL::text, NULL::text, NULL::text $$;
CREATE TABLE public.t_facts_stub AS SELECT * FROM public.t_facts;
\set ON_ERROR_STOP off
\ir ../migrations/20261225090400_public_readers_skip_deleted_cars.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT public.t_assert(count(*) = 6, 'a reader someone changed since is left alone, and so are the other five')
  FROM public.t_facts a JOIN public.t_facts_stub b USING (fn, body, shape);

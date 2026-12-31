-- Contract for 20261225030000_org_page_total_is_a_floor and its undo. Run by scripts/ci/run-db-contracts.sh.
--
-- Checked, for a visitor, a signed-in caller and an owner: under 2,000 links the total and every other key are unchanged;
-- with more, the total is the vehicles this caller may see among the newest 2,000 links, never a hidden, private,
-- unresolved or repeated one, never above the full count, and flagged as a floor. A changed body stops the file; a second
-- run changes nothing; the undo restores the start.
-- ALLOW_RAW_TESTIMONY_WRITE: made-up rows in a disposable database, refused anywhere else by the check below.
\set ON_ERROR_STOP on
SELECT current_database() LIKE 'dm_refinement_%' AS disposable \gset
\if :disposable
\else
  \echo 'refusing: not a disposable database'
  \quit 3
\endif
SET client_min_messages = warning;
DO $roles$
DECLARE r text;
BEGIN
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated', 'service_role'] LOOP
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I NOLOGIN', r); END IF;
  END LOOP;
END $roles$;
CREATE SCHEMA auth;
GRANT USAGE ON SCHEMA auth, public TO anon, authenticated, service_role;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('test.uid', true), '')::uuid $$;

CREATE FUNCTION public.st_makepoint(double precision, double precision) RETURNS point LANGUAGE sql IMMUTABLE AS $$ SELECT point($1, $2) $$;
CREATE FUNCTION public.st_distancesphere(point, point) RETURNS double precision LANGUAGE sql IMMUTABLE AS $$ SELECT ($1 <-> $2) * 111000 $$;
CREATE FUNCTION public.relation_weight(p_last timestamptz, p_at timestamptz DEFAULT now(), p_half_life interval DEFAULT '06:00:00')
RETURNS double precision LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE WHEN p_last IS NULL OR p_at IS NULL OR p_last > p_at THEN 0::double precision
    WHEN extract(epoch FROM (p_at - p_last)) / extract(epoch FROM p_half_life) > 50 THEN 0::double precision
    ELSE power(2::double precision, -extract(epoch FROM (p_at - p_last)) / extract(epoch FROM p_half_life)) END $$;
CREATE FUNCTION public.relation_state(double precision) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE WHEN $1 >= 0.5 THEN 'live' WHEN $1 >= 0.0625 THEN 'stalling' ELSE 'dormant' END $$;
CREATE FUNCTION public.user_org_relations(p_user_id uuid, p_at timestamptz DEFAULT now()) RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT jsonb_build_object('relations', CASE WHEN p_user_id IS NULL THEN '[]'::jsonb ELSE jsonb_build_array(jsonb_build_object(
    'organization_id', 'a0000000-0000-4000-8000-000000000001', 'role', 'owner', 'relation', jsonb_build_object('weight', 1))) END) $$;

CREATE TABLE public.businesses (id uuid PRIMARY KEY, business_name text, business_type text, city text, state text);
CREATE TABLE public.organizations (id uuid PRIMARY KEY, latitude numeric, longitude numeric);
CREATE TABLE public.organization_locations (organization_id uuid, latitude numeric, longitude numeric);
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, year integer, make text, model text, primary_image_url text, is_public boolean DEFAULT true, owner_id uuid);
CREATE TABLE public.organization_vehicles (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), organization_id uuid, vehicle_id uuid REFERENCES public.vehicles (id),
  relationship_type text DEFAULT 'consigner', created_at timestamptz, listing_status text DEFAULT 'for_sale', user_rejected boolean, hidden_from_public boolean);
CREATE UNIQUE INDEX ON public.organization_vehicles (organization_id, vehicle_id, relationship_type);
CREATE INDEX ON public.organization_vehicles (organization_id, listing_status, created_at DESC);
CREATE TABLE public.timeline_events (vehicle_id uuid REFERENCES public.vehicles (id), event_date date, organization_id uuid);
CREATE TABLE public.contractor_work_contributions (vehicle_id uuid REFERENCES public.vehicles (id), work_date date, organization_id uuid);
CREATE TABLE public.vehicle_images (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id), image_url text, taken_at timestamptz,
  created_at timestamptz DEFAULT '2026-01-01', is_superseded boolean, vision_gate_status text, latitude numeric, longitude numeric, exif_data jsonb);
CREATE INDEX ON public.vehicle_images (vehicle_id, taken_at) WHERE taken_at IS NOT NULL;
CREATE INDEX ON public.vehicle_images (vehicle_id, created_at DESC);
ALTER TABLE public.vehicles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vehicle_images ENABLE ROW LEVEL SECURITY;
CREATE POLICY v ON public.vehicles FOR SELECT USING (is_public OR owner_id = auth.uid());
CREATE POLICY i ON public.vehicle_images FOR SELECT USING (EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = vehicle_id));
CREATE VIEW public.vehicle_images_public WITH (security_invoker = true) AS
  SELECT id, vehicle_id, image_url, taken_at, created_at, is_superseded, vision_gate_status FROM public.vehicle_images;
CREATE FUNCTION public.vehicle_image_gallery_eligible(public.vehicle_images) RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT coalesce($1.is_superseded, false) = false AND nullif(btrim($1.image_url), '') IS NOT NULL
    AND coalesce($1.vision_gate_status, 'approved') = 'approved' $$;
CREATE FUNCTION public.vehicle_image_gallery_eligible(public.vehicle_images_public) RETURNS boolean LANGUAGE sql STABLE AS $$
  SELECT coalesce($1.is_superseded, false) = false AND nullif(btrim($1.image_url), '') IS NOT NULL
    AND coalesce($1.vision_gate_status, 'approved') = 'approved' $$;
GRANT SELECT ON ALL TABLES IN SCHEMA public TO authenticated, service_role;
GRANT SELECT ON public.businesses, public.organizations, public.organization_locations, public.vehicles, public.organization_vehicles,
  public.timeline_events, public.contractor_work_contributions, public.vehicle_images_public TO anon;
GRANT SELECT (id, vehicle_id, image_url, taken_at, created_at, is_superseded, vision_gate_status) ON public.vehicle_images TO anon;

-- Organization 1 has a location; 2 has none; 3 has more than 2,000 links.
INSERT INTO public.businesses SELECT ('a0000000-0000-4000-8000-00000000000' || n)::uuid, 'Org ' || n, 'dealer', 'Town', 'NV' FROM generate_series(1, 3) n;
INSERT INTO public.organization_locations VALUES ('a0000000-0000-4000-8000-000000000001', 10, 20);
CREATE FUNCTION public.t_v(n integer) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('b0000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
INSERT INTO public.vehicles (id, year, make, model, primary_image_url, is_public, owner_id) VALUES
  (t_v(1), 1970, 'Ford', 'near', NULL, true, NULL),
  (t_v(2), 1971, 'Ford', 'private', NULL, false, 'c0000000-0000-4000-8000-000000000001'),
  (t_v(3), 1972, 'Ford', 'batch', NULL, true, NULL),
  (t_v(4), 1973, 'Ford', 'withheld', 'https://x.invalid/withheld.jpg', true, NULL),
  (t_v(5), 1974, 'Ford', 'undated', 'https://x.invalid/stored.jpg', true, NULL),
  (t_v(6), 1975, 'Unresolved', 'x', NULL, true, NULL),
  (t_v(7), 1976, 'Ford', 'rejected link', NULL, true, NULL),
  (t_v(8), 1977, 'Ford', 'hidden link', NULL, true, NULL),
  (t_v(9), 1978, NULL, 'no status', NULL, true, NULL),
  ('14447ecd-293e-4203-9045-90102559c904', 1979, 'Ford', 'excluded', NULL, true, NULL);
INSERT INTO public.organization_vehicles (organization_id, vehicle_id, created_at, listing_status, user_rejected, hidden_from_public)
  SELECT o.id, v.id, '2026-02-01'::timestamptz + (v.year - 1970) * interval '1 day',
    CASE WHEN v.year = 1978 THEN NULL WHEN v.year % 2 = 0 THEN 'sold' ELSE 'for_sale' END, v.year = 1976, v.year = 1977
  FROM public.vehicles v, public.businesses o WHERE o.business_name <> 'Org 3';
INSERT INTO public.organization_vehicles (organization_id, vehicle_id, relationship_type, created_at)
  VALUES ('a0000000-0000-4000-8000-000000000001', t_v(1), 'buyer', '2026-03-01');  -- a second link: the newest one names the relation
INSERT INTO public.vehicle_images (vehicle_id, image_url, taken_at, created_at, is_superseded, vision_gate_status, latitude, longitude) VALUES
  (t_v(1), 'https://x.invalid/near.jpg', '2026-03-01 10:00Z', '2026-03-02', NULL, NULL, 10.0001, 20.0001),
  (t_v(1), 'https://x.invalid/far.jpg', '2026-03-05 10:00Z', '2026-03-05', NULL, NULL, 50, 60),
  (t_v(1), 'https://x.invalid/newest-withheld.jpg', '2026-03-06 10:00Z', '2026-03-06', NULL, 'review_needed', 10, 20),
  (t_v(2), 'https://x.invalid/private.jpg', '2026-03-09 10:00Z', '2026-03-09', NULL, NULL, 10, 20),
  (t_v(3), 'https://x.invalid/first.jpg', '2026-03-03 10:00Z', '2026-03-03', NULL, NULL, NULL, NULL),
  (t_v(3), 'https://x.invalid/second.jpg', '2026-03-03 10:00Z', '2026-03-03', NULL, NULL, NULL, NULL),
  (t_v(4), 'https://x.invalid/withheld.jpg', '2026-03-04 10:00Z', '2026-03-04', NULL, 'review_needed', NULL, NULL),
  (t_v(5), 'https://x.invalid/older.jpg', NULL, '2026-03-01', NULL, NULL, NULL, NULL),
  (t_v(5), 'https://x.invalid/undated.jpg', NULL, '2026-03-02', NULL, NULL, NULL, NULL),
  (t_v(5), 'https://x.invalid/superseded.jpg', NULL, '2026-03-03', true, NULL, NULL, NULL);
INSERT INTO public.timeline_events VALUES (t_v(5), '2026-03-09', 'a0000000-0000-4000-8000-000000000001'), (t_v(4), '2026-03-20', 'a0000000-0000-4000-8000-000000000001');
INSERT INTO public.contractor_work_contributions VALUES (t_v(3), '2026-03-08', 'a0000000-0000-4000-8000-000000000001');
INSERT INTO public.vehicles (id, year, make, model) SELECT t_v(1000 + n), 1980, 'Dodge', 'bulk ' || n FROM generate_series(1, 2100) n;
INSERT INTO public.organization_vehicles (organization_id, vehicle_id, created_at, listing_status)
  SELECT 'a0000000-0000-4000-8000-000000000003', t_v(1000 + n), '2026-01-01'::timestamptz + n * interval '1 minute',
    (ARRAY['for_sale', 'sold', NULL])[1 + n % 3] FROM generate_series(1, 2100) n;
-- Organization 3 also hides some of its newest vehicles: private, unresolved, a hidden link and a second link to one vehicle.
UPDATE public.vehicles SET is_public = false, owner_id = 'c0000000-0000-4000-8000-000000000001' WHERE id IN (t_v(3100), t_v(3099), t_v(3098));
UPDATE public.vehicles SET make = 'Unresolved' WHERE id = t_v(3097);
UPDATE public.organization_vehicles SET hidden_from_public = true WHERE vehicle_id = t_v(3096);
INSERT INTO public.organization_vehicles (organization_id, vehicle_id, relationship_type, created_at)
  VALUES ('a0000000-0000-4000-8000-000000000003', t_v(3095), 'buyer', '2026-03-01');
ANALYZE;

CREATE FUNCTION public.t_ok(v boolean, label text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF v IS DISTINCT FROM true THEN RAISE EXCEPTION 'FAIL: %', label; END IF; END $$;
CREATE FUNCTION public.t_try(q text) RETURNS text LANGUAGE plpgsql AS $$ BEGIN EXECUTE q; RETURN 'ok'; EXCEPTION WHEN insufficient_privilege THEN RETURN 'refused'; END $$;
CREATE FUNCTION public.t_car(page jsonb, n integer) RETURNS jsonb LANGUAGE sql AS
  $$ SELECT e FROM jsonb_array_elements(page->'vehicles') e WHERE e->>'vehicle_id' = public.t_v(n)::text $$;

\set undo_text `cat supabase/sql/revert_20261225010000_org_page_visible_vehicles_first.sql`
CREATE TABLE public.t_undo AS SELECT :'undo_text'::text AS body;
SET check_function_bodies = off;
DO $start$
DECLARE m text[]; n integer := 0;
BEGIN
  FOR m IN SELECT regexp_matches(body, '(CREATE OR REPLACE FUNCTION .*?\$function\$.*?\$function\$);', 'g') FROM public.t_undo LOOP
    EXECUTE m[1]; n := n + 1;
  END LOOP;
  PERFORM public.t_ok(n = 2, 'the undo file holds both earlier bodies');
END $start$;
SET check_function_bodies = on;
CREATE FUNCTION public.t_page(o integer, p_limit integer DEFAULT 50) RETURNS jsonb LANGUAGE sql STABLE AS
  $$ SELECT public.get_org_page(('a0000000-0000-4000-8000-00000000000' || o)::uuid, '2026-03-10 00:00Z', p_limit) $$;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA public TO anon, authenticated, service_role;
CREATE FUNCTION public.t_def() RETURNS text LANGUAGE sql AS
  $$ SELECT md5(pg_get_functiondef(oid)) || coalesce(proacl::text, '') || prosecdef FROM pg_proc WHERE oid = 'public.get_org_page(uuid,timestamptz,integer)'::regprocedure $$;
\ir ../migrations/20261225010000_org_page_visible_vehicles_first.sql
CREATE TABLE public.t_start AS SELECT t_def() AS def;
-- org_vehicle_contact must return the same rows at every link limit: a fourth organization with a location and 60 links
-- over three statuses and none, some rejected, each vehicle photographed at the location
INSERT INTO public.organization_locations VALUES ('a0000000-0000-4000-8000-000000000004', 10, 20);
INSERT INTO public.organization_vehicles (organization_id, vehicle_id, created_at, listing_status, user_rejected)
  SELECT 'a0000000-0000-4000-8000-000000000004', t_v(2000 + n), timestamptz '2026-01-01' + n * interval '1 hour',
         (ARRAY['for_sale', 'sold', 'archived', NULL])[1 + n % 4], n % 7 = 0 FROM generate_series(1, 60) n;
INSERT INTO public.vehicle_images (vehicle_id, image_url, taken_at, latitude, longitude)
  SELECT t_v(2000 + n), 'at-' || n, timestamptz '2026-02-01' + n * interval '1 minute', 10, 20 FROM generate_series(1, 60) n;
CREATE FUNCTION public.t_contact() RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_agg(jsonb_build_array(o, k, c.vehicle_id, c.last_at, c.hours_24h) ORDER BY o, k, c.vehicle_id)
  FROM generate_series(1, 4) o, unnest(ARRAY[1, 5, 23, 2000]) k,
  LATERAL public.org_vehicle_contact(('a0000000-0000-4000-8000-00000000000' || o)::uuid, timestamptz '2026-03-10', 150, k) c $$;
CREATE TABLE public.t_contact_before AS
  SELECT t_contact() AS c, md5(pg_get_functiondef(oid)) || coalesce(proacl::text, '') AS body FROM pg_proc WHERE proname = 'org_vehicle_contact';
SELECT t_ok((SELECT count(*) FROM jsonb_array_elements(c) e WHERE e->>0 = '4' AND e->>1 = '23') = 23
  AND (SELECT count(*) FROM jsonb_array_elements(c) e WHERE e->>0 = '4' AND e->>1 = '2000') = 52, 'there are contact rows to compare') FROM t_contact_before;
CREATE TABLE public.t_before (who text, o integer, page jsonb);
CREATE TABLE public.t_after (who text, o integer, page jsonb, full_count bigint);
GRANT INSERT, SELECT ON public.t_before, public.t_after TO anon, authenticated;
-- every vehicle of the organization that the caller may see, however many links it has
CREATE FUNCTION public.t_full(o integer) RETURNS bigint LANGUAGE sql STABLE AS $$
  SELECT count(DISTINCT v.id) FROM public.organization_vehicles ov JOIN public.vehicles v ON v.id = ov.vehicle_id
  WHERE ov.organization_id = ('a0000000-0000-4000-8000-00000000000' || o)::uuid AND NOT coalesce(ov.user_rejected, false)
    AND NOT coalesce(ov.hidden_from_public, false) AND upper(coalesce(v.make, '')) <> 'UNRESOLVED' AND v.model <> 'excluded' $$;
GRANT EXECUTE ON FUNCTION public.t_full(integer) TO anon, authenticated;

SET ROLE anon;
INSERT INTO t_before SELECT 'visitor', o, t_page(o) FROM generate_series(1, 3) o;
SET ROLE authenticated;
INSERT INTO t_before SELECT 'signed in', o, t_page(o) FROM generate_series(1, 3) o;
SET test.uid = 'c0000000-0000-4000-8000-000000000001';
INSERT INTO t_before SELECT 'owner', o, t_page(o) FROM generate_series(1, 3) o;
RESET test.uid;
RESET ROLE;

-- a body the file was not written from stops it
DO $stop$ BEGIN EXECUTE replace(pg_get_functiondef('public.get_org_page(uuid,timestamptz,integer)'::regprocedure), 'LIMIT 10001', 'LIMIT 10002'); END $stop$;
CREATE TABLE public.t_changed AS SELECT t_def() AS def;
\set ON_ERROR_STOP off
\ir ../migrations/20261225030000_org_page_total_is_a_floor.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT t_ok(t_def() = def, 'a changed body stops the file') FROM t_changed;
DO $back$ BEGIN EXECUTE replace(pg_get_functiondef('public.get_org_page(uuid,timestamptz,integer)'::regprocedure), 'LIMIT 10002', 'LIMIT 10001'); END $back$;

\ir ../migrations/20261225030000_org_page_total_is_a_floor.sql
CREATE TABLE public.t_new AS SELECT t_def() AS def;
\ir ../migrations/20261225030000_org_page_total_is_a_floor.sql
SELECT t_ok(t_def() = n.def AND n.def <> s.def AND substr(n.def, 33) = substr(s.def, 33), 'a second run changes nothing; grants stay; it runs as the caller') FROM t_new n, t_start s;

SET ROLE anon;
INSERT INTO t_after SELECT 'visitor', o, t_page(o), t_full(o) FROM generate_series(1, 3) o;
SET ROLE authenticated;
INSERT INTO t_after SELECT 'signed in', o, t_page(o), t_full(o) FROM generate_series(1, 3) o;
SET test.uid = 'c0000000-0000-4000-8000-000000000001';
INSERT INTO t_after SELECT 'owner', o, t_page(o), t_full(o) FROM generate_series(1, 3) o;
RESET test.uid;
RESET ROLE;

SELECT t_ok(t_contact() = b.c AND md5(pg_get_functiondef(p.oid)) <> left(b.body, 32), 'contact is unchanged at every link limit')
FROM t_contact_before b, pg_proc p WHERE p.proname = 'org_vehicle_contact';
SELECT t_ok(count(*) = 9 AND bool_and(a.page - 'vehicles_total' - 'vehicles_total_is_floor' = b.page - 'vehicles_total'), 'every other key is unchanged')
FROM t_after a JOIN t_before b USING (who, o);
SELECT t_ok(count(*) = 6 AND bool_and(a.page->'vehicles_total' = b.page->'vehicles_total' AND (a.page->>'vehicles_total')::bigint = a.full_count
  AND a.page->'vehicles_total_is_floor' = 'false'), 'under 2,000 links the total is exact and unchanged') FROM t_after a JOIN t_before b USING (who, o) WHERE o < 3;
SELECT t_ok(bool_and((page->>'vehicles_total')::bigint = CASE who WHEN 'owner' THEN 5 ELSE 4 END + 1), 'a private vehicle counts only for its owner') FROM t_after WHERE o = 1;
-- 2,000 links read: one unresolved vehicle and one repeated link leave 1,998; three private vehicles leave 1,995
SELECT t_ok(count(*) = 3 AND bool_and((page->>'vehicles_total')::int = CASE who WHEN 'owner' THEN 1998 ELSE 1995 END
  AND page->'vehicles_total_is_floor' = 'true' AND (page->>'vehicles_total')::bigint < full_count), 'with more links the total is a flagged floor') FROM t_after WHERE o = 3;

\ir revert_20261225030000_org_page_total_is_a_floor.sql
SELECT t_ok(t_def() = def AND md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') = b.body, 'the undo restores the start')
FROM t_start, t_contact_before b, pg_proc p WHERE p.proname = 'org_vehicle_contact';
\echo 'org page total contract passed'

-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_contact_withheld -f this-file.sql
-- Proves 20261230031500: a listing row with a phone number or email in a label is read by a viewer tied to the car and by the
-- service role, and by nobody else, directly or through the two readers that run as their owner; a new one is listed as it
-- lands; real values with digits stay readable; a writer never fails; the scan and the file run twice; the undo file works.
-- Every name and number here is invented. The policies are the live ones of 2026-12-29; the two readers are stand-ins with the
-- live bodies' lines around the patch, which is all the patch relies on.
-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
    OR current_setting('server_version_num')::int / 10000 <> 17
    OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $$;
-- As live: a new table in public is open to every role until it is closed, a new function to the service role.
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO anon, authenticated;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO service_role;
CREATE SCHEMA auth;
CREATE SCHEMA viewer_text;
GRANT USAGE ON SCHEMA auth, viewer_text TO anon, authenticated, service_role;
CREATE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('request.jwt.claims', true), '')::jsonb $$;
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS $$ SELECT auth.jwt() ->> 'role' $$;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT (auth.jwt() ->> 'sub')::uuid $$;

CREATE TYPE public.observation_kind AS ENUM ('listing', 'sale_result', 'comment', 'bid', 'specification', 'condition', 'media', 'splice', 'work_record');
CREATE TABLE public.vehicles (
  id uuid PRIMARY KEY, is_public boolean DEFAULT true, deleted_at timestamptz, user_id uuid, owner_id uuid, uploaded_by uuid, created_by_user_id uuid,
  make text, model text, normalized_model text, title text, listing_title text, location text, listing_location text,
  listing_location_raw text, city text, trim text, series text, body_style text, engine_type text, engine_size text,
  engine_code text, transmission text, drivetrain text, fuel_type text, color text, interior_color text, title_status text);
CREATE TABLE public.vehicle_contributors (vehicle_id uuid REFERENCES public.vehicles (id), user_id uuid);
CREATE TABLE public.vehicle_observations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id), kind public.observation_kind NOT NULL, source_id uuid,
  structured_data jsonb NOT NULL DEFAULT '{}', extraction_metadata jsonb, extraction_method text, source_observation_id uuid REFERENCES public.vehicle_observations (id),
  note text);
CREATE TABLE public.field_evidence (
  id uuid PRIMARY KEY, vehicle_id uuid NOT NULL REFERENCES public.vehicles (id), field_name text NOT NULL, proposed_value text NOT NULL, source_type text NOT NULL DEFAULT 'listing',
  UNIQUE (vehicle_id, field_name, source_type, proposed_value));
CREATE TABLE public.extraction_metadata (id uuid PRIMARY KEY, vehicle_id uuid NOT NULL REFERENCES public.vehicles (id), field_name text NOT NULL, field_value text);
CREATE TABLE public.vehicle_observation_private_shapes (shape_key text PRIMARY KEY, structured_match jsonb NOT NULL, active boolean NOT NULL DEFAULT true);
INSERT INTO public.vehicle_observation_private_shapes VALUES ('image_deep_byok', '{"analysis_kind": "image_deep_byok"}');

CREATE FUNCTION public.vehicle_user_has_access(p_vehicle_id uuid, p_user_id uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER AS $$
  SELECT EXISTS (SELECT 1 FROM public.vehicle_contributors c WHERE c.vehicle_id = p_vehicle_id AND c.user_id = p_user_id) $$;
CREATE FUNCTION public.vehicle_viewer_tied(p_vehicle_id uuid) RETURNS boolean LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public' AS $$
BEGIN
  RETURN (SELECT CASE WHEN (SELECT auth.role()) = 'service_role' THEN true
                      WHEN (SELECT auth.uid()) IS NULL THEN false
                      ELSE coalesce((SELECT (SELECT auth.uid()) IN (v.owner_id, v.user_id, v.created_by_user_id, v.uploaded_by)
                                       FROM public.vehicles v WHERE v.id = p_vehicle_id), false)
                           OR coalesce(public.vehicle_user_has_access(p_vehicle_id, (SELECT auth.uid())), false) END);
END $$;
CREATE FUNCTION public.vehicle_listing_viewer_tied(p_vehicle_id uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER AS $$ SELECT public.vehicle_viewer_tied(p_vehicle_id) $$;
CREATE FUNCTION public.observation_is_public(p_kind public.observation_kind, p_data jsonb) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$ SELECT p_kind <> 'work_record' $$;

ALTER TABLE public.vehicles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vehicle_observations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.field_evidence ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.extraction_metadata ENABLE ROW LEVEL SECURITY;
CREATE POLICY vehicles_select ON public.vehicles FOR SELECT USING (is_public OR user_id = (SELECT auth.uid()));
CREATE POLICY vo_authenticated_read ON public.vehicle_observations FOR SELECT USING (EXISTS (SELECT 1 FROM public.vehicles v
  WHERE v.id = vehicle_observations.vehicle_id AND (v.user_id = (SELECT auth.uid()) OR v.owner_id = (SELECT auth.uid()) OR v.uploaded_by = (SELECT auth.uid())
    OR (v.is_public = true AND public.observation_is_public(vehicle_observations.kind, vehicle_observations.structured_data)))));
CREATE POLICY vo_public_broadcast_read ON public.vehicle_observations FOR SELECT TO anon, authenticated USING (source_id = 'e980c7bd-404f-41f6-8a17-1c7cabd1d8a4');
CREATE POLICY vo_private_shape_read ON public.vehicle_observations AS RESTRICTIVE FOR SELECT TO anon, authenticated
  USING (NOT (coalesce(structured_data, '{}') @> ANY (ARRAY(SELECT s.structured_match FROM public.vehicle_observation_private_shapes s WHERE s.active)))
         OR coalesce(public.vehicle_viewer_tied(vehicle_id), false));
CREATE POLICY "Anyone can view evidence" ON public.field_evidence FOR SELECT USING (
  (coalesce(source_type, '') <> ALL (ARRAY['quickbooks', 'invoice', 'email_receipt', 'receipt', 'bank_statement', 'card_statement'])
   AND ((SELECT auth.role()) = 'authenticated' OR coalesce(field_name, '') <> ALL (ARRAY['seller_name', 'seller_profile_url', 'seller_phone', 'seller_email', 'buyer_name'])))
  OR ((SELECT auth.role()) = 'authenticated' AND public.vehicle_listing_viewer_tied(vehicle_id)));
CREATE POLICY "Anyone can view extraction metadata" ON public.extraction_metadata FOR SELECT USING (EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = extraction_metadata.vehicle_id));

-- The register of readers that restate a policy, with its hash and its guard as live.
CREATE TABLE public.private_row_policy_copies (
  reader text NOT NULL, relation text NOT NULL, policy_filter text NOT NULL, recorded_hash text NOT NULL, note text NOT NULL,
  recorded_at timestamptz NOT NULL DEFAULT now(), active boolean NOT NULL DEFAULT true, PRIMARY KEY (reader, relation, policy_filter));
CREATE FUNCTION public.private_row_policy_hash(p_relation text, p_policy_filter text) RETURNS TABLE (policy_hash text, policies int)
LANGUAGE plpgsql STABLE SET search_path = pg_catalog, public AS $f$
BEGIN
  IF p_relation !~ '^[a-z_][a-z0-9_]*$' OR position(';' IN p_policy_filter) > 0 THEN RAISE EXCEPTION 'private_row_policy_hash: bad relation or filter'; END IF;
  RETURN QUERY EXECUTE format(
    'SELECT md5(string_agg(p.policyname || '':'' || p.permissive || '':'' || p.cmd || '':'' || p.roles::text || '':'' || coalesce(p.qual, ''''),
                           ''|'' ORDER BY p.policyname)), count(*)::int
       FROM pg_catalog.pg_policies p WHERE p.schemaname = ''public'' AND p.tablename = %L AND (%s)', p_relation, p_policy_filter);
END $f$;
CREATE FUNCTION public.private_row_policy_copy_hash_live() RETURNS trigger LANGUAGE plpgsql AS $f$
BEGIN
  IF NEW.active AND NEW.recorded_hash IS DISTINCT FROM (SELECT h.policy_hash FROM public.private_row_policy_hash(NEW.relation, NEW.policy_filter) h) THEN
    RAISE EXCEPTION 'a copy records only the live hash' USING ERRCODE = 'check_violation';
  END IF;
  RETURN NEW;
END $f$;
CREATE TRIGGER private_row_policy_copy_hash_live BEFORE INSERT OR UPDATE ON public.private_row_policy_copies FOR EACH ROW EXECUTE FUNCTION public.private_row_policy_copy_hash_live();
INSERT INTO public.private_row_policy_copies (reader, relation, policy_filter, recorded_hash, note)
SELECT x.reader, x.rel, 'p.cmd IN (''SELECT'', ''ALL'')', h.policy_hash, 'as recorded before'
  FROM (VALUES ('get_field_provenance(uuid,text)', 'vehicle_observations'), ('get_field_provenance(uuid,text)', 'field_evidence'),
               ('retained_projection_verdicts_for(uuid[])', 'vehicle_observations')) x(reader, rel),
       LATERAL public.private_row_policy_hash(x.rel, 'p.cmd IN (''SELECT'', ''ALL'')') h;

CREATE FUNCTION public.get_field_provenance(p_vehicle_id uuid, p_field text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' SET plan_cache_mode TO 'force_generic_plan' AS $function$
BEGIN
  RETURN (
  with req as materialized (
    select case auth.role() when 'service_role' then 'service_role' when 'authenticated' then 'authenticated' else 'anon' end as role_name
  ), viewer as materialized (
    select r.role_name, (r.role_name = 'service_role' or (auth.uid() is not null and coalesce(public.vehicle_viewer_tied(p_vehicle_id), false))) as privileged
    from req r
  ), money_viewer as materialized (
    select privileged as tied from viewer
  ), fo_candidates as materialized (
    select o.id, o.structured_data
    from public.vehicle_observations o
    left join public.vehicle_observations a on a.id = o.source_observation_id
    where o.vehicle_id = p_vehicle_id
      and o.structured_data->p_field is not null
      and (public.observation_is_public(o.kind,o.structured_data)
           or (select privileged from viewer))
  ), current_field_evidence as materialized (
    select fe.*
    from public.field_evidence fe
    where fe.vehicle_id=p_vehicle_id and fe.field_name=p_field
      and (coalesce(fe.source_type,'') not in ('quickbooks','invoice','email_receipt','receipt','bank_statement','card_statement')
        or (select tied from money_viewer))
  )
  select jsonb_build_object(
    'observations', (select coalesce(jsonb_agg(right(c.id::text, 3) order by c.id), '[]') from fo_candidates c),
    'evidence', (select coalesce(jsonb_agg(right(e.id::text, 3) order by e.id), '[]') from current_field_evidence e))
  );
END;
$function$;
CREATE FUNCTION public.retained_projection_verdicts_for(p_ids uuid[]) RETURNS TABLE (projection_id uuid, admitted boolean)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public' SET plan_cache_mode TO 'force_generic_plan' AS $function$
BEGIN
  RETURN QUERY
  SELECT o.id, true
    FROM public.vehicle_observations o
    JOIN public.vehicle_observations p ON p.id = o.source_observation_id
   WHERE o.id = ANY (p_ids)
     AND coalesce(p.extraction_method, '') <> ALL (ARRAY['garage_owner_correction_v1', 'owner_statement_v1',
           'owner_statement_org_link_v1', 'vehicle_statement_v1', 'work_order_payment_witness_sign_v1']);
END
$function$;
CREATE TABLE public.t_before AS SELECT p.oid::regprocedure::text AS reader, pg_get_functiondef(p.oid) AS def FROM pg_proc p
 WHERE p.oid IN ('public.get_field_provenance(uuid,text)'::regprocedure, 'public.retained_projection_verdicts_for(uuid[])'::regprocedure);

CREATE FUNCTION public.t_assert(p_ok boolean, p_what text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF NOT coalesce(p_ok, false) THEN RAISE EXCEPTION 'FAIL: %', p_what; END IF; END $$;
CREATE FUNCTION public.t_error(p_sql text) RETURNS text LANGUAGE plpgsql AS $$
BEGIN EXECUTE p_sql; RETURN NULL; EXCEPTION WHEN OTHERS THEN RETURN SQLERRM; END $$;
-- Runs a query as a visitor, as car 1's owner, as a contributor to car 1, as a signed-in stranger or as the service role.
CREATE FUNCTION public.t_as(p_who text, p_sql text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE v text;
BEGIN
  PERFORM set_config('request.jwt.claims', CASE p_who WHEN 'anon' THEN '{"role":"anon"}' WHEN 'service_role' THEN '{"role":"service_role"}'
    ELSE jsonb_build_object('role', 'authenticated', 'sub', CASE p_who WHEN 'owner' THEN '90000000-0000-0000-0000-000000000001'
      WHEN 'contributor' THEN '90000000-0000-0000-0000-000000000002' ELSE '90000000-0000-0000-0000-000000000003' END)::text END, true);
  PERFORM set_config('role', CASE WHEN p_who IN ('anon', 'service_role') THEN p_who ELSE 'authenticated' END, true);
  BEGIN
    EXECUTE p_sql INTO v;
  EXCEPTION WHEN insufficient_privilege THEN v := 'refused';
  END;
  PERFORM set_config('role', 'none', true), set_config('request.jwt.claims', '', true);
  RETURN v;
END $$;
-- The last three digits of the rows of a table a viewer reads.
CREATE FUNCTION public.t_seen(p_who text, p_table text) RETURNS text LANGUAGE sql AS $$
  SELECT public.t_as(p_who, format('SELECT coalesce(string_agg(right(id::text, 3), '' '' ORDER BY id), ''-'') FROM public.%I', p_table)) $$;

-- Car 1 is public, with an owner and a contributor; car 2 is public and nobody here is tied to it; car 3 is private.
INSERT INTO public.vehicles (id, is_public, user_id) VALUES
 ('10000000-0000-0000-0000-000000000001', true, '90000000-0000-0000-0000-000000000001'),
 ('10000000-0000-0000-0000-000000000002', true, '90000000-0000-0000-0000-000000000009'),
 ('10000000-0000-0000-0000-000000000003', false, '90000000-0000-0000-0000-000000000009');
INSERT INTO public.vehicle_contributors VALUES ('10000000-0000-0000-0000-000000000001', '90000000-0000-0000-0000-000000000002');
-- 1xx hold a contact in a label, one for each place a listing keeps one; 2xx do not; 3xx are other cars' rows.
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, structured_data, extraction_metadata, source_id) VALUES
 ('20000000-0000-0000-0000-000000000101', '10000000-0000-0000-0000-000000000001', 'listing', '{"trim": "SLT call Ann 702-555-0134", "color": "Red"}', NULL, NULL),
 ('20000000-0000-0000-0000-000000000102', '10000000-0000-0000-0000-000000000001', 'listing', '{"trim": "SLT"}', '{"raw": {"title": "1974 Ford Bronco (Call 702-555-0134)"}}', NULL),
 ('20000000-0000-0000-0000-000000000103', '10000000-0000-0000-0000-000000000001', 'listing', '{}', '{"raw": {"specifics": [{"name": "Year", "value": "1974"}, {"name": "Trim", "value": "ann@example.com"}]}}', NULL),
 ('20000000-0000-0000-0000-000000000104', '10000000-0000-0000-0000-000000000001', 'listing', '{}', '{"raw": {"identity_claims": {"model": {"value": "Ann Example @ (702) 555-0134"}}}}', NULL),
 ('20000000-0000-0000-0000-000000000105', '10000000-0000-0000-0000-000000000001', 'listing', '{}', '{"raw": {"title_parse": {"model": "Bronco text 702.555.0134"}}}', NULL),
 ('20000000-0000-0000-0000-000000000106', '10000000-0000-0000-0000-000000000001', 'listing', '{"makemodel_text": "ford bronco 702 555 0134"}', NULL, 'e980c7bd-404f-41f6-8a17-1c7cabd1d8a4'),
 ('20000000-0000-0000-0000-000000000201', '10000000-0000-0000-0000-000000000001', 'listing',
  '{"trim": "350 454 1969", "title": "1967-1972 K10 $29,950", "vin": "7025550134", "description": "Call 702-555-0134", "mileage": 123456, "engine_code": "part no 388-462-3970"}',
  '{"raw": {"title": "1975 K10 350 454 - $29,950 123,456 miles", "item_id": "7025550134", "specifics": [{"name": "VIN (Vehicle Identification Number)", "value": "7025550134"},
    {"name": "Vehicle Identification Number", "value": "7025550134"}, {"name": "Mileage", "value": "123456"}, {"name": "Engine", "value": "engine no 113 043 1012"}]}}', NULL),
 ('20000000-0000-0000-0000-000000000202', '10000000-0000-0000-0000-000000000001', 'comment', '{"title": "Call 702-555-0134"}', NULL, NULL),
 ('20000000-0000-0000-0000-000000000203', '10000000-0000-0000-0000-000000000001', 'listing', '{"trim": null}', NULL, NULL),
 ('20000000-0000-0000-0000-000000000301', '10000000-0000-0000-0000-000000000002', 'listing', '{"trim": "LX 702-555-0134"}', NULL, NULL),
 ('20000000-0000-0000-0000-000000000302', '10000000-0000-0000-0000-000000000002', 'listing', '{"trim": "LX"}', NULL, NULL),
 ('20000000-0000-0000-0000-000000000303', '10000000-0000-0000-0000-000000000003', 'listing', '{"trim": "LX 702-555-0134"}', NULL, NULL);
-- A claim drawn from listing 101, and one drawn from listing 201.
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, structured_data, source_observation_id) VALUES
 ('20000000-0000-0000-0000-000000000211', '10000000-0000-0000-0000-000000000001', 'specification', '{"color": "Red"}', '20000000-0000-0000-0000-000000000101'),
 ('20000000-0000-0000-0000-000000000212', '10000000-0000-0000-0000-000000000001', 'specification', '{"color": "Red"}', '20000000-0000-0000-0000-000000000201');
INSERT INTO public.field_evidence (id, vehicle_id, field_name, proposed_value) VALUES
 ('30000000-0000-0000-0000-000000000101', '10000000-0000-0000-0000-000000000001', 'trim', 'SLT call Ann 702-555-0134'),
 ('30000000-0000-0000-0000-000000000102', '10000000-0000-0000-0000-000000000001', 'listing_title', '1974 Ford Bronco (Call 702-555-0134)'),
 ('30000000-0000-0000-0000-000000000103', '10000000-0000-0000-0000-000000000001', 'model', 'a@b.co'),
 ('30000000-0000-0000-0000-000000000201', '10000000-0000-0000-0000-000000000001', 'trim', 'Custom Deluxe 350 454 1969'),
 ('30000000-0000-0000-0000-000000000202', '10000000-0000-0000-0000-000000000001', 'description', 'Call 702-555-0134'),
 ('30000000-0000-0000-0000-000000000203', '10000000-0000-0000-0000-000000000001', 'vin', '7025550134');
INSERT INTO public.extraction_metadata SELECT ('40000000' || substr(id::text, 9))::uuid, vehicle_id, field_name, proposed_value FROM public.field_evidence;
INSERT INTO public.extraction_metadata VALUES ('40000000-0000-0000-0000-000000000204', '10000000-0000-0000-0000-000000000001', 'trim', NULL);
CREATE TABLE public.t_rows AS
  SELECT 'vehicle_observations' AS t, md5(string_agg(o::text, '|' ORDER BY id)) AS h FROM public.vehicle_observations o
  UNION ALL SELECT 'field_evidence', md5(string_agg(e::text, '|' ORDER BY id)) FROM public.field_evidence e
  UNION ALL SELECT 'extraction_metadata', md5(string_agg(e::text, '|' ORDER BY id)) FROM public.extraction_metadata e;

-- Slice 1's detector, and the one line of the writer it patches.
CREATE FUNCTION public.correct_vehicle_text_field(p_vehicle_id uuid, p_field text, p_expected text, p_value text, p_source jsonb, p_reason text) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
  IF p_field NOT IN ('description', 'body_style', 'series', 'trim', 'notes', 'engine_type', 'engine_size', 'engine_displacement', 'engine_code', 'transmission', 'listing_kind') THEN
    RAISE EXCEPTION 'not correctable here';
  END IF;
  RETURN NULL;
END $$;
\ir ../migrations/20261230013500_vehicle_label_contact.sql

SELECT public.t_assert(public.t_seen('anon', 'vehicle_observations') = '101 102 103 104 105 106 201 202 203 211 212 301 302'
  AND public.t_seen('anon', 'field_evidence') = '101 102 103 201 202 203' AND public.t_seen('anon', 'extraction_metadata') = '101 102 103 201 202 203 204',
  'before: a visitor reads every row of a public car');

\ir ../migrations/20261230031500_contact_withheld_rows.sql
\ir ../migrations/20261230031500_contact_withheld_rows.sql
SET statement_timeout = '30s';

SELECT public.t_assert(NOT EXISTS (SELECT 1 FROM public.t_rows r WHERE r.h IS DISTINCT FROM CASE r.t
    WHEN 'vehicle_observations' THEN (SELECT md5(string_agg(o::text, '|' ORDER BY id)) FROM public.vehicle_observations o)
    WHEN 'field_evidence' THEN (SELECT md5(string_agg(e::text, '|' ORDER BY id)) FROM public.field_evidence e)
    ELSE (SELECT md5(string_agg(e::text, '|' ORDER BY id)) FROM public.extraction_metadata e) END)
  AND NOT EXISTS (SELECT 1 FROM public.contact_withheld_rows), 'the migration changes no row and lists none');

-- One label a row: withheld from the start, for whoever is not tied to the car.
SELECT public.t_assert(public.t_seen(w, 'field_evidence') = '201 202 203' AND public.t_seen(w, 'extraction_metadata') = '201 202 203 204', w || ' reads no label with a contact')
  FROM unnest(ARRAY['anon', 'stranger']) w;
SELECT public.t_assert(public.t_seen(w, 'field_evidence') = '101 102 103 201 202 203' AND public.t_seen(w, 'extraction_metadata') = '101 102 103 201 202 203 204', w || ' reads every label')
  FROM unnest(ARRAY['owner', 'contributor', 'service_role']) w;

-- The scan: the listed cars only, counts only, again without effect.
SELECT public.t_assert(public.t_error('SELECT public.contact_withheld_scan(array_fill(gen_random_uuid(), ARRAY[501]))') ~ 'at most 500', 'at most 500 cars a call');
SELECT public.t_assert(public.contact_withheld_scan(NULL) = '{"cars": 0, "vehicle_observations": 0, "added": 0, "field_evidence": 0, "extraction_metadata": 0}'
  AND public.contact_withheld_scan('{}') = public.contact_withheld_scan(NULL), 'no cars, no rows');
SELECT public.t_assert(public.contact_withheld_scan(ARRAY['10000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001']::uuid[])
  = '{"cars": 1, "vehicle_observations": 6, "added": 6, "field_evidence": 3, "extraction_metadata": 3}', 'the scan lists the six listings of car 1');
SELECT public.t_assert(public.contact_withheld_scan(ARRAY['10000000-0000-0000-0000-000000000001']::uuid[]) ->> 'added' = '0', 'a second scan adds none');
SELECT public.t_assert((SELECT string_agg(right(row_id::text, 3), ' ' ORDER BY row_id) FROM public.contact_withheld_rows) = '101 102 103 104 105 106', 'the list holds those six');

-- Withheld from a visitor and a stranger, the broadcast source included; read by the tied and by the service role.
SELECT public.t_assert(public.t_seen(w, 'vehicle_observations') = '201 202 203 211 212 301 302', w || ' does not read a listed row') FROM unnest(ARRAY['anon', 'stranger']) w;
SELECT public.t_assert(public.t_seen('owner', 'vehicle_observations') = '101 102 103 104 105 106 201 202 203 211 212 301 302', 'the owner reads them');
SELECT public.t_assert(public.t_seen('contributor', 'vehicle_observations') = '101 102 103 104 105 106 201 202 203 211 212 301 302', 'a contributor reads them');
SELECT public.t_assert(public.t_seen('service_role', 'vehicle_observations') = '101 102 103 104 105 106 201 202 203 211 212 301 302 303', 'the service role reads all');
SELECT public.contact_withheld_scan(ARRAY['10000000-0000-0000-0000-000000000002', '10000000-0000-0000-0000-000000000003']::uuid[]) \gset scan_
SELECT public.t_assert(public.t_seen('owner', 'vehicle_observations') !~ '301' AND public.t_seen('anon', 'vehicle_observations') !~ '301', 'being tied to one car opens no other car''s row');

-- The readers that run as their owner.
CREATE FUNCTION public.t_prov(p_who text, p_field text) RETURNS text LANGUAGE sql AS $$
  SELECT public.t_as(p_who, format('SELECT public.get_field_provenance(''10000000-0000-0000-0000-000000000001'', %L)::text', p_field)) $$;
SELECT public.t_assert(public.t_prov(w, 'trim') = '{"evidence": ["201"], "observations": ["201", "203"]}', w || ' gets no withheld trim from the reader: ' || public.t_prov(w, 'trim'))
  FROM unnest(ARRAY['anon', 'stranger']) w;
SELECT public.t_assert(public.t_prov(w, 'trim') = '{"evidence": ["101", "201"], "observations": ["101", "102", "201", "203"]}', w || ' gets every trim from the reader')
  FROM unnest(ARRAY['owner', 'contributor', 'service_role']) w;
SELECT public.t_assert(public.t_prov('anon', 'color') = '{"evidence": [], "observations": ["212"]}', 'a claim drawn from a withheld listing goes with it');
SELECT public.t_assert(public.t_prov('owner', 'color') = '{"evidence": [], "observations": ["101", "211", "212"]}', 'its owner still gets it');
SELECT public.t_assert((SELECT string_agg(right(projection_id::text, 3), ' ') FROM public.retained_projection_verdicts_for(ARRAY['20000000-0000-0000-0000-000000000211',
  '20000000-0000-0000-0000-000000000212']::uuid[])) = '212', 'no verdict on a claim whose source is withheld');
SELECT public.t_assert((SELECT count(*) = 3 AND bool_and(c.recorded_hash = h.policy_hash) AND bool_and(c.note LIKE '%20261230031500%')
  FROM public.private_row_policy_copies c, LATERAL public.private_row_policy_hash(c.relation, c.policy_filter) h), 'the reader register records the live policies, once');
SELECT public.t_assert((SELECT bool_and(length(note) - length(replace(note, '20261230031500', '')) = 14) FROM public.private_row_policy_copies), 'and a second run adds nothing to it');

-- A random id whose last three digits t_seen can never take for one of the ids looked for here.
CREATE FUNCTION public.t_id() RETURNS uuid LANGUAGE sql AS $$ SELECT overlay(gen_random_uuid()::text PLACING 'fff' FROM 34)::uuid $$;
-- A new row is listed as it lands, in the same statement; an ordinary one is not. No json shape stops a writer.
CREATE FUNCTION public.t_land(p_kind text, p_data jsonb, p_metadata jsonb DEFAULT NULL) RETURNS boolean LANGUAGE sql AS $$
  WITH x AS (INSERT INTO public.vehicle_observations (id, vehicle_id, kind, structured_data, extraction_metadata)
             VALUES (public.t_id(), '10000000-0000-0000-0000-000000000002', p_kind::public.observation_kind, p_data, p_metadata) RETURNING id)
  SELECT id IS NOT NULL FROM x $$;
CREATE FUNCTION public.t_listed(p_kind text, p_data jsonb, p_metadata jsonb DEFAULT NULL) RETURNS boolean LANGUAGE plpgsql AS $$
DECLARE v bigint := (SELECT count(*) FROM public.contact_withheld_rows);
BEGIN
  PERFORM public.t_assert(public.t_land(p_kind, p_data, p_metadata), 'the row lands');
  RETURN (SELECT count(*) FROM public.contact_withheld_rows) = v + 1;
END $$;
DO $$
DECLARE k text; v text; j jsonb;
BEGIN
  FOREACH k IN ARRAY public.listing_label_keys() LOOP
    PERFORM public.t_assert(public.t_listed('listing', jsonb_build_object(k, 'LX call Ann 702-555-0134')), 'listed as it lands: ' || k);
    PERFORM public.t_assert(NOT public.t_listed('listing', jsonb_build_object(k, '350 454 1969, part no 388-462-3970')), 'a real value is not: ' || k);
  END LOOP;
  FOREACH j IN ARRAY ARRAY['{"raw": {"title": "Bronco 702-555-0134"}}', '{"raw": {"identity_claims": {"model": {"value": "Bronco 702-555-0134"}}}}', '{"raw": {"title_parse": {"model": "Bronco 702-555-0134"}}}',
    '{"raw": {"specifics": [{"name": "Trim", "value": "7025550134"}]}}', '{"raw": {"specifics": ["x", null, 5, {"value": "+1 702 555 0134"}]}}', '{"raw": {"specifics": [{"name": "Trim", "value": ["LX", "702-555-0134 call"]}]}}']::jsonb[] LOOP
    PERFORM public.t_assert(public.t_listed('listing', '{}', j), 'listed as it lands: ' || j::text);
    PERFORM public.t_assert(NOT public.t_listed('comment', '{}', j), 'only a listing is');
  END LOOP;
  FOREACH j IN ARRAY ARRAY['null', '[]', '"702-555-0134"', '7025550134', '{"raw": null}', '{"raw": "702-555-0134"}', '{"raw": ["702-555-0134"]}', '{"raw": {"specifics": "702-555-0134"}}',
    '{"raw": {"specifics": {"Trim": 7025550134}}}', '{"raw": {"specifics": null, "title": null}}', '{"raw": {"identity_claims": "702-555-0134"}}', '{"raw": {"specifics": [{"name": "VIN", "value": "7025550134"}]}}',
    '{"raw": {"specifics": [{"name": "Vehicle Identification Number (VIN)", "value": "7025550134"}, {"name": "Mileage", "value": "123456"}]}}']::jsonb[] LOOP
    PERFORM public.t_assert(NOT public.t_listed('listing', '{"trim": "LX"}', j), 'lands and is not listed: ' || j::text);
    PERFORM public.t_assert(NOT public.t_listed('listing', j), 'lands as its data and is not listed: ' || j::text);
  END LOOP;
END $$;
INSERT INTO public.vehicle_observations (id, vehicle_id, kind, structured_data) VALUES ('20000000-0000-0000-0000-000000000401', '10000000-0000-0000-0000-000000000002', 'listing', '{"trim": "LX"}');
UPDATE public.vehicle_observations SET note = 'x' WHERE id = '20000000-0000-0000-0000-000000000401';
SELECT public.t_assert(public.t_seen('anon', 'vehicle_observations') ~ '401', 'a clean row is read');
UPDATE public.vehicle_observations SET structured_data = '{"trim": "LX 702-555-0134"}' WHERE id = '20000000-0000-0000-0000-000000000401';
SELECT public.t_assert(public.t_seen('anon', 'vehicle_observations') !~ '401', 'a row that takes a contact later is withheld from then');
-- When the test itself fails, the row still lands.
ALTER TABLE public.contact_withheld_rows RENAME TO contact_withheld_rows_away;
SET client_min_messages = error;
SELECT public.t_assert(public.t_land('listing', '{"trim": "LX 702-555-0134"}'), 'a writer does not fail with the list away');
RESET client_min_messages;
ALTER TABLE public.contact_withheld_rows_away RENAME TO contact_withheld_rows;

-- Nobody lists the ids: not from the table, not through a function; the scan and the tests are the service role's.
SELECT public.t_assert(public.t_as(w, 'SELECT count(*)::text FROM public.contact_withheld_rows') = 'refused', w || ' may not read the list') FROM unnest(ARRAY['anon', 'owner', 'stranger']) w;
SELECT public.t_assert(public.t_as(w, 'INSERT INTO public.contact_withheld_rows VALUES (''vehicle_observations'', gen_random_uuid()) RETURNING 1') = 'refused', w || ' may not write the list') FROM unnest(ARRAY['anon', 'owner']) w;
SELECT public.t_assert(public.t_as('service_role', 'SELECT count(*)::text FROM public.contact_withheld_rows') <> 'refused', 'the service role reads it');
SELECT public.t_assert(public.t_as('service_role', 'SELECT public.contact_withheld_scan(''{}'')::text') <> 'refused', 'and may scan');
SELECT public.t_assert(NOT has_function_privilege(r, p.oid, 'EXECUTE'), r || ' may not run ' || p.oid::regprocedure)
  FROM unnest(ARRAY['anon', 'authenticated']) r, pg_proc p
 WHERE p.proname IN ('contact_withheld_scan', 'listing_label_keys', 'listing_labels_hold_contact', 'trg_listing_contact_withheld');
SELECT public.t_assert((SELECT count(*) = 1 AND bool_and(p.prorettype = 'boolean'::regtype AND NOT p.proretset AND p.pronamespace = 'viewer_text'::regnamespace) FROM pg_proc p
  WHERE p.prosrc ~ 'contact_withheld_rows' AND p.proname !~ '^t_' AND p.proname NOT IN ('get_field_provenance', 'retained_projection_verdicts_for') AND has_function_privilege('anon', p.oid, 'EXECUTE')),
  'the one function a visitor may run over the list answers yes or no, in the schema the API does not expose');

-- The cheap tests in front of the detector let every contact through, in the policy and in the trigger, and every label column of
-- a car is a label here.
SELECT public.t_assert(NOT EXISTS (SELECT jsonb_object_keys(public.vehicle_labels_of(NULL::public.vehicles)) EXCEPT SELECT unnest(public.listing_label_keys())), 'every label column of a car is a label here');
SELECT setseed(0.29);
CREATE TABLE public.t_contacts AS
  SELECT format((ARRAY['%s-%s-%s', '(%s) %s-%s', '%s.%s.%s', '%s %s %s', '+1 %s %s %s', '1-%s-%s-%s', '%s%s%s', 'call %s-%s-%s', 'txt%s%s%s', 'ph %s%s-%s', '%s - %s - %s cell', '%s-%s%s',
                       '(%s)%s%s', '%s--%s:%s', '1 %s %s %s', '1%s%s%s'])[1 + i % 16],
                200 + (random() * 799)::int, 200 + (random() * 799)::int, lpad((random() * 9999)::int::text, 4, '0')) AS v FROM generate_series(1, 6400) i
  UNION SELECT unnest(ARRAY['a@b.co', 'x@y.org', 'call 555-0134', 'ph555-0134', 'text ann 555-0134', 'ann.example@mail.example.com', '@ 7025550134', 'cell 702 555-01', 'ph702555-0', '+44 20 7946 0134',
    'LX - 7025550134', 'LX | 7025550134 | Red', 'LX /7025550134', '7025550134, LX', '1967-1972', '350/350', '123,456', '911 993 2001', 'part no 388-462-3970', 'V8 5.7L']);
SELECT public.t_assert((SELECT count(*) FILTER (WHERE public.label_contact_at(v) IS NOT NULL) > 4000 AND count(*) FILTER (WHERE public.label_contact_at(v) IS NULL) > 5 FROM public.t_contacts), 'the sample holds both');
INSERT INTO public.field_evidence SELECT public.t_id(), '10000000-0000-0000-0000-000000000002', 'trim', v FROM public.t_contacts;
SELECT public.t_assert(public.t_as('anon', 'SELECT string_agg(proposed_value, ''|'' ORDER BY proposed_value COLLATE "C") FROM public.field_evidence WHERE vehicle_id = ''10000000-0000-0000-0000-000000000002''')
  = (SELECT string_agg(v, '|' ORDER BY v COLLATE "C") FROM public.t_contacts WHERE public.label_contact_at(v) IS NULL), 'the policy withholds what the detector finds, no more and no less');
-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
INSERT INTO public.vehicle_observations (vehicle_id, kind, structured_data, note) SELECT '10000000-0000-0000-0000-000000000002', 'listing', jsonb_build_object('title', v), 'sample' FROM public.t_contacts;
SELECT public.t_assert(NOT EXISTS (SELECT 1 FROM public.vehicle_observations o WHERE o.note = 'sample'
  AND (public.label_contact_at(o.structured_data ->> 'title') IS NOT NULL) <> EXISTS (SELECT 1 FROM public.contact_withheld_rows w WHERE w.row_id = o.id)), 'and the trigger lists the same');

-- A count of one car's evidence still reads the index alone.
VACUUM ANALYZE public.field_evidence;
SET enable_seqscan = off; SET enable_bitmapscan = off;
CREATE FUNCTION public.t_plan(p_sql text) RETURNS text LANGUAGE plpgsql AS $$ DECLARE v json; BEGIN EXECUTE 'EXPLAIN (FORMAT JSON) ' || p_sql INTO v; RETURN v::text; END $$;
GRANT EXECUTE ON FUNCTION public.t_plan(text) TO anon;
SELECT public.t_assert(public.t_as('anon', $q$SELECT public.t_plan('SELECT count(*) FROM public.field_evidence WHERE vehicle_id = ''10000000-0000-0000-0000-000000000001''')$q$) ~ 'Index Only Scan', 'index only');
RESET enable_seqscan; RESET enable_bitmapscan;

-- The register of readers is not re-recorded over somebody else's change.
CREATE POLICY someone_elses ON public.field_evidence AS RESTRICTIVE FOR SELECT USING (true);
\set ON_ERROR_STOP off
\ir ../migrations/20261230031500_contact_withheld_rows.sql
\set ON_ERROR_STOP on
SELECT public.t_assert((SELECT c.recorded_hash <> h.policy_hash FROM public.private_row_policy_copies c, LATERAL public.private_row_policy_hash(c.relation, c.policy_filter) h
  WHERE c.relation = 'field_evidence'), 'a policy this file does not know keeps the register as it was');
DROP POLICY someone_elses ON public.field_evidence;

-- The undo file, twice: everything reads as before, and the readers are the text they were.
\ir ../rollbacks/20261230031500_contact_withheld_rows_down.sql
\ir ../rollbacks/20261230031500_contact_withheld_rows_down.sql
SET statement_timeout = '30s';
SELECT public.t_assert(public.t_as('anon', 'SELECT count(*)::text FROM public.vehicle_observations')
    = (SELECT count(*)::text FROM public.vehicle_observations WHERE vehicle_id <> '10000000-0000-0000-0000-000000000003')
  AND public.t_as('anon', 'SELECT count(*)::text FROM public.field_evidence') = (SELECT count(*)::text FROM public.field_evidence)
  AND public.t_seen('anon', 'extraction_metadata') = '101 102 103 201 202 203 204', 'undone, a visitor reads as before');
SELECT public.t_assert((SELECT bool_and(pg_get_functiondef(reader::regprocedure) = def) FROM public.t_before), 'the readers are the text they were');
SELECT public.t_assert(to_regclass('public.contact_withheld_rows') IS NULL AND NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_listing_contact_withheld')
  AND NOT EXISTS (SELECT 1 FROM pg_policies WHERE policyname ~ 'contact') AND NOT EXISTS (SELECT 1 FROM pg_proc WHERE proname IN ('contact_withheld', 'label_holds_contact', 'listing_label_keys',
    'listing_labels_hold_contact', 'trg_listing_contact_withheld', 'contact_withheld_scan')), 'nothing of it is left');
SELECT public.t_assert((SELECT bool_and(c.recorded_hash = h.policy_hash) FROM public.private_row_policy_copies c, LATERAL public.private_row_policy_hash(c.relation, c.policy_filter) h), 'the register records the policies that are left');
\ir ../migrations/20261230031500_contact_withheld_rows.sql
SELECT public.t_assert(public.t_seen('anon', 'field_evidence') !~ '101', 'and it applies again');
SELECT 'PASS contact_withheld_rows' AS result;

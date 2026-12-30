-- Contract: 20261230151500 car_answers_follow_the_car. A function that answers about a car answers whoever may open the car. Empty disposable PG17 only.
-- Six kinds of reader (a visitor, somebody signed in, the owner of the private car, their mechanic, the server, a job) ask nine questions about a public, a
-- private and a deleted car, before and after:
--   * before, every reader gets everything, the deleted car included; after, a visitor and a stranger get the public car, its people the private one, the server all
--     (but nobody a sale citation or a device count of a deleted car);
--   * what a function gives of prices stays with the car's people; an export goes to whoever made it;
--   * the circuits themselves are read as the car is, and the owner still marks a wire as cut (nobody else does);
--   * ten functions answer the server only; the call itself is refused, and each one keeps every other property it had;
--   * refused, with nothing changed: before the rows follow the car (20261230135500), and on a body that is not the one it was written for;
--   * a second run changes nothing; the undo gives every body, right, grant and rule back to the letter, twice as well as once.
\set ON_ERROR_STOP on
\setenv PGDATABASE :DBNAME
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_%car_answers%' OR to_regclass('public.vehicles') IS NOT NULL THEN RAISE EXCEPTION 'Requires empty disposable dm_*car_answers* database'; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role BYPASSRLS; END IF;
END $$;
SET client_min_messages = warning;
CREATE SCHEMA auth;
CREATE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT coalesce(nullif(current_setting('request.jwt.claims', true), ''), '{}')::jsonb $$;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(auth.jwt()->>'sub', '')::uuid $$;
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS $$ SELECT auth.jwt()->>'role' $$;
GRANT USAGE ON SCHEMA auth, public TO anon, authenticated, service_role;

-- The columns these functions read, with their live types, rules and grants. The two rules that look at the car are the ones 20261230135500 leaves.
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, is_public boolean, deleted_at timestamptz, merged_into_vehicle_id uuid REFERENCES public.vehicles (id),
  user_id uuid, owner_id uuid, uploaded_by uuid, created_by_user_id uuid, provenance_metadata jsonb);
CREATE TABLE public.fx_access (vehicle_id uuid REFERENCES public.vehicles (id), user_id uuid);
CREATE FUNCTION public.vehicle_user_has_access(p_vehicle_id uuid, p_user_id uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public' AS
$$ SELECT EXISTS (SELECT 1 FROM vehicles v WHERE v.id = p_vehicle_id AND p_user_id IN (v.user_id, v.owner_id, v.uploaded_by))
       OR EXISTS (SELECT 1 FROM fx_access a WHERE a.vehicle_id = p_vehicle_id AND a.user_id = p_user_id) $$;
CREATE FUNCTION public.vehicle_publicly_readable(p_is_public boolean, p_deleted_at timestamptz, p_merged uuid) RETURNS boolean LANGUAGE sql IMMUTABLE AS
$$ SELECT coalesce(p_is_public, false) AND (p_deleted_at IS NULL OR p_merged IS NOT NULL) $$;
CREATE TABLE public.vehicle_wiring_overlays (id uuid PRIMARY KEY, vehicle_id uuid NOT NULL REFERENCES public.vehicles (id), applied_upgrade_ids uuid[]);
CREATE TABLE public.vehicle_custom_circuits (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), overlay_id uuid NOT NULL REFERENCES public.vehicle_wiring_overlays (id),
  circuit_code text NOT NULL, system_category text NOT NULL, wire_color text, wire_gauge_awg integer, from_component text NOT NULL, to_component text NOT NULL,
  fuse_rating_amps numeric, measured_length_ft numeric, build_state text NOT NULL DEFAULT 'uncut', is_superseded boolean NOT NULL DEFAULT false);
CREATE TABLE public.upgrade_new_circuits (upgrade_template_id uuid NOT NULL, circuit_code text NOT NULL, system_category text NOT NULL, wire_color text, wire_gauge_awg integer,
  from_component text NOT NULL, to_component text NOT NULL, fuse_rating_amps numeric, pdm_channel text, length_typical_ft numeric);
CREATE TABLE public.device_pin_maps (device_model text NOT NULL, connector_type text NOT NULL, pin_count integer NOT NULL);
CREATE TABLE public.vehicle_build_manifest (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid NOT NULL REFERENCES public.vehicles (id), model_number text, price numeric, purchased boolean);
CREATE TABLE public.listing_exports (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles (id), user_id uuid, platform text, status text,
  asking_price_cents bigint, sold_price_cents bigint, external_listing_url text, submitted_at timestamptz, ended_at timestamptz, created_at timestamptz DEFAULT now());
DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['vehicles', 'vehicle_wiring_overlays', 'vehicle_custom_circuits', 'upgrade_new_circuits', 'device_pin_maps', 'vehicle_build_manifest', 'listing_exports'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('GRANT ALL ON public.%I TO service_role', t);
    IF t NOT IN ('vehicles', 'vehicle_build_manifest') THEN EXECUTE format('GRANT SELECT, UPDATE ON public.%I TO anon, authenticated', t); END IF;
  END LOOP;
END $$;
GRANT SELECT (id, is_public, deleted_at, merged_into_vehicle_id, user_id, owner_id, uploaded_by, created_by_user_id) ON public.vehicles TO anon, authenticated;
GRANT SELECT (id, vehicle_id, model_number, purchased) ON public.vehicle_build_manifest TO anon, authenticated;  -- the price is closed, as on live
CREATE POLICY vehicles_public_select ON public.vehicles FOR SELECT USING (public.vehicle_publicly_readable(is_public, deleted_at, merged_into_vehicle_id) OR auth.role() = 'service_role');
CREATE POLICY vehicles_private_select ON public.vehicles FOR SELECT USING (NOT public.vehicle_publicly_readable(is_public, deleted_at, merged_into_vehicle_id)
  AND (SELECT auth.uid()) IS NOT NULL AND ((SELECT auth.uid()) = user_id OR (SELECT auth.uid()) = owner_id OR (SELECT auth.uid()) = uploaded_by OR public.vehicle_user_has_access(id, (SELECT auth.uid()))));
CREATE POLICY vehicles_anon_public_only ON public.vehicles AS RESTRICTIVE FOR SELECT TO anon USING (is_public = true);
CREATE POLICY "Public read" ON public.vehicle_wiring_overlays FOR SELECT USING (vehicle_id IS NULL OR EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = vehicle_wiring_overlays.vehicle_id));
CREATE POLICY "Public read" ON public.vehicle_build_manifest FOR SELECT USING (vehicle_id IS NULL OR EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = vehicle_build_manifest.vehicle_id));
CREATE POLICY "Public read" ON public.vehicle_custom_circuits FOR SELECT USING (true);
CREATE POLICY "Service write" ON public.vehicle_custom_circuits USING (auth.role() = 'service_role');
CREATE POLICY "Owner build state write" ON public.vehicle_custom_circuits FOR UPDATE TO authenticated
  USING (NOT coalesce(is_superseded, false) AND EXISTS (SELECT 1 FROM public.vehicle_wiring_overlays o JOIN public.vehicles v ON v.id = o.vehicle_id
         WHERE o.id = vehicle_custom_circuits.overlay_id AND (v.user_id = auth.uid() OR v.owner_id = auth.uid())));
CREATE POLICY "Public read" ON public.upgrade_new_circuits FOR SELECT USING (true);
CREATE POLICY "Public read" ON public.device_pin_maps FOR SELECT USING (true);
CREATE POLICY view_own_exports ON public.listing_exports FOR SELECT USING (user_id = auth.uid());

\ir helpers/car_answers_live_20261230.sql
REVOKE ALL ON FUNCTION public.vehicle_sale_citation(uuid, numeric) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.vehicle_sale_citation(uuid, numeric) TO service_role, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.data_set_can_read_vehicle(uuid) TO service_role;
DO $$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY ARRAY['wiring_tech_wire_list(uuid)', 'wiring_tech_pdm_channel_map(uuid)', 'wiring_tech_bom_wire(uuid)', 'wiring_tech_bom_connectors(uuid)', 'wiring_tech_manifest_summary(uuid)',
      'get_vehicle_export_history(uuid)', 'get_event_documents(uuid)', 'get_field_audit_trail(uuid,text)'] LOOP
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO anon, authenticated, service_role', f);
  END LOOP;
END $$;
-- The ten that go to the server: only their rights matter here. Six are open to everybody on live, four to whoever is signed in.
CREATE FUNCTION public.compute_auction_readiness(p_vehicle_id uuid) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET statement_timeout TO '30s' SET search_path TO 'public', 'pg_temp' AS $$ SELECT '{"tier": "fx"}'::jsonb $$;
CREATE FUNCTION public.detect_vehicle_duplicates(p_vehicle_id uuid) RETURNS TABLE (duplicate_id uuid, match_type text, confidence integer, reasoning text) LANGUAGE sql SECURITY DEFINER SET search_path TO 'public' AS $$ SELECT p_vehicle_id, 'fx', 1, 'fx' $$;
CREATE FUNCTION public.get_vehicle_analysis_coverage(p_vehicle_id uuid) RETURNS TABLE (vehicle_id uuid, photos integer) LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public' AS $$ SELECT p_vehicle_id, 1 $$;
CREATE FUNCTION public.get_vehicle_parts_ledger(p_vehicle_id uuid) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public' AS $$ SELECT '{}'::jsonb $$;
CREATE FUNCTION public.get_vehicle_documented_investment(p_vehicle_id uuid) RETURNS jsonb LANGUAGE plpgsql STABLE AS $$ BEGIN RETURN public.get_vehicle_parts_ledger(p_vehicle_id); END $$;
CREATE FUNCTION public.find_gps_organization_matches(p_vehicle_id uuid, p_timeline_event_id uuid, p_max_distance_meters integer DEFAULT 500) RETURNS TABLE (organization_id uuid) LANGUAGE sql SECURITY DEFINER SET search_path TO '' AS $$ SELECT p_vehicle_id $$;
CREATE FUNCTION public.get_user_vehicle_relationship(p_vehicle_id uuid, p_user_id uuid) RETURNS text LANGUAGE sql SECURITY DEFINER SET search_path TO 'public' AS $$ SELECT 'fx' $$;
CREATE FUNCTION public.get_user_vehicle_role(p_vehicle_id uuid, p_user_id uuid) RETURNS text LANGUAGE sql SECURITY DEFINER SET search_path TO 'public' AS $$ SELECT 'fx' $$;
CREATE FUNCTION public.promote_image_depth_to_columns(p_vehicle_id uuid, p_image_id uuid DEFAULT NULL) RETURNS bigint LANGUAGE sql SECURITY DEFINER SET search_path TO 'public' AS $$ SELECT 1::bigint $$;
CREATE FUNCTION public.recompute_worth_minutes(p_vehicle_id uuid) RETURNS integer LANGUAGE sql SECURITY DEFINER SET search_path TO 'public' AS $$ SELECT 1 $$;
GRANT EXECUTE ON FUNCTION public.compute_auction_readiness(uuid), public.detect_vehicle_duplicates(uuid), public.get_vehicle_analysis_coverage(uuid), public.get_vehicle_parts_ledger(uuid),
  public.get_vehicle_documented_investment(uuid), public.find_gps_organization_matches(uuid, uuid, integer) TO anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.get_user_vehicle_relationship(uuid, uuid), public.get_user_vehicle_role(uuid, uuid), public.promote_image_depth_to_columns(uuid, uuid), public.recompute_worth_minutes(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_user_vehicle_relationship(uuid, uuid), public.get_user_vehicle_role(uuid, uuid), public.promote_image_depth_to_columns(uuid, uuid),
  public.recompute_worth_minutes(uuid) TO authenticated, service_role;

-- Three cars with the same wiring, devices, a corrected sale price and an export each (made by the seller, for the private car by its owner).
INSERT INTO public.vehicles (id, is_public, deleted_at, user_id, provenance_metadata)
SELECT ('c0000000-0000-0000-0000-00000000000' || n)::uuid, n <> 2, CASE WHEN n = 3 THEN now() END, CASE WHEN n = 2 THEN 'a0000000-0000-0000-0000-000000000001'::uuid END,
       '{"sale_provenance_corrections": [{"field": "sale_price", "corrected": "1000", "asserted_at": "2026-12-01", "source": {"type": "gmail", "ref": "x"}}]}'
  FROM generate_series(1, 3) n;
INSERT INTO public.fx_access VALUES ('c0000000-0000-0000-0000-000000000002', 'a0000000-0000-0000-0000-000000000002');  -- the mechanic
INSERT INTO public.upgrade_new_circuits VALUES
  ('e0000000-0000-0000-0000-000000000001', 'U1', 'lights', 'red', 18, 'MoTeC PDM30', 'headlight', 10, 'PDM30-1', 10), ('e0000000-0000-0000-0000-000000000001', 'U2', 'lights', 'blue', 18, 'switch', 'relay', 5, NULL, 5);
INSERT INTO public.device_pin_maps VALUES ('M150', 'A', 34);
INSERT INTO public.vehicle_wiring_overlays SELECT ('b0000000-0000-0000-0000-00000000000' || n)::uuid, ('c0000000-0000-0000-0000-00000000000' || n)::uuid, ARRAY['e0000000-0000-0000-0000-000000000001'::uuid] FROM generate_series(1, 3) n;
INSERT INTO public.vehicle_custom_circuits (overlay_id, circuit_code, system_category, from_component, to_component)
SELECT ('b0000000-0000-0000-0000-00000000000' || n)::uuid, 'C' || k, 'custom', 'a', 'b' FROM generate_series(1, 3) n, generate_series(1, 3) k;
INSERT INTO public.device_pin_maps SELECT 'DEV' || n, 'B', 6 FROM generate_series(1, 3) n;
INSERT INTO public.vehicle_build_manifest (vehicle_id, model_number, price, purchased)
SELECT ('c0000000-0000-0000-0000-00000000000' || n)::uuid, 'DEV' || n, 100 * k, k = 1 FROM generate_series(1, 3) n, generate_series(1, 3) k;
INSERT INTO public.listing_exports (vehicle_id, user_id, platform, status)
SELECT ('c0000000-0000-0000-0000-00000000000' || n)::uuid, CASE WHEN n = 2 THEN 'a0000000-0000-0000-0000-000000000001' ELSE 'a0000000-0000-0000-0000-000000000003' END::uuid, 'fx', 'live' FROM generate_series(1, 3) n;

-- What one reader gets about one car, in one line. wires / channels / wire to buy / connectors | devices (bought, to buy; the three sums) | sale cited | exports | circuits read straight from the table
CREATE FUNCTION public.fx_ask(p_reader text, p_car integer) RETURNS text LANGUAGE plpgsql AS $$
DECLARE c uuid := ('c0000000-0000-0000-0000-00000000000' || p_car)::uuid; o text;
  r text := CASE p_reader WHEN 'visitor' THEN 'anon' WHEN 'server' THEN 'service_role' WHEN 'job' THEN NULL ELSE 'authenticated' END;
  s text := CASE p_reader WHEN 'owner' THEN 'a0000000-0000-0000-0000-000000000001' WHEN 'mechanic' THEN 'a0000000-0000-0000-0000-000000000002' WHEN 'stranger' THEN 'a0000000-0000-0000-0000-000000000009' END;
BEGIN
  PERFORM set_config('request.jwt.claims', CASE WHEN r IS NULL THEN '' ELSE jsonb_strip_nulls(jsonb_build_object('role', r, 'sub', s))::text END, true);
  IF r IS NOT NULL THEN EXECUTE format('SET LOCAL ROLE %I', r); END IF;
  EXECUTE format($q$ SELECT concat_ws(' | ',
      (SELECT count(*) FROM public.wiring_tech_wire_list(%1$L)) || '/' || (SELECT count(*) FROM public.wiring_tech_pdm_channel_map(%1$L)) || '/'
        || (SELECT count(*) FROM public.wiring_tech_bom_wire(%1$L)) || '/' || (SELECT string_agg(device_model, '+' ORDER BY device_model) FROM public.wiring_tech_bom_connectors(%1$L)),
      (SELECT devices_total || ' (' || devices_purchased || ',' || devices_pending || ';' || coalesce(concat_ws(',', spent_usd, pending_usd, total_spec_usd), '') || ')' FROM public.wiring_tech_manifest_summary(%1$L)),
      CASE WHEN public.vehicle_sale_citation(%1$L, 1000) IS NULL THEN 'no' ELSE 'cited' END,
      (SELECT count(*) FROM public.get_vehicle_export_history(%1$L)),
      (SELECT count(*) FROM public.vehicle_custom_circuits x WHERE x.overlay_id = %2$L)) $q$, c, 'b0000000-0000-0000-0000-00000000000' || p_car) INTO o;
  RESET ROLE; PERFORM set_config('request.jwt.claims', '', true);
  RETURN o;
END $$;
CREATE FUNCTION public.fx_all() RETURNS TABLE (reader text, car integer, gets text) LANGUAGE sql AS
$$ SELECT r, c, public.fx_ask(r, c) FROM unnest(ARRAY['visitor', 'stranger', 'owner', 'mechanic', 'server', 'job']) WITH ORDINALITY x (r, n), generate_series(1, 3) c ORDER BY x.n, c $$;
CREATE FUNCTION public.fx_same(p_what text, p_got text, p_want text) RETURNS void LANGUAGE plpgsql AS
$$ BEGIN IF p_got IS DISTINCT FROM p_want THEN RAISE EXCEPTION '%: got %, want %', p_what, p_got, p_want; END IF; END $$;
-- Everything the migration may touch: body, rights, settings and grants of the functions, the rules of every table.
CREATE FUNCTION public.fx_state() RETURNS TABLE (what text, how text) LANGUAGE sql AS $$
  SELECT 'function ' || p.oid::regprocedure::text, pg_get_functiondef(p.oid) || E'\n' || (SELECT string_agg(a.grantee::regrole::text || ' ' || a.privilege_type, ', ' ORDER BY a.grantee::regrole::text)
      FROM aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a WHERE a.grantee <> 0) || coalesce((SELECT ', everybody' FROM aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a WHERE a.grantee = 0), '')
    FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname !~ '^(fx_|car_rows_open)'
  UNION ALL SELECT 'rule ' || tablename || '.' || policyname, concat_ws(' ', cmd, permissive, roles::text, qual, with_check) FROM pg_policies WHERE schemaname = 'public' $$;
-- The owner marks a wire of the private car as cut, then somebody else tries; a count of rows each.
CREATE FUNCTION public.fx_cut(p_sub text) RETURNS integer LANGUAGE plpgsql AS $$
DECLARE n integer;
BEGIN
  PERFORM set_config('request.jwt.claims', jsonb_build_object('role', 'authenticated', 'sub', p_sub)::text, true);
  SET LOCAL ROLE authenticated;
  UPDATE public.vehicle_custom_circuits SET build_state = 'cut' WHERE overlay_id = 'b0000000-0000-0000-0000-000000000002' AND circuit_code = 'C1';
  GET DIAGNOSTICS n = ROW_COUNT;
  RESET ROLE; PERFORM set_config('request.jwt.claims', '', true);
  RETURN n;
END $$;

-- ------------------------------------------------------------------------------------------------------------------------------------- before
CREATE TABLE public.fx_before AS SELECT * FROM public.fx_state();
SELECT public.fx_same('the bodies are the live ones', (SELECT string_agg(left(md5(pg_get_functiondef(p.oid)), 8), ' ' ORDER BY p.proname) FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace
  AND p.proname IN ('wiring_tech_wire_list', 'wiring_tech_pdm_channel_map', 'wiring_tech_bom_wire', 'wiring_tech_bom_connectors', 'wiring_tech_manifest_summary', 'vehicle_sale_citation',
    'get_vehicle_export_history', 'get_event_documents', 'get_field_audit_trail')), '057cdb12 4d7ee63c 0e735971 a4cc5be6 9ee48430 44ae2716 e1a9f7e9 c91c7de9 347f7b50');
SELECT public.fx_same('before, ' || reader || ', car ' || car, gets, '5/1/2/DEV' || car || '+M150 | 3 (1,2;' || CASE WHEN car = 2 AND reader IN ('owner', 'mechanic') THEN '100,500,600' ELSE '' END || ') | cited | 1 | 3') FROM public.fx_all();
SELECT public.fx_same('before, the owner cuts a wire, a stranger does not', public.fx_cut('a0000000-0000-0000-0000-000000000001') || ',' || public.fx_cut('a0000000-0000-0000-0000-000000000009'), '1,0');

-- refused while the rows do not follow the car yet, and nothing is changed
\! "$DB_CONTRACT_PSQL" -X -q -v ON_ERROR_STOP=1 -f supabase/migrations/20261230151500_car_answers_follow_the_car.sql 2>&1 | grep -q "comes after 20261230135500"
\if :SHELL_ERROR
  SELECT public.fx_same('refused before 20261230135500, with its message', 'no', 'yes');
\endif
SELECT public.fx_same('nothing changed by the refusal', (SELECT count(*)::text FROM (SELECT * FROM public.fx_state() EXCEPT SELECT * FROM public.fx_before) d), '0');
CREATE FUNCTION public.car_rows_open(p_tables oid[] DEFAULT NULL) RETURNS SETOF text LANGUAGE sql STABLE AS $$ SELECT NULL::text WHERE false $$;

-- refused on another body, and nothing is changed (what comes before it in the file included)
CREATE OR REPLACE FUNCTION public.vehicle_sale_citation(p_vehicle_id uuid, p_amount numeric) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$ BEGIN RETURN '{"label": "another body"}'::jsonb; END $$;
CREATE TABLE public.fx_other AS SELECT * FROM public.fx_state();
\! "$DB_CONTRACT_PSQL" -X -q -v ON_ERROR_STOP=1 -f supabase/migrations/20261230151500_car_answers_follow_the_car.sql 2>&1 | grep -q "vehicle_sale_citation(uuid,numeric) is not the body this migration was built on"
\if :SHELL_ERROR
  SELECT public.fx_same('refused on another body, with its message', 'no', 'yes');
\endif
SELECT public.fx_same('nothing changed by the second refusal', (SELECT count(*)::text FROM (SELECT * FROM public.fx_state() EXCEPT SELECT * FROM public.fx_other) d), '0');
\ir helpers/car_answers_live_20261230.sql

-- -------------------------------------------------------------------------------------------------------------------------------------- after
\ir ../migrations/20261230151500_car_answers_follow_the_car.sql
CREATE TABLE public.fx_after AS SELECT * FROM public.fx_state();
SELECT public.fx_same('after, ' || reader || ', car ' || car, gets, CASE
    WHEN reader IN ('server', 'job') AND car = 3 THEN '5/1/2/DEV3+M150 | 0 (0,0;) | no | 1 | 3'                     -- as before, but for the two that ask first: a deleted car is nobody's
    WHEN reader IN ('server', 'job') THEN '5/1/2/DEV' || car || '+M150 | 3 (1,2;) | cited | 1 | 3'                    -- as before
    WHEN car = 1 THEN '5/1/2/DEV1+M150 | 3 (1,2;) | cited | 0 | 3'                                                   -- the public car for everybody; the seller's export is the seller's
    WHEN car = 2 AND reader = 'owner' THEN '5/1/2/DEV2+M150 | 3 (1,2;100,500,600) | cited | 1 | 3'
    WHEN car = 2 AND reader = 'mechanic' THEN '5/1/2/DEV2+M150 | 3 (1,2;100,500,600) | cited | 0 | 3'
    ELSE '0/0/0/M150 | 0 (0,0;) | no | 0 | 0' END) FROM public.fx_all();                                             -- nothing about the car; M150 is on the list for every car
SELECT public.fx_same('after, the owner cuts a wire, a stranger does not', public.fx_cut('a0000000-0000-0000-0000-000000000001') || ',' || public.fx_cut('a0000000-0000-0000-0000-000000000009'), '1,0');
SELECT public.fx_same('with the caller''s rights', (SELECT string_agg(proname, ' ' ORDER BY proname) FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND NOT prosecdef
  AND proname ~ '^(wiring_tech_|vehicle_sale_citation|get_vehicle_export_history|get_event_documents|get_field_audit_trail)'),
  'get_event_documents get_field_audit_trail get_vehicle_export_history wiring_tech_bom_connectors wiring_tech_bom_wire wiring_tech_pdm_channel_map wiring_tech_wire_list');

-- the ten: refused to a visitor and to somebody signed in, answered to the server; nothing else about them has changed
CREATE FUNCTION public.fx_call(p_role text, p_call text) RETURNS text LANGUAGE plpgsql AS $$
BEGIN
  EXECUTE format('SET LOCAL ROLE %I', p_role); EXECUTE 'SELECT public.' || p_call; RESET ROLE; RETURN 'answered';
EXCEPTION WHEN insufficient_privilege THEN RESET ROLE; RETURN 'refused';
END $$;
SELECT public.fx_same(c || ', ' || r, public.fx_call(r, c), CASE r WHEN 'service_role' THEN 'answered' ELSE 'refused' END)
  FROM unnest(ARRAY['compute_auction_readiness(NULL)', 'detect_vehicle_duplicates(NULL)', 'get_vehicle_analysis_coverage(NULL)', 'get_vehicle_parts_ledger(NULL)', 'get_vehicle_documented_investment(NULL)',
    'find_gps_organization_matches(NULL, NULL, 1)', 'get_user_vehicle_relationship(NULL, NULL)', 'get_user_vehicle_role(NULL, NULL)', 'promote_image_depth_to_columns(NULL, NULL)', 'recompute_worth_minutes(NULL)']) c,
       unnest(ARRAY['anon', 'authenticated', 'service_role']) r;
SELECT public.fx_same('what has changed', (SELECT string_agg(split_part(replace(what, 'function ', ''), '(', 1), ' ' ORDER BY what) FROM (SELECT * FROM public.fx_after EXCEPT SELECT * FROM public.fx_before) d),
  'compute_auction_readiness detect_vehicle_duplicates find_gps_organization_matches get_event_documents get_field_audit_trail get_user_vehicle_relationship get_user_vehicle_role get_vehicle_analysis_coverage '
  'get_vehicle_documented_investment get_vehicle_export_history get_vehicle_parts_ledger promote_image_depth_to_columns recompute_worth_minutes vehicle_sale_citation wiring_tech_bom_connectors wiring_tech_bom_wire '
  'wiring_tech_manifest_summary wiring_tech_pdm_channel_map wiring_tech_wire_list rule vehicle_custom_circuits.Public read');
SELECT public.fx_same('the bodies of the ten are as they were', (SELECT count(*)::text FROM public.fx_after a JOIN public.fx_before b USING (what)
  WHERE what ~ '(compute_|detect_|find_gps|get_user_|get_vehicle_(analysis|parts|documented)|promote_|recompute_)' AND regexp_replace(a.how, '\n[^\n]*$', '') <> regexp_replace(b.how, '\n[^\n]*$', '')), '0');
SELECT public.fx_same('the two that ask first differ by one condition each', (SELECT string_agg(replace(replace(a.how, ' AND public.data_set_can_read_vehicle(p_vehicle_id)', ''), ' AND public.data_set_can_read_vehicle(v.id)', ''), '' ORDER BY what)
    FROM public.fx_after a WHERE what ~ '(manifest_summary|sale_citation)'), (SELECT string_agg(b.how, '' ORDER BY what) FROM public.fx_before b WHERE what ~ '(manifest_summary|sale_citation)'));

-- a second run changes nothing
\ir ../migrations/20261230151500_car_answers_follow_the_car.sql
SELECT public.fx_same('a second run', (SELECT count(*)::text FROM (SELECT * FROM public.fx_state() EXCEPT SELECT * FROM public.fx_after) d), '0');

-- the undo, once and twice
\ir ../rollbacks/20261230151500_car_answers_follow_the_car_down.sql
SELECT public.fx_same('the undo', (SELECT count(*)::text FROM (SELECT * FROM public.fx_state() EXCEPT SELECT * FROM public.fx_before) d), '0');
\ir ../rollbacks/20261230151500_car_answers_follow_the_car_down.sql
SELECT public.fx_same('the undo, again', (SELECT count(*)::text FROM (SELECT * FROM public.fx_state() EXCEPT SELECT * FROM public.fx_before) d), '0');
SELECT 'car answers follow the car: every check passed' AS result;

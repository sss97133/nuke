-- Empty disposable PG17 only:
--   createdb dm_refinement_ov_split; psql -X -v ON_ERROR_STOP=1 -d dm_refinement_ov_split -f this-file.sql
-- Proves 20261230141000_organization_vehicles_read_split.sql:
--   1 refused before the backfill records done_at (1b: also with no NULL left); 2 refused while a NULL is left (VALIDATE), policies untouched;
--   3 refused when a reader is registered as a copy of these policies, or a live policy changed;
--   4 applies, vehicle_readable NOT NULL, the check dropped; a re-run is a no-op;
--   5 reads before (everyone reads every link) and after, per actor: anon and a stranger read the public car's link
--     only; the linker of a self-made link reads that link; the car's owner and a mechanic tied to the car read all;
--     a technician and a manager of an organization read its links that organization_vehicle_link_grants() accepts
--     (the manager also reads the car's other links: vehicle_user_has_access() ties a manager of an organization the
--     car's owner consigned it to);
--     the manager of a self-made organization does not read the link its owner made for a stranger's private car;
--   6 the write matrix (update, delete, upsert and insert, each with and without RETURNING, PostgREST's live insert
--     shape) for 8 actors over a tied link (L1) and an untied one (L2), before and after: the only changed cells are
--     the ungranted manager's writes over L2 that read a column; the UPDATE policy still decides which rows are written;
--   7 a self-made link on a private car yields no vehicle or photo row through any join for its linker;
--   8 dependent policies: vehicle_images' organization-member policy still shows the technician the private car's
--     photos through the tied link, and still not the self-made organization's owner; its function calls follow the
--     car's links, not its photos;
--   9 cost: anon makes 0 calls; a stranger in no organization makes 0 link_grants calls and calls vehicle_user_has_access
--     only on unreadable rows; a member calls link_grants only on unreadable links of their organization; a member
--     read through L4 recurses link_grants -> vehicle_user_has_access -> organization_vehicles (definer) and returns;
--   10 the stamp trigger: a granted manager who is not tied to the car updates L1's status; linked_by is re-stamped to
--     them and the update passes (as live); the link then no longer passes link_grants, so the technician stops reading it.
-- Fixture: the shared profile fixture (live columns, vehicle_user_has_access live), the predicate, platform_config,
-- private_row_policy_copies and its hash function, organization_vehicle_link_grants and the stamp trigger (live,
-- 20261126031500), the live policies of organization_vehicles, organization_contributors (read), vehicles (read) and
-- vehicle_images (organization member), each hash-asserted against live; the live conflict target, linker foreign key
-- and status check; live grants. Not mirrored: the other live triggers on organization_vehicles (days on lot,
-- organization stats, primary focus); they write other tables and decide no row's visibility.
\set ON_ERROR_STOP on
\ir helpers/get_vehicle_profile_data_fixture_20261125.sql
CREATE FUNCTION public.vehicle_publicly_readable(p_is_public boolean, p_deleted_at timestamptz, p_merged_into_vehicle_id uuid)
 RETURNS boolean LANGUAGE sql IMMUTABLE PARALLEL SAFE
AS $function$
  SELECT coalesce(p_is_public, false) AND (p_deleted_at IS NULL OR p_merged_into_vehicle_id IS NOT NULL)
$function$;
REVOKE ALL ON FUNCTION public.vehicle_publicly_readable(boolean, timestamptz, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.vehicle_publicly_readable(boolean, timestamptz, uuid) TO anon, authenticated;
CREATE TABLE public.platform_config (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  config_key text NOT NULL UNIQUE,
  config_value jsonb NOT NULL,
  description text,
  updated_at timestamp with time zone DEFAULT now(),
  updated_by uuid REFERENCES auth.users(id)
);
CREATE TABLE public.private_row_policy_copies (
  reader        text NOT NULL CHECK (reader ~ '^[a-z_][a-z0-9_]*\(([a-z_][a-z0-9_ ]*(\[\])?(, *[a-z_][a-z0-9_ ]*(\[\])?)*)?\)$'),
  relation      text NOT NULL CHECK (relation ~ '^[a-z_][a-z0-9_]*$'),
  policy_filter text NOT NULL CHECK (policy_filter <> '' AND position(';' IN policy_filter) = 0),
  recorded_hash text NOT NULL CHECK (recorded_hash ~ '^[0-9a-f]{32}$'),
  owner_lane    text NOT NULL,
  note          text NOT NULL CHECK (note <> ''),
  recorded_at   timestamptz NOT NULL DEFAULT now(),
  active        boolean NOT NULL DEFAULT true,
  first_recorded_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (reader, relation, policy_filter)
);
CREATE FUNCTION public.private_row_policy_hash(p_relation text, p_policy_filter text)
RETURNS TABLE (policy_hash text, policies int) LANGUAGE plpgsql STABLE SET search_path = pg_catalog, public AS $f$
BEGIN
  IF p_relation !~ '^[a-z_][a-z0-9_]*$' OR position(';' IN p_policy_filter) > 0 THEN
    RAISE EXCEPTION 'private_row_policy_hash: bad relation or filter';
  END IF;
  RETURN QUERY EXECUTE format(
    'SELECT md5(string_agg(p.policyname || '':'' || p.permissive || '':'' || p.cmd || '':'' || p.roles::text || '':'' || coalesce(p.qual, ''''),
                           ''|'' ORDER BY p.policyname)), count(*)::int
       FROM pg_catalog.pg_policies p WHERE p.schemaname = ''public'' AND p.tablename = %L AND (%s)', p_relation, p_policy_filter);
END $f$;
CREATE OR REPLACE FUNCTION public.stamp_organization_vehicle_linker()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
AS $function$
BEGIN
  IF coalesce(auth.role(), '') NOT IN ('authenticated', 'anon') THEN RETURN NEW; END IF;
  IF TG_OP = 'INSERT' THEN
    NEW.linked_by_user_id := auth.uid();
  ELSIF (NEW.vehicle_id, NEW.organization_id, NEW.relationship_type, NEW.status, NEW.linked_by_user_id)
        IS DISTINCT FROM (OLD.vehicle_id, OLD.organization_id, OLD.relationship_type, OLD.status, OLD.linked_by_user_id) THEN
    NEW.linked_by_user_id := auth.uid();
  END IF;
  RETURN NEW;
END $function$
;
CREATE TRIGGER trg_stamp_organization_vehicle_linker BEFORE INSERT OR UPDATE ON public.organization_vehicles FOR EACH ROW EXECUTE FUNCTION stamp_organization_vehicle_linker();
CREATE OR REPLACE FUNCTION public.organization_vehicle_link_grants(p_vehicle_id uuid, p_linker uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  SELECT EXISTS (
           SELECT 1 FROM pg_trigger t JOIN pg_proc p ON p.oid = t.tgfoid
           WHERE t.tgrelid = 'public.organization_vehicles'::regclass
             AND t.tgname = 'trg_stamp_organization_vehicle_linker'
             AND t.tgenabled IN ('O', 'A') AND (t.tgtype & 23) = 23
             AND p.pronamespace = 'public'::regnamespace AND p.proname = 'stamp_organization_vehicle_linker'
             AND md5(p.prosrc) = '9e8299a8e5024d4404e03d55ced96413') -- gitleaks:allow (function-body fingerprint, not a secret)
     AND (p_linker IS NULL
          OR EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = p_vehicle_id
                       AND p_linker IN (v.uploaded_by, v.user_id, v.owner_id, v.created_by_user_id))
          OR public.vehicle_user_has_access(p_vehicle_id, p_linker))
$function$;
REVOKE ALL ON FUNCTION public.organization_vehicle_link_grants(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.organization_vehicle_link_grants(uuid, uuid) TO authenticated, service_role;
-- Live constraints the write matrix depends on (2026-11-25): the conflict target, the linker's foreign key, status.
ALTER TABLE public.organization_vehicles
  ADD CONSTRAINT organization_vehicles_organization_id_vehicle_id_relations_key UNIQUE (organization_id, vehicle_id, relationship_type),
  ADD CONSTRAINT organization_vehicles_linked_by_user_id_fkey FOREIGN KEY (linked_by_user_id) REFERENCES auth.users(id),
  ADD CONSTRAINT organization_vehicles_status_check CHECK (status = ANY (ARRAY['active'::text, 'past'::text, 'pending'::text, 'sold'::text, 'archived'::text]));
-- Live grants (2026-11-25): table-level writes, column-level SELECT (vehicle_readable is not granted).
GRANT UPDATE, DELETE ON public.organization_vehicles TO anon;
GRANT INSERT, UPDATE, DELETE ON public.organization_vehicles TO authenticated;
GRANT SELECT (auto_matched_at, auto_matched_confidence, auto_matched_reasons, auto_tagged, created_at, days_on_lot, end_date,
  featured, flagged_at, flagged_by_user_id, gps_match_confidence, hidden_from_public, id, linked_by_user_id, listing_status,
  location_id, location_on_lot, notes, organization_id, override_notes, quality_flag, quality_notes, receipt_match_count,
  relationship_type, sale_date, service_status, start_date, status, updated_at, user_confirmed, user_confirmed_at,
  user_confirmed_by, user_rejected, user_rejected_at, user_rejected_by, vehicle_id) ON public.organization_vehicles TO anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.organization_contributors, public.vehicle_contributors TO anon, authenticated;
GRANT SELECT ON public.vehicle_images TO authenticated;
-- Live RLS: organization_vehicles' three policies verbatim; organization_contributors' read policy; vehicles' two read
-- policies; vehicle_images' organization-member policy.
ALTER TABLE public.organization_vehicles ENABLE ROW LEVEL SECURITY;
CREATE POLICY "Anyone views org-vehicle links" ON public.organization_vehicles FOR SELECT USING (true);
CREATE POLICY organization_vehicles_select ON public.organization_vehicles FOR SELECT USING (true);
CREATE POLICY "Users/owners manage links" ON public.organization_vehicles
  USING (((linked_by_user_id = ( SELECT auth.uid() AS uid)) OR (EXISTS ( SELECT 1
   FROM vehicles v
  WHERE ((v.id = organization_vehicles.vehicle_id) AND (v.user_id = ( SELECT auth.uid() AS uid))))) OR (EXISTS ( SELECT 1
   FROM organization_contributors oc
  WHERE ((oc.organization_id = organization_vehicles.organization_id) AND (oc.user_id = ( SELECT auth.uid() AS uid)) AND (oc.role = ANY (ARRAY['owner'::text, 'manager'::text, 'board_member'::text])) AND (oc.status = 'active'::text))))));
ALTER TABLE public.organization_contributors ENABLE ROW LEVEL SECURITY;
CREATE POLICY organization_contributors_select ON public.organization_contributors FOR SELECT USING (true);
CREATE POLICY t_contributors_bypass ON public.organization_contributors TO service_role USING (true) WITH CHECK (true);
ALTER TABLE public.vehicles ENABLE ROW LEVEL SECURITY;
CREATE POLICY vehicles_private_select ON public.vehicles FOR SELECT USING ((is_public = false) AND (( SELECT auth.uid() AS uid) IS NOT NULL) AND ((( SELECT auth.uid() AS uid) = user_id) OR (( SELECT auth.uid() AS uid) = owner_id) OR (( SELECT auth.uid() AS uid) = uploaded_by) OR vehicle_user_has_access(id, ( SELECT auth.uid() AS uid))));
CREATE POLICY vehicles_public_select ON public.vehicles FOR SELECT USING ((is_public = true) OR (auth.role() = 'service_role'::text));
ALTER TABLE public.vehicle_images ENABLE ROW LEVEL SECURITY;
CREATE POLICY "Organization members can view org vehicle images" ON public.vehicle_images FOR SELECT TO authenticated
  USING (EXISTS ( SELECT 1
   FROM (organization_vehicles ov
     JOIN organization_contributors oc ON ((ov.organization_id = oc.organization_id)))
  WHERE ((ov.vehicle_id = vehicle_images.vehicle_id) AND (oc.user_id = ( SELECT auth.uid() AS uid)) AND (oc.status = 'active'::text) AND
        CASE
            WHEN (oc.status = 'active'::text) THEN organization_vehicle_link_grants(ov.vehicle_id, ov.linked_by_user_id)
            ELSE false
        END)));
DO $$ BEGIN
  ASSERT (SELECT h.policy_hash FROM public.private_row_policy_hash('organization_vehicles', 'true') h)
         = '15ba0e8233d520c38163ce4bd078555a', 'fixture organization_vehicles policies as live'; -- gitleaks:allow (fingerprint, not a secret)
  ASSERT (SELECT h.policy_hash FROM public.private_row_policy_hash('vehicles', 'p.cmd IN (''SELECT'', ''ALL'')') h)
         = '7773d11e280e80abad0422000a1ff9cc', 'fixture vehicles read policies as live'; -- gitleaks:allow (fingerprint, not a secret)
  ASSERT (SELECT h.policy_hash FROM public.private_row_policy_hash('vehicle_images',
            'p.policyname = ''Organization members can view org vehicle images''') h)
         = '5294ed44f4d29e6d2e51225209975cb4', 'fixture organization-member image policy as live';
  ASSERT (SELECT md5(prosrc) FROM pg_proc WHERE oid = 'public.stamp_organization_vehicle_linker()'::regprocedure)
         = '9e8299a8e5024d4404e03d55ced96413', 'fixture stamp trigger body as live'; -- gitleaks:allow (fingerprint, not a secret)
END $$;

-- Made-up rows. Cars: P private (owner 0d), Q public. Organizations: aa (0e technician, 0f manager), bb (0a owner, who
-- made it; 0g manager). 0b is a stranger; 09 is a mechanic contributor on P (tied, not an owner).
-- Links: L1 aa->P by 0d (tied: the car's owner); L2 bb->P by 0a (not tied: 0a's own organization, a stranger's car);
-- L3 aa->Q, no linker; L4 aa->P by 09 (tied through vehicle_user_has_access, not through an owner column).
-- They land before 20261126071500, so vehicle_readable starts NULL as on prod.
INSERT INTO auth.users (id) SELECT ('0' || c || '000000-0000-4000-8000-00000000000' || c)::uuid FROM unnest(ARRAY['a','b','d','e','f','c','9']) c;
INSERT INTO public.profiles (id) SELECT id FROM auth.users;
INSERT INTO public.vehicles (id, is_public, make, model, year, user_id) VALUES
  ('22222222-2222-4222-8222-222222222222', false, 'Privmake', 'Private', 1971, '0d000000-0000-4000-8000-00000000000d'),
  ('11111111-1111-4111-8111-111111111111', true, 'Pubmake', 'Public', 1970, NULL);
INSERT INTO public.organization_contributors (id, organization_id, user_id, role, status) VALUES
  (gen_random_uuid(), 'aa000000-0000-4000-8000-0000000000aa', '0e000000-0000-4000-8000-00000000000e', 'technician', 'active'),
  (gen_random_uuid(), 'aa000000-0000-4000-8000-0000000000aa', '0f000000-0000-4000-8000-00000000000f', 'manager', 'active'),
  (gen_random_uuid(), 'bb000000-0000-4000-8000-0000000000bb', '0a000000-0000-4000-8000-00000000000a', 'owner', 'active'),
  (gen_random_uuid(), 'bb000000-0000-4000-8000-0000000000bb', '0c000000-0000-4000-8000-00000000000c', 'manager', 'active');
INSERT INTO public.vehicle_contributors (id, vehicle_id, user_id, role, status) VALUES
  (gen_random_uuid(), '22222222-2222-4222-8222-222222222222', '09000000-0000-4000-8000-000000000009', 'mechanic', 'active');
INSERT INTO public.organization_vehicles (id, organization_id, vehicle_id, relationship_type, status, linked_by_user_id) VALUES
  ('01000000-0000-4000-8000-000000000001', 'aa000000-0000-4000-8000-0000000000aa', '22222222-2222-4222-8222-222222222222', 'consigner', 'active', '0d000000-0000-4000-8000-00000000000d'),
  ('02000000-0000-4000-8000-000000000002', 'bb000000-0000-4000-8000-0000000000bb', '22222222-2222-4222-8222-222222222222', 'consigner', 'active', '0a000000-0000-4000-8000-00000000000a'),
  ('03000000-0000-4000-8000-000000000003', 'aa000000-0000-4000-8000-0000000000aa', '11111111-1111-4111-8111-111111111111', 'dealer',    'active', NULL),
  ('04000000-0000-4000-8000-000000000004', 'aa000000-0000-4000-8000-0000000000aa', '22222222-2222-4222-8222-222222222222', 'service_provider', 'active', '09000000-0000-4000-8000-000000000009');
-- ALLOW_RAW_TESTIMONY_WRITE: disposable fixture database, five made-up photo rows on the private car
INSERT INTO public.vehicle_images (id, vehicle_id)
SELECT ('1e000000-0000-4000-8000-0000000000e' || n)::uuid, '22222222-2222-4222-8222-222222222222' FROM generate_series(1, 5) n;

\ir ../migrations/20261126071500_organization_vehicles_vehicle_readable.sql

-- Probes. reads(uid): the link ids the caller sees. try(uid, sql): runs one statement as the caller and rolls it back;
-- 'ok n' (rows affected or returned) or 'err SQLSTATE'.
CREATE FUNCTION pg_temp.reads(p_uid text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE r text;
BEGIN
  PERFORM public.t_claims(p_uid);
  IF p_uid = '' THEN SET LOCAL ROLE anon; ELSE SET LOCAL ROLE authenticated; END IF;
  SELECT coalesce(string_agg(left(id::text, 2), ',' ORDER BY id), '-') INTO r FROM public.organization_vehicles;
  RESET ROLE;
  PERFORM public.t_claims('none');
  RETURN r;
END $$;
CREATE FUNCTION pg_temp.try(p_uid text, p_sql text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE n bigint; r text;
BEGIN
  BEGIN
    PERFORM public.t_claims(p_uid);
    IF p_uid = '' THEN SET LOCAL ROLE anon; ELSE SET LOCAL ROLE authenticated; END IF;
    IF p_sql ~ 'RETURNING' THEN
      EXECUTE 'WITH w AS (' || p_sql || ') SELECT count(*) FROM w' INTO n;
    ELSE
      EXECUTE p_sql;
      GET DIAGNOSTICS n = ROW_COUNT;
    END IF;
    RAISE EXCEPTION 'rollback:ok %', n;
  EXCEPTION WHEN OTHERS THEN
    r := CASE WHEN SQLERRM LIKE 'rollback:%' THEN substr(SQLERRM, 10) ELSE 'err ' || SQLSTATE END;
  END;
  RESET ROLE;
  PERFORM public.t_claims('none');
  RETURN r;
END $$;
CREATE FUNCTION pg_temp.cnt(p_uid text, p_sql text) RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE n bigint;
BEGIN
  PERFORM public.t_claims(p_uid);
  IF p_uid = '' THEN SET LOCAL ROLE anon; ELSE SET LOCAL ROLE authenticated; END IF;
  EXECUTE 'SELECT count(*) FROM (' || p_sql || ') x' INTO n;
  RESET ROLE;
  PERFORM public.t_claims('none');
  RETURN n;
END $$;
-- calls_q(uid, sql): rows, and calls of the two functions, while the caller runs one query.
SET track_functions = 'all';
CREATE FUNCTION pg_temp.calls_q(p_uid text, p_sql text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE h0 bigint; l0 bigint; n bigint;
BEGIN
  h0 := coalesce(pg_stat_get_xact_function_calls('public.vehicle_user_has_access(uuid,uuid)'::regprocedure), 0);
  l0 := coalesce(pg_stat_get_xact_function_calls('public.organization_vehicle_link_grants(uuid,uuid)'::regprocedure), 0);
  n := pg_temp.cnt(p_uid, p_sql);
  RETURN format('rows %s has_access %s link_grants %s', n,
    coalesce(pg_stat_get_xact_function_calls('public.vehicle_user_has_access(uuid,uuid)'::regprocedure), 0) - h0,
    coalesce(pg_stat_get_xact_function_calls('public.organization_vehicle_link_grants(uuid,uuid)'::regprocedure), 0) - l0);
END $$;
CREATE TEMP TABLE photo_cost (phase text, actor text, result text);
CREATE TEMP TABLE actors (k text, uid text);
INSERT INTO actors VALUES ('anon', ''), ('0a linker', '0a000000-0000-4000-8000-00000000000a'),
  ('0b stranger', '0b000000-0000-4000-8000-00000000000b'), ('0d car owner', '0d000000-0000-4000-8000-00000000000d'),
  ('0e technician', '0e000000-0000-4000-8000-00000000000e'), ('0f granted manager', '0f000000-0000-4000-8000-00000000000f'),
  ('0c ungranted manager', '0c000000-0000-4000-8000-00000000000c'), ('09 mechanic', '09000000-0000-4000-8000-000000000009');
-- The write shapes: PostgREST's minimal return (no RETURNING, or RETURNING 1), .select() (RETURNING granted columns;
-- RETURNING * is refused for every caller by the column grants, before and after), the live
-- insert shape (ON CONFLICT DO NOTHING RETURNING 1) and the web's upserts (ON CONFLICT DO UPDATE).
CREATE TEMP TABLE shapes (k text, q text);
INSERT INTO shapes
SELECT t.k || ' ' || s.k, replace(replace(replace(s.q, '$ID', t.id), '$ORG', t.org), '$REL', t.rel)
  FROM (VALUES ('L1', '01000000-0000-4000-8000-000000000001', 'aa000000-0000-4000-8000-0000000000aa', 'consigner'),
               ('L2', '02000000-0000-4000-8000-000000000002', 'bb000000-0000-4000-8000-0000000000bb', 'consigner'))
       t(k, id, org, rel),
  (VALUES
   ('update status',            $q$UPDATE public.organization_vehicles SET status = 'archived' WHERE id = '$ID'$q$),
   ('update status returning',  $q$UPDATE public.organization_vehicles SET status = 'archived' WHERE id = '$ID' RETURNING id, organization_id, vehicle_id, status, linked_by_user_id$q$),
   ('update notes',             $q$UPDATE public.organization_vehicles SET notes = 'n' WHERE id = '$ID'$q$),
   ('delete',                   $q$DELETE FROM public.organization_vehicles WHERE id = '$ID'$q$),
   ('delete returning',         $q$DELETE FROM public.organization_vehicles WHERE id = '$ID' RETURNING id, organization_id, vehicle_id, status, linked_by_user_id$q$),
   ('upsert over it',           $q$INSERT INTO public.organization_vehicles (id, organization_id, vehicle_id, relationship_type, status) VALUES (gen_random_uuid(), '$ORG', '22222222-2222-4222-8222-222222222222', '$REL', 'archived') ON CONFLICT (organization_id, vehicle_id, relationship_type) DO UPDATE SET status = EXCLUDED.status RETURNING 1$q$),
   ('upsert over it returning', $q$INSERT INTO public.organization_vehicles (id, organization_id, vehicle_id, relationship_type, status) VALUES (gen_random_uuid(), '$ORG', '22222222-2222-4222-8222-222222222222', '$REL', 'archived') ON CONFLICT (organization_id, vehicle_id, relationship_type) DO UPDATE SET status = EXCLUDED.status RETURNING id, organization_id, vehicle_id, status, linked_by_user_id$q$),
   ('insert over it, do nothing', $q$INSERT INTO public.organization_vehicles (id, organization_id, vehicle_id, relationship_type, status) VALUES (gen_random_uuid(), '$ORG', '22222222-2222-4222-8222-222222222222', '$REL', 'archived') ON CONFLICT (organization_id, vehicle_id, relationship_type) DO NOTHING RETURNING 1$q$),
   ('insert new',               $q$INSERT INTO public.organization_vehicles (id, organization_id, vehicle_id, relationship_type, status) VALUES (gen_random_uuid(), '$ORG', '22222222-2222-4222-8222-222222222222', 'storage', 'active')$q$),
   ('insert new returning',     $q$INSERT INTO public.organization_vehicles (id, organization_id, vehicle_id, relationship_type, status) VALUES (gen_random_uuid(), '$ORG', '22222222-2222-4222-8222-222222222222', 'storage', 'active') RETURNING id, organization_id, vehicle_id, status, linked_by_user_id$q$),
   ('insert new, do nothing',   $q$INSERT INTO public.organization_vehicles (id, organization_id, vehicle_id, relationship_type, status) VALUES (gen_random_uuid(), '$ORG', '22222222-2222-4222-8222-222222222222', 'storage', 'active') ON CONFLICT (organization_id, vehicle_id, relationship_type) DO NOTHING RETURNING 1$q$),
   ('upsert new',               $q$INSERT INTO public.organization_vehicles (id, organization_id, vehicle_id, relationship_type, status) VALUES (gen_random_uuid(), '$ORG', '22222222-2222-4222-8222-222222222222', 'storage', 'active') ON CONFLICT (organization_id, vehicle_id, relationship_type) DO UPDATE SET status = EXCLUDED.status RETURNING 1$q$)
  ) s(k, q);
CREATE TEMP TABLE observed (phase text, actor text, shape text, result text);
CREATE FUNCTION pg_temp.observe(p_phase text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO observed SELECT p_phase, a.k, 'read', pg_temp.reads(a.uid) FROM actors a;
  INSERT INTO observed SELECT p_phase, a.k, 'photo of P', pg_temp.cnt(a.uid,
    $q$SELECT 1 FROM public.vehicle_images WHERE vehicle_id = '22222222-2222-4222-8222-222222222222'$q$)::text FROM actors a WHERE a.uid <> '';
  INSERT INTO observed SELECT p_phase, a.k, s.k, pg_temp.try(a.uid, s.q) FROM actors a CROSS JOIN shapes s;
END $$;

-- 1. Before the backfill records done_at, nothing changes.
INSERT INTO public.platform_config (config_key, config_value) VALUES ('org_vehicles_readable_backfill_state', '{"runs": 1}');
\set ON_ERROR_STOP off
\ir ../migrations/20261230141000_organization_vehicles_read_split.sql
\set ON_ERROR_STOP on
DO $$ BEGIN
  ASSERT (SELECT h.policy_hash FROM public.private_row_policy_hash('organization_vehicles', 'true') h)
         = '15ba0e8233d520c38163ce4bd078555a', '1 refused before done_at'; -- gitleaks:allow (fingerprint, not a secret)
END $$;

-- 2. With done_at but a NULL left, the VALIDATE refuses and the policies stay live.
UPDATE public.platform_config SET config_value = config_value || '{"done_at": "2026-11-26T00:00:00Z"}'
 WHERE config_key = 'org_vehicles_readable_backfill_state';
\set ON_ERROR_STOP off
\ir ../migrations/20261230141000_organization_vehicles_read_split.sql
ROLLBACK;
\set ON_ERROR_STOP on
DO $$ BEGIN
  ASSERT (SELECT h.policy_hash FROM public.private_row_policy_hash('organization_vehicles', 'true') h)
         = '15ba0e8233d520c38163ce4bd078555a', '2 a NULL row refuses the policy change'; -- gitleaks:allow (fingerprint, not a secret)
  ASSERT NOT (SELECT attnotnull FROM pg_attribute WHERE attrelid = 'public.organization_vehicles'::regclass AND attname = 'vehicle_readable'),
    '2 still nullable';
END $$;

-- The backfill's write (20261126073000 sets the value through 20261126071500's trigger).
UPDATE public.organization_vehicles SET vehicle_readable = NULL;
DO $$ BEGIN
  ASSERT NOT EXISTS (SELECT 1 FROM public.organization_vehicles WHERE vehicle_readable IS NULL), 'backfill filled every row';
END $$;
-- 1b. With no NULL left but done_at not recorded, it still refuses (the backfill's own record decides, not a scan).
UPDATE public.platform_config SET config_value = config_value - 'done_at' WHERE config_key = 'org_vehicles_readable_backfill_state';
\set ON_ERROR_STOP off
\ir ../migrations/20261230141000_organization_vehicles_read_split.sql
ROLLBACK;
\set ON_ERROR_STOP on
DO $$ BEGIN
  ASSERT (SELECT h.policy_hash FROM public.private_row_policy_hash('organization_vehicles', 'true') h)
         = '15ba0e8233d520c38163ce4bd078555a', '1b refused without done_at'; -- gitleaks:allow (fingerprint, not a secret)
END $$;
UPDATE public.platform_config SET config_value = config_value || '{"done_at": "2026-11-26T00:00:00Z"}'
 WHERE config_key = 'org_vehicles_readable_backfill_state';
SELECT pg_temp.observe('before');
INSERT INTO photo_cost SELECT 'before', a.k, pg_temp.calls_q(a.uid,
  $q$SELECT 1 FROM public.vehicle_images WHERE vehicle_id = '22222222-2222-4222-8222-222222222222'$q$) FROM actors a WHERE a.uid <> '';

-- 3. A reader registered as a copy of these policies, or a changed policy, refuses.
INSERT INTO public.private_row_policy_copies (reader, relation, policy_filter, recorded_hash, owner_lane, note)
VALUES ('t_reader(uuid)', 'organization_vehicles', 'true', '15ba0e8233d520c38163ce4bd078555a', 't', 't'); -- gitleaks:allow (fingerprint, not a secret)
\set ON_ERROR_STOP off
\ir ../migrations/20261230141000_organization_vehicles_read_split.sql
ROLLBACK;
\set ON_ERROR_STOP on
DELETE FROM public.private_row_policy_copies WHERE reader = 't_reader(uuid)';
ALTER POLICY organization_vehicles_select ON public.organization_vehicles USING (status = 'active');
\set ON_ERROR_STOP off
\ir ../migrations/20261230141000_organization_vehicles_read_split.sql
ROLLBACK;
\set ON_ERROR_STOP on
DO $$ BEGIN
  ASSERT EXISTS (SELECT 1 FROM pg_policies WHERE tablename = 'organization_vehicles' AND policyname = 'Users/owners manage links'),
    '3 refused: the live policies stay';
END $$;
ALTER POLICY organization_vehicles_select ON public.organization_vehicles USING (true);

-- 4. Applies; a re-run is a no-op.
\ir ../migrations/20261230141000_organization_vehicles_read_split.sql
\ir ../migrations/20261230141000_organization_vehicles_read_split.sql
RESET statement_timeout;
RESET lock_timeout;
DO $$ BEGIN
  ASSERT (SELECT attnotnull FROM pg_attribute WHERE attrelid = 'public.organization_vehicles'::regclass AND attname = 'vehicle_readable'),
    '4 vehicle_readable NOT NULL';
  ASSERT NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'organization_vehicles_vehicle_readable_not_null'), '4 check dropped';
  RAISE NOTICE 'policy set md5 after: %', (SELECT h.policy_hash FROM public.private_row_policy_hash('organization_vehicles', 'true') h);
END $$;
SELECT pg_temp.observe('after');
INSERT INTO photo_cost SELECT 'after', a.k, pg_temp.calls_q(a.uid,
  $q$SELECT 1 FROM public.vehicle_images WHERE vehicle_id = '22222222-2222-4222-8222-222222222222'$q$) FROM actors a WHERE a.uid <> '';
DO $$ DECLARE r record; BEGIN
  FOR r IN SELECT b.actor, b.result rb, a.result ra FROM photo_cost b JOIN photo_cost a ON a.actor = b.actor AND a.phase = 'after'
            WHERE b.phase = 'before' ORDER BY 1 LOOP
    RAISE NOTICE 'photo cost % | before % | after %', r.actor, r.rb, r.ra;
  END LOOP;
  -- vehicle_images' organization-member policy reads organization_vehicles as the caller, so the new policy runs inside
  -- it. Its EXISTS runs as a semi-join, once per query: the calls follow the car's links (3 on P), not its photos (the
  -- same counts with 20 photos). A caller in no organization makes none.
  ASSERT (SELECT string_agg(actor || ': ' || result, '; ' ORDER BY actor) FROM photo_cost WHERE phase = 'after')
         = '09 mechanic: rows 0 has_access 0 link_grants 0; 0a linker: rows 0 has_access 1 link_grants 1; '
        || '0b stranger: rows 0 has_access 0 link_grants 0; 0c ungranted manager: rows 0 has_access 2 link_grants 1; '
        || '0d car owner: rows 0 has_access 0 link_grants 0; 0e technician: rows 5 has_access 2 link_grants 5; '
        || '0f granted manager: rows 5 has_access 2 link_grants 5',
    format('photo cost after: %s', (SELECT string_agg(actor || ': ' || result, '; ' ORDER BY actor) FROM photo_cost WHERE phase = 'after'));
END $$;

-- 5. Reads, before and after (link ids by their first two characters).
DO $$
DECLARE want jsonb := '{"anon": "03", "0b stranger": "03", "0a linker": "02,03", "0d car owner": "01,02,03,04",
  "0e technician": "01,03,04", "0f granted manager": "01,02,03,04", "0c ungranted manager": "03", "09 mechanic": "01,02,03,04"}';
  r record;
BEGIN
  FOR r IN SELECT actor, result FROM observed WHERE phase = 'before' AND shape = 'read' LOOP
    ASSERT r.result = '01,02,03,04', format('5 before, %s reads every link: %s', r.actor, r.result);
  END LOOP;
  FOR r IN SELECT actor, result FROM observed WHERE phase = 'after' AND shape = 'read' LOOP
    ASSERT r.result = want ->> r.actor, format('5 after, %s reads %s, want %s', r.actor, r.result, want ->> r.actor);
  END LOOP;
END $$;

-- 6. Writes: every cell of the matrix is unchanged except the ungranted manager's writes over L2 that read a column.
--    (The UPDATE and DELETE policies still decide which rows are written: 0e reads L1 and L4 and writes neither.)
DO $$
DECLARE changed text; want text := '0c ungranted manager|L2 delete: ok 1 -> ok 0; 0c ungranted manager|L2 delete returning: ok 1 -> ok 0; '
  || '0c ungranted manager|L2 update notes: ok 1 -> ok 0; 0c ungranted manager|L2 update status: ok 1 -> ok 0; '
  || '0c ungranted manager|L2 update status returning: ok 1 -> ok 0; 0c ungranted manager|L2 upsert over it: ok 1 -> err 42501; '
  || '0c ungranted manager|L2 upsert over it returning: ok 1 -> err 42501';
BEGIN
  SELECT string_agg(b.actor || '|' || b.shape || ': ' || b.result || ' -> ' || a.result, '; ' ORDER BY b.actor, b.shape) INTO changed
    FROM observed b JOIN observed a ON a.actor = b.actor AND a.shape = b.shape AND a.phase = 'after'
   WHERE b.phase = 'before' AND b.shape NOT IN ('read', 'photo of P') AND a.result IS DISTINCT FROM b.result;
  ASSERT changed = want, format('6 changed cells: %s', changed);
  ASSERT (SELECT result FROM observed WHERE phase = 'after' AND actor = '0e technician' AND shape = 'L1 update status') = 'ok 0',
    '6 a reader the UPDATE policy refuses writes nothing';
  ASSERT (SELECT count(*) FROM observed WHERE phase = 'after' AND shape LIKE '% insert new%' AND actor <> 'anon' AND result <> 'ok 1') = 0,
    '6 every signed-in actor still inserts a link in any shape';
END $$;

-- 7. The linker of a self-made link on a private car (0a, L2) gets no vehicle or photo row through any join.
DO $$
DECLARE u text := '0a000000-0000-4000-8000-00000000000a';
BEGIN
  ASSERT pg_temp.cnt(u, $q$SELECT 1 FROM public.organization_vehicles WHERE id = '02000000-0000-4000-8000-000000000002'$q$) = 1,
    '7 the linker reads its link';
  ASSERT pg_temp.cnt(u, $q$SELECT 1 FROM public.organization_vehicles ov JOIN public.vehicles v ON v.id = ov.vehicle_id
                            WHERE ov.id = '02000000-0000-4000-8000-000000000002'$q$) = 0, '7 no vehicle row by an inner join';
  ASSERT pg_temp.cnt(u, $q$SELECT 1 FROM public.organization_vehicles ov LEFT JOIN public.vehicles v ON v.id = ov.vehicle_id
                            WHERE ov.id = '02000000-0000-4000-8000-000000000002' AND v.id IS NOT NULL$q$) = 0, '7 none by a left join';
  ASSERT pg_temp.cnt(u, $q$SELECT 1 FROM public.organization_vehicles ov JOIN public.vehicle_images vi ON vi.vehicle_id = ov.vehicle_id
                            WHERE ov.id = '02000000-0000-4000-8000-000000000002'$q$) = 0, '7 no photo row by a join';
  ASSERT pg_temp.cnt(u, $q$SELECT 1 FROM public.vehicles WHERE id = '22222222-2222-4222-8222-222222222222'$q$) = 0, '7 no vehicle row';
END $$;

-- 8. Policies on other tables that read organization_vehicles as the caller: every actor sees the same photos of P
--    before and after (the technician through the tied links, the self-made organization's owner none).
DO $$
DECLARE changed text;
BEGIN
  SELECT string_agg(b.actor || ': ' || b.result || ' -> ' || a.result, '; ') INTO changed
    FROM observed b JOIN observed a ON a.actor = b.actor AND a.shape = b.shape AND a.phase = 'after'
   WHERE b.phase = 'before' AND b.shape = 'photo of P' AND a.result IS DISTINCT FROM b.result;
  ASSERT changed IS NULL, format('8 photo visibility changed: %s', changed);
  ASSERT (SELECT result FROM observed WHERE phase = 'after' AND shape = 'photo of P' AND actor = '0e technician') = '5',
    '8 the technician sees the photos';
  ASSERT (SELECT result FROM observed WHERE phase = 'after' AND shape = 'photo of P' AND actor = '0a linker') = '0',
    '8 the self-made organization''s owner does not';
END $$;

-- 9. Cost: calls of the two functions while each caller reads every link (4 links; L1, L2, L4 on the private car).
CREATE FUNCTION pg_temp.calls(p_uid text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE h0 bigint; l0 bigint; r text;
BEGIN
  h0 := coalesce(pg_stat_get_xact_function_calls('public.vehicle_user_has_access(uuid,uuid)'::regprocedure), 0);
  l0 := coalesce(pg_stat_get_xact_function_calls('public.organization_vehicle_link_grants(uuid,uuid)'::regprocedure), 0);
  r := pg_temp.reads(p_uid);
  RETURN format('has_access %s link_grants %s reads %s',
    coalesce(pg_stat_get_xact_function_calls('public.vehicle_user_has_access(uuid,uuid)'::regprocedure), 0) - h0,
    coalesce(pg_stat_get_xact_function_calls('public.organization_vehicle_link_grants(uuid,uuid)'::regprocedure), 0) - l0, r);
END $$;
BEGIN;
DO $$
DECLARE a text := pg_temp.calls(''); s text := pg_temp.calls('0b000000-0000-4000-8000-00000000000b');
        m text := pg_temp.calls('0e000000-0000-4000-8000-00000000000e');
BEGIN
  ASSERT a = 'has_access 0 link_grants 0 reads 03', format('9 anon: %s', a);
  -- a stranger in no organization: 0 link_grants; has_access once per unreadable link not linked by them (3).
  ASSERT s = 'has_access 3 link_grants 0 reads 03', format('9 stranger: %s', s);
  -- a member of aa: link_grants once per unreadable link of aa (L1, L4); has_access once at the top for L2 (not
  -- aa's) and once inside link_grants for L4, whose linker is tied through vehicle_user_has_access, not an owner
  -- column: organization_vehicles -> link_grants -> vehicle_user_has_access -> organization_vehicles (definer) returns.
  ASSERT m = 'has_access 2 link_grants 2 reads 01,03,04', format('9 member: %s', m);
END $$;
COMMIT;

-- 10. The stamp trigger: the granted manager 0f, not tied to P, sets L1's status. linked_by is re-stamped to 0f and the
--     update passes its new-row checks (the linker arm), as it does live; L1 then fails link_grants, so the technician
--     stops reading it, and 0f keeps it as its linker.
DO $$
DECLARE n bigint;
BEGIN
  PERFORM public.t_claims('0f000000-0000-4000-8000-00000000000f');
  SET LOCAL ROLE authenticated;
  UPDATE public.organization_vehicles SET status = 'past' WHERE id = '01000000-0000-4000-8000-000000000001';
  GET DIAGNOSTICS n = ROW_COUNT;
  RESET ROLE;
  PERFORM public.t_claims('none');
  ASSERT n = 1, '10 the granted manager updates the status';
  ASSERT (SELECT linked_by_user_id FROM public.organization_vehicles WHERE id = '01000000-0000-4000-8000-000000000001')
         = '0f000000-0000-4000-8000-00000000000f', '10 linked_by re-stamped';
  ASSERT pg_temp.reads('0e000000-0000-4000-8000-00000000000e') = '03,04', '10 the technician no longer reads L1';
  ASSERT pg_temp.reads('0f000000-0000-4000-8000-00000000000f') LIKE '01,%', '10 the manager reads it as its linker';
END $$;

SELECT 'PASS: organization_vehicles reads gate on vehicle_readable or a tie; writes unchanged but for untied private links' AS result;

-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_<name> -f supabase/sql/test_vehicle_images_wrapped_owner_policies.sql
-- Proves 20261223050000_vehicle_images_wrapped_owner_policies.sql: the copies follow a wrap-only change, the same rows
-- stay readable, a replay changes nothing, and any other policy change stops it. The hash and its guard are production's
-- bodies of 2026-12-22.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() !~ '^dm_(refinement|fold)_' THEN RAISE EXCEPTION 'disposable database only'; END IF;
END $$;
DO $$ BEGIN CREATE ROLE authenticated NOLOGIN; EXCEPTION WHEN duplicate_object THEN NULL; END $$;
CREATE SCHEMA IF NOT EXISTS auth;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('t.uid', true), '')::uuid $$;
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, user_id uuid, uploaded_by uuid, owner_id uuid);
CREATE TABLE public.vehicle_images (id int PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), user_id uuid, documented_by_user_id uuid);
ALTER TABLE public.vehicle_images ENABLE ROW LEVEL SECURITY;
CREATE POLICY "Users can view images for vehicles they own" ON public.vehicle_images FOR SELECT USING (
  EXISTS (SELECT 1 FROM public.vehicles WHERE vehicles.id = vehicle_images.vehicle_id
    AND (vehicles.user_id = auth.uid() OR vehicles.uploaded_by = auth.uid() OR vehicles.owner_id = auth.uid())));
CREATE POLICY users_can_view_own_unorganized_images ON public.vehicle_images FOR SELECT USING (
  vehicle_id IS NULL AND (user_id = auth.uid() OR documented_by_user_id = auth.uid()));
CREATE POLICY "Users can view their own images" ON public.vehicle_images FOR SELECT USING ((SELECT auth.uid()) = user_id);
INSERT INTO public.vehicles (id, owner_id) VALUES ('a0000000-0000-0000-0000-00000000000a', '10000000-0000-0000-0000-000000000001');
INSERT INTO public.vehicle_images VALUES
  (1, 'a0000000-0000-0000-0000-00000000000a', NULL, NULL),
  (2, NULL, NULL, '10000000-0000-0000-0000-000000000001'),
  (3, NULL, NULL, '20000000-0000-0000-0000-000000000002');
GRANT USAGE ON SCHEMA public, auth TO authenticated;
GRANT SELECT ON public.vehicles, public.vehicle_images TO authenticated;
CREATE TABLE public.private_row_policy_copies (reader text NOT NULL, relation text NOT NULL, policy_filter text NOT NULL,
  recorded_hash text NOT NULL, owner_lane text NOT NULL, note text NOT NULL, recorded_at timestamptz NOT NULL DEFAULT now(),
  active boolean NOT NULL DEFAULT true, first_recorded_at timestamptz NOT NULL DEFAULT now());

CREATE OR REPLACE FUNCTION public.private_row_policy_hash(p_relation text, p_policy_filter text)
 RETURNS TABLE(policy_hash text, policies integer) LANGUAGE plpgsql STABLE SET search_path TO 'pg_catalog', 'public'
AS $function$
BEGIN
  IF p_relation !~ '^[a-z_][a-z0-9_]*$' OR position(';' IN p_policy_filter) > 0 THEN
    RAISE EXCEPTION 'private_row_policy_hash: bad relation or filter';
  END IF;
  RETURN QUERY EXECUTE format(
    'SELECT md5(string_agg(p.policyname || '':'' || p.permissive || '':'' || p.cmd || '':'' || p.roles::text || '':'' || coalesce(p.qual, ''''),
                           ''|'' ORDER BY p.policyname)), count(*)::int
       FROM pg_catalog.pg_policies p WHERE p.schemaname = ''public'' AND p.tablename = %L AND (%s)', p_relation, p_policy_filter);
END $function$;

-- the guard's rule: an active copy may only record the live hash
CREATE FUNCTION public.private_row_policy_copy_hash_live() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE live text; BEGIN
  IF NOT NEW.active THEN RETURN NEW; END IF;
  SELECT h.policy_hash INTO live FROM public.private_row_policy_hash(NEW.relation, NEW.policy_filter) h;
  IF NEW.recorded_hash IS DISTINCT FROM live THEN
    RAISE EXCEPTION 'records %, but the live hash is %', NEW.recorded_hash, live USING ERRCODE = 'check_violation';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER private_row_policy_copy_hash_live BEFORE INSERT OR UPDATE ON public.private_row_policy_copies
  FOR EACH ROW EXECUTE FUNCTION public.private_row_policy_copy_hash_live();
INSERT INTO public.private_row_policy_copies (reader, relation, policy_filter, recorded_hash, owner_lane, note)
SELECT r, 'vehicle_images', f, (SELECT policy_hash FROM public.private_row_policy_hash('vehicle_images', f)), 'test', 'recorded'
  FROM unnest(ARRAY['reader_a', 'reader_b']) r, (VALUES ($f$p.cmd IN ('SELECT', 'ALL')$f$)) v(f);

CREATE FUNCTION public.t_assert(ok boolean, what text) RETURNS void LANGUAGE plpgsql AS $$
  BEGIN IF ok IS NOT TRUE THEN RAISE EXCEPTION 'FAIL: %', what; END IF; RAISE NOTICE 'PASS: %', what; END $$;
CREATE FUNCTION public.t_seen(who text) RETURNS text LANGUAGE plpgsql AS $$ DECLARE r text; BEGIN
  PERFORM set_config('t.uid', who, true); SET LOCAL ROLE authenticated;
  SELECT coalesce(string_agg(id::text, ',' ORDER BY id), '') INTO r FROM public.vehicle_images; RESET ROLE; RETURN r; END $$;
CREATE FUNCTION public.t_drift() RETURNS bigint LANGUAGE sql AS $$ SELECT count(*) FROM public.private_row_policy_copies c
  WHERE c.recorded_hash <> (SELECT policy_hash FROM public.private_row_policy_hash(c.relation, c.policy_filter)) $$;

SELECT t_assert(t_drift() = 0 AND t_seen('10000000-0000-0000-0000-000000000001') = '1,2' AND t_seen('') = '',
  'before: the owner reads two photos, a visitor none');

\ir ../migrations/20261223050000_vehicle_images_wrapped_owner_policies.sql
SELECT t_assert(NOT EXISTS (SELECT 1 FROM pg_policies WHERE tablename = 'vehicle_images'
  AND strpos(replace(qual, '( SELECT auth.uid() AS uid)', ''), 'auth.uid()') > 0), 'both owner policies are wrapped');
SELECT t_assert(t_drift() = 0, 'the copies record the live hash');
SELECT t_assert((SELECT bool_and(note LIKE 'recorded | 20261223050000%') FROM public.private_row_policy_copies), 'the note says why');
SELECT t_assert(t_seen('10000000-0000-0000-0000-000000000001') = '1,2' AND t_seen('20000000-0000-0000-0000-000000000002') = '3'
  AND t_seen('') = '', 'the same people read the same photos');

CREATE TABLE public.t_before AS SELECT * FROM public.private_row_policy_copies;
\ir ../migrations/20261223050000_vehicle_images_wrapped_owner_policies.sql
SELECT t_assert(NOT EXISTS (SELECT * FROM public.private_row_policy_copies EXCEPT SELECT * FROM public.t_before), 'a replay changes nothing');

-- a real widening is not a wrapping
CREATE POLICY t_open ON public.vehicle_images FOR SELECT USING (true);
\set ON_ERROR_STOP off
\ir ../migrations/20261223050000_vehicle_images_wrapped_owner_policies.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT t_assert(t_drift() = 2 AND NOT EXISTS (SELECT * FROM public.private_row_policy_copies EXCEPT SELECT * FROM public.t_before),
  'a policy change beyond the wrapping is refused and stays reported');

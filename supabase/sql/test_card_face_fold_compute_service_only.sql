-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_fold_service_only -f this-file.sql
-- Contract for 20261225054500 (vehicle_card_face_fold_compute is service-only). Both functions are stubs with the live
-- signatures, SECURITY DEFINER and open grants; the run stub calls the fold as the live one does. No real rows.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Needs an empty contract database';
  END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role; END IF;
END $$;
SET statement_timeout = '60s';
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF; RAISE NOTICE 'PASS %', label;
END $$;
-- 'ran', or the SQLSTATE a statement stops with, as the given role.
CREATE FUNCTION pg_temp.as_role(p_role text, p_sql text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE v text := 'ran'; BEGIN
  EXECUTE format('SET LOCAL ROLE %I', p_role);
  BEGIN EXECUTE p_sql; EXCEPTION WHEN OTHERS THEN v := SQLSTATE; END;
  RESET ROLE;
  RETURN v;
END $$;
CREATE FUNCTION pg_temp.refusal(p_file text) RETURNS text LANGUAGE plpgsql AS $$ BEGIN
  EXECUTE regexp_replace(p_file, '^(BEGIN|COMMIT);$', '', 'gn');
  RETURN 'ran';
EXCEPTION WHEN raise_exception THEN RETURN SQLERRM;
END $$;
CREATE FUNCTION pg_temp.acl() RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(proname || ' ' || prosecdef || ' ' || md5(prosrc) || ' ' || coalesce((SELECT string_agg(a::text, ',' ORDER BY a::text)
    FROM unnest(proacl) a), ''), E'\n' ORDER BY proname) FROM pg_proc WHERE pronamespace = 'public'::regnamespace $$;
\set step `cat supabase/migrations/20261225054500_card_face_fold_compute_service_only.sql`
\set fold '\'SELECT count(*) FROM public.vehicle_card_face_fold_compute(ARRAY[gen_random_uuid()])\''
\set run '\'SELECT public.card_face_fold_run(1000, 300)\''

\ir ../migrations/20261225054500_card_face_fold_compute_service_only.sql
SELECT pg_temp.ok('without the function the step does nothing', pg_temp.acl() IS NULL);

CREATE TABLE public.folded (vehicle_id uuid);
CREATE FUNCTION public.vehicle_card_face_fold_compute(p_ids uuid[]) RETURNS TABLE (vehicle_id uuid) LANGUAGE sql STABLE
  SECURITY DEFINER SET search_path = public AS $$ SELECT unnest(p_ids) $$;
CREATE FUNCTION public.card_face_fold_run(p_batch integer DEFAULT 1000, p_sweep integer DEFAULT 300, p_fill integer DEFAULT 0)
  RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE n integer; BEGIN
  INSERT INTO folded SELECT f.vehicle_id FROM vehicle_card_face_fold_compute(ARRAY[gen_random_uuid()]) f;
  GET DIAGNOSTICS n = ROW_COUNT; RETURN n;
END $$;
REVOKE ALL ON FUNCTION public.card_face_fold_run(integer, integer, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.card_face_fold_run(integer, integer, integer) TO service_role;
GRANT EXECUTE ON FUNCTION public.vehicle_card_face_fold_compute(uuid[]) TO anon, authenticated, service_role;
SELECT pg_temp.ok('before: open to ' || r, pg_temp.as_role(r, :fold) = 'ran') FROM unnest(ARRAY['anon', 'authenticated']) r;

-- A caller-run function open to visitors would break, so the step refuses and changes nothing.
CREATE FUNCTION public.reader_as_caller() RETURNS bigint LANGUAGE sql AS
  $$ SELECT count(*) FROM public.vehicle_card_face_fold_compute(ARRAY[gen_random_uuid()]) $$;
SELECT pg_temp.acl() AS before \gset
SELECT pg_temp.ok('refuses while a caller-run reader calls the fold',
  pg_temp.refusal(:'step') LIKE '%calls the fold: reader_as_caller()%' AND pg_temp.acl() = :'before');
DROP FUNCTION public.reader_as_caller();
ALTER FUNCTION public.card_face_fold_run(integer, integer, integer) OWNER TO service_role;
ALTER FUNCTION public.card_face_fold_run(integer, integer, integer) SECURITY INVOKER;
SELECT pg_temp.acl() AS before \gset
SELECT pg_temp.ok('refuses if the run would not call it as its owner',
  pg_temp.refusal(:'step') LIKE '%could no longer call the fold' AND pg_temp.acl() = :'before');
ALTER FUNCTION public.card_face_fold_run(integer, integer, integer) OWNER TO CURRENT_USER;
ALTER FUNCTION public.card_face_fold_run(integer, integer, integer) SECURITY DEFINER;
GRANT EXECUTE ON FUNCTION public.card_face_fold_run(integer, integer, integer) TO service_role;  -- the owner change moved it

SELECT pg_temp.acl() AS open \gset
\ir ../migrations/20261225054500_card_face_fold_compute_service_only.sql
SELECT pg_temp.ok(r || ' is refused', pg_temp.as_role(r, :fold) = '42501') FROM unnest(ARRAY['anon', 'authenticated']) r;
SELECT pg_temp.ok('the service role still calls the fold', pg_temp.as_role('service_role', :fold) = 'ran');
TRUNCATE public.folded;
SELECT pg_temp.ok('card_face_fold_run still works', pg_temp.as_role('service_role', :run) = 'ran');
SELECT pg_temp.ok('and folded its row', (SELECT count(*) FROM public.folded) = 1);
SELECT pg_temp.acl() AS closed \gset
\ir ../migrations/20261225054500_card_face_fold_compute_service_only.sql
SELECT pg_temp.ok('a second run changes nothing', pg_temp.acl() = :'closed');
\ir ../rollbacks/20261225054500_card_face_fold_compute_service_only_down.sql
SELECT pg_temp.ok('the undo opens it again', pg_temp.as_role('anon', :fold) = 'ran' AND pg_temp.acl() = :'open');

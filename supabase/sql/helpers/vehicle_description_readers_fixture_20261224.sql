-- Fixture for the contracts of the vehicle-description series (disposable PG17 only): 20261224030000 (readers take the text by id)
-- and the later withdrawal of vehicles.description. Include after vehicle_observations_rls_fixture.sql and
-- contact_redactor_live_20261223.sql. Run from the repository root.
-- The five functions and two views are stand-ins: production's names, argument types, volatility and rights, holding the lines the
-- patch replaces as the live bodies spell them (2026-12-23). Every name and number is invented (555-01xx).
-- Sets the psql variables migration_here and undo_here: the migration and its undo with the stand-ins' md5s in place of the live ones,
-- the pairs read from the migration's own lists, so the test applies the file's own replacements.
ALTER TABLE public.vehicles ADD COLUMN IF NOT EXISTS created_by_user_id uuid, ADD COLUMN description text, ADD COLUMN description_source text,
  ADD COLUMN description_generated_at timestamptz, ADD COLUMN bat_listing_title text;
\ir ../../migrations/20261223000500_vehicle_descriptions_read.sql
RESET statement_timeout; RESET lock_timeout;
-- As live: callers hold column grants on vehicles, not a table grant.
REVOKE ALL ON public.vehicles FROM PUBLIC, anon, authenticated;
GRANT SELECT (id, is_public, deleted_at, description, description_source, bat_listing_title) ON public.vehicles TO anon, authenticated;
GRANT ALL ON public.vehicles TO service_role;
-- From 20261224010000.
CREATE SCHEMA viewer_text;
REVOKE ALL ON SCHEMA viewer_text FROM PUBLIC;
GRANT USAGE ON SCHEMA viewer_text TO anon, authenticated, service_role;

INSERT INTO public.vehicles (id, is_public, deleted_at, owner_id, bat_listing_title, description, description_source)
  SELECT ('00000000-0000-0000-0000-0000000000' || k)::uuid, pub, del, '00000000-0000-0000-0000-0000000000f1', 'Coupe', txt, 'listing'
    FROM (VALUES ('a1', true, NULL::timestamptz, 'LS swap, 430 horsepower. Call (702) 555-0142 or a@b.invalid. Runs well.'),
                 ('a2', false, NULL, 'Private car, 300 horsepower. Call (702) 555-0143.'),
                 ('a3', true, now(), 'Deleted car. Call (702) 555-0144.'),
                 ('a4', true, NULL, NULL)) x(k, pub, del, txt);

CREATE FUNCTION public.card_listing_horsepower(t text) RETURNS integer LANGUAGE sql IMMUTABLE AS $$ SELECT substring(t FROM '(\d+) horsepower')::integer $$;
CREATE FUNCTION public.card_listing_specs(t text) RETURNS jsonb LANGUAGE sql IMMUTABLE AS $$ SELECT jsonb_build_object('swap', t ~* 'swap') $$;
CREATE FUNCTION public.nuke_build_class(p_vehicle_id uuid) RETURNS jsonb LANGUAGE plpgsql STABLE AS $function$
DECLARE v_text text;
BEGIN
  SELECT lower(concat_ws(' ', description, bat_listing_title)) INTO v_text FROM vehicles WHERE id = p_vehicle_id;
  RETURN jsonb_build_object('swap', v_text LIKE '%swap%', 'has_text', length(v_text) > 20);
END $function$;
CREATE FUNCTION public.get_class_stratified_price(p_vehicle_id uuid) RETURNS jsonb LANGUAGE plpgsql STABLE AS $function$
BEGIN
  RETURN (SELECT jsonb_build_object('n', count(*)) FROM (SELECT concat_ws(' ', v.description, v.bat_listing_title) AS t FROM vehicles v) x WHERE x.t ~* 'swap');
END $function$;
CREATE FUNCTION public.vehicle_card_face_live(p_ids uuid[]) RETURNS TABLE (vehicle_id uuid, horsepower integer, stats jsonb) LANGUAGE plpgsql STABLE AS $function$
BEGIN
  RETURN QUERY SELECT v.id, public.card_listing_horsepower(v.description),
      CASE WHEN v.description IS NULL THEN NULL ELSE public.card_listing_specs(v.description) END
    FROM vehicles v WHERE v.id = ANY (p_ids);
END $function$;
CREATE FUNCTION public.vehicle_card_face_fold_compute(p_ids uuid[]) RETURNS TABLE (vehicle_id uuid, horsepower integer) LANGUAGE plpgsql STABLE AS $function$
BEGIN
  RETURN QUERY SELECT v.id, public.card_listing_horsepower(CASE WHEN v.deleted_at IS NULL THEN v.description
      END) FROM vehicles v WHERE v.id = ANY (p_ids);
END $function$;
CREATE FUNCTION public.search_vehicles_in_band(numeric, numeric, text[], integer, integer, text, boolean, boolean, integer, integer, text, text, boolean,
    timestamptz, p_text boolean) RETURNS TABLE (vehicle_id uuid, runs boolean) LANGUAGE sql STABLE AS $function$
  SELECT x.id, (CASE WHEN p_text THEN x.description END) ~* 'runs well' FROM public.vehicles x $function$;
CREATE VIEW public.v_vehicle_canonical WITH (security_invoker = true) AS
  SELECT v.id, CASE WHEN v.description IS NOT NULL AND length(v.description) > 50 THEN 'A' ELSE 'F' END AS data_grade
    FROM public.vehicles v CROSS JOIN (SELECT 1 AS one) j;  -- a second relation, as live, so the stored text says v.description
CREATE VIEW public.v_daily_capture_scoreboard WITH (security_invoker = true) AS
  SELECT count(*) FILTER (WHERE length(COALESCE(v.description, '')) >= 40) AS with_description
    FROM public.vehicles v CROSS JOIN (SELECT 1 AS one) j WHERE v.deleted_at IS NULL;
GRANT SELECT ON public.v_vehicle_canonical, public.v_daily_capture_scoreboard TO anon, authenticated, service_role;

\set migration `cat supabase/migrations/20261224030000_vehicle_description_reads_by_id.sql`
\set undo `cat supabase/sql/revert_20261224030000_vehicle_description_reads_by_id.sql`
CREATE FUNCTION public.t_here(p_migration text, p text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE r record; body text; here text; i int; n int := 0; lists text[] := string_to_array(p_migration, 'FOR r IN SELECT * FROM (VALUES');
BEGIN
  FOR r IN EXECUTE 'SELECT * FROM (VALUES' || split_part(lists[2], 'LOOP', 1) LOOP
    SELECT prosrc INTO STRICT body FROM pg_proc WHERE oid = r.fn::regprocedure;
    here := md5(body);
    FOR i IN 1 .. array_length(r.old_text, 1) LOOP
      ASSERT position(r.old_text[i] IN body) > 0, r.fn || ': the fixture lacks replaced line ' || i;
      body := replace(body, r.old_text[i], r.new_text[i]);
    END LOOP;
    ASSERT position(r.was IN p) > 0 AND position(r.becomes IN p) > 0, r.fn || ': the file names both live md5s';
    p := replace(replace(p, r.was, here), r.becomes, md5(body));
    n := n + 1;
  END LOOP;
  FOR r IN EXECUTE 'SELECT * FROM (VALUES' || split_part(lists[3], 'LOOP', 1) LOOP
    ASSERT position(r.was IN p) > 0, r.view_name || ': the file names the live md5';
    p := replace(p, r.was, md5(pg_get_viewdef(format('public.%I', r.view_name)::regclass)));
    n := n + 1;
  END LOOP;
  ASSERT n = 7, 'five functions and two views';
  RETURN p;
END $$;
SELECT public.t_here(:'migration', :'migration') AS migration_here, public.t_here(:'migration', :'undo') AS undo_here \gset

CREATE FUNCTION public.t_as(p_persona text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE rol text := CASE p_persona WHEN 'anon' THEN 'anon' WHEN 'service' THEN 'service_role' ELSE 'authenticated' END;
BEGIN
  PERFORM set_config('request.jwt.claims', jsonb_strip_nulls(jsonb_build_object('role', rol, 'sub',
    CASE p_persona WHEN 'owner' THEN '00000000-0000-0000-0000-0000000000f1' WHEN 'stranger' THEN '00000000-0000-0000-0000-0000000000f2' END))::text, true);
  PERFORM set_config('role', rol, true);
END $$;
-- What the seven readers and the page reader answer one persona.
CREATE FUNCTION public.t_reads(p_persona text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE a jsonb; ids uuid[] := ARRAY(SELECT id FROM public.vehicles ORDER BY id);
BEGIN
  PERFORM public.t_as(p_persona);
  a := jsonb_build_object(
    'class', (SELECT jsonb_agg(public.nuke_build_class(i) ORDER BY i) FROM unnest(ids) i),
    'price', public.get_class_stratified_price(ids[1]),
    'face', (SELECT jsonb_agg(to_jsonb(f) ORDER BY f.vehicle_id) FROM public.vehicle_card_face_live(ids) f),
    'fold', (SELECT jsonb_agg(to_jsonb(f) ORDER BY f.vehicle_id) FROM public.vehicle_card_face_fold_compute(ids) f),
    'band', (SELECT jsonb_agg(to_jsonb(f) ORDER BY f.vehicle_id) FROM public.search_vehicles_in_band(NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, true) f),
    'canonical', (SELECT jsonb_agg(to_jsonb(c) ORDER BY c.id) FROM public.v_vehicle_canonical c),
    'scoreboard', (SELECT to_jsonb(s) FROM public.v_daily_capture_scoreboard s),
    'page', (SELECT jsonb_object_agg(right(d.vehicle_id::text, 2), d.description) FROM public.vehicle_descriptions_read(ids) d));
  PERFORM set_config('role', 'none', true);
  RETURN a;
END $$;
CREATE FUNCTION public.t_all() RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_object_agg(p, public.t_reads(p)) FROM unnest(ARRAY['anon', 'stranger', 'owner', 'service']) p $$;
-- Bodies, settings, rights and grants of the seven, and the stored rows.
CREATE FUNCTION public.t_state() RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_build_object(
    'functions', (SELECT jsonb_object_agg(p.oid::regprocedure, jsonb_build_array(md5(pg_get_functiondef(p.oid)), p.prosecdef, p.proacl::text)) FROM pg_proc p
       WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('nuke_build_class', 'get_class_stratified_price', 'vehicle_card_face_live',
         'vehicle_card_face_fold_compute', 'search_vehicles_in_band')),
    'views', (SELECT jsonb_object_agg(c.relname, jsonb_build_array(md5(pg_get_viewdef(c.oid)), c.reloptions, c.relacl::text)) FROM pg_class c
       WHERE c.oid IN ('public.v_vehicle_canonical'::regclass, 'public.v_daily_capture_scoreboard'::regclass)),
    'stored', (SELECT md5(jsonb_agg(to_jsonb(v) ORDER BY v.id)::text) FROM public.vehicles v)) $$;
CREATE FUNCTION public.t_refuses(p_like text, p_sql text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  BEGIN EXECUTE regexp_replace(p_sql, '^(BEGIN|COMMIT);$', '', 'gn');
  EXCEPTION WHEN raise_exception THEN
    ASSERT SQLERRM LIKE p_like, 'refused for another reason: ' || SQLERRM;
    RETURN;
  END;
  RAISE EXCEPTION USING ERRCODE = 'ZZ001', MESSAGE = 'not refused: ' || p_like;
END $$;
CREATE TABLE public.t_log (stage text PRIMARY KEY, reads jsonb, state jsonb);

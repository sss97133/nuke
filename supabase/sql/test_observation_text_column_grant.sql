-- PG17, empty disposable dm_refinement_* database only. Proves 20261224020000_observation_text_column_grant.sql: after it, anon
-- and a signed-in person (stranger, submitter or owner) cannot select content_text from the table under any name, while every
-- reader gives each of them, the service role and a scheduled job what it gave before; structured_data is still selected and
-- filtered as installed iOS builds do; the writes granted to them stay; it refuses to run before the readers have moved; a
-- replay changes nothing; the undo restores the grants exactly.
-- Fixture, stand-ins and personas: helpers/observation_text_readers_fixture_20261224.sql.
-- Run: createdb dm_refinement_obsgrant; psql -X -v ON_ERROR_STOP=1 -d dm_refinement_obsgrant -f <this file>
\set ON_ERROR_STOP on
\ir helpers/vehicle_observations_rls_fixture.sql
\ir ../migrations/20261014214500_view_write_guard.sql
\ir helpers/contact_redactor_live_20261223.sql
\ir helpers/observation_comment_views_live_20261223.sql
\ir helpers/observation_text_readers_fixture_20261224.sql
\ir helpers/observation_text_patch_md5_20261224.sql
RESET statement_timeout; RESET lock_timeout; RESET search_path;
\set grant_migration `cat supabase/migrations/20261224020000_observation_text_column_grant.sql`
GRANT INSERT, UPDATE ON public.vehicle_observations TO anon, authenticated;

CREATE FUNCTION public.t_grants() RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_build_object(
    'table', (SELECT jsonb_agg(a::text ORDER BY a::text) FROM pg_class c, unnest(c.relacl) a WHERE c.oid = 'public.vehicle_observations'::regclass),
    'columns', (SELECT jsonb_object_agg(attname, attacl::text) FROM pg_attribute WHERE attrelid = 'public.vehicle_observations'::regclass AND attacl IS NOT NULL),
    'stored', (SELECT md5(jsonb_agg(to_jsonb(o) ORDER BY o.id)::text) FROM public.vehicle_observations o)) $$;
CREATE TABLE public.t_grant (stage text, grants jsonb);
CREATE FUNCTION public.t_refuses(p_like text, p_sql text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  BEGIN EXECUTE regexp_replace(p_sql, '^(BEGIN|COMMIT);$', '', 'gn');
  EXCEPTION WHEN raise_exception THEN
    ASSERT SQLERRM LIKE p_like, 'refused for another reason: ' || SQLERRM;
    RETURN;
  END;
  RAISE EXCEPTION USING ERRCODE = 'ZZ001', MESSAGE = 'not refused: ' || p_like;
END $$;

-- Out of order: before the view, and with one reader back on the table.
SELECT public.t_refuses('vehicle_observations_read is missing%', :'grant_migration');
:migration_here
RESET statement_timeout; RESET lock_timeout; RESET search_path;
SELECT pg_get_functiondef('public.classified_low_ask_until(jsonb,uuid,uuid,uuid,integer,numeric,timestamptz)'::regprocedure) AS moved,
       replace(pg_get_functiondef('public.classified_low_ask_until(jsonb,uuid,uuid,uuid,integer,numeric,timestamptz)'::regprocedure),
               'viewer_text.observation_text(vo.id)', 'vo.content_text') AS unmoved \gset
:unmoved ;
SELECT public.t_refuses('still reads observation text from the table: classified_low_ask_until(%', :'grant_migration');
:moved ;

INSERT INTO public.t_grant SELECT 'before', public.t_grants();
SELECT public.t_record('before');
SELECT public.t_check('before');
\ir ../migrations/20261224020000_observation_text_column_grant.sql
RESET statement_timeout; RESET lock_timeout; RESET search_path;
INSERT INTO public.t_grant SELECT 'after', public.t_grants();
\ir ../migrations/20261224020000_observation_text_column_grant.sql
RESET statement_timeout; RESET lock_timeout; RESET search_path;
SELECT public.t_record('after');
SELECT public.t_check('after');

DO $$ DECLARE p record; q text; n int; b text := '00000000-0000-0000-0000-0000000000'; BEGIN
  ASSERT public.t_grants() = (SELECT grants FROM public.t_grant WHERE stage = 'after'), 'a replay changes nothing';
  ASSERT public.t_grants() -> 'stored' = (SELECT grants -> 'stored' FROM public.t_grant WHERE stage = 'before'), 'stored rows untouched';
  ASSERT NOT EXISTS (SELECT 1 FROM public.t_log x JOIN public.t_log y USING (persona) WHERE x.stage = 'before' AND y.stage = 'after' AND x.reads <> y.reads),
    'every reader answers every persona as before';
  FOR p IN SELECT * FROM (VALUES ('anon', 'anon', NULL), ('stranger', 'authenticated', 'f2'), ('submitter', 'authenticated', 'f3'),
      ('owner', 'authenticated', 'f1')) x(persona, rol, uid) LOOP
    PERFORM set_config('request.jwt.claims', jsonb_strip_nulls(jsonb_build_object('role', p.rol, 'sub', b || p.uid))::text, true);
    PERFORM set_config('role', p.rol, true);
    FOREACH q IN ARRAY ARRAY['SELECT content_text FROM public.vehicle_observations', 'SELECT * FROM public.vehicle_observations',
        'SELECT to_jsonb(o) FROM public.vehicle_observations o', 'SELECT public.text_for_viewer(o) FROM public.vehicle_observations o',
        'SELECT id FROM public.vehicle_observations WHERE content_text ~ ''702''', 'SELECT id FROM public.vehicle_observations ORDER BY content_text'] LOOP
      BEGIN EXECUTE q; RAISE EXCEPTION USING ERRCODE = 'ZZ001', MESSAGE = p.persona || ' could run: ' || q;
      EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    END LOOP;
    SELECT count(*) INTO n FROM public.vehicle_observations WHERE vehicle_id = (b || 'a1')::uuid AND structured_data ->> 'listed_price' = '9000' AND structured_data IS NOT NULL;
    ASSERT n = 1, p.persona || ': structured_data is still selected and filtered';
    -- A filter through the view matches the text the viewer may read, not the stored text.
    SELECT count(*) INTO n FROM public.vehicle_observations_read WHERE content_text ~ '702-555-0101';
    ASSERT n = (p.persona = 'owner')::int, p.persona || ': a filter on the view does not test the stored text';
    PERFORM set_config('role', 'none', true);
  END LOOP;
  PERFORM set_config('role', 'service_role', true);
  SELECT count(*) INTO n FROM (SELECT * FROM public.vehicle_observations WHERE content_text ~ '555-01') x;
  ASSERT n = 8, 'the service role reads the table whole';
  PERFORM set_config('role', 'none', true);
  ASSERT (SELECT bool_and(has_table_privilege(r, 'public.vehicle_observations', w)) FROM unnest(ARRAY['anon', 'authenticated']) r, unnest(ARRAY['INSERT', 'UPDATE']) w), 'write grants stay';
END $$;

\ir revert_20261224020000_observation_text_column_grant.sql
RESET statement_timeout; RESET lock_timeout; RESET search_path;
DO $$ BEGIN
  ASSERT public.t_grants() = (SELECT grants FROM public.t_grant WHERE stage = 'before'), 'the undo restores the grants exactly';
END $$;
SELECT public.t_record('undone');
SELECT public.t_check('undone');
\echo ok: observation text column grant

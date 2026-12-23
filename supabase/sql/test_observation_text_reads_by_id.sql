-- PG17, empty disposable dm_refinement_* database only. Proves 20261224010000_observation_text_reads_by_id.sql:
-- the ten functions and three views give a visitor, a stranger, a row's submitter, the owner, the service role and a job exactly
-- what they gave before; they still do once SELECT on content_text is withdrawn from callers, while a whole-row computed column
-- does not; vehicle_observations_read has the table's columns, the table's row policies and no write; a second run changes
-- nothing; an unknown body is refused; the undo restores every body and refuses to run under the withdrawal.
-- The migration compares live md5s; stand-ins get their own (helper file says which functions are stand-ins).
-- Run: createdb dm_refinement_obstext; psql -X -v ON_ERROR_STOP=1 -d dm_refinement_obstext -f <this file>
\set ON_ERROR_STOP on
\ir helpers/vehicle_observations_rls_fixture.sql
\ir ../migrations/20261014214500_view_write_guard.sql
\ir helpers/contact_redactor_live_20261223.sql
\ir helpers/observation_comment_views_live_20261223.sql
\ir helpers/observation_text_readers_fixture_20261224.sql
\ir helpers/observation_text_patch_md5_20261224.sql
RESET statement_timeout; RESET lock_timeout; RESET search_path;

CREATE FUNCTION public.t_bodies() RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_build_object(
    'functions', (SELECT jsonb_object_agg(p.oid::regprocedure::text, jsonb_build_array(md5(p.prosrc), p.prosecdef, p.provolatile, p.proowner, p.proacl::text,
                    p.proconfig, pg_get_function_result(p.oid))) FROM pg_proc p WHERE p.oid IN (SELECT fn::regprocedure FROM public.t_md5)),
    'views', (SELECT jsonb_object_agg(c.relname, jsonb_build_array(md5(pg_get_viewdef(c.oid)), c.relowner, c.reloptions, c.relacl::text)) FROM pg_class c
                WHERE c.relname IN ('vehicle_observations_decayed', 'vehicle_comments_unified', 'v_user_daily_activity')),
    'stored', (SELECT md5(jsonb_agg(to_jsonb(o) ORDER BY o.id)::text) FROM public.vehicle_observations o)) $$;
CREATE TABLE public.t_body (stage text, bodies jsonb);

INSERT INTO public.t_body SELECT 'before', public.t_bodies();
SELECT public.t_record('before');
SELECT public.t_check('before');

:migration_here
RESET statement_timeout; RESET lock_timeout; RESET search_path;
INSERT INTO public.t_body SELECT 'after', public.t_bodies();
:migration_here
RESET statement_timeout; RESET lock_timeout; RESET search_path;
SELECT public.t_record('after');
SELECT public.t_check('after');

DO $$ DECLARE b jsonb; a jsonb; BEGIN
  SELECT bodies INTO b FROM public.t_body WHERE stage = 'before';
  SELECT bodies INTO a FROM public.t_body WHERE stage = 'after';
  ASSERT public.t_bodies() = a, 'a second run changes nothing';
  ASSERT a -> 'stored' = b -> 'stored', 'stored rows untouched';
  ASSERT NOT EXISTS (SELECT 1 FROM jsonb_each(b -> 'functions') f WHERE (f.value - 0) <> (a -> 'functions' -> f.key) - 0), 'settings, owner and grants of functions stay';
  ASSERT NOT EXISTS (SELECT 1 FROM jsonb_each(b -> 'views') f WHERE (f.value - 0) <> (a -> 'views' -> f.key) - 0), 'options, owner and grants of views stay';
  ASSERT NOT EXISTS (SELECT 1 FROM public.t_log x JOIN public.t_log y USING (persona) WHERE x.stage = 'before' AND y.stage = 'after'
                       AND x.reads - 'view' <> y.reads - 'view'), 'every reader answers every persona as before';
  ASSERT (SELECT array_agg(attname ORDER BY attname) FROM pg_attribute WHERE attrelid = 'public.vehicle_observations_read'::regclass AND attnum > 0)
       = (SELECT array_agg(attname ORDER BY attname) FROM pg_attribute WHERE attrelid = 'public.vehicle_observations'::regclass AND attnum > 0 AND NOT attisdropped),
    'the view has every column of the table';
  ASSERT NOT EXISTS (SELECT 1 FROM unnest(ARRAY['anon', 'authenticated', 'service_role']) r, unnest(ARRAY['INSERT', 'UPDATE', 'DELETE']) w
                      WHERE has_table_privilege(r, 'public.vehicle_observations_read', w)), 'nobody writes through the view';
END $$;

-- The withdrawal that follows in its own migration: SELECT on every column but content_text.
DO $$ BEGIN
  REVOKE SELECT ON public.vehicle_observations FROM anon, authenticated;
  EXECUTE (SELECT format('GRANT SELECT (%s) ON public.vehicle_observations TO anon, authenticated', string_agg(quote_ident(attname), ', '))
             FROM pg_attribute WHERE attrelid = 'public.vehicle_observations'::regclass AND attnum > 0 AND NOT attisdropped AND attname <> 'content_text');
END $$;
SELECT public.t_record('withdrawn');
SELECT public.t_check('withdrawn');
DO $$ DECLARE r text; q text; BEGIN
  ASSERT NOT EXISTS (SELECT 1 FROM public.t_log x JOIN public.t_log y USING (persona) WHERE x.stage = 'after' AND y.stage = 'withdrawn' AND x.reads <> y.reads),
    'no reader changes under the withdrawal';
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated'] LOOP
    PERFORM set_config('role', r, true);
    FOREACH q IN ARRAY ARRAY['SELECT content_text FROM public.vehicle_observations', 'SELECT public.text_for_viewer(o) FROM public.vehicle_observations o'] LOOP
      BEGIN EXECUTE q; RAISE EXCEPTION USING ERRCODE = 'ZZ001', MESSAGE = r || ' could run: ' || q;
      EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    END LOOP;
    PERFORM set_config('role', 'none', true);
  END LOOP;
END $$;

-- The undo refuses to run now, and restores every body once the column is readable again.
CREATE FUNCTION public.t_refuses(p_sql text, p_like text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  BEGIN EXECUTE regexp_replace(p_sql, '^(BEGIN|COMMIT);$', '', 'gn');
  EXCEPTION WHEN raise_exception THEN
    ASSERT SQLERRM LIKE p_like, 'refused for another reason: ' || SQLERRM;
    RETURN;
  END;
  RAISE EXCEPTION USING ERRCODE = 'ZZ001', MESSAGE = 'not refused: ' || p_like;
END $$;
SELECT public.t_refuses(:'undo_here', 'undo the content_text revoke first');
GRANT SELECT ON public.vehicle_observations TO anon, authenticated;
:undo_here
RESET statement_timeout; RESET lock_timeout; RESET search_path;
DO $$ BEGIN
  ASSERT public.t_bodies() = (SELECT bodies FROM public.t_body WHERE stage = 'before'), 'the undo restores every body';
END $$;
SELECT public.t_record('undone');
SELECT public.t_check('undone');

-- A body it was not written from is refused.
CREATE OR REPLACE FUNCTION public.get_vehicle_observations(p_vehicle_id uuid, p_kinds observation_kind[] DEFAULT NULL::observation_kind[], p_min_confidence numeric DEFAULT 0)
 RETURNS TABLE(observation_id uuid, kind observation_kind, source_name text, observed_at timestamp with time zone, content_text text, structured_data jsonb, confidence_score numeric)
 LANGUAGE plpgsql STABLE AS $f$ BEGIN RETURN; END $f$;
SELECT public.t_refuses(:'migration_here', '%get_vehicle_observations% is not the body this was written from');
\echo ok: observation text reads by id

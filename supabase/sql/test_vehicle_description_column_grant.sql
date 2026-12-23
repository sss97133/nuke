-- PG17, empty disposable dm_refinement_* database only. Proves 20261224040000_vehicle_description_column_grant.sql: after it, anon and
-- a signed-in person (stranger or owner) cannot select, filter or order by vehicles.description, while the other columns stay readable
-- and every reader answers anon, a stranger, the owner and the service role as before; the page reader gives the owner and the service
-- role the text as captured and masks it for the others; it refuses to run before the readers have moved or while a wider grant is
-- left; a replay changes nothing; the undo restores the grants exactly.
-- Fixture, stand-ins and personas: helpers/vehicle_description_readers_fixture_20261224.sql.
-- Run: createdb dm_refinement_vehgrant; psql -X -v ON_ERROR_STOP=1 -d dm_refinement_vehgrant -f <this file>
\set ON_ERROR_STOP on
\ir helpers/vehicle_observations_rls_fixture.sql
\ir ../migrations/20261014214500_view_write_guard.sql
\ir helpers/contact_redactor_live_20261223.sql
\ir helpers/vehicle_description_readers_fixture_20261224.sql
RESET statement_timeout; RESET lock_timeout; RESET search_path;
\set grant_migration `cat supabase/migrations/20261224040000_vehicle_description_column_grant.sql`
CREATE FUNCTION public.t_grants() RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_build_object('table', (SELECT relacl::text FROM pg_class WHERE oid = 'public.vehicles'::regclass),
    'columns', (SELECT jsonb_object_agg(attname, attacl::text) FROM pg_attribute WHERE attrelid = 'public.vehicles'::regclass AND attacl IS NOT NULL)) $$;
CREATE TABLE public.t_grant (stage text, grants jsonb);

-- Out of order: before the readers moved, and with one of them back on the table.
SELECT public.t_refuses('the readers by id are missing%', :'grant_migration');
:migration_here
RESET statement_timeout; RESET lock_timeout; RESET search_path;
SELECT pg_get_functiondef('public.nuke_build_class(uuid)'::regprocedure) AS moved,
       replace(pg_get_functiondef('public.nuke_build_class(uuid)'::regprocedure), 'viewer_text.vehicle_description(p_vehicle_id)', 'description') AS unmoved \gset
:unmoved ;
SELECT public.t_refuses('still reads the description from the table: nuke_build_class(uuid)', :'grant_migration');
:moved ;
-- A wider grant would leave the column open.
BEGIN;
GRANT SELECT ON public.vehicles TO PUBLIC;
SELECT public.t_refuses('description is still selectable%', :'grant_migration');
ROLLBACK;

INSERT INTO public.t_grant SELECT 'before', public.t_grants();
INSERT INTO public.t_log SELECT 'before', public.t_all(), public.t_state();
\ir ../migrations/20261224040000_vehicle_description_column_grant.sql
RESET statement_timeout; RESET lock_timeout; RESET search_path;
INSERT INTO public.t_grant SELECT 'after', public.t_grants();
\ir ../migrations/20261224040000_vehicle_description_column_grant.sql
RESET statement_timeout; RESET lock_timeout; RESET search_path;

DO $$ DECLARE r jsonb := public.t_all(); p text; q text; n int; BEGIN
  ASSERT public.t_grants() = (SELECT grants FROM public.t_grant WHERE stage = 'after'), 'a replay changes nothing';
  ASSERT r = (SELECT reads FROM public.t_log WHERE stage = 'before') AND public.t_state() = (SELECT state FROM public.t_log WHERE stage = 'before'),
    'every reader answers every persona as before, stored rows untouched';
  FOREACH p IN ARRAY ARRAY['anon', 'stranger'] LOOP
    ASSERT r #>> ARRAY[p, 'page', 'a1'] LIKE 'LS swap%[contact through Nuke]%Runs well.' AND (r #> ARRAY[p, 'page'])::text !~ '555-01|a@b', p || ': the page reader masks contact details';
    ASSERT (r -> p)::text !~ '555-01|a@b', p || ': no reader returns a contact detail';
    ASSERT NOT (r #> ARRAY[p, 'page']) ? 'a2' AND NOT (r #> ARRAY[p, 'page']) ? 'a3', p || ': no private or deleted car';
  END LOOP;
  FOREACH p IN ARRAY ARRAY['owner', 'service'] LOOP
    ASSERT (r #> ARRAY[p, 'page']) = (SELECT jsonb_object_agg(right(id::text, 2), description) FROM public.vehicles), p || ': as captured';
  END LOOP;
  FOREACH p IN ARRAY ARRAY['anon', 'stranger', 'owner'] LOOP
    PERFORM public.t_as(p);
    FOREACH q IN ARRAY ARRAY['SELECT description FROM public.vehicles', 'SELECT * FROM public.vehicles', 'SELECT to_jsonb(v) FROM public.vehicles v',
        'SELECT id FROM public.vehicles WHERE description ~ ''702''', 'SELECT id FROM public.vehicles ORDER BY description'] LOOP
      BEGIN EXECUTE q; RAISE EXCEPTION USING ERRCODE = 'ZZ001', MESSAGE = p || ' could run: ' || q;
      EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    END LOOP;
    SELECT count(*) INTO n FROM (SELECT id, is_public, deleted_at, description_source, bat_listing_title FROM public.vehicles) x;
    ASSERT n = CASE p WHEN 'owner' THEN 4 ELSE 3 END, p || ': the other columns stay readable';
    PERFORM set_config('role', 'none', true);
  END LOOP;
  PERFORM public.t_as('service');
  SELECT count(*) INTO n FROM (SELECT * FROM public.vehicles ORDER BY description) x;
  ASSERT n = 4, 'the service role still reads the table whole';
  ASSERT (SELECT description FROM public.vehicles WHERE right(id::text, 2) = 'a1') ~ '555-01', 'service role: as captured';
  PERFORM set_config('role', 'none', true);
END $$;

\ir revert_20261224040000_vehicle_description_column_grant.sql
RESET statement_timeout; RESET lock_timeout; RESET search_path;
DO $$ BEGIN
  ASSERT public.t_grants() = (SELECT grants FROM public.t_grant WHERE stage = 'before'), 'the undo restores the grants exactly';
  ASSERT public.t_all() = (SELECT reads FROM public.t_log WHERE stage = 'before'), 'and the answers';
END $$;
\echo ok: vehicle description column grant

-- PG17, empty disposable dm_refinement_* database only. Proves 20261223020000_observation_text_for_viewer.sql: a
-- signed-out caller and a signed-in stranger read observation text with phone numbers and e-mail addresses masked,
-- through the computed column, both functions and the view; the owner, the service role and the row's own submitter read
-- it as captured; row policies, columns, options and grants are unchanged; a replay is accepted.
-- Every name and number below is invented (555-01xx, .invalid).
-- Run: createdb dm_refinement_obstext; psql -X -v ON_ERROR_STOP=1 -d dm_refinement_obstext -f <this file>
\set ON_ERROR_STOP on
\ir helpers/vehicle_observations_rls_fixture.sql
\ir helpers/observation_text_readers_live_20261222.sql

INSERT INTO public.vehicles (id, owner_id, is_public) VALUES
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000f1', true),
  ('00000000-0000-0000-0000-0000000000a2', '00000000-0000-0000-0000-0000000000f1', false);
INSERT INTO public.observation_sources (id, slug, display_name, category)
  VALUES ('00000000-0000-0000-0000-0000000000c1', 'fixture', 'Fixture', 'marketplace');
INSERT INTO public.vehicle_observations (id, vehicle_id, observed_at, source_id, kind, content_text, confidence_score, submitted_by_user_id) VALUES
  ('00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-0000000000a1', now(), '00000000-0000-0000-0000-0000000000c1',
   'listing', 'Call (702) 555-0142 or a@b.invalid. Runs well.', 0.9, NULL),
  ('00000000-0000-0000-0000-0000000000b2', '00000000-0000-0000-0000-0000000000a1', now(), '00000000-0000-0000-0000-0000000000c1',
   'listing', 'Text 702-555-0143. My own note.', 0.8, '00000000-0000-0000-0000-0000000000f3'),
  ('00000000-0000-0000-0000-0000000000b3', '00000000-0000-0000-0000-0000000000a1', now(), '00000000-0000-0000-0000-0000000000c1',
   'listing', NULL, 0.7, NULL),
  ('00000000-0000-0000-0000-0000000000b4', '00000000-0000-0000-0000-0000000000a2', now(), '00000000-0000-0000-0000-0000000000c1',
   'listing', 'Private 702-555-0144.', 0.9, NULL);

CREATE FUNCTION public.t_shape() RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_build_object(
    'columns', (SELECT jsonb_agg(jsonb_build_array(attname, format_type(atttypid, atttypmod)) ORDER BY attnum) FROM pg_attribute
                 WHERE attrelid = 'public.vehicle_observations_decayed'::regclass AND attnum > 0),
    'view', (SELECT jsonb_build_array(reloptions, relacl::text, relowner) FROM pg_class WHERE oid = 'public.vehicle_observations_decayed'::regclass),
    'functions', (SELECT jsonb_agg(jsonb_build_array(p.oid::regprocedure::text, pg_get_function_result(p.oid), prosecdef, proacl::text, provolatile) ORDER BY p.oid::regprocedure::text)
                    FROM pg_proc p WHERE proname IN ('get_effective_observations', 'get_vehicle_observations'))) $$;
CREATE TABLE public.t_before AS SELECT public.t_shape() AS shape;

-- Every reader's text for both cars, keyed reader/row, as the calling role sees it.
CREATE FUNCTION public.t_texts() RETURNS jsonb LANGUAGE sql STABLE AS $$
  SELECT jsonb_object_agg(k, t) FROM (
    SELECT 'view/' || right(id::text, 2) AS k, content_text AS t FROM public.vehicle_observations_decayed
    UNION ALL SELECT 'effective/' || right(observation_id::text, 2), content_text
      FROM unnest(ARRAY['00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000a2']::uuid[]) c, public.get_effective_observations(c)
    UNION ALL SELECT 'vehicle/' || right(observation_id::text, 2), content_text
      FROM unnest(ARRAY['00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000a2']::uuid[]) c, public.get_vehicle_observations(c)) x $$;
GRANT EXECUTE ON FUNCTION public.t_texts() TO anon, authenticated, service_role;

-- get_vehicle_observations inner-joins observation_sources, which anon cannot read, so a visitor gets no rows from it.
SET ROLE anon;
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM jsonb_each_text(public.t_texts()) WHERE value LIKE '%555%') = 4, 'before: the view and get_effective_observations give a visitor both numbers';
END $$;
RESET ROLE;

\ir ../migrations/20261223020000_observation_text_for_viewer.sql
\ir ../migrations/20261223020000_observation_text_for_viewer.sql
RESET statement_timeout; RESET lock_timeout; RESET search_path;

DO $$ BEGIN ASSERT public.t_shape() = (SELECT shape FROM public.t_before), 'columns, options, owner, grants, signatures unchanged'; END $$;

SET ROLE anon;
DO $$ DECLARE t jsonb := public.t_texts(); BEGIN
  ASSERT (SELECT count(*) FROM jsonb_object_keys(t)) = 6, 'a visitor sees the public car''s three rows in the view and get_effective_observations';
  ASSERT t::text !~ '555|a@b', 'no contact detail for a visitor';
  ASSERT t ->> 'view/b1' = 'Call [contact through Nuke] or [contact through Nuke]. Runs well.', 'the rest of the text is kept';
  ASSERT t -> 'view/b3' = 'null'::jsonb, 'no text stays no text';
  ASSERT (SELECT bool_and(o.text_for_viewer IS NOT DISTINCT FROM t ->> ('view/' || right(o.id::text, 2))) FROM public.vehicle_observations o), 'the computed column agrees';
END $$;
RESET ROLE;

SET request.jwt.claims = '{"sub": "00000000-0000-0000-0000-0000000000f2", "role": "authenticated"}';
SET ROLE authenticated;
DO $$ DECLARE t jsonb := public.t_texts(); BEGIN
  ASSERT (SELECT count(*) FROM jsonb_object_keys(t)) = 9 AND t::text !~ '555|a@b', 'a stranger reads all three readers, no contact detail';
END $$;
RESET ROLE;

SET request.jwt.claims = '{"sub": "00000000-0000-0000-0000-0000000000f3", "role": "authenticated"}';
SET ROLE authenticated;
DO $$ DECLARE t jsonb := public.t_texts(); BEGIN
  ASSERT t ->> 'view/b2' = 'Text 702-555-0143. My own note.' AND t ->> 'effective/b2' = t ->> 'view/b2', 'a submitter reads their own words';
  ASSERT t ->> 'view/b1' !~ '555', 'and not another row''s contact';
END $$;
RESET ROLE;

SET request.jwt.claims = '{"sub": "00000000-0000-0000-0000-0000000000f1", "role": "authenticated"}';
SET ROLE authenticated;
DO $$ DECLARE t jsonb := public.t_texts(); BEGIN
  ASSERT t ->> 'view/b1' LIKE 'Call (702) 555-0142 or a@b.invalid.%' AND t ->> 'vehicle/b4' = 'Private 702-555-0144.', 'the owner reads it as captured';
END $$;
RESET ROLE;

SET request.jwt.claims = '{"role": "service_role"}';
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM jsonb_each_text(public.t_texts()) WHERE value LIKE '%555%') = 9, 'the service role reads it as captured';
  ASSERT (SELECT count(*) FROM public.vehicle_observations WHERE content_text LIKE '%555%') = 3, 'stored text untouched';
  ASSERT NOT EXISTS (SELECT 1 FROM pg_proc p, aclexplode(p.proacl) x WHERE p.proname = 'text_for_viewer' AND x.grantee = 0), 'no grant to PUBLIC';
END $$;
SELECT 'PASS observation_text_for_viewer' AS result;

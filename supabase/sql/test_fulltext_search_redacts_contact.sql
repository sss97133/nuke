-- PG17, empty disposable dm_refinement_* database only. Proves 20261223003000_fulltext_search_redacts_contact.sql:
-- signed-out callers and strangers search without phone numbers or e-mail addresses in the text; the owner and the
-- service role read it as captured; private and deleted cars are never listed; order and limit hold; the two worker
-- functions run for the service role only.
-- Run: createdb dm_refinement_fulltext; psql -X -v ON_ERROR_STOP=1 -d dm_refinement_fulltext -f <this file>
\set ON_ERROR_STOP on
\ir test_projection_origin_metadata_leaves.sql

CREATE OR REPLACE FUNCTION public.vehicle_viewer_tied(p_vehicle_id uuid)
 RETURNS boolean LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public'
AS $function$
BEGIN
  RETURN (SELECT CASE WHEN (SELECT auth.role()) = 'service_role' THEN true
                      WHEN (SELECT auth.uid()) IS NULL THEN false
                      ELSE coalesce((SELECT (SELECT auth.uid()) IN (v.owner_id, v.user_id, v.created_by_user_id, v.uploaded_by)
                                       FROM public.vehicles v WHERE v.id = p_vehicle_id), false) END);
END
$function$;
CREATE OR REPLACE FUNCTION public.is_auto_vehicle(p_vehicle_type text, p_make text)
 RETURNS boolean LANGUAGE sql IMMUTABLE AS $$ SELECT p_make <> 'Ducati' $$;
ALTER TABLE public.vehicles ADD COLUMN IF NOT EXISTS year integer, ADD COLUMN IF NOT EXISTS make text,
  ADD COLUMN IF NOT EXISTS model text, ADD COLUMN IF NOT EXISTS color text, ADD COLUMN IF NOT EXISTS description text,
  ADD COLUMN IF NOT EXISTS created_at timestamptz DEFAULT now(), ADD COLUMN IF NOT EXISTS search_vector tsvector,
  ADD COLUMN IF NOT EXISTS canonical_vehicle_type text, ADD COLUMN IF NOT EXISTS deleted_at timestamptz;
-- Stand-ins for the two worker functions: the migration changes only who may run them.
CREATE FUNCTION public.vehicle_description_effective(p_vehicle_id uuid) RETURNS text LANGUAGE sql AS $$ SELECT 'x'::text $$;
CREATE FUNCTION public.get_enrichment_candidates(text, integer, integer, integer) RETURNS text LANGUAGE sql AS $$ SELECT 'x'::text $$;

\ir ../migrations/20261223003000_fulltext_search_redacts_contact.sql
\ir ../migrations/20261223003000_fulltext_search_redacts_contact.sql
RESET statement_timeout; RESET lock_timeout;

CREATE TEMP TABLE cars AS SELECT k, gen_random_uuid() id, (SELECT min(id::text)::uuid FROM public.profiles) owner_id
  FROM unnest(ARRAY['best', 'second', 'empty', 'private', 'deleted', 'bike']) k;
INSERT INTO public.vehicles (id, is_public, owner_id, deleted_at, year, make, model, description)
  SELECT id, k <> 'private', owner_id, CASE WHEN k = 'deleted' THEN now() END, 1970, CASE k WHEN 'bike' THEN 'Ducati' ELSE 'Zonda' END, 'Test',
         CASE k WHEN 'empty' THEN NULL ELSE 'Call (702) 555-0142 or a@b.invalid. Runs well.' END FROM cars;
-- Set afterwards, whatever a fixture trigger writes.
UPDATE public.vehicles v SET search_vector = to_tsvector('english', CASE c.k WHEN 'best' THEN 'zonda zonda zonda' ELSE 'zonda' END),
       created_at = now() - CASE c.k WHEN 'empty' THEN interval '2 days' ELSE interval '1 day' END
  FROM cars c WHERE c.id = v.id;

CREATE FUNCTION pg_temp.search(p_role text, p_uid text, p_limit int DEFAULT 20, p_auto boolean DEFAULT true)
 RETURNS TABLE (k text, description text) LANGUAGE plpgsql AS $$
BEGIN
  PERFORM set_config('test.auth_role', p_role, true), set_config('test.auth_uid', p_uid, true),
          set_config('request.jwt.claim.role', p_role, true), set_config('request.jwt.claim.sub', p_uid, true),
          set_config('request.jwt.claims', jsonb_build_object('role', p_role, 'sub', nullif(p_uid, ''))::text, true);
  ASSERT auth.role() = p_role AND auth.uid() IS NOT DISTINCT FROM nullif(p_uid, '')::uuid, 'the fixture sees the caller';
  RETURN QUERY SELECT c.k, s.description FROM public.search_vehicles_fulltext('zonda', p_limit, p_auto) WITH ORDINALITY
    AS s(id, year, make, model, color, description, created_at, relevance, n) JOIN cars c ON c.id = s.id ORDER BY s.n;
END $$;
DO $$ DECLARE who text[]; owner text := (SELECT min(owner_id::text) FROM cars); BEGIN
  FOREACH who SLICE 1 IN ARRAY ARRAY[['anon', ''], ['authenticated', gen_random_uuid()::text]] LOOP
    ASSERT (SELECT array_agg(k) = ARRAY['best', 'second', 'empty'] FROM pg_temp.search(who[1], who[2])), who[1] || ': public live cars, ranked';
    ASSERT (SELECT bool_and(description !~ '555|a@b' AND description LIKE 'Call [contact through Nuke]%Runs well.')
            FROM pg_temp.search(who[1], who[2]) WHERE k <> 'empty'), who[1] || ': contact replaced, text kept';
  END LOOP;
  ASSERT (SELECT bool_and(description LIKE 'Call (702) 555-0142 or a@b.invalid.%') AND count(*) = 2
          FROM pg_temp.search('authenticated', owner) WHERE k <> 'empty'), 'owner: as captured';
  ASSERT (SELECT bool_and(description LIKE '%555-0142%') FROM pg_temp.search('service_role', '') WHERE k <> 'empty'), 'service: as captured';
  ASSERT (SELECT array_agg(k) = ARRAY['best'] FROM pg_temp.search('anon', '', 1)), 'limit keeps the best hit';
  ASSERT (SELECT count(*) = 4 FROM pg_temp.search('anon', '', 20, false)), 'p_auto_only off still adds the motorcycle';
  ASSERT has_function_privilege('anon', 'public.search_vehicles_fulltext(text, integer, boolean)', 'EXECUTE'), 'search stays public';
  ASSERT (SELECT bool_and(has_function_privilege('service_role', f, 'EXECUTE') AND NOT has_function_privilege('anon', f, 'EXECUTE')
                          AND NOT has_function_privilege('authenticated', f, 'EXECUTE'))
          FROM unnest(ARRAY['public.vehicle_description_effective(uuid)', 'public.get_enrichment_candidates(text, integer, integer, integer)']) f),
         'worker functions: service role only';
END $$;
SELECT 'PASS fulltext search redacts contact' AS result;

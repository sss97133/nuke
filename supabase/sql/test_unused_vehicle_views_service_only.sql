-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_<name> -f supabase/sql/test_unused_vehicle_views_service_only.sql
-- Proves 20261223080000_unused_vehicle_views_service_only.sql: before it a visitor reads a private car through an
-- owner-run view and a matview; after it neither anon nor authenticated reads any of the thirteen, service_role reads
-- them whole, v_vehicle_canonical answers a visitor with exactly the cars vehicles does and takes no writes, and a replay is safe.
-- Fixture cars: A public, B private, C public but deleted. Synthetic rows only.
\ir fixtures/photo_reading_select_base.sql

CREATE FUNCTION public.t_refused(q text) RETURNS boolean LANGUAGE plpgsql AS $$
  BEGIN EXECUTE q; RETURN false; EXCEPTION WHEN insufficient_privilege THEN RETURN true; END $$;
GRANT EXECUTE ON FUNCTION public.t_refused(text) TO anon, authenticated, service_role;
CREATE TABLE public.t_names (n text);
INSERT INTO public.t_names VALUES ('clean_vehicle_prices'), ('mv_vehicle_county'), ('auction_pricing_dashboard'),
  ('shadow_sale_prices'), ('v_valuation_accuracy'), ('v_vehicle_intelligence_full'), ('vehicle_display_names'),
  ('vehicle_full_name'), ('vehicle_image_coverage'), ('vehicle_latest_event'), ('vehicle_nhtsa_comparison'),
  ('vehicle_search'), ('vehicle_evidence_decode_conflict');
GRANT SELECT ON public.t_names TO anon, authenticated, service_role;
DO $$
DECLARE r record;
BEGIN
  FOR r IN SELECT n FROM public.t_names UNION ALL SELECT 'v_vehicle_canonical' LOOP
    EXECUTE format('CREATE %s public.%I AS SELECT id, id AS vehicle_id FROM public.vehicles',
      CASE WHEN r.n IN ('clean_vehicle_prices', 'mv_vehicle_county') THEN 'MATERIALIZED VIEW' ELSE 'VIEW' END, r.n);
    EXECUTE format('GRANT ALL ON public.%I TO anon, authenticated, service_role', r.n);
  END LOOP;
END $$;
CREATE TABLE public.private_row_probes (relation text NOT NULL, subject_kind text NOT NULL, subject_column text NOT NULL,
  row_key text NOT NULL, rank smallint NOT NULL, owner_lane text NOT NULL, note text NOT NULL, reader text NOT NULL DEFAULT '',
  PRIMARY KEY (relation, subject_kind, subject_column, reader));
\set A '''a0000000-0000-0000-0000-00000000000a'''
\set B '''b0000000-0000-0000-0000-00000000000b'''

SET ROLE anon; SELECT t_claims('');
SELECT t_assert((SELECT count(*) FROM public.vehicle_search WHERE id = :B) = 1 AND (SELECT count(*) FROM public.clean_vehicle_prices WHERE id = :B) = 1
  AND (SELECT count(*) FROM public.v_vehicle_canonical WHERE id = :B) = 1, 'before: anon reads the private car (the defect)');
RESET ROLE;

\ir ../migrations/20261223080000_unused_vehicle_views_service_only.sql
\ir ../migrations/20261223080000_unused_vehicle_views_service_only.sql
SELECT t_assert((SELECT count(*) FROM private_row_probes) = 2, 'a replay registers each probe once');

SET ROLE anon; SELECT t_claims('');
SELECT t_assert(count(*) = 13 AND bool_and(t_refused(format('SELECT 1 FROM public.%I LIMIT 1', n))), 'anon is refused all thirteen') FROM t_names;
SELECT t_assert((SELECT array_agg(id ORDER BY id) FROM v_vehicle_canonical) = (SELECT array_agg(id ORDER BY id) FROM vehicles)
  AND EXISTS (SELECT 1 FROM v_vehicle_canonical WHERE id = :A) AND NOT EXISTS (SELECT 1 FROM v_vehicle_canonical WHERE id = :B),
  'v_vehicle_canonical gives anon exactly the cars vehicles gives: the public one, not the private one');
SELECT t_assert(t_refused('DELETE FROM public.v_vehicle_canonical'), 'v_vehicle_canonical takes no writes from anon');
RESET ROLE;
SET ROLE authenticated; SELECT t_claims('00000000-0000-0000-0000-000000000002');
SELECT t_assert(bool_and(t_refused(format('SELECT 1 FROM public.%I LIMIT 1', n))), 'a signed-in stranger is refused all thirteen') FROM t_names;
SELECT t_assert((SELECT count(*) FROM v_vehicle_canonical WHERE id = :B) = 0, 'a stranger does not see the private car');
RESET ROLE;
SET ROLE service_role; SELECT t_claims('service');
SELECT t_assert(NOT bool_or(t_refused(format('SELECT 1 FROM public.%I LIMIT 1', n))), 'service_role reads all thirteen') FROM t_names;
RESET ROLE;

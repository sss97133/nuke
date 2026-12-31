-- Empty disposable PG17 only, as a superuser, from the repo root:
--   psql -X -v ON_ERROR_STOP=1 -d dm_refinement_canonical_visibility -f this-file.sql
-- Proves 20261223010000_vehicle_canonical_row_visibility.sql. Every id below is invented.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicle_observations') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement_* database'; END IF; END $$;
\ir helpers/vehicle_observations_rls_fixture.sql
\ir helpers/vehicle_canonical_live_20261121.sql
\ir helpers/vehicle_canonical_live_20261222.sql
\ir ../migrations/20261014214500_view_write_guard.sql
ALTER ROLE service_role BYPASSRLS;
GRANT SELECT ON public.observation_properties TO anon, authenticated, service_role;
CREATE VIEW public.t_dependent AS SELECT vehicle_id, observation_id FROM public.vehicle_canonical;
CREATE FUNCTION public.t_definer(p uuid) RETURNS bigint LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS
  $$ SELECT count(*) FROM vehicle_canonical WHERE vehicle_id = p $$;
GRANT SELECT ON public.t_dependent TO anon, authenticated;

-- a public, b private (owner 0b), c public but deleted (owner 0b)
INSERT INTO vehicles (id, owner_id, is_public, deleted_at) VALUES
  ('10000000-0000-0000-0000-00000000000a', NULL, true, NULL),
  ('10000000-0000-0000-0000-00000000000b', '0b000000-0000-0000-0000-000000000000', false, NULL),
  ('10000000-0000-0000-0000-00000000000c', '0b000000-0000-0000-0000-000000000000', true, now());
INSERT INTO observation_properties (id, property_key, data_type) VALUES
  ('40000000-0000-0000-0000-000000000001', 't_one', 'string'), ('40000000-0000-0000-0000-000000000002', 't_two', 'string');
INSERT INTO vehicle_observations (id, vehicle_id, property_id, observed_at, kind, structured_data, confidence_score) VALUES
  ('20000000-0000-0000-0000-0000000000a1', '10000000-0000-0000-0000-00000000000a', '40000000-0000-0000-0000-000000000001', '2026-11-01', 'condition', '{"value":"fair"}', 0.5),
  -- outranks a1, but a stranger may not read it: observation_is_public refuses the key "email"
  ('20000000-0000-0000-0000-0000000000a2', '10000000-0000-0000-0000-00000000000a', '40000000-0000-0000-0000-000000000001', '2026-11-02', 'condition', '{"value":"good","email":"x"}', 0.9),
  ('20000000-0000-0000-0000-0000000000a3', '10000000-0000-0000-0000-00000000000a', '40000000-0000-0000-0000-000000000002', '2026-11-02', 'ownership', '{"value":"k"}', 0.9),
  ('20000000-0000-0000-0000-0000000000b1', '10000000-0000-0000-0000-00000000000b', '40000000-0000-0000-0000-000000000001', '2026-11-01', 'condition', '{"value":"fair"}', 0.5),
  ('20000000-0000-0000-0000-0000000000c1', '10000000-0000-0000-0000-00000000000c', '40000000-0000-0000-0000-000000000001', '2026-11-01', 'condition', '{"value":"fair"}', 0.5);

CREATE FUNCTION public.t_seen() RETURNS text LANGUAGE sql STABLE AS $$
  SELECT coalesce(string_agg(right(observation_id::text, 2), ',' ORDER BY observation_id), '') FROM public.vehicle_canonical $$;
CREATE FUNCTION public.t_stray() RETURNS bigint LANGUAGE sql STABLE AS $$
  SELECT count(*) FROM public.vehicle_canonical c WHERE NOT EXISTS (SELECT 1 FROM public.vehicle_observations o WHERE o.id = c.observation_id) $$;
CREATE FUNCTION public.t_ok(label text, got text, want text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF got IS DISTINCT FROM want THEN RAISE EXCEPTION 'Contract failed: % (got %, want %)', label, got, want; END IF;
  RAISE NOTICE 'PASS %', label; END $$;
CREATE FUNCTION public.t_shape() RETURNS text LANGUAGE sql STABLE AS $$
  SELECT concat_ws('|', pg_get_userbyid(c.relowner), coalesce(c.reloptions::text, '-'), coalesce(obj_description(c.oid), '-'),
    (SELECT string_agg(attname || ' ' || format_type(atttypid, atttypmod), ',' ORDER BY attnum) FROM pg_attribute WHERE attrelid = c.oid AND attnum > 0))
  FROM pg_class c WHERE c.oid = 'public.vehicle_canonical'::regclass $$;

SELECT t_ok('fixture prints as production', md5(pg_get_viewdef('public.vehicle_canonical'::regclass)), '9c03d1352e59bb231f334194adf0cdb6');
SELECT t_seen() AS owner_before, t_shape() AS shape_before \gset
SET ROLE anon;
SELECT t_ok('before: a signed-out visitor sees the private and the deleted car', t_seen(), 'a2,a3,b1,c1');
RESET ROLE;

\ir ../migrations/20261223010000_vehicle_canonical_row_visibility.sql
\ir ../migrations/20261223010000_vehicle_canonical_row_visibility.sql

SELECT t_ok('columns, owner, options and comment unchanged', t_shape(), :'shape_before');
SELECT t_ok('owner role (definer readers) unchanged', t_seen(), :'owner_before');
SELECT t_ok('no browser role can write through the view',
  (has_table_privilege('anon', 'vehicle_canonical', 'INSERT, UPDATE, DELETE') OR has_table_privilege('authenticated', 'vehicle_canonical', 'INSERT, UPDATE, DELETE'))::text, 'false');

SET ROLE service_role;
SELECT t_ok('service unchanged', t_seen(), :'owner_before');
RESET ROLE;

SET ROLE anon;
SELECT t_ok('anon: only the public car, and the best row it may read', t_seen(), 'a1');
SELECT t_ok('anon: every id is one the table shows', t_stray()::text, '0');
SELECT t_ok('anon: a view built on it is covered', (SELECT count(*) FROM t_dependent)::text, '1');
SELECT t_ok('anon: a definer reader still reads as its owner', t_definer('10000000-0000-0000-0000-00000000000b')::text, '1');
RESET ROLE;

SET ROLE authenticated;
SET request.jwt.claims = '{"sub":"0c000000-0000-0000-0000-000000000000","role":"authenticated"}';
SELECT t_ok('stranger: as anon', t_seen(), 'a1');
SELECT t_ok('stranger: every id is one the table shows', t_stray()::text, '0');
-- The owner's rows on the public car stay under the same rule as anyone's; their own private car opens, the deleted one does not.
SET request.jwt.claims = '{"sub":"0b000000-0000-0000-0000-000000000000","role":"authenticated"}';
SELECT t_ok('owner: own private car, not the deleted one', t_seen(), 'a1,b1');
SELECT t_ok('owner: every id is one the table shows', t_stray()::text, '0');
RESET ROLE;

\ir revert_20261223010000_vehicle_canonical_row_visibility.sql
SELECT t_ok('revert restores the earlier view', md5(pg_get_viewdef('public.vehicle_canonical'::regclass)), '9c03d1352e59bb231f334194adf0cdb6');
SELECT t_ok('revert keeps columns, owner, options and comment', t_shape(), :'shape_before');
\ir ../migrations/20261223010000_vehicle_canonical_row_visibility.sql
SELECT 'vehicle_canonical row visibility: all passed' AS result;

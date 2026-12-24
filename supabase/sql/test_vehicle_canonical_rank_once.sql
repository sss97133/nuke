-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only, never production.
-- Empty disposable PG17 only, as a superuser, from the repo root:
--   psql -X -v ON_ERROR_STOP=1 -d dm_refinement_canonical_rank_once -f this-file.sql
-- Proves 20261225003000_vehicle_canonical_rank_once.sql: same rows to every caller, work per reading not per pair.
-- Every id below is invented.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicle_observations') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement_* database'; END IF; END $$;
\ir helpers/vehicle_observations_rls_fixture.sql
\ir helpers/vehicle_canonical_live_20261121.sql
\ir helpers/vehicle_canonical_live_20261222.sql
\ir ../migrations/20261014214500_view_write_guard.sql
\ir ../migrations/20261223010000_vehicle_canonical_row_visibility.sql
\ir helpers/vehicle_canonical_live_20261223.sql
\ir helpers/vehicle_canonical_live_20261224.sql
ALTER ROLE service_role BYPASSRLS;
GRANT SELECT ON public.observation_properties TO anon, authenticated, service_role;
COMMENT ON VIEW public.vehicle_canonical IS 'kept';

CREATE FUNCTION public.t_ok(label text, got text, want text) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF got IS DISTINCT FROM want THEN RAISE EXCEPTION 'Contract failed: % (got %, want %)', label, got, want; END IF;
  RAISE NOTICE 'PASS %', label; END $$;
CREATE FUNCTION public.t_shape() RETURNS text LANGUAGE sql STABLE AS $$
  SELECT concat_ws('|', pg_get_userbyid(c.relowner), coalesce(c.reloptions::text, '-'), coalesce(obj_description(c.oid), '-'), c.relacl::text,
    (SELECT string_agg(attname || ' ' || format_type(atttypid, atttypmod), ',' ORDER BY attnum) FROM pg_attribute WHERE attrelid = c.oid AND attnum > 0))
  FROM pg_class c WHERE c.oid = 'public.vehicle_canonical'::regclass $$;

-- a public, b private (owner 0b), c the many-photo car (public)
INSERT INTO vehicles (id, owner_id, is_public) VALUES
  ('10000000-0000-0000-0000-00000000000a', NULL, true),
  ('10000000-0000-0000-0000-00000000000b', '0b000000-0000-0000-0000-000000000000', false),
  ('10000000-0000-0000-0000-00000000000c', NULL, true);
INSERT INTO observation_properties (id, property_key, data_type, discriminator_key) VALUES
  ('40000000-0000-0000-0000-000000000001', 't_single', 'string', NULL),
  ('40000000-0000-0000-0000-000000000002', 't_per_image', 'string', 'image_id');

INSERT INTO vehicle_observations (id, vehicle_id, property_id, observed_at, kind, structured_data, confidence_score, rank, is_superseded,
                                  extraction_method, agent_tier, source_observation_id)
SELECT ('20000000-0000-0000-0000-0000000000' || x.n)::uuid, ('10000000-0000-0000-0000-00000000000' || x.car)::uuid,
       ('40000000-0000-0000-0000-00000000000' || x.p)::uuid, x.at::timestamptz, 'condition', x.d::jsonb, x.conf, x.rank::vfc_rank, x.sup, x.method, x.tier, x.src::uuid
FROM (VALUES
  -- one group: preferred beats confidence; deprecated and superseded never win
  ('01', 'a', 1, '2026-11-01', '{"value":"v1"}', 0.99, 'normal',     false, NULL, NULL, NULL),
  ('02', 'a', 1, '2026-11-01', '{"value":"v2"}', 0.10, 'preferred',  false, NULL, NULL, NULL),
  ('03', 'a', 1, '2026-11-09', '{"value":"v3"}', 0.99, 'deprecated', false, NULL, NULL, NULL),
  ('04', 'a', 1, '2026-11-09', '{"value":"v4"}', 0.99, 'preferred',  true,  NULL, NULL, NULL),
  -- image i1: confidence, then newest; no confidence counts as 0
  ('11', 'a', 2, '2026-11-01', '{"image_id":"i1","value":"p"}', 0.80, 'normal', false, NULL, NULL, NULL),
  ('12', 'a', 2, '2026-11-02', '{"image_id":"i1","value":"q"}', 0.80, 'normal', false, NULL, NULL, NULL),
  ('13', 'a', 2, '2026-11-09', '{"image_id":"i1","value":"r"}', NULL, 'normal', false, NULL, NULL, NULL),
  -- image i2: the best row is refused by the source tests (its source is not there), so the next one is returned
  ('21', 'a', 2, '2026-11-01', '{"image_id":"i2","value":"p"}', 0.50, 'normal', false, NULL, NULL, NULL),
  ('22', 'a', 2, '2026-11-02', '{"image_id":"i2","value":"q"}', 0.90, 'normal', false, NULL, NULL, '20000000-0000-0000-0000-0000000000ff'),
  -- image i3: only a refused row, so no answer
  ('31', 'a', 2, '2026-11-02', '{"image_id":"i3","value":"q"}', 0.90, 'normal', false, NULL, NULL, '20000000-0000-0000-0000-0000000000ff'),
  -- image i4: the best row may not be read by a stranger (observation_is_public refuses the key "email")
  ('41', 'a', 2, '2026-11-01', '{"image_id":"i4","value":"p"}', 0.50, 'normal', false, NULL, NULL, NULL),
  ('42', 'a', 2, '2026-11-01', '{"image_id":"i4","value":"q","email":"x"}', 0.90, 'normal', false, NULL, NULL, NULL),
  -- image i5: owner corrections and subscription automatic readings are left out
  ('51', 'a', 2, '2026-11-01', '{"image_id":"i5","value":"p"}', 0.20, 'normal', false, NULL, NULL, NULL),
  ('52', 'a', 2, '2026-11-02', '{"image_id":"i5","value":"q"}', 0.90, 'normal', false, 'garage_owner_correction_v1', NULL, NULL),
  ('53', 'a', 2, '2026-11-02', '{"image_id":"i5","value":"r"}', 0.90, 'normal', false, NULL, 'subscription automatic', NULL),
  -- no image_id at all is a group of its own
  ('61', 'a', 2, '2026-11-02', '{"value":"none"}', 0.30, 'normal', false, NULL, NULL, NULL),
  ('62', 'a', 2, '2026-11-01', '{"value":"none"}', 0.60, 'normal', false, NULL, NULL, NULL),
  ('71', 'b', 1, '2026-11-01', '{"value":"private"}', 0.60, 'normal', false, NULL, NULL, NULL)
) x(n, car, p, at, d, conf, rank, sup, method, tier, src);

CREATE FUNCTION public.t_ids() RETURNS text LANGUAGE sql STABLE AS $$
  SELECT coalesce(string_agg(right(observation_id::text, 2), ',' ORDER BY observation_id), '') FROM public.vehicle_canonical $$;
-- Every column of every row, for equality.
CREATE FUNCTION public.t_rows() RETURNS text LANGUAGE sql STABLE AS $$
  SELECT md5(string_agg(t::text, E'\n' ORDER BY t::text)) || ' ' || count(*) FROM public.vehicle_canonical t $$;
-- Rows the executor handled for one read of the many-photo car: returned plus filtered out, times loops.
CREATE FUNCTION public.t_work() RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE j json; n numeric; BEGIN
  EXECUTE $q$ EXPLAIN (ANALYZE, TIMING OFF, FORMAT JSON) SELECT * FROM public.vehicle_canonical WHERE vehicle_id = '10000000-0000-0000-0000-00000000000c' $q$ INTO j;
  WITH RECURSIVE p(node) AS (SELECT j::jsonb->0->'Plan' UNION ALL SELECT c FROM p, jsonb_array_elements(p.node->'Plans') c)
  SELECT sum((coalesce((node->>'Actual Rows')::numeric, 0) + coalesce((node->>'Rows Removed by Filter')::numeric, 0)
              + coalesce((node->>'Rows Removed by Join Filter')::numeric, 0)) * (node->>'Actual Loops')::numeric) INTO n FROM p;
  RETURN n; END $$;

SELECT t_shape() AS shape_before, t_rows() AS owner_before \gset
SELECT t_ok('before: the ranked pick per group', t_ids(), '02,12,21,42,51,62,71');
SET ROLE anon;
SELECT t_rows() AS anon_before \gset
SELECT t_ok('before: anon', t_ids(), '02,12,21,41,51,62');
SET ROLE authenticated; SET request.jwt.claims = '{"sub":"0b000000-0000-0000-0000-000000000000","role":"authenticated"}';
SELECT t_rows() AS signed_before \gset
RESET ROLE; RESET request.jwt.claims;

\ir ../migrations/20261225003000_vehicle_canonical_rank_once.sql
\ir ../migrations/20261225003000_vehicle_canonical_rank_once.sql

SELECT t_ok('columns, owner, options, grants and comment unchanged', t_shape(), :'shape_before');
SELECT t_ok('owner role: same rows, every column', t_rows(), :'owner_before');
SELECT t_ok('owner role: the ranked pick per group', t_ids(), '02,12,21,42,51,62,71');
SET ROLE service_role;
SELECT t_ok('service role: same rows', t_rows(), :'owner_before');
SET ROLE anon;
SELECT t_ok('anon: same rows, every column', t_rows(), :'anon_before');
SELECT t_ok('anon: falls to the best reading it may see; no private car', t_ids(), '02,12,21,41,51,62');
SET ROLE authenticated; SET request.jwt.claims = '{"sub":"0b000000-0000-0000-0000-000000000000","role":"authenticated"}';
SELECT t_ok('signed-in owner: same rows', t_rows(), :'signed_before');
SELECT t_ok('signed-in owner: own private car opens', (t_ids() LIKE '%71%')::text, 'true');
RESET ROLE; RESET request.jwt.claims;

-- Equal on rank, confidence and time: the lowest id wins, whichever was stored first.
INSERT INTO vehicle_observations (id, vehicle_id, property_id, observed_at, kind, structured_data, confidence_score) VALUES
  ('20000000-0000-0000-0000-000000000082', '10000000-0000-0000-0000-00000000000b', '40000000-0000-0000-0000-000000000002', '2026-11-01', 'condition', '{"image_id":"t"}', 0.5),
  ('20000000-0000-0000-0000-000000000081', '10000000-0000-0000-0000-00000000000b', '40000000-0000-0000-0000-000000000002', '2026-11-01', 'condition', '{"image_id":"t"}', 0.5);
SELECT t_ok('a full tie has a fixed winner', (SELECT right(observation_id::text, 2) FROM vehicle_canonical WHERE discriminator_value = 't'), '81');
DELETE FROM vehicle_observations WHERE structured_data->>'image_id' = 't';

-- 400 photos, one reading each. Before: at least 400 x 400 rows. After: a small multiple of 400.
INSERT INTO vehicle_observations (vehicle_id, property_id, observed_at, kind, structured_data, confidence_score)
SELECT '10000000-0000-0000-0000-00000000000c', '40000000-0000-0000-0000-000000000002', '2026-11-01', 'condition', jsonb_build_object('image_id', 'c' || i), 0.5
FROM generate_series(1, 400) i;
-- On a table this small a full scan is cheapest; production reads by index, so the work is measured that way, before and after.
CREATE INDEX t_vehicle_property ON vehicle_observations (vehicle_id, property_id);
ANALYZE vehicle_observations;
SET enable_seqscan = off;
SELECT t_rows() AS many_after, t_work() AS work_after \gset
SELECT t_ok('400 photos: rows handled grow with the readings, not their square', (:work_after < 400 * 100)::text, 'true');

\ir ../rollbacks/20261225003000_vehicle_canonical_rank_once_down.sql
\ir ../rollbacks/20261225003000_vehicle_canonical_rank_once_down.sql
SELECT t_ok('undo restores the production definition', md5(pg_get_viewdef('public.vehicle_canonical'::regclass)), '67717086c75029049ffd87680d0b9fdc');
SELECT t_ok('undo keeps columns, owner, options, grants and comment', t_shape(), :'shape_before');
SELECT t_ok('400 photos: the earlier view returns the same rows', t_rows(), :'many_after');
SELECT t_work() AS work_before \gset
SELECT t_ok('400 photos: the earlier view did the square', (:work_before > 400 * 400)::text, 'true');
\echo rows handled for 400 photos: before :work_before after :work_after

-- Any other definition is refused and left alone.
CREATE OR REPLACE VIEW public.vehicle_canonical AS SELECT vehicle_id, property_id, id AS observation_id, structured_data, content_text,
  confidence_score, observed_at, source_id, kind, rank, changeset_id, NULL::text AS discriminator_value FROM vehicle_observations OFFSET 0;
SELECT md5(pg_get_viewdef('public.vehicle_canonical'::regclass)) AS other \gset
\set ON_ERROR_STOP off
\ir ../migrations/20261225003000_vehicle_canonical_rank_once.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT t_ok('a definition it was not written from is left alone', md5(pg_get_viewdef('public.vehicle_canonical'::regclass)), :'other');
SELECT 'vehicle_canonical ranks once: all passed' AS result;

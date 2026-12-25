-- Empty disposable PG17 only (scripts/ci/run-db-contracts.sh test_vehicle_events_member_indexes.sql).
-- Proves the member page's two vehicle_events reads, in PostgREST's shape, use the partial indexes, join a vehicle only
-- for returned rows and answer the same rows as before; that IN and the members list's count use them too; that a
-- second run is a no-op and an INVALID index stops the migration; and that the undo removes both.
-- ALLOW_RAW_TESTIMONY_WRITE: a disposable test database; the stub tables carry production's names and none of its rows.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicle_events') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable database';
  END IF;
END $$;

CREATE TABLE public.vehicles (id int PRIMARY KEY, payload text);
CREATE TABLE public.vehicle_events (id int PRIMARY KEY, vehicle_id int REFERENCES public.vehicles (id), seller_external_identity_id uuid,
  buyer_external_identity_id uuid, source_platform text, event_status text, ended_at timestamptz);
CREATE INDEX idx_vehicle_events_platform_created ON public.vehicle_events (source_platform);
CREATE INDEX idx_vehicle_events_status ON public.vehicle_events (event_status);
CREATE INDEX idx_vehicle_events_ended ON public.vehicle_events (ended_at DESC NULLS LAST);
INSERT INTO public.vehicles SELECT g, repeat('x', 600) FROM generate_series(1, 20000) g;
-- 60,000 events; about 6% have a seller. Member 1 sells 400 and buys 2,000; one sale has no end time.
INSERT INTO public.vehicle_events
SELECT g, 1 + g % 20000,
  CASE WHEN g % 150 = 0 THEN 'a0000000-0000-0000-0000-000000000001'::uuid WHEN g % 18 = 0 THEN md5((g % 700)::text)::uuid END,
  CASE WHEN g % 30 = 1 THEN 'a0000000-0000-0000-0000-000000000001'::uuid WHEN g % 40 = 1 THEN md5((g % 900)::text)::uuid END,
  CASE WHEN g % 5 < 4 THEN 'bat' ELSE 'other_house' END, CASE WHEN g % 3 = 1 THEN 'sold' ELSE 'ended' END,
  CASE WHEN g <> 4500 THEN timestamptz '2026-01-01' - g * interval '1 minute' END
FROM generate_series(1, 60000) g;
ANALYZE public.vehicles; ANALYZE public.vehicle_events;

CREATE FUNCTION public.t_assert(p_ok boolean, p_what text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF NOT coalesce(p_ok, false) THEN RAISE EXCEPTION 'FAIL: %', p_what; END IF; END $$;
CREATE FUNCTION public.t_sql(p text) RETURNS text LANGUAGE sql AS $$
  SELECT format('SELECT ve.id, v1.v FROM public.vehicle_events ve LEFT JOIN LATERAL (SELECT row_to_json(v.*) v FROM public.vehicles v
    WHERE v.id = ve.vehicle_id LIMIT 1) v1 ON true WHERE ve.%s_external_identity_id = %L AND ve.source_platform = ''bat'' %s
    ORDER BY ve.ended_at DESC LIMIT %s', p, 'a0000000-0000-0000-0000-000000000001',
    CASE p WHEN 'buyer' THEN 'AND ve.event_status = ''sold''' ELSE '' END, CASE p WHEN 'buyer' THEN 50 ELSE 100 END) $$;
CREATE FUNCTION public.t_plan(p_sql text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE j jsonb; BEGIN EXECUTE 'EXPLAIN (ANALYZE, FORMAT JSON, TIMING OFF, COSTS OFF) ' || p_sql INTO j; RETURN j; END $$;
CREATE FUNCTION public.t_index(p_sql text, p_index text) RETURNS boolean LANGUAGE sql AS $$
  SELECT public.t_plan(p_sql)::text LIKE '%"Index Name": "' || p_index || '"%' $$;
CREATE FUNCTION public.t_probes(p_sql text) RETURNS bigint LANGUAGE sql AS $$
  SELECT coalesce(max((n ->> 'Actual Loops')::numeric), 0)::bigint FROM jsonb_path_query(public.t_plan(p_sql), 'strict $.**') n
  WHERE jsonb_typeof(n) = 'object' AND n ->> 'Relation Name' = 'vehicles' $$;
CREATE FUNCTION public.t_ids(p_sql text) RETURNS int[] LANGUAGE plpgsql AS $$
DECLARE a int[]; BEGIN EXECUTE 'SELECT array_agg(id) FROM (' || p_sql || ') q' INTO a; RETURN a; END $$;

-- 1. Before: neither read can use an index on the member. Keep the answers.
CREATE TABLE public.t_before AS SELECT p, public.t_ids(public.t_sql(p)) ids FROM unnest(ARRAY['seller', 'buyer']) p;
SELECT public.t_assert((SELECT cardinality(ids) FROM public.t_before WHERE p = 'seller') = 100, 'the seller fixture fills the limit');
SELECT public.t_assert((SELECT cardinality(ids) FROM public.t_before WHERE p = 'buyer') = 50, 'the buyer fixture fills the limit');

-- 2. The migration, twice: the second run is a no-op.
\ir ../migrations/20261225081500_vehicle_events_member_indexes.sql
\ir ../migrations/20261225081500_vehicle_events_member_indexes.sql
ANALYZE public.vehicle_events;

-- 3. After: each read walks its own index, joins one vehicle per returned row, and answers the same rows in order.
SELECT public.t_assert(public.t_index(public.t_sql(p), 'idx_vehicle_events_' || p || '_platform_ended'), p || ' read uses its index'),
       public.t_assert(public.t_probes(public.t_sql(p)) = cardinality(ids), p || ' read joins only returned rows'),
       public.t_assert(public.t_ids(public.t_sql(p)) = ids, p || ' read answers the same rows in the same order')
FROM public.t_before;
SELECT public.t_assert(public.t_index($q$SELECT id FROM public.vehicle_events WHERE buyer_external_identity_id IN
  ('a0000000-0000-0000-0000-000000000001', 'a0000000-0000-0000-0000-000000000002') AND source_platform = 'bat'
  ORDER BY ended_at DESC LIMIT 100$q$, 'idx_vehicle_events_buyer_platform_ended'), 'the claimed profile''s IN read uses the buyer index');
SELECT public.t_assert(public.t_index($q$SELECT count(*) FROM public.vehicle_events WHERE seller_external_identity_id =
  'a0000000-0000-0000-0000-000000000001' AND source_platform = 'bat'$q$, 'idx_vehicle_events_seller_platform_ended'),
  'the members list''s count uses the seller index');

-- 4. An interrupted build is reported, not skipped.
UPDATE pg_index SET indisvalid = false WHERE indexrelid = 'public.idx_vehicle_events_buyer_platform_ended'::regclass;
\echo 'Expected: the INVALID index ERROR below.'
\set ON_ERROR_STOP off
\ir ../migrations/20261225081500_vehicle_events_member_indexes.sql
SELECT :'LAST_ERROR_MESSAGE' LIKE 'INVALID index on vehicle_events: idx_vehicle_events_buyer_platform_ended%' AS reported \gset
\set ON_ERROR_STOP on
SELECT public.t_assert(:'reported', 'an INVALID index stops the migration by name');

-- 5. The undo removes both.
\ir ../rollbacks/20261225081500_vehicle_events_member_indexes_down.sql
SELECT public.t_assert(to_regclass('public.idx_vehicle_events_seller_platform_ended') IS NULL
  AND to_regclass('public.idx_vehicle_events_buyer_platform_ended') IS NULL, 'the undo removes both indexes');
SELECT 'vehicle_events member indexes contract: PASS' AS result;

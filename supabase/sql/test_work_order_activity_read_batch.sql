-- Disposable PG17 only. Synthetic fixtures; exercises the actual migrations.
-- work_order_activity_read_batch against work_order_activity_read, job by job, over the golden-path job (every event kind)
-- plus a second job on another vehicle, a private job, a missing job, an empty array and an array over the cap.
\ir test_work_order_activity_read.sql
-- Worst case: a role whose new functions go to anon by default (production has this for supabase_admin, not for postgres).
-- The migration has to refuse anon by name either way.
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO anon, authenticated, service_role;
\ir ../migrations/20261224214500_work_order_activity_read_batch.sql

-- Job 1 is the golden-path job (its vehicle is private again here). Job 2 has a vehicle of its own, open to everyone.
INSERT INTO vehicles SELECT (jsonb_populate_record(v, '{"id":"e7300000-0000-0000-0000-0000000000b2","is_public":true}')).*
  FROM vehicles v WHERE v.id = 'e7300000-0000-0000-0000-000000000001';
INSERT INTO work_orders SELECT (jsonb_populate_record(w, '{"id":"e7400000-0000-0000-0000-0000000000b2","vehicle_id":"e7300000-0000-0000-0000-0000000000b2"}')).*
  FROM work_orders w WHERE w.id = 'e7400000-0000-0000-0000-000000000001';
INSERT INTO work_order_status_history(work_order_id,old_status,new_status,created_at) VALUES
 ('e7400000-0000-0000-0000-0000000000b2','quoted','in_progress','2026-10-02T00:00:00Z'),
 ('e7400000-0000-0000-0000-0000000000b2','in_progress','completed','2026-10-03T00:00:00Z');
-- A message whose two rows were recorded at different times: a cut between them must keep the whole message event.
UPDATE work_order_retained_testimony SET recorded_at = '2026-10-01T16:00:00Z' WHERE lifecycle_stage = 'operation_completed';
UPDATE work_order_retained_testimony SET recorded_at = '2026-10-05T16:00:00Z' WHERE lifecycle_stage = 'invoice_issued';

-- What the single reader answers for one job, in the batch reader's shape.
CREATE FUNCTION t_single(p_id uuid, p_since timestamptz, p_limit integer) RETURNS jsonb LANGUAGE plpgsql AS $$
BEGIN
  RETURN jsonb_build_object('work_order_id', p_id, 'available', true, 'events', work_order_activity_read(p_id, p_since, p_limit)->'events');
EXCEPTION WHEN insufficient_privilege THEN
  RETURN jsonb_build_object('work_order_id', p_id, 'available', false, 'events', NULL);
END $$;
CREATE FUNCTION t_same(p_ids uuid[], p_since timestamptz, p_limit integer) RETURNS boolean LANGUAGE sql AS $$
  SELECT work_order_activity_read_batch(p_ids, p_since, p_limit)->'orders'
    = (SELECT jsonb_agg(t_single(i, p_since, p_limit) ORDER BY n) FROM unnest(p_ids) WITH ORDINALITY u(i, n))
$$;
-- Every clock of both jobs is a cut, plus one microsecond either side.
CREATE TABLE t_cuts AS
  SELECT DISTINCT c.t + d.d AS cut FROM (
    SELECT (x->>'recorded_at')::timestamptz t FROM (SELECT t_as('e7000000-0000-0000-0000-0000000000c1')) s,
      LATERAL (SELECT work_order_activity_read('e7400000-0000-0000-0000-000000000001')->'events' || (work_order_activity_read('e7400000-0000-0000-0000-0000000000b2')->'events') a) r,
      jsonb_array_elements(r.a) x
    UNION SELECT '2026-10-03T00:00:00Z') c, (VALUES (interval '0'), (interval '1 microsecond'), (interval '-1 microsecond')) d(d);
GRANT SELECT ON t_cuts TO authenticated;
\set ids '''{e7400000-0000-0000-0000-0000000000b2,e7400000-0000-0000-0000-000000000001,e7400000-0000-0000-0000-00000000dead}''::uuid[]'

SET ROLE authenticated;
SELECT t_as('e7000000-0000-0000-0000-0000000000c1');
SELECT work_order_activity_read_batch(:ids) AS bc \gset
SELECT t_assert(jsonb_path_query_array((:'bc'::jsonb), '$.orders[*].available') = '[true, true, false]'
  AND (SELECT count(DISTINCT x->>'kind') FROM jsonb_array_elements((:'bc'::jsonb)#>'{orders,1,events}') x) = 14,
  'customer: jobs in the order asked, every kind of event on the golden-path job, the missing job unavailable');
SELECT t_assert(t_same(:ids, NULL, 200) AND t_same(:ids, NULL, 3) AND t_same(:ids, NULL, NULL) AND t_same(:ids, NULL, 0),
  'customer: same events as the single reader without a cut, at any limit');
SELECT t_assert((SELECT count(*) > 20 AND bool_and(t_same(:ids, cut, 200) AND t_same(:ids, cut, 2)) FROM t_cuts),
  'customer: same events as the single reader at every recorded clock and a microsecond either side');
SELECT t_assert((work_order_activity_read_batch(:ids, '2026-10-03T00:00:00Z')#>'{orders,1,events}')
  @> '[{"kind":"message","title":"Message from the shop: invoice sent, work finished"}]', 'a message recorded in two parts keeps its whole title');

SELECT t_as('e7000000-0000-0000-0000-000000000099');
SELECT work_order_activity_read_batch(:ids) AS bs \gset
SELECT t_assert(jsonb_path_query_array((:'bs'::jsonb), '$.orders[*].available') = '[true, false, false]' AND t_same(:ids, NULL, 200),
  'stranger: the open job is read, the private one is refused as the single reader refuses it');
SELECT t_assert((:'bs'::jsonb)#>'{orders,1}' = '{"work_order_id":"e7400000-0000-0000-0000-000000000001","available":false,"events":null}'
  AND ((:'bs'::jsonb)#>'{orders,1}') - 'work_order_id' = ((:'bs'::jsonb)#>'{orders,2}') - 'work_order_id',
  'a refused job and a missing one look the same and carry nothing but the id asked for');
SELECT t_assert(NOT :'bc' ~ '(e7000000-0000-0000-0000-0000000000(c1|a1|ad|b0|e1|f1)|1100\.25|SECRET EXCERPT|goldie|Clientname)',
  'no user ids, amounts, message text or names');

SELECT t_assert(work_order_activity_read_batch('{}')->'orders' = '[]' AND work_order_activity_read_batch(NULL)->'orders' = '[]'
  AND work_order_activity_read_batch(ARRAY[NULL::uuid])->'orders' = '[]', 'no jobs asked for: no jobs returned');
SELECT t_assert(jsonb_array_length(work_order_activity_read_batch(:ids || :ids)->'orders') = 3, 'a job asked for twice comes back once');
SELECT t_assert(jsonb_array_length(work_order_activity_read_batch(ARRAY(SELECT gen_random_uuid() FROM generate_series(1, 50)))->'orders') = 50, 'fifty jobs are read');
DO $$ BEGIN
  PERFORM work_order_activity_read_batch(ARRAY(SELECT gen_random_uuid() FROM generate_series(1, 51)));
  RAISE EXCEPTION 'FAIL: 51 jobs were accepted';
EXCEPTION WHEN invalid_parameter_value THEN NULL; END $$;

-- A signed-in role without a user, and anon.
SELECT t_as(NULL);
SELECT t_assert(t_refused($q$SELECT work_order_activity_read_batch('{e7400000-0000-0000-0000-0000000000b2}')$q$), 'no user: refused, also for an open job');
RESET ROLE;
SET ROLE anon;
SELECT t_assert(t_refused($q$SELECT work_order_activity_read_batch('{e7400000-0000-0000-0000-0000000000b2}')$q$), 'anon: refused');
RESET ROLE;
SELECT t_assert(NOT has_function_privilege('anon','work_order_activity_read_batch(uuid[],timestamptz,integer)','EXECUTE')
  AND has_function_privilege('authenticated','work_order_activity_read_batch(uuid[],timestamptz,integer)','EXECUTE')
  AND has_function_privilege('service_role','work_order_activity_read_batch(uuid[],timestamptz,integer)','EXECUTE'), 'grants: signed-in and service only');

-- Only the reader's own refusal becomes available=false. Any other failure, another 42501 included, fails the request.
CREATE FUNCTION t_sqlstate(q text) RETURNS text LANGUAGE plpgsql AS $$ BEGIN EXECUTE q; RETURN 'none'; EXCEPTION WHEN OTHERS THEN RETURN SQLSTATE || ' ' || SQLERRM; END $$;
BEGIN;
CREATE OR REPLACE FUNCTION public.work_order_activity_read(p_work_order_id uuid, p_since timestamptz DEFAULT NULL, p_limit integer DEFAULT 50)
RETURNS jsonb LANGUAGE plpgsql STABLE AS $$ BEGIN
  IF p_work_order_id = 'e7400000-0000-0000-0000-000000000001' THEN RAISE EXCEPTION 'reader broke' USING ERRCODE = '22012'; END IF;
  RAISE EXCEPTION 'permission denied for table t' USING ERRCODE = '42501';
END $$;
SELECT t_as('e7000000-0000-0000-0000-0000000000c1');
SELECT t_assert(t_sqlstate($q$SELECT work_order_activity_read_batch('{e7400000-0000-0000-0000-000000000001}')$q$) = '22012 reader broke',
  'an error in the reader is not reported as an unavailable job');
SELECT t_assert(t_sqlstate($q$SELECT work_order_activity_read_batch('{e7400000-0000-0000-0000-0000000000b2}')$q$) = '42501 permission denied for table t',
  'a lost grant is not reported as an unavailable job');
ROLLBACK;

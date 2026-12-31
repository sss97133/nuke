-- work_order_activity_read_batch: the events of several jobs in one request.
-- The garage feed sent one work_order_activity_read per job. Each request that lands on a fresh connection pays
-- about 4,400 shared blocks to load the reader before it reads anything, so ten jobs cost about 26,000 blocks
-- (pg_stat_statements, 2026-12-24). One request pays that once.
-- It calls work_order_activity_read for each job, so the access rule and the event rows live in that reader only.
-- It passes on the events and leaves out the other blocks, which only the job's own screen uses.
-- No table is changed and no index is added.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.work_order_activity_read_batch(p_work_order_ids uuid[], p_since timestamptz DEFAULT NULL, p_limit integer DEFAULT 50)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, public SET timezone = 'UTC' AS $$
DECLARE
  max_orders constant integer := 50;
  job uuid;
  job_events jsonb;
  orders jsonb := '[]'::jsonb;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign-in required' USING ERRCODE = '42501'; END IF;
  -- Over the cap is an error: a silent cut would read as jobs with no events.
  IF cardinality(p_work_order_ids) > max_orders THEN
    RAISE EXCEPTION 'At most % work orders per request', max_orders USING ERRCODE = '22023';
  END IF;

  FOR job IN SELECT u.id FROM unnest(p_work_order_ids) WITH ORDINALITY u(id, n) WHERE u.id IS NOT NULL GROUP BY u.id ORDER BY min(u.n) LOOP
    BEGIN
      job_events := public.work_order_activity_read(job, p_since, p_limit)->'events';
    EXCEPTION WHEN insufficient_privilege THEN
      -- The reader's own refusal, the same for a missing job and a refused one. A lost table grant is also 42501: raise it.
      IF SQLERRM <> 'Work order unavailable' THEN RAISE; END IF;
      job_events := NULL;
    END;
    orders := orders || jsonb_build_object('work_order_id', job, 'available', job_events IS NOT NULL, 'events', job_events);
  END LOOP;

  RETURN jsonb_build_object('as_of', statement_timestamp(), 'since', p_since, 'orders', orders);
END $$;
REVOKE ALL ON FUNCTION public.work_order_activity_read_batch(uuid[],timestamptz,integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.work_order_activity_read_batch(uuid[],timestamptz,integer) TO authenticated, service_role;
COMMENT ON FUNCTION public.work_order_activity_read_batch(uuid[],timestamptz,integer) IS 'Events of up to 50 jobs in one request, signed-in only: calls work_order_activity_read per job and keeps its events; a job the viewer may not read comes back available=false';

NOTIFY pgrst, 'reload schema';
COMMIT;

-- A governor abort after calculating must still unwind the entire revision.
-- Defer only that explicit stop. Ordinary errors (including real lock
-- timeouts) still count towards the three-consecutive-failure pause.
BEGIN;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '1s';

DO $guard$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_proc WHERE oid='public.drain_sale_residual_fold()'::regprocedure
    AND prosecdef AND md5(prosrc) IN ('ab44cdd706d3825a158b72f162fda116', '9812bceec015a084e9e9d3776ad2eed9')
  ) OR md5(pg_get_functiondef('public.enqueue_sale_residual_fold(uuid,date,text,boolean)'::regprocedure))
       <> 'ef6355b7b992cff652528a37536785fc' THEN
    RAISE EXCEPTION 'S01 writer changed since review';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM cron.job j JOIN public.job_registry r USING (jobname)
    WHERE j.jobname='drain-sale-residual-fold' AND j.active AND r.status='active'
      AND j.command LIKE '%drain_sale_residual_fold()%'
  ) THEN RAISE EXCEPTION 'S01 worker paused or changed'; END IF;
END
$guard$;

-- Preserve the installed function attributes, input contract, advisory
-- locks and receipts. Check the exact replacement before queuing any work.
DO $patch$
DECLARE
  f regprocedure := 'public.drain_sale_residual_fold()'::regprocedure;
  d text := pg_get_functiondef(f);
BEGIN
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid=f)='9812bceec015a084e9e9d3776ad2eed9' THEN RETURN; END IF;
  d := replace(d, 'v_error text;', 'v_error text; v_governor_yield boolean:=false;');
  d := replace(d, $first$  IF NOT pg_try_advisory_xact_lock(879104,1) THEN RETURN jsonb_build_object('status','skipped','reason','worker_already_running'); END IF;$first$,
    $burst$  -- A short burst of scheduled starts can exhaust the eight-client
  -- budget for a fraction of a second. Only a scheduled, due task can
  -- wait, once, before taking any worker or queue lock. The ordinary
  -- pressure checks still gate every attempt inside the original budget.
  IF current_setting('application_name',true)='pg_cron'
     AND EXISTS (SELECT 1 FROM public.sale_residual_fold_queue WHERE enabled AND next_due_at<=statement_timestamp())
     AND (SELECT count(*) FILTER (WHERE state='active' AND backend_type='client backend' AND datname=current_database())>8
             AND count(*) FILTER (WHERE state='active' AND backend_type='client backend'
                   AND datname=current_database() AND application_name='pg_cron')>=4
             AND count(*) FILTER (WHERE state='active' AND backend_type='client backend'
                   AND datname=current_database() AND application_name IS DISTINCT FROM 'pg_cron')<=8
             AND count(*) FILTER (WHERE wait_event_type='Lock')=0
          FROM pg_stat_activity WHERE pid<>pg_backend_pid()) THEN
    PERFORM pg_sleep(2);
    PERFORM pg_catalog.pg_stat_clear_snapshot();
  END IF;
$burst$ || $first$  IF NOT pg_try_advisory_xact_lock(879104,1) THEN RETURN jsonb_build_object('status','skipped','reason','worker_already_running'); END IF;$first$);
  d := replace(d, $old$IF EXISTS(SELECT 1 FROM pg_stat_activity WHERE wait_event_type='Lock') THEN RAISE EXCEPTION 'Lock governor stopped fold'; END IF;
  EXCEPTION WHEN query_canceled OR OTHERS THEN
    GET STACKED DIAGNOSTICS v_error=MESSAGE_TEXT;$old$,
    $new$-- The initial load probe can cache backend activity for this transaction.
    PERFORM pg_catalog.pg_stat_clear_snapshot();
    IF EXISTS(SELECT 1 FROM pg_stat_activity WHERE wait_event_type='Lock') THEN
      -- Roll back the entire attempted revision, including every witness edge.
      v_governor_yield := true;
      RAISE EXCEPTION 'Lock governor stopped fold';
    END IF;
  EXCEPTION WHEN query_canceled OR OTHERS THEN
    GET STACKED DIAGNOSTICS v_error=MESSAGE_TEXT;
    IF v_governor_yield THEN
      -- Preserve any genuine failures, the last verified revision and its
      -- clock. Keep the existing backoff so another month can go first.
      UPDATE public.sale_residual_fold_queue
      SET next_due_at=statement_timestamp()+interval '15 minutes',
          last_attempt_at=statement_timestamp() WHERE id=q.id;
      INSERT INTO public.write_receipts(tbl,op,rows,writer,db_role,app_name,txid)
        VALUES('sale_residual_fold_queue','UPDATE',1,'drain_sale_residual_fold',session_user,current_setting('application_name',true),txid_current());
      RETURN jsonb_build_object('status','skipped','processed',0,'task_id',q.id,'reason','lock_or_load_governor');
    END IF;$new$);
  EXECUTE d;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid=f) IS DISTINCT FROM '9812bceec015a084e9e9d3776ad2eed9' THEN
    RAISE EXCEPTION 'Unexpected S01 worker body after patch';
  END IF;
END
$patch$;

-- One registered pilot month stopped on 14 October after a successful
-- prior revision. Use the existing explicit replay only if it is still
-- that exact paused task and is still in the twelve closed UTC months.
DO $replay$
DECLARE
  t record;
  this_month date := date_trunc('month', statement_timestamp() AT TIME ZONE 'UTC')::date;
BEGIN
  IF date '2025-12-01' < this_month - interval '12 months'
     OR date '2025-12-01' >= this_month THEN RETURN; END IF;
  PERFORM pg_advisory_xact_lock(879104,2); -- same order as the enqueue owner
  BEGIN
    SELECT q.id, q.subject_id, q.month, q.currency INTO STRICT t
    FROM public.sale_residual_fold_queue q
    JOIN public.make_model_profiles m ON m.subject_id=q.subject_id
    JOIN public.sale_residual_fold_runs r ON r.queue_id=q.id AND r.id=q.last_run_id
    WHERE m.grain='year' AND m.year=1963 AND lower(m.canonical_make)='chevrolet'
      AND lower(m.canonical_model)='corvette' AND q.month=date '2025-12-01' AND q.currency='USD'
      AND NOT q.enabled AND q.consecutive_failures=3 AND q.last_error='Lock governor stopped fold'
      AND q.last_attempt_at=timestamptz '2026-10-14 11:30:00.591414+00'
      AND q.last_verified_at=timestamptz '2026-10-14 04:40:00.480654+00'
      AND r.receipt->>'status'='computed'
    FOR UPDATE OF q;
  EXCEPTION WHEN no_data_found THEN RETURN;
  END;
  IF public.enqueue_sale_residual_fold(t.subject_id,t.month,t.currency,true) IS DISTINCT FROM t.id THEN
    RAISE EXCEPTION 'S01 replay did not select the same task';
  END IF;
END
$replay$;

COMMIT;

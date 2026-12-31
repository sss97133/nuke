-- Reuse the disposable PG17 pilot, synthetic evidence and exact registered writer.
\set ON_ERROR_STOP on
\ir test_sale_residual_standing_fold.sql
CREATE TABLE public.job_registry AS SELECT jobname,'active'::text status FROM cron.job;
SET TIME ZONE 'UTC';

-- The pilot has an old verified revision and an automatic three-stop pause.
-- Once the pilot month rolls out the migration must leave it archived.
SELECT (date '2025-12-01' >= (date_trunc('month',now()) - interval '12 months')) AS in_scope \gset
\if :in_scope
SELECT public.enqueue_sale_residual_fold('22222222-2222-2222-2222-222222222222','2025-12-01','USD',true);
UPDATE sale_residual_fold_queue SET next_due_at='2010-01-01'
 WHERE subject_id='22222222-2222-2222-2222-222222222222' AND month='2025-12-01';
SELECT pg_temp.ok('pilot baseline computed',public.drain_sale_residual_fold()->>'status'='processed');
UPDATE sale_residual_fold_queue SET enabled=false,consecutive_failures=3,last_error='Lock governor stopped fold',
  last_attempt_at='2026-10-14 11:30:00.591414+00',last_verified_at='2026-10-14 04:40:00.480654+00'
 WHERE subject_id='22222222-2222-2222-2222-222222222222' AND month='2025-12-01';
\endif
CREATE TEMP TABLE pre_replay AS SELECT * FROM sale_residual_fold_queue;
\ir ../migrations/20261221225900_sale_residual_lock_yield.sql
\if :in_scope
SELECT pg_temp.ok('only explicit replay moves this exact pause while retaining the verified revision',
 (SELECT q.enabled AND q.consecutive_failures=0 AND q.last_error IS NULL AND q.last_run_id=p.last_run_id
   AND q.last_verified_at=p.last_verified_at AND q.next_due_at<=now() FROM sale_residual_fold_queue q
   JOIN pre_replay p USING(id) WHERE p.last_error='Lock governor stopped fold'));
\endif
SELECT pg_temp.ok('unrelated work unchanged',NOT EXISTS(
 SELECT * FROM pre_replay WHERE last_error IS DISTINCT FROM 'Lock governor stopped fold'
 EXCEPT SELECT * FROM sale_residual_fold_queue));
CREATE TEMP TABLE after_replay AS SELECT * FROM sale_residual_fold_queue;
\ir ../migrations/20261221225900_sale_residual_lock_yield.sql
SELECT pg_temp.ok('second deployment cannot refresh due times or change privileges',
 NOT EXISTS(SELECT * FROM sale_residual_fold_queue EXCEPT SELECT * FROM after_replay)
 AND NOT has_function_privilege('anon','drain_sale_residual_fold()','EXECUTE')
 AND has_function_privilege('service_role','drain_sale_residual_fold()','EXECUTE'));

-- Force only the last pressure probe inside this rollback-only test. The
-- machine's first check, calculation, stores and exception handling all run.
BEGIN;
UPDATE fixture_sales SET e=jsonb_set(e,'{amount}','345') WHERE e->>'sourceKey' LIKE '%-11';
UPDATE sale_residual_fold_queue SET next_due_at='2010-01-01',consecutive_failures=2,last_error='earlier failure'
 WHERE id=(SELECT id FROM task);
CREATE TEMP TABLE prior_q AS SELECT * FROM sale_residual_fold_queue WHERE id=(SELECT id FROM task);
CREATE TEMP TABLE prior_counts AS SELECT
 (SELECT count(*) FROM sale_residual_fold_runs) revisions,
 (SELECT count(*) FROM sale_residual_episode_measurements) episodes,
 (SELECT count(*) FROM sale_residual_episode_locations) edges,
 (SELECT count(*) FROM write_receipts) logs;
DO $$
DECLARE
  d text := pg_get_functiondef('public.drain_sale_residual_fold()'::regprocedure);
  probe text := 'IF EXISTS(SELECT 1 FROM pg_stat_activity WHERE wait_event_type=''Lock'') THEN';
  w jsonb;
BEGIN
  IF position('PERFORM pg_catalog.pg_stat_clear_snapshot();' || E'\n    ' || probe IN d)=0 THEN
    RAISE EXCEPTION 'missing fresh final activity probe';
  END IF;
  EXECUTE replace(d,probe,'IF true THEN');
  w:=public.drain_sale_residual_fold();
  PERFORM pg_temp.ok('protective rollback is not a third failure',
    w->>'status'='skipped' AND w->>'reason'='lock_or_load_governor' AND w->>'processed'='0');
END $$;
SELECT pg_temp.ok('verified state, error history and evidence preserved, deferred once',
 (SELECT q.enabled AND q.consecutive_failures=2 AND q.last_error=p.last_error AND q.last_run_id=p.last_run_id
   AND q.last_verified_at=p.last_verified_at AND q.next_due_at=q.last_attempt_at+interval '15 minutes'
  FROM sale_residual_fold_queue q JOIN prior_q p USING(id))
 AND (SELECT revisions=(SELECT count(*) FROM sale_residual_fold_runs)
    AND episodes=(SELECT count(*) FROM sale_residual_episode_measurements)
    AND edges=(SELECT count(*) FROM sale_residual_episode_locations)
    AND logs+1=(SELECT count(*) FROM write_receipts) FROM prior_counts));
ROLLBACK;

BEGIN;
UPDATE fixture_contract SET error='synthetic source refusal';
UPDATE sale_residual_fold_queue SET next_due_at='2010-01-01',consecutive_failures=2 WHERE id=(SELECT id FROM task);
SELECT pg_temp.ok('real calculation failure is still counted',public.drain_sale_residual_fold()->>'status'='failed');
SELECT pg_temp.ok('third genuine failure still pauses',
 (SELECT NOT enabled AND consecutive_failures=3 AND last_error IS NOT NULL AND last_run_id IS NOT NULL
  FROM sale_residual_fold_queue WHERE id=(SELECT id FROM task)));
ROLLBACK;

BEGIN;
UPDATE fixture_sales SET e=jsonb_set(e,'{amount}','345') WHERE e->>'sourceKey' LIKE '%-11';
UPDATE sale_residual_fold_queue SET next_due_at='2010-01-01' WHERE id=(SELECT id FROM task);
SELECT pg_temp.ok('same input without lock reaches normal revision writer',
 public.drain_sale_residual_fold()->>'new_revision'='true');
SELECT pg_temp.ok('cached reader sees changed evidence',
 read_sale_residual_fold('11111111-1111-1111-1111-111111111111','2025-03-01')#>>'{receipt,sales,0,amount}'='345');
ROLLBACK;

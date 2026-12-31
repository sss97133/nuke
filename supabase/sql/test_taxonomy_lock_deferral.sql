-- The base contract creates the disposable queue, proves three normal
-- failures pause a record, and leaves 50 attributed synthetic examples.
\ir test_vehicle_taxonomy_fold.sql

-- Bring the worker to the same version as production. The fixture predates
-- the reporting columns and the category, nameplate and make rules. Keep
-- the real source reader, calculation, receipt, queue, and write paths.
ALTER TABLE public.vehicles ADD COLUMN make text, ADD COLUMN model text, ADD COLUMN platform_source text;
CREATE FUNCTION public.derive_vehicle_taxonomy(text,text,text,text,text) RETURNS jsonb
LANGUAGE sql STABLE AS $$ SELECT public.derive_vehicle_taxonomy($1,$2) $$;
CREATE FUNCTION public.apply_category_type_basis(uuid,jsonb) RETURNS jsonb
LANGUAGE sql IMMUTABLE AS $$ SELECT $2 $$;
CREATE FUNCTION public.apply_nameplate_type_basis(uuid,jsonb) RETURNS jsonb
LANGUAGE sql IMMUTABLE AS $$ SELECT $2 $$;
CREATE FUNCTION public.apply_make_domain_basis(uuid,jsonb) RETURNS jsonb
LANGUAGE sql IMMUTABLE AS $$ SELECT $2 $$;
CREATE FUNCTION public.recorded_body_style_effective(text,text,text) RETURNS text
LANGUAGE plpgsql AS $$
BEGIN
 IF current_setting('fixture.taxonomy_stop',true)='wait' THEN
   RAISE EXCEPTION 'fixture lock not available' USING ERRCODE='55P03';
 ELSIF current_setting('fixture.taxonomy_stop',true)='error' THEN
   RAISE EXCEPTION 'fixture record error';
 END IF;
 RETURN $3;
END $$;
CREATE FUNCTION cron.alter_job(job_id bigint, schedule text, command text) RETURNS void
LANGUAGE sql AS $$ UPDATE cron.job SET schedule=$2,command=$3 WHERE jobid=$1 $$;
\ir ../migrations/20261215170200_taxonomy_replay_by_vehicle_id.sql
\ir ../migrations/20261221194500_taxonomy_lock_deferral.sql
\ir ../migrations/20261221194500_taxonomy_lock_deferral.sql

CREATE TEMP TABLE examples AS SELECT vehicle_id,last_receipt_id,last_verified_at,
  row_number() OVER (ORDER BY vehicle_id) AS n
 FROM public.vehicle_taxonomy_recompute_queue
 WHERE vehicle_id::text LIKE '33333333-%' ORDER BY vehicle_id LIMIT 3;
SELECT fixture_assert((SELECT count(*)=3 AND count(last_receipt_id)=3 FROM examples),'three current receipts');
UPDATE public.vehicle_taxonomy_recompute_queue q SET next_due_at=now()-interval '1 minute'
 FROM examples e WHERE q.vehicle_id=e.vehicle_id;

-- One wait defers only the affected item. A repeated wait cannot hit the
-- failure-counter constraint, consume retries, or process the next entry.
SET fixture.taxonomy_stop='wait';
DO $$
DECLARE result jsonb;
BEGIN
 FOR attempt IN 1..5 LOOP
   UPDATE public.vehicle_taxonomy_recompute_queue SET next_due_at=now()-interval '2 minutes'
    WHERE vehicle_id=(SELECT vehicle_id FROM examples WHERE n=1);
   result := public.drain_vehicle_taxonomy_queue();
   PERFORM fixture_assert(result->>'lock_deferred'='true' AND result->>'processed'='0','yield on lock');
   PERFORM fixture_assert((SELECT bool_and(q.consecutive_failures=0 AND
      q.last_receipt_id=e.last_receipt_id AND q.last_verified_at=e.last_verified_at
      AND CASE WHEN e.n=1 THEN q.next_due_at>now()+interval '14 minutes' AND q.last_error='lock_deferred:55P03'
               ELSE q.next_due_at<=now() AND q.last_error IS NULL END)
    FROM public.vehicle_taxonomy_recompute_queue q JOIN examples e USING(vehicle_id)),
    'lock deferral leaves other due items and previous receipts alone');
 END LOOP;
END $$;
SET fixture.taxonomy_stop='';
SELECT fixture_assert((drain_vehicle_taxonomy_queue()->>'processed')::int=2,'unaffected vehicles finish');
UPDATE public.vehicle_taxonomy_recompute_queue SET next_due_at=now(),consecutive_failures=2,
 last_error='record_write_failed:P0001' WHERE vehicle_id=(SELECT vehicle_id FROM examples WHERE n=1);
SET fixture.taxonomy_stop='wait';
SELECT drain_vehicle_taxonomy_queue();
SELECT fixture_assert((SELECT consecutive_failures=2 AND last_error='record_write_failed:P0001'
 FROM public.vehicle_taxonomy_recompute_queue WHERE vehicle_id=(SELECT vehicle_id FROM examples WHERE n=1)),
 'a wait preserves prior real failures');
SET fixture.taxonomy_stop='error';
UPDATE public.vehicle_taxonomy_recompute_queue SET next_due_at=now()
 WHERE vehicle_id=(SELECT vehicle_id FROM examples WHERE n=1);
SELECT drain_vehicle_taxonomy_queue();
SELECT fixture_assert((SELECT consecutive_failures=3 AND next_due_at IS NULL AND last_error='record_write_failed:P0001'
 FROM public.vehicle_taxonomy_recompute_queue WHERE vehicle_id=(SELECT vehicle_id FROM examples WHERE n=1)),
 'a third record failure still pauses');
-- Old workers left a retry time even when the counter was at its cap.
UPDATE public.vehicle_taxonomy_recompute_queue SET next_due_at=now(),last_error='record_write_failed:55P03'
 WHERE vehicle_id=(SELECT vehicle_id FROM examples WHERE n=1);
SELECT drain_vehicle_taxonomy_queue();
SELECT fixture_assert((SELECT consecutive_failures=3 AND next_due_at IS NULL AND last_error='record_write_failed:P0001'
 FROM public.vehicle_taxonomy_recompute_queue WHERE vehicle_id=(SELECT vehicle_id FROM examples WHERE n=1)),
 'retryable legacy cap cannot overflow on the next genuine failure');
SET fixture.taxonomy_stop='';
SELECT enqueue_vehicle_taxonomy((SELECT vehicle_id FROM examples WHERE n=1));
SELECT fixture_assert((drain_vehicle_taxonomy_queue()->>'processed')::int=1,'new input can recover a paused queue row');
SELECT fixture_assert((SELECT bool_and(q.next_due_at IS NULL AND q.consecutive_failures=0 AND q.last_error IS NULL
 AND q.last_receipt_id IS NOT NULL AND q.last_verified_at>=e.last_verified_at)
 FROM public.vehicle_taxonomy_recompute_queue q JOIN examples e USING(vehicle_id)),'recovery rechecks all receipts');
SELECT fixture_assert(NOT has_function_privilege('anon','public.drain_vehicle_taxonomy_queue()','EXECUTE')
 AND has_function_privilege('service_role','public.drain_vehicle_taxonomy_queue()','EXECUTE'),'worker privileges intact');

-- A transient launch burst may clear. Recheck before taking the worker
-- lock and reapply the exact same load guard before any queue work.
\ir ../migrations/20261221211100_taxonomy_cron_start_recheck.sql
\ir ../migrations/20261221211100_taxonomy_cron_start_recheck.sql
SELECT fixture_assert(NOT has_function_privilege('anon','public.drain_vehicle_taxonomy_queue()','EXECUTE')
 AND has_function_privilege('service_role','public.drain_vehicle_taxonomy_queue()','EXECUTE'),'recheck preserves grants');

-- Use the installed body, swapping only the activity source and time delay
-- inside a disposable transaction. The synthetic wait can clear pressure,
-- leave it in place, or introduce a lock before the second reading.
BEGIN;
CREATE TEMP TABLE load_sample AS
 SELECT n AS pid, 'active'::text AS state, 'client backend'::text AS backend_type,
        'pg_cron'::text AS application_name, NULL::text AS wait_event_type
   FROM generate_series(-9,-1) n;
CREATE TEMP TABLE waits (seconds integer);
CREATE FUNCTION pg_temp.simulate_wait(seconds integer) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
 ASSERT NOT EXISTS(SELECT FROM pg_locks WHERE locktype='advisory' AND pid=pg_backend_pid()
                    AND classid=879105 AND objid=1), 'wait acquired worker lock';
 INSERT INTO pg_temp.waits VALUES(seconds);
 IF current_setting('fixture.wave')='clears' THEN
   DELETE FROM pg_temp.load_sample WHERE pid=-1;
 ELSIF current_setting('fixture.wave')='lock' THEN
   DELETE FROM pg_temp.load_sample WHERE pid=-1;
   UPDATE pg_temp.load_sample SET wait_event_type='Lock' WHERE pid=-2;
 END IF;
END $$;
DO $$ BEGIN
 EXECUTE replace(replace(pg_get_functiondef('public.drain_vehicle_taxonomy_queue()'::regprocedure),
    'FROM pg_stat_activity','FROM pg_temp.load_sample'),'PERFORM pg_sleep(1);','PERFORM pg_temp.simulate_wait(1);');
END $$;

UPDATE public.vehicle_taxonomy_recompute_queue SET next_due_at=now()
 WHERE vehicle_id=(SELECT vehicle_id FROM examples WHERE n=1);
-- The worker's transaction advisory lock survives even a governor skip.
-- Release it between simulated cron calls by rolling back to this point.
SET LOCAL application_name='pg_cron';
SET LOCAL fixture.wave='stays';
SAVEPOINT tick;
SET LOCAL application_name='fixture';
SELECT fixture_assert(drain_vehicle_taxonomy_queue()->>'reason'='lock_or_load_governor','ordinary caller still yields');
SET LOCAL application_name='pg_cron';
UPDATE load_sample SET application_name='other';
SELECT fixture_assert(drain_vehicle_taxonomy_queue()->>'reason'='lock_or_load_governor','unrelated load yields');
UPDATE load_sample SET application_name='pg_cron',wait_event_type='Lock' WHERE pid<0;
SELECT fixture_assert(drain_vehicle_taxonomy_queue()->>'reason'='lock_or_load_governor','existing lock yields');
SELECT fixture_assert(NOT EXISTS(SELECT FROM waits),'no wait during caller, lock or non-cron load');
ROLLBACK TO tick;
SELECT fixture_assert(drain_vehicle_taxonomy_queue()->>'reason'='lock_or_load_governor','persistent cron burst yields');
SELECT fixture_assert((SELECT count(*)=1 AND max(seconds)=1 FROM waits),'one bounded recheck');
ROLLBACK TO tick;
SET LOCAL fixture.wave='lock';
SELECT fixture_assert(drain_vehicle_taxonomy_queue()->>'reason'='lock_or_load_governor','new lock yields');
SELECT fixture_assert((SELECT count(*)=1 FROM waits),'one recheck before yielding to a new lock');
ROLLBACK TO tick;
SET LOCAL fixture.wave='clears';
SELECT fixture_assert((drain_vehicle_taxonomy_queue()->>'processed')::int=1,'nine clients fell to eight, work resumed');
SELECT fixture_assert((drain_vehicle_taxonomy_queue()->>'processed')::int=0,'quiet tick is idle');
SELECT fixture_assert((SELECT count(*)=1 AND sum(seconds)=1 FROM waits),'no wait on a quiet tick');
ROLLBACK;
SELECT 'PASS: transient cron burst rechecked once before acquisition, load and lock gates retained' AS result;

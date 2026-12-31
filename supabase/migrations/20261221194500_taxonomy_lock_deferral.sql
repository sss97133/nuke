-- A lock is a reason to yield. Treating every subsequent key as failed
-- consumed its retry budget, and a fourth wait violated the 0..3 check.
-- Keep last_receipt_id, prior genuine failures and their message intact.
BEGIN;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '1s';

DO $patch$
DECLARE
  target regprocedure := 'public.drain_vehicle_taxonomy_queue()'::regprocedure;
  src text;
  def text;
  counter constant text := $s$   UPDATE public.vehicle_taxonomy_recompute_queue SET consecutive_failures=consecutive_failures+1,
    next_due_at=CASE WHEN state_error<>'55P03' AND consecutive_failures+1>=3 THEN NULL ELSE now()+interval '15 minutes' END,$s$;
  after_write constant text := $s$   IF EXISTS(SELECT 1 FROM pg_stat_activity WHERE wait_event_type='Lock' AND pid<>pg_backend_pid()) THEN$s$;
  result_key constant text := $s$'lock_waits',(SELECT count(*) FROM pg_stat_activity$s$;
BEGIN
  SELECT prosrc,pg_get_functiondef(oid) INTO STRICT src,def FROM pg_proc WHERE oid=target;
  IF strpos(src,'lock_deferred:55P03')>0 THEN RETURN; END IF;
  IF md5(src)<>'607cb832141319fced2098d80dcab095' OR strpos(src,counter)=0
     OR strpos(src,after_write)=0 OR strpos(src,result_key)=0 OR strpos(src,'state_error text;')=0 THEN
    RAISE EXCEPTION 'Taxonomy queue worker changed since review';
  END IF;

  -- Refresh the activity snapshot rather than reusing the entry check.
  def := replace(def,'state_error text;','state_error text; lock_deferred boolean:=false;');
  def := replace(def,after_write,'   PERFORM pg_stat_clear_snapshot();' || chr(10) || after_write);
  def := replace(def,result_key,$s$'lock_deferred',lock_deferred,'lock_waits',(SELECT count(*) FROM pg_stat_activity$s$);
  -- The per-vehicle exception block already rolled back its projection.
  -- Keep the 15 minute backoff. The next invocation can try the other keys.
  -- An old worker may have left an item retryable at the failure cap.
  EXECUTE replace(def,counter,$s$   IF state_error='55P03' THEN
    UPDATE public.vehicle_taxonomy_recompute_queue SET next_due_at=now()+interval '15 minutes',
     last_error=CASE WHEN consecutive_failures=0 THEN 'lock_deferred:55P03' ELSE last_error END
     WHERE vehicle_id=q.vehicle_id;
    lock_deferred:=true;
    EXIT;
   END IF;
   UPDATE public.vehicle_taxonomy_recompute_queue SET consecutive_failures=least(consecutive_failures+1,3),
    next_due_at=CASE WHEN consecutive_failures+1>=3 THEN NULL ELSE now()+interval '15 minutes' END,$s$);
END
$patch$;
COMMIT;

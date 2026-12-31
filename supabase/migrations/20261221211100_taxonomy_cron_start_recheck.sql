-- After removing the old fixed 20-second delay, 47 of 58 recent cron
-- starts overlapped more than eight other cron runs. At +1 second this
-- was six. Recheck a transient cron burst once inside the current budget.
BEGIN;
SET LOCAL statement_timeout = '6s';
SET LOCAL lock_timeout = '1s';

DO $patch$
DECLARE
  target regprocedure := 'public.drain_vehicle_taxonomy_queue()'::regprocedure;
  src text;
  def text;
  anchor constant text := $a$ IF NOT pg_try_advisory_xact_lock(879105,1) THEN RETURN jsonb_build_object('status','skipped','reason','worker_active'); END IF;$a$;
  recheck constant text := $change$ -- taxonomy_cron_start_recheck_v1. At a shared minute boundary many
 -- short pg_cron statements start together. Only the scheduled caller
 -- can wait, once, before acquiring the worker or any row lock. The
 -- deadline still runs from entry. Sustained pressure always yields.
 IF current_setting('application_name',true)='pg_cron' AND (
   SELECT count(*) FILTER(WHERE state='active' AND backend_type='client backend')>8
      AND count(*) FILTER(WHERE state='active' AND backend_type='client backend' AND application_name='pg_cron')>=4
      AND count(*) FILTER(WHERE state='active' AND backend_type='client backend' AND application_name IS DISTINCT FROM 'pg_cron')<=8
      AND count(*) FILTER(WHERE wait_event_type='Lock')=0
   FROM pg_stat_activity WHERE pid<>pg_backend_pid()
 ) THEN
   PERFORM pg_sleep(1);
   PERFORM pg_stat_clear_snapshot();
 END IF;
$change$;
BEGIN
  SELECT prosrc,pg_get_functiondef(oid) INTO STRICT src,def FROM pg_proc WHERE oid=target;
  IF md5(src)='93a5b01eaad974c898c8874c391f2ae4' THEN RETURN; END IF;
  IF md5(src)<>'e2f4065700a2c0e8a33fbbd8cc85dbe9'
     OR length(src)-length(replace(src,anchor,''))<>length(anchor) THEN
    RAISE EXCEPTION 'Taxonomy queue worker changed since the lock deferral repair';
  END IF;
  EXECUTE replace(def, anchor, recheck || anchor);
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid=target) IS DISTINCT FROM '93a5b01eaad974c898c8874c391f2ae4' THEN
    RAISE EXCEPTION 'Unexpected taxonomy queue definition';
  END IF;
END
$patch$;
COMMIT;

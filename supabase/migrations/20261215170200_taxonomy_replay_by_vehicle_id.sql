-- Taxonomy replay by vehicle id
--
-- The original taxonomy replay seeded only from vin_decoded_data, so vehicles without a VIN cache row were never recomputed.
-- seed_vehicle_taxonomy_by_vehicle_id walks vehicles by id (cron taxonomy-replay-by-vehicle-id), only while the invalidation
-- backlog is small. drain_vehicle_taxonomy_queue is the live definition (it applies apply_nameplate_type_basis); cron
-- drain-vehicle-taxonomy runs it behind a 20 s pg_sleep so it does not collide with the seeder.
--
-- Codifies objects that were applied live (watchdog, 2026-12-08..15) and never committed. Nothing here changes behaviour:
-- every statement is CREATE ... IF NOT EXISTS, CREATE OR REPLACE with the live definition (pg_get_functiondef), or an
-- INSERT ... ON CONFLICT DO NOTHING, so it is a no-op on production and rebuilds the objects on a fresh database.
-- Rollback: supabase/rollbacks/20261215170200_taxonomy_replay_by_vehicle_id_down.sql
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '20s';

ALTER TABLE public.vehicle_taxonomy_replay_state ADD COLUMN IF NOT EXISTS vehicle_id_cursor uuid;
ALTER TABLE public.vehicle_taxonomy_replay_state ADD COLUMN IF NOT EXISTS vehicle_id_scan_completed_at timestamptz;
ALTER TABLE public.vehicle_taxonomy_replay_state ADD COLUMN IF NOT EXISTS vehicle_id_seeded bigint NOT NULL DEFAULT 0;
COMMENT ON COLUMN public.vehicle_taxonomy_replay_state.vehicle_id_cursor IS 'taxonomy_replay_by_vehicle_id_v1_20261215: replay pass over vehicles by id. The original replay seeded only from vin_decoded_data, so vehicles without a VIN cache row were never recomputed and kept unreceipted legacy canonical types.';

CREATE OR REPLACE FUNCTION public.seed_vehicle_taxonomy_by_vehicle_id(p_limit integer DEFAULT 500)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET lock_timeout TO '500ms'
AS $function$
-- taxonomy_replay_by_vehicle_id_v1_20261215: governed seeder. Only runs while the invalidation backlog is small, so it never competes with live invalidations.
DECLARE s public.vehicle_taxonomy_replay_state%ROWTYPE; v record; seen int:=0; added int:=0; last uuid; backlog int;
BEGIN
 IF NOT pg_try_advisory_xact_lock(879105,2) THEN RETURN jsonb_build_object('status','skipped','reason','seeder_active'); END IF;
 SELECT * INTO s FROM public.vehicle_taxonomy_replay_state WHERE id;
 IF s.vehicle_id_scan_completed_at IS NOT NULL THEN RETURN jsonb_build_object('status','complete','at',s.vehicle_id_scan_completed_at); END IF;
 SELECT count(*) INTO backlog FROM (SELECT 1 FROM public.vehicle_taxonomy_invalidations LIMIT 2000) b;
 IF backlog >= 2000 THEN RETURN jsonb_build_object('status','skipped','reason','invalidation_backlog'); END IF;
 last := s.vehicle_id_cursor;
 FOR v IN SELECT x.id, x.deleted_at, x.status FROM public.vehicles x
   WHERE (s.vehicle_id_cursor IS NULL OR x.id > s.vehicle_id_cursor) ORDER BY x.id LIMIT p_limit LOOP
  seen := seen+1; last := v.id;
  IF v.deleted_at IS NULL AND v.status IS DISTINCT FROM 'merged'
     AND NOT EXISTS (SELECT 1 FROM public.vehicle_taxonomy_recompute_queue q WHERE q.vehicle_id=v.id) THEN
   INSERT INTO public.vehicle_taxonomy_invalidations(vehicle_id) VALUES (v.id); added := added+1;
  END IF;
 END LOOP;
 UPDATE public.vehicle_taxonomy_replay_state SET vehicle_id_cursor=last, vehicle_id_seeded=vehicle_id_seeded+added,
   vehicle_id_scan_completed_at=CASE WHEN seen<p_limit THEN now() ELSE NULL END WHERE id;
 RETURN jsonb_build_object('status','seeded','seen',seen,'added',added,'cursor',last);
END $function$;

REVOKE ALL ON FUNCTION public.seed_vehicle_taxonomy_by_vehicle_id(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.seed_vehicle_taxonomy_by_vehicle_id(integer) TO service_role;

CREATE OR REPLACE FUNCTION public.drain_vehicle_taxonomy_queue()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET lock_timeout TO '500ms'
AS $function$
DECLARE s public.vehicle_taxonomy_replay_state%ROWTYPE; q public.vehicle_taxonomy_recompute_queue%ROWTYPE;
 v record; c record; ev record; r jsonb; h bytea; rid bigint; n integer:=0; changes integer:=0;
 seen integer:=0; new_revisions integer:=0; inserted boolean; started timestamptz:=clock_timestamp(); touched integer; state_error text;
BEGIN
 IF NOT pg_try_advisory_xact_lock(879105,1) THEN RETURN jsonb_build_object('status','skipped','reason','worker_active'); END IF;
 IF EXISTS(SELECT 1 FROM pg_stat_activity WHERE wait_event_type='Lock' AND pid<>pg_backend_pid()) OR
   (SELECT count(*) FROM pg_stat_activity WHERE state='active' AND backend_type='client backend' AND pid<>pg_backend_pid())>8
 THEN RETURN jsonb_build_object('status','skipped','reason','lock_or_load_governor'); END IF;
 PERFORM set_config('app.writer','drain_vehicle_taxonomy_queue',true);
 SELECT * INTO s FROM public.vehicle_taxonomy_replay_state WHERE id;
 FOR ev IN SELECT * FROM public.vehicle_taxonomy_invalidations ORDER BY id FOR UPDATE SKIP LOCKED LIMIT 100 LOOP
  PERFORM 1 FROM public.vehicle_taxonomy_recompute_queue WHERE vehicle_id=ev.vehicle_id FOR UPDATE SKIP LOCKED;
  IF NOT FOUND AND EXISTS(SELECT 1 FROM public.vehicle_taxonomy_recompute_queue WHERE vehicle_id=ev.vehicle_id) THEN CONTINUE; END IF;
  INSERT INTO public.vehicle_taxonomy_recompute_queue(vehicle_id,generation,queued_at)
   VALUES(ev.vehicle_id,s.generation,ev.queued_at)
  ON CONFLICT(vehicle_id) DO UPDATE SET next_due_at=now(),generation=EXCLUDED.generation,
   consecutive_failures=0,last_error=NULL,queued_at=least(vehicle_taxonomy_recompute_queue.queued_at,EXCLUDED.queued_at);
  DELETE FROM public.vehicle_taxonomy_invalidations WHERE id=ev.id;
 END LOOP;
 IF s.scan_completed_at IS NULL AND
   (SELECT count(*) FROM (SELECT 1 FROM public.vehicle_taxonomy_recompute_queue WHERE next_due_at IS NOT NULL LIMIT 500) d)<500 THEN
  FOR c IN SELECT vin FROM public.vin_decoded_data WHERE vin>=coalesce(s.vin_cursor,'')
    AND (s.vin_cursor IS NULL OR vin>s.vin_cursor) ORDER BY vin LIMIT 100 LOOP
   -- Index-bound lookups; no hash join/whole-vehicle scan. Existing current-generation
   -- completed work is not reset merely because the replay cursor reaches it.
   FOR v IN SELECT id FROM public.vehicles WHERE upper(vin)=c.vin AND deleted_at IS NULL AND status IS DISTINCT FROM 'merged' LIMIT 11 LOOP
    IF (SELECT count(*) FROM (SELECT 1 FROM public.vehicles WHERE upper(vin)=c.vin AND deleted_at IS NULL AND status IS DISTINCT FROM 'merged' LIMIT 11) x)>10 THEN
     UPDATE public.vehicle_taxonomy_replay_state SET binding_overflow_events=binding_overflow_events+1 WHERE id; EXIT;
    END IF;
    INSERT INTO public.vehicle_taxonomy_recompute_queue(vehicle_id,generation) VALUES(v.id,s.generation)
     ON CONFLICT(vehicle_id) DO UPDATE SET next_due_at=now(),generation=EXCLUDED.generation,consecutive_failures=0,last_error=NULL
     WHERE vehicle_taxonomy_recompute_queue.generation<EXCLUDED.generation;
   END LOOP;
   s.vin_cursor:=c.vin; seen:=seen+1;
  END LOOP;
  UPDATE public.vehicle_taxonomy_replay_state SET vin_cursor=s.vin_cursor,cache_keys_seen=cache_keys_seen+seen,
   scan_completed_at=CASE WHEN seen<100 THEN now() ELSE NULL END WHERE id;
 END IF;
 FOR q IN SELECT * FROM public.vehicle_taxonomy_recompute_queue WHERE next_due_at<=now()
   ORDER BY next_due_at,vehicle_id FOR UPDATE SKIP LOCKED LIMIT 250 LOOP
  EXIT WHEN clock_timestamp()-started>interval '8 seconds';
  BEGIN
   SELECT id,vin,body_style,platform_source,make,model,deleted_at,status,canonical_body_style,canonical_vehicle_type INTO v
    FROM public.vehicles WHERE id=q.vehicle_id FOR NO KEY UPDATE SKIP LOCKED;
   IF NOT FOUND THEN CONTINUE; END IF;
   IF v.deleted_at IS NOT NULL OR v.status='merged' THEN
    UPDATE public.vehicle_taxonomy_recompute_queue SET next_due_at=NULL,last_error='parent_inactive' WHERE vehicle_id=q.vehicle_id; CONTINUE;
   END IF;
   r:=public.apply_make_domain_basis(v.id, public.apply_nameplate_type_basis(v.id, public.apply_category_type_basis(v.id, public.derive_vehicle_taxonomy(v.vin,public.recorded_body_style_effective(v.make,v.model,v.body_style),v.platform_source,v.make,v.model)))); h:=sha256(convert_to(r::text,'UTF8'));
   INSERT INTO public.vehicle_taxonomy_revisions(vehicle_id,cache_vin,input_sha256,canonical_body_style,canonical_vehicle_type,receipt)
    VALUES(v.id,r#>>'{input,cache_vin}',h,r->>'canonical_body_style',r->>'canonical_vehicle_type',
      r||jsonb_build_object('previous_projection',jsonb_build_object('canonical_body_style',v.canonical_body_style,'canonical_vehicle_type',v.canonical_vehicle_type)))
    ON CONFLICT(vehicle_id,input_sha256) DO NOTHING RETURNING id INTO rid;
   inserted:=rid IS NOT NULL;
   IF rid IS NULL THEN SELECT id INTO rid FROM public.vehicle_taxonomy_revisions WHERE vehicle_id=v.id AND input_sha256=h; END IF;
   UPDATE public.vehicles SET canonical_body_style=r->>'canonical_body_style',canonical_vehicle_type=r->>'canonical_vehicle_type'
    WHERE id=v.id AND (canonical_body_style IS DISTINCT FROM r->>'canonical_body_style' OR canonical_vehicle_type IS DISTINCT FROM r->>'canonical_vehicle_type');
   GET DIAGNOSTICS touched=ROW_COUNT;
   IF EXISTS(SELECT 1 FROM pg_stat_activity WHERE wait_event_type='Lock' AND pid<>pg_backend_pid()) THEN
    RAISE EXCEPTION 'Taxonomy write deferred after observed lock wait' USING ERRCODE='55P03';
   END IF;
   UPDATE public.vehicle_taxonomy_recompute_queue SET next_due_at=NULL,last_verified_at=now(),last_receipt_id=rid,
    consecutive_failures=0,last_error=NULL WHERE vehicle_id=v.id;
   n:=n+1; changes:=changes+touched;
   IF inserted THEN new_revisions:=new_revisions+1; END IF;
  EXCEPTION WHEN OTHERS THEN
   GET STACKED DIAGNOSTICS state_error=RETURNED_SQLSTATE;
   UPDATE public.vehicle_taxonomy_recompute_queue SET consecutive_failures=consecutive_failures+1,
    next_due_at=CASE WHEN state_error<>'55P03' AND consecutive_failures+1>=3 THEN NULL ELSE now()+interval '15 minutes' END,
    last_error='record_write_failed:'||state_error WHERE vehicle_id=q.vehicle_id;
  END;
 END LOOP;
 IF n>0 OR seen>0 THEN
  UPDATE public.vehicle_taxonomy_replay_state SET processed=processed+n,changed=changed+changes,last_batch_at=now() WHERE id;
 END IF;
 IF changes>0 THEN INSERT INTO public.write_receipts(tbl,op,rows,writer,db_role,app_name,txid)
  VALUES('vehicles','UPDATE',changes,'drain_vehicle_taxonomy_queue',current_user,current_setting('application_name'),txid_current()); END IF;
 IF new_revisions>0 THEN INSERT INTO public.write_receipts(tbl,op,rows,writer,db_role,app_name,txid)
  VALUES('vehicle_taxonomy_revisions','INSERT',new_revisions,'drain_vehicle_taxonomy_queue',current_user,current_setting('application_name'),txid_current()); END IF;
 RETURN jsonb_build_object('status',CASE WHEN n>0 THEN 'processed' ELSE 'idle' END,'processed',n,'changed',changes,'cache_keys_seen',seen,
  'lock_waits',(SELECT count(*) FROM pg_stat_activity WHERE wait_event_type='Lock' AND pid<>pg_backend_pid()));
END $function$;

DO $cron$
DECLARE j bigint;
BEGIN
  IF to_regnamespace('cron') IS NULL THEN RAISE NOTICE 'pg_cron not installed; job taxonomy-replay-by-vehicle-id not scheduled'; RETURN; END IF;
  SELECT jobid INTO j FROM cron.job WHERE jobname = 'taxonomy-replay-by-vehicle-id';
  IF j IS NULL THEN
    PERFORM cron.schedule('taxonomy-replay-by-vehicle-id', '5-59/10 * * * *', $cmd$SET statement_timeout='30s'; SELECT public.seed_vehicle_taxonomy_by_vehicle_id(500);$cmd$);
  ELSIF EXISTS (SELECT 1 FROM cron.job WHERE jobid = j AND (schedule IS DISTINCT FROM '5-59/10 * * * *' OR replace(command, E'\r', '') IS DISTINCT FROM $cmd$SET statement_timeout='30s'; SELECT public.seed_vehicle_taxonomy_by_vehicle_id(500);$cmd$)) THEN
    PERFORM cron.alter_job(j, schedule := '5-59/10 * * * *', command := $cmd$SET statement_timeout='30s'; SELECT public.seed_vehicle_taxonomy_by_vehicle_id(500);$cmd$);
  END IF;
END
$cron$;

DO $cron$
DECLARE j bigint;
BEGIN
  IF to_regnamespace('cron') IS NULL THEN RAISE NOTICE 'pg_cron not installed; job drain-vehicle-taxonomy not scheduled'; RETURN; END IF;
  SELECT jobid INTO j FROM cron.job WHERE jobname = 'drain-vehicle-taxonomy';
  IF j IS NULL THEN
    PERFORM cron.schedule('drain-vehicle-taxonomy', '1-59/2 * * * *', $cmd$SET statement_timeout='40s'; SET lock_timeout='500ms'; SELECT pg_sleep(20); SELECT public.drain_vehicle_taxonomy_queue();$cmd$);
  ELSIF EXISTS (SELECT 1 FROM cron.job WHERE jobid = j AND (schedule IS DISTINCT FROM '1-59/2 * * * *' OR replace(command, E'\r', '') IS DISTINCT FROM $cmd$SET statement_timeout='40s'; SET lock_timeout='500ms'; SELECT pg_sleep(20); SELECT public.drain_vehicle_taxonomy_queue();$cmd$)) THEN
    PERFORM cron.alter_job(j, schedule := '1-59/2 * * * *', command := $cmd$SET statement_timeout='40s'; SET lock_timeout='500ms'; SELECT pg_sleep(20); SELECT public.drain_vehicle_taxonomy_queue();$cmd$);
  END IF;
END
$cron$;

COMMIT;

-- Reverse only 20261213065524. Run between invocations after confirming the
-- named job is idle. Leave #4804, input cursors and published windows intact.
-- The private stage contains the entire previous refold body, with three
-- conditional calls. Undo those and the board predicate, then verify both
-- previous body hashes before committing any change. Never rerun old seed SQL.
-- The scheduler owner can SELECT cron.job and use cron.alter_job, but
-- has no table UPDATE privilege. Refuse concurrent job edits at write time.
BEGIN ISOLATION LEVEL REPEATABLE READ;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '2s';

DO $restore$
DECLARE
  job cron.job%ROWTYPE;
  fold regprocedure := 'public.classified_asks_live_refold()'::regprocedure;
  board regprocedure := 'public.classified_ask_board(integer,double precision,double precision,integer,integer,text,text,integer,integer,text[],text[],timestamptz,uuid,timestamptz,smallint)'::regprocedure;
  stage regprocedure := 'public.classified_asks_live_refold_stage(boolean)'::regprocedure;
  cmd constant text := $job$SET client_min_messages = error; SET statement_timeout = '50s'; SET lock_timeout = '5s'; SELECT public.classified_asks_live_refold()$job$;
  refresh constant text := 'v_pop := public.classified_ask_board_population_refresh();';
  extra constant text := $fresh$
    AND EXISTS (SELECT FROM public.platform_config state
                WHERE state.config_key = 'classified_asks_live_fold_state'
                  AND state.updated_at <= p.as_of)$fresh$;
  src text;
BEGIN
  IF NOT pg_try_advisory_xact_lock(hashtext('classified_asks_live_refold')) THEN
    RAISE EXCEPTION 'Classified job busy';
  END IF;
  SELECT * INTO STRICT job FROM cron.job WHERE jobname = 'classified-asks-live-fold';
  SELECT prosrc INTO STRICT src FROM pg_proc WHERE oid=stage AND NOT prosecdef;
  IF md5(job.command) IS DISTINCT FROM 'c4ce208c08b58170a0640cc1018ce16e'
     OR md5(src) IS DISTINCT FROM 'bddc299fb30124ba8f5ba8b4bb8c9150'
     OR NOT EXISTS (SELECT FROM pg_proc WHERE oid=fold AND prosecdef
                    AND md5(prosrc)='20e4e0096d89f53e8d021e8e43fea45c')
     OR NOT EXISTS (SELECT FROM pg_proc WHERE oid=board AND NOT prosecdef AND provolatile='s'
                    AND md5(prosrc)='f00dc7bb30d057b97329e2f023d2f58f') THEN
    RAISE EXCEPTION 'Classified command or function changed since split';
  END IF;
  EXECUTE format('CREATE OR REPLACE FUNCTION public.classified_asks_live_refold()
    RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS %L',
    replace(src,'IF p_inline THEN ' || refresh || ' END IF;',refresh));
  EXECUTE replace(pg_get_functiondef(board),extra,'');
  PERFORM cron.alter_job(job.jobid, command := cmd);
  IF NOT EXISTS (SELECT FROM pg_proc WHERE oid=fold AND md5(prosrc)='209bc613c8829c55612bf7091467a667')
     OR NOT EXISTS (SELECT FROM pg_proc WHERE oid=board AND md5(prosrc)='a09d2596cfa2664f1baea640d668b821')
     OR NOT EXISTS (SELECT FROM cron.job j WHERE j.jobid=job.jobid AND j.command=cmd) THEN
    RAISE EXCEPTION 'Could not restore pre-split classified readers and command';
  END IF;
  DROP FUNCTION public.classified_asks_live_refold_stage(boolean);
END
$restore$;
COMMIT;

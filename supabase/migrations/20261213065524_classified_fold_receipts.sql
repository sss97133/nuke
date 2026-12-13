-- PostgreSQL 17, libpq pg_cron. One scheduled command, same phase and limits.
-- Commit the cursor with its fold. Publish all populations separately, within
-- the remaining budget. A failure still reaches cron and keeps the old windows.
-- Requires the phase change in 20261213051647 and the reader in 20261213055200.
-- Revert with supabase/rollbacks/20261213065524_classified_fold_receipts_down.sql.
-- Contract: python3 scripts/ci/test-classified-fold-receipts.py
-- The scheduler owner can SELECT cron.job and use cron.alter_job, but
-- has no table UPDATE privilege. Refuse concurrent job edits at write time.
BEGIN ISOLATION LEVEL REPEATABLE READ;
SET LOCAL statement_timeout = '9s';
SET LOCAL lock_timeout = '2s';

DO $patch$
DECLARE
  job cron.job%ROWTYPE;
  fold regprocedure := 'public.classified_asks_live_refold()'::regprocedure;
  board regprocedure := 'public.classified_ask_board(integer,double precision,double precision,integer,integer,text,text,integer,integer,text[],text[],timestamptz,uuid,timestamptz,smallint)'::regprocedure;
  src text;
  refresh constant text := 'v_pop := public.classified_ask_board_population_refresh();';
  gate constant text := 'p.as_of > now() - interval ''15 minutes''';
  -- pg_cron submits one Simple Query message. statement_timestamp() spans
  -- both transactions. statement_timeout is armed per statement, so set the
  -- remainder BEFORE starting the second stage, never inside its DO block.
  cmd constant text := $job$BEGIN;
SET client_min_messages = error;
SET statement_timeout = '50s';
SET lock_timeout = '5s';
SELECT set_config('nuke.classified_refresh_due',
  (public.classified_asks_live_refold_stage(false) ? 'population_windows')::text, false);
COMMIT;
SELECT set_config('statement_timeout',
  greatest(1, floor(1000 * extract(epoch FROM
    statement_timestamp() + interval '50 seconds' - clock_timestamp()))::int)::text || 'ms', false);
DO $publish$
BEGIN
  IF current_setting('nuke.classified_refresh_due')::boolean THEN
    IF clock_timestamp() >= statement_timestamp() + interval '50 seconds' THEN
      RAISE EXCEPTION 'No classified population budget left' USING ERRCODE = '57014';
    END IF;
    -- The prior transaction released its lock. Refuse an intervening fold
    -- instead of publishing with this command's earlier transaction clock.
    IF NOT pg_try_advisory_xact_lock(hashtext('classified_asks_live_refold')) THEN
      RAISE EXCEPTION 'Classified fold busy before population';
    END IF;
    -- Read committed takes a fresh snapshot after acquiring the lock.
    IF NOT EXISTS (SELECT FROM public.platform_config
         WHERE config_key = 'classified_asks_live_fold_state' AND updated_at = statement_timestamp()) THEN
      RAISE EXCEPTION 'Classified fold superseded before population';
    END IF;
    PERFORM public.classified_ask_board_population_refresh();
  END IF;
END
$publish$;$job$;
BEGIN
  SELECT * INTO STRICT job FROM cron.job WHERE jobname = 'classified-asks-live-fold';
  IF job.schedule IS DISTINCT FROM '7-59/10 * * * *' OR job.username IS DISTINCT FROM 'postgres'
     OR coalesce(current_setting('cron.use_background_workers', true),'off') <> 'off'
     OR NOT EXISTS (SELECT FROM pg_proc WHERE oid='public.classified_ask_board_population_refresh()'::regprocedure
                    AND md5(prosrc)='a2ed8bc63c3685303ca0ee189fe27fee') THEN
    RAISE EXCEPTION 'Check classified phase, runner and population contract';
  END IF;
  IF job.command = cmd THEN
    IF NOT EXISTS (SELECT FROM pg_proc WHERE oid=board AND md5(prosrc)='f00dc7bb30d057b97329e2f023d2f58f')
       OR NOT EXISTS (SELECT FROM pg_proc WHERE oid=fold AND md5(prosrc)='20e4e0096d89f53e8d021e8e43fea45c')
       OR NOT EXISTS (SELECT FROM pg_proc WHERE oid='public.classified_asks_live_refold_stage(boolean)'::regprocedure
                      AND md5(prosrc)='bddc299fb30124ba8f5ba8b4bb8c9150' AND NOT prosecdef) THEN
      RAISE EXCEPTION 'Classified receipt contract drifted';
    END IF;
    RETURN;
  END IF;
  SELECT prosrc INTO src FROM pg_proc WHERE oid=fold AND prosecdef AND provolatile='v'
    AND proconfig=ARRAY['search_path=public, pg_temp'] AND pg_get_userbyid(proowner)='postgres';
  IF md5(job.command) IS DISTINCT FROM '40178cc4bc2c34abe53fe7d5757e46e6'
     OR md5(src) IS DISTINCT FROM '209bc613c8829c55612bf7091467a667'
     OR NOT EXISTS (SELECT FROM pg_proc WHERE oid=board AND md5(prosrc)='a09d2596cfa2664f1baea640d668b821'
                    AND NOT prosecdef AND provolatile='s') THEN
    RAISE EXCEPTION 'Check classified job, fold or board before splitting';
  END IF;

  -- One implementation. Preserve all three refresh sites for existing direct
  -- callers. Only the scheduled owner can request the separate transaction.
  EXECUTE format('CREATE FUNCTION public.classified_asks_live_refold_stage(p_inline boolean)
    RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = public, pg_temp AS %L',
    replace(src,refresh,'IF p_inline THEN ' || refresh || ' END IF;'));
  REVOKE ALL ON FUNCTION public.classified_asks_live_refold_stage(boolean)
    FROM PUBLIC, anon, authenticated, service_role;
  CREATE OR REPLACE FUNCTION public.classified_asks_live_refold()
  RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp
  AS $wrapper$
  BEGIN
    RETURN public.classified_asks_live_refold_stage(true);
  END
  $wrapper$;

  -- A recently published window can still predate committed removals. Check
  -- the fold state in the same STABLE snapshot as the page and use #4790's
  -- one-pass fallback in the gap. Never touch the previous population clock.
  EXECUTE replace(pg_get_functiondef(board), gate, gate || $fresh$
    AND EXISTS (SELECT FROM public.platform_config state
                WHERE state.config_key = 'classified_asks_live_fold_state'
                  AND state.updated_at <= p.as_of)$fresh$);
  PERFORM cron.alter_job(job.jobid, command := cmd);
END
$patch$;
COMMIT;

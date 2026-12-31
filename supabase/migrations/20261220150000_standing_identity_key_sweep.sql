-- data-backfill 2026-12-20: the identity keying walker becomes a standing fold, not a hand run.
-- Defect: key_auction_event_identities (20261006213000) had no scheduled writer; it ran once by hand in October.
-- Lots written by a writer that bypassed the insert trigger, or whose handle arrived before the identity row existed
-- without the arrival trigger catching it (100-lot cap), stayed open forever.
-- Fix: standing_sweep_cursors holds a sweep's position; key_auction_event_identities_tick advances one walker step per
-- run and wraps to block 0 at the end, so every lot is revisited each pass. Revert: unschedule the job, drop the tick.
SET lock_timeout = '3s';
SET statement_timeout = '110s';

CREATE TABLE IF NOT EXISTS public.standing_sweep_cursors (
  sweep       text PRIMARY KEY,
  next_block  bigint NOT NULL DEFAULT 0,
  passes      integer NOT NULL DEFAULT 0,
  last_result jsonb,
  updated_at  timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE public.standing_sweep_cursors IS 'One row per standing sweep (a fold that walks a whole table repeatedly): where it resumes, how many full passes it finished, and its last step result. Added 2026-12-20 (data-backfill).';
COMMENT ON COLUMN public.standing_sweep_cursors.sweep IS 'Sweep name, equal to its cron jobname.';
COMMENT ON COLUMN public.standing_sweep_cursors.next_block IS 'Heap block (ctid page) the next step starts at.';
COMMENT ON COLUMN public.standing_sweep_cursors.passes IS 'Completed full passes over the table.';
COMMENT ON COLUMN public.standing_sweep_cursors.last_result IS 'jsonb the last step returned.';
COMMENT ON COLUMN public.standing_sweep_cursors.updated_at IS 'When the last step ran.';

CREATE OR REPLACE FUNCTION public.key_auction_event_identities_tick(p_batch integer DEFAULT 12000)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public','pg_temp'
AS $function$
DECLARE c_sweep constant text := 'key-auction-event-identities'; v_from bigint; v_res jsonb;
BEGIN
  IF NOT pg_try_advisory_xact_lock(hashtext(c_sweep)) THEN RETURN jsonb_build_object('skipped','locked'); END IF;
  INSERT INTO public.standing_sweep_cursors(sweep) VALUES (c_sweep) ON CONFLICT DO NOTHING;
  SELECT next_block INTO v_from FROM public.standing_sweep_cursors WHERE sweep = c_sweep FOR UPDATE;
  v_res := public.key_auction_event_identities(p_batch, v_from);
  UPDATE public.standing_sweep_cursors
     SET next_block = CASE WHEN (v_res->>'done')::boolean THEN 0 ELSE (v_res->>'next_block')::bigint END,
         passes = passes + CASE WHEN (v_res->>'done')::boolean THEN 1 ELSE 0 END,
         last_result = v_res, updated_at = now()
   WHERE sweep = c_sweep;
  RETURN v_res;
END $function$;
COMMENT ON FUNCTION public.key_auction_event_identities_tick(integer) IS 'Standing step of key_auction_event_identities: resumes at standing_sweep_cursors, wraps at the end of auction_events. Scheduled as cron key-auction-event-identities (2026-12-20).';

SELECT cron.schedule('key-auction-event-identities', '* * * * *',
  $$SET client_min_messages = error; SET statement_timeout = '50s'; SET lock_timeout = '5s'; SELECT public.key_auction_event_identities_tick(12000);$$);
SELECT public.job_registry_register('key-auction-event-identities', 'data-backfill',
  'Keys auction_events seller and winning bidder to external_identities for every source in auction_source_identity_platforms; standing sweep over the whole table.',
  50000, 60, 0.2, interval '1 hour', 0.05, 'measured 2026-12-20: 12k-row step 5-30 s', 'data-backfill thread', false, 3,
  'supabase/migrations/20261220150000_standing_identity_key_sweep.sql');

REVOKE ALL ON FUNCTION public.key_auction_event_identities_tick(integer) FROM PUBLIC, anon, authenticated, service_role;

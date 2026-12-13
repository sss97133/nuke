-- get_make_model_terminal: visitors read a stored answer per cohort; a job recomputes it.
--
-- WHY. The anon RPC get_make_model_terminal is the largest single reader of the disk: 1,028,723 calls since
-- 2026-12-08 (pg_stat_statements queryid -7788076810026910190, about 4 a second on 2026-12-13), 138M blocks read,
-- 9.0% of all reads. Caller: nuke_frontend/middleware.ts, once per /vehicle/<id> and /cohort HTML render (the
-- response is not edge-cached). Only 501 cohorts exist (make_model_profiles); a resolved call assembles the whole
-- envelope from vehicle_events every time: 35,285-90,707 buffers, up to 25 s cold, a 425 KB answer.
-- 20261213082000 made the assembly cheaper; it is still paid per call.
-- WHAT.
--   1. make_model_terminal_snapshot: one row per cohort (subject_id), the visitor's envelope and when it was assembled.
--   2. get_make_model_terminal, after it has resolved the cohort: a caller that is not the service role gets the
--      stored envelope when there is one (its 'cohort' block restated from the caller's arguments, plus
--      'assembled_at'). No stored row, the service role, or the refresh itself: assembled inline as before.
--      A stale row is served rather than assembled inline; staleness is the job's to fix and is readable below.
--   3. make_model_terminal_snapshot_refresh(max, budget_s): re-assembles, as a visitor, the cohorts with no row or
--      a row older than 6 hours, oldest first, inside a time budget. A cancelled or failed cohort is recorded on its
--      row and does not undo the others.
--   4. job make-model-terminal-snapshot, every 10 minutes: 501 cohorts x 4 a day = about 2,000 assemblies a day
--      in place of one per resolved render.
-- Freshness: SELECT count(*) FILTER (WHERE computed_at < now() - interval '12 hours'), min(computed_at)
--            FROM make_model_terminal_snapshot;
-- Reversal: cron.unschedule('make-model-terminal-snapshot'); TRUNCATE make_model_terminal_snapshot (the function
-- then assembles inline again).

BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

CREATE TABLE IF NOT EXISTS public.make_model_terminal_snapshot (
  subject_id   uuid PRIMARY KEY REFERENCES public.make_model_profiles(subject_id) ON DELETE CASCADE,
  payload      jsonb,
  computed_at  timestamptz,
  compute_ms   integer,
  attempted_at timestamptz NOT NULL DEFAULT now(),
  last_error   text
);
COMMENT ON TABLE public.make_model_terminal_snapshot IS
  'The visitor envelope of get_make_model_terminal per cohort, re-assembled by make_model_terminal_snapshot_refresh (job make-model-terminal-snapshot). payload NULL = never assembled; last_error = why the last try failed. 20261213083100.';
ALTER TABLE public.make_model_terminal_snapshot ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.make_model_terminal_snapshot FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.make_model_terminal_snapshot TO service_role;

DO $patch$
DECLARE
  def text := pg_get_functiondef('public.get_make_model_terminal(text,text,integer,text)'::regprocedure);
  old_text text; new_text text; n int;
BEGIN
  IF position('terminal_snapshot_v1' in def) > 0 THEN
    RETURN;
  END IF;
  old_text := $old$  SELECT array_agg(cm.vehicle_id) INTO v_ids
  FROM public.cohort_members_public(v_subject) cm;
$old$;
  new_text := $new$  -- terminal_snapshot_v1: a visitor reads the stored envelope; the service role and the refresh assemble it.
  IF coalesce(auth.role(), 'service_role') <> 'service_role'
     AND coalesce(current_setting('app.terminal_recompute', true), '') <> '1' THEN
    DECLARE v_snap jsonb; v_at timestamptz;
    BEGIN
      SELECT s.payload, s.computed_at INTO v_snap, v_at
        FROM public.make_model_terminal_snapshot s WHERE s.subject_id = v_subject AND s.payload IS NOT NULL;
      IF v_snap IS NOT NULL THEN
        RETURN v_snap || jsonb_build_object(
          'cohort', jsonb_build_object('make', p_make, 'model', COALESCE(v_canon_model, p_model), 'year', p_year, 'grain', p_grain),
          'assembled_at', v_at);
      END IF;
    END;
  END IF;

$new$ || old_text;
  n := (length(def) - length(replace(def, old_text, ''))) / length(old_text);
  IF n <> 1 THEN
    RAISE EXCEPTION 'get_make_model_terminal anchor drifted: the cohort membership read (found % times)', n;
  END IF;
  EXECUTE replace(def, old_text, new_text);
END
$patch$;

CREATE OR REPLACE FUNCTION public.make_model_terminal_snapshot_refresh(p_max integer DEFAULT 40, p_budget_s integer DEFAULT 20)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  r record; v jsonb; t0 timestamptz := clock_timestamp(); t1 timestamptz;
  n_ok int := 0; n_fail int := 0; v_err text;
BEGIN
  -- assembled as a visitor (no service-only cited fields), and never answered from the stored row
  PERFORM set_config('request.jwt.claim.role', 'anon', true);
  PERFORM set_config('app.terminal_recompute', '1', true);
  FOR r IN
    SELECT p.subject_id, p.canonical_make, p.canonical_model, p.year, p.grain
      FROM public.make_model_profiles p
      LEFT JOIN public.make_model_terminal_snapshot s ON s.subject_id = p.subject_id
     WHERE s.subject_id IS NULL OR s.attempted_at < now() - interval '6 hours'
     ORDER BY s.attempted_at NULLS FIRST, p.subject_id
     LIMIT greatest(coalesce(p_max, 0), 0)
  LOOP
    EXIT WHEN clock_timestamp() - t0 > make_interval(secs => greatest(coalesce(p_budget_s, 0), 0));
    t1 := clock_timestamp();
    v_err := NULL;
    BEGIN
      v := public.get_make_model_terminal(r.canonical_make, r.canonical_model, r.year, r.grain);
      IF v ->> 'resolved' IS DISTINCT FROM 'true' OR (v ->> 'subject_id') IS DISTINCT FROM r.subject_id::text THEN
        v_err := 'its own make, model, year and grain resolve to ' || coalesce(v ->> 'subject_id', 'no cohort');
      END IF;
    EXCEPTION
      WHEN query_canceled THEN v_err := 'cancelled after ' || round(extract(epoch FROM clock_timestamp() - t1)) || ' s';
      WHEN OTHERS THEN v_err := left(SQLERRM, 300);
    END;
    IF v_err IS NULL THEN
      INSERT INTO public.make_model_terminal_snapshot AS s (subject_id, payload, computed_at, compute_ms, attempted_at, last_error)
      VALUES (r.subject_id, v, now(), (extract(epoch FROM clock_timestamp() - t1) * 1000)::int, now(), NULL)
      ON CONFLICT (subject_id) DO UPDATE
        SET payload = EXCLUDED.payload, computed_at = EXCLUDED.computed_at, compute_ms = EXCLUDED.compute_ms,
            attempted_at = EXCLUDED.attempted_at, last_error = NULL;
      n_ok := n_ok + 1;
    ELSE
      INSERT INTO public.make_model_terminal_snapshot AS s (subject_id, attempted_at, last_error)
      VALUES (r.subject_id, now(), v_err)
      ON CONFLICT (subject_id) DO UPDATE SET attempted_at = EXCLUDED.attempted_at, last_error = EXCLUDED.last_error;
      n_fail := n_fail + 1;
      -- a cancel has spent this statement's timer: stop here, the rows above are kept
      EXIT WHEN v_err LIKE 'cancelled%';
    END IF;
  END LOOP;
  RETURN jsonb_build_object('assembled', n_ok, 'failed', n_fail,
                            'seconds', round(extract(epoch FROM clock_timestamp() - t0)::numeric, 1));
END
$fn$;

COMMENT ON FUNCTION public.make_model_terminal_snapshot_refresh(integer, integer) IS
  'Re-assembles the visitor envelope of up to p_max cohorts whose stored row is missing or older than 6 hours, oldest first, inside p_budget_s seconds. Job make-model-terminal-snapshot. 20261213083100.';
REVOKE ALL ON FUNCTION public.make_model_terminal_snapshot_refresh(integer, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.make_model_terminal_snapshot_refresh(integer, integer) TO service_role;

DO $job$
BEGIN
  PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'make-model-terminal-snapshot';
  PERFORM cron.schedule('make-model-terminal-snapshot', '4-59/10 * * * *',
    $cmd$SET client_min_messages = error; SET statement_timeout = '55s'; SET lock_timeout = '5s'; SELECT public.make_model_terminal_snapshot_refresh(40, 20);$cmd$);
END
$job$;

COMMIT;

-- retained_listing_follow_tick: wait out the top-of-minute burst instead of giving the run up.
--
-- Live since 2026-12-23 04:16Z, the cron job retained-listing-follow "succeeded" in 0.1 s on every run and moved nothing. Its load guard read
-- pg_stat_activity once, in the second when every other job starts (about 35 job starts a minute, whatever the minute), and counted any
-- session waiting on any lock, including Supabase's own realtime replication-slot session (transactionid wait, minutes long, not on a table).
-- The same tick called off the minute mark moved claims at once, so the fold is right and only the guard starved it.
--   1. retained_listing_follow_busy(): more than 8 active clients, or a session waiting on a lock, Supabase's own aside.
--   2. The tick polls that for up to 3 s, then pauses. Wait plus budget stays under the 10 s role timeout.
--   3. A new merge that has waited over an hour gets one second of work even under load, so the queue cannot starve without anyone seeing.
-- Tables touched: none. One new function, one replaced; the cron job and its schedule stay.

DO $guard$
DECLARE live text := pg_get_functiondef('public.retained_listing_follow_tick(integer)'::regprocedure);
BEGIN
  IF md5(live) <> 'e860a4475a7d3a993faa7074f9ea4749' AND live NOT LIKE '%retained_listing_follow_busy%' THEN
    RAISE EXCEPTION 'retained_listing_follow_tick changed since 2026-12-23 (md5 %): rebuild this body on the live one', md5(live);
  END IF;
END
$guard$;

SET lock_timeout = '3s';
SET statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.retained_listing_follow_busy()
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  PERFORM pg_catalog.pg_stat_clear_snapshot();   -- pg_stat_activity is otherwise read once per transaction
  RETURN (SELECT count(*) FILTER (WHERE state = 'active' AND backend_type = 'client backend') > 8
              OR coalesce(bool_or(wait_event_type = 'Lock' AND usename IS DISTINCT FROM 'supabase_admin'), false)
            FROM pg_catalog.pg_stat_activity WHERE pid <> pg_catalog.pg_backend_pid());
END
$function$;
COMMENT ON FUNCTION public.retained_listing_follow_busy() IS
  'True while the database is too busy for retained_listing_follow_tick: over 8 active clients, or a session (other than Supabase''s own) waiting on a lock.';

CREATE OR REPLACE FUNCTION public.retained_listing_follow_tick(p_budget_ms integer DEFAULT 5000)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
 SET lock_timeout TO '1s'
AS $function$
DECLARE
  t0 timestamptz := clock_timestamp(); w interval := make_interval(secs => least(3000, 9000 - p_budget_ms) / 1000.0); v_overdue boolean := false;
  q public.retained_listing_follow_queue%ROWTYPE;
  r jsonb; n integer := 0; v_moved integer := 0; v_refused integer := 0; v_held integer := 0; v_errors integer := 0;
BEGIN
  IF p_budget_ms IS NULL OR p_budget_ms NOT BETWEEN 100 AND 7000 THEN
    RAISE EXCEPTION 'retained_listing_follow_tick: budget 100..7000 ms' USING ERRCODE = '22023';
  END IF;
  -- About 35 jobs start in the same second of every minute; wait up to 3 s for that burst to pass before giving the run up.
  WHILE public.retained_listing_follow_busy() LOOP
    IF clock_timestamp() >= t0 + w THEN
      -- a new merge never waits more than an hour for a quiet moment: one second of work, under this function's 1 s lock_timeout
      v_overdue := EXISTS (SELECT 1 FROM public.retained_listing_follow_queue
                            WHERE done_at IS NULL AND NOT backfill AND queued_at < now() - interval '1 hour');
      IF NOT v_overdue THEN RETURN jsonb_build_object('paused', 'load'); END IF;
      p_budget_ms := least(p_budget_ms, 1000);
      EXIT;
    END IF;
    PERFORM pg_catalog.pg_sleep(0.25);
  END LOOP;
  t0 := clock_timestamp();
  WHILE clock_timestamp() < t0 + make_interval(secs => p_budget_ms / 1000.0) LOOP
    SELECT * INTO q FROM public.retained_listing_follow_queue
     WHERE done_at IS NULL AND queued_at <= t0   -- a vehicle this tick put back waits for the next one
     ORDER BY backfill, queued_at, vehicle_id LIMIT 1 FOR UPDATE SKIP LOCKED;
    EXIT WHEN NOT FOUND;
    n := n + 1;
    BEGIN
      r := public.follow_retained_listing_source(q.vehicle_id, 40, t0 + make_interval(secs => p_budget_ms / 1000.0));   -- a larger vehicle comes back on the next pass
      UPDATE public.retained_listing_follow_queue
         SET moved = moved + (r ->> 'moved')::int, refused = (r ->> 'refused')::int, held = (r ->> 'held')::int,
             -- more to move: again on the next tick; more, but nothing moved (rows another session holds): three tries
             attempts = CASE WHEN (r ->> 'more')::boolean AND (r ->> 'moved')::int = 0 THEN least(q.attempts + 1, 3) ELSE 0 END,
             done_at = CASE WHEN (r ->> 'more')::boolean AND ((r ->> 'moved')::int > 0 OR q.attempts < 2) THEN NULL ELSE clock_timestamp() END,
             queued_at = CASE WHEN (r ->> 'more')::boolean THEN clock_timestamp() ELSE queued_at END, last_error = r ->> 'why'
       WHERE vehicle_id = q.vehicle_id;
      v_moved := v_moved + (r ->> 'moved')::int; v_refused := v_refused + (r ->> 'refused')::int; v_held := v_held + (r ->> 'held')::int;
    EXCEPTION WHEN query_canceled THEN RAISE;
      WHEN OTHERS THEN
        v_errors := v_errors + 1;
        UPDATE public.retained_listing_follow_queue
           SET attempts = least(q.attempts + 1, 3), last_error = left(SQLSTATE || ' ' || SQLERRM, 200), queued_at = clock_timestamp(),
               done_at = CASE WHEN q.attempts + 1 >= 3 THEN clock_timestamp() END
         WHERE vehicle_id = q.vehicle_id;
    END;
  END LOOP;
  RETURN jsonb_build_object('overdue', v_overdue, 'vehicles', n, 'moved', v_moved, 'refused', v_refused, 'held', v_held, 'errors', v_errors,
                            'ms', round(extract(epoch FROM clock_timestamp() - t0) * 1000));
END
$function$;

REVOKE ALL ON FUNCTION public.retained_listing_follow_busy(), public.retained_listing_follow_tick(integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.retained_listing_follow_busy(), public.retained_listing_follow_tick(integer) TO service_role;

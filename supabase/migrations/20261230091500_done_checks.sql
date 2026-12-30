-- What finished work left behind is counted every day, and rings when it stops going down.
--
-- WHY. On 2026-12-29, 28 random entries of the 247 logged as done since 12-01 were tested against production, twice. All 28 were true, and 8
-- of them had left something unfinished that the entry itself named: "772 rows left", "not yet seen", "pending". A log entry is read once.
-- Nothing counted those numbers again, so nobody owned them. gm_truck_acceptance_runs already does this for nine expectations of the owner
-- and one job; this is the same rule for any finished work, one row each.
--
-- WHAT.
--   done_checks            one row per thing that was said to be done: key, what will be true, and count_sql, one SELECT that returns left_n (how
--                          many rows still break it) and of_n. A row that reaches 0 stays: if it comes back, it rings again. closed_reason ends a
--                          row whose rest can never be done.
--   done_check_runs        one reading per row and day (the day of America/Los_Angeles, so the count runs when no auction closes).
--   v_done_checks          the state of each row: done, moving, stuck, not_counted, new, closed. It moved on a day it stood at 0, had fewer left
--                          than on each of the three days counted before, or had fewer left two days running (as gm_truck_acceptance_stall_fold).
--                          Stuck: something is left, it did not move at the last count and has not for stall_days.
--   done_checks_record()   counts what has not been counted today, each count in a read-only subtransaction, then opens or closes one episode per
--                          row in job_health_failures, 'item:<key>'. From there it is an alarm like any other: a ticket and the repair agent.
--   job done-checks        hourly; after the first run of the day it finds nothing to count. A count cut off by the time limit does not hold up
--                          the others: they go in the next hour.
-- Not stack_needs: that is what a registered question of the model sits on, counted by layer and kind. Not v_job_health: that is whether a job's
-- own output is right. Not vehicle_parse_defect_daily: that gauges six kinds of parsing error over all cars and rings for none. This is whether a
-- piece of work that ended is still true.
-- The first four rows were counted on production before this was written; the numbers are not here, the first run stores them.
-- Tables written: the two above, job_health_failures, job_assay_readings, job_health_alarm_rules, job_run_streak_rules, job_registry (1 row each).
-- Contract: supabase/sql/test_done_checks.sql. Undo: supabase/rollbacks/20261230091500_done_checks_down.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

CREATE TABLE IF NOT EXISTS public.done_checks (
  key           text PRIMARY KEY CHECK (key ~ '^[a-z0-9]+(-[a-z0-9]+){1,8}$'),
  expectation   text NOT NULL CHECK (length(btrim(expectation)) BETWEEN 12 AND 200),
  count_sql     text NOT NULL CHECK (count_sql ~* '^\s*(select|with)\s' AND position(';' in count_sql) = 0),
  said_done_in  text NOT NULL CHECK (length(btrim(said_done_in)) >= 3),
  stall_days    integer NOT NULL DEFAULT 3 CHECK (stall_days BETWEEN 0 AND 30),
  added_at      timestamptz NOT NULL DEFAULT now(),
  closed_at     timestamptz,
  closed_reason text CHECK (length(btrim(closed_reason)) >= 20),
  CHECK ((closed_at IS NULL) = (closed_reason IS NULL))
);
COMMENT ON TABLE public.done_checks IS
  'One row per thing that was said to be done. count_sql is one SELECT returning left_n (rows that still break it) and of_n; done_checks_record() runs it once a day as the owner, read only. Rows come by migration. State: v_done_checks.';
COMMENT ON COLUMN public.done_checks.key IS 'Short name; the alarm and its public ticket carry it, so it must not name a person or say where private data can be read.';
COMMENT ON COLUMN public.done_checks.expectation IS 'What is true when it is finished, in the words of someone using Nuke.';
COMMENT ON COLUMN public.done_checks.said_done_in IS 'Where it was said to be done: the pull request or the DONE.md entry.';
COMMENT ON COLUMN public.done_checks.stall_days IS 'Rings when something is left and it has not moved for this many days. 0: rings on the first count, and on any day it does not move, for work nobody is on.';
COMMENT ON COLUMN public.done_checks.closed_reason IS 'Why what is left can never be done. Closing a row to stop its alarm is not a reason.';

CREATE TABLE IF NOT EXISTS public.done_check_runs (
  key         text NOT NULL REFERENCES public.done_checks (key),
  run_day     date NOT NULL,
  left_n      bigint CHECK (left_n >= 0),
  of_n        bigint,
  error       text,
  ms          integer NOT NULL,
  measured_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (key, run_day),
  CHECK ((left_n IS NULL) = (error IS NOT NULL))
);
COMMENT ON TABLE public.done_check_runs IS 'One reading of a done_checks row per day (America/Los_Angeles). Written only by done_checks_record().';

ALTER TABLE public.done_checks ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.done_check_runs ENABLE ROW LEVEL SECURITY;
-- count_sql runs as the owner, so only a migration writes it.
REVOKE ALL ON public.done_checks, public.done_check_runs FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.done_checks, public.done_check_runs TO service_role;

CREATE OR REPLACE VIEW public.v_done_checks WITH (security_invoker = true) AS
WITH today AS (SELECT (now() AT TIME ZONE 'America/Los_Angeles')::date AS day),
days AS (
  SELECT u.*, min(u.left_n) OVER three AS left_then, lag(u.left_n) OVER run AS left_1, lag(u.left_n, 2) OVER run AS left_2,
         row_number() OVER (PARTITION BY u.key ORDER BY u.run_day DESC) AS back
    FROM public.done_check_runs u CROSS JOIN today t
   WHERE u.run_day > t.day - 90
  WINDOW run AS (PARTITION BY u.key ORDER BY u.run_day), three AS (run ROWS BETWEEN 3 PRECEDING AND 1 PRECEDING)
), k AS (
  SELECT d.key, max(d.run_day) AS last_day, bool_and(d.left_n IS NULL) FILTER (WHERE d.back <= 2) AS uncounted,
         max(d.run_day) FILTER (WHERE m.yes) AS moved_day, min(d.run_day) AS first_day,
         coalesce(max(d.measured_at) FILTER (WHERE m.yes), min(d.measured_at)) AS moved_at,
         (array_agg(d.left_n ORDER BY d.run_day DESC) FILTER (WHERE d.left_n IS NOT NULL))[1] AS left_n,
         (array_agg(d.of_n ORDER BY d.run_day DESC) FILTER (WHERE d.left_n IS NOT NULL))[1] AS of_n,
         (array_agg(d.left_n ORDER BY d.run_day) FILTER (WHERE d.left_n IS NOT NULL))[1] AS first_left_n,
         max(d.measured_at) AS counted_at, (array_agg(d.error ORDER BY d.run_day DESC))[1] AS error
    FROM days d
   CROSS JOIN LATERAL (SELECT d.left_n = 0 OR d.left_n < d.left_then OR (d.left_n < d.left_1 AND d.left_1 < d.left_2) AS yes) m
   GROUP BY d.key
)
SELECT c.key, c.expectation,
       CASE WHEN c.closed_at IS NOT NULL THEN 'closed'
            WHEN k.key IS NULL THEN CASE WHEN c.added_at < now() - interval '1 day' THEN 'not_counted' ELSE 'new' END
            WHEN k.uncounted OR k.last_day < t.day - 1 THEN 'not_counted'
            WHEN k.left_n = 0 THEN 'done'
            WHEN k.moved_day = k.last_day OR k.last_day - coalesce(k.moved_day, k.first_day) < c.stall_days THEN 'moving'
            ELSE 'stuck' END AS state,
       k.left_n, k.of_n, k.first_left_n, k.last_day - coalesce(k.moved_day, k.first_day) AS days_stalled, k.counted_at, coalesce(k.moved_at, c.added_at) AS moved_at,
       k.error, c.said_done_in, c.stall_days, c.count_sql, c.added_at, c.closed_reason
  FROM public.done_checks c CROSS JOIN today t LEFT JOIN k ON k.key = c.key;
COMMENT ON VIEW public.v_done_checks IS
  'What was said to be done and what is left of it today: done (nothing left), moving, stuck (left and not moving), not_counted, new, closed. first_left_n is the oldest count of the last 90 days.';
REVOKE ALL ON public.v_done_checks FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.v_done_checks TO service_role;

CREATE OR REPLACE FUNCTION public.done_checks_record()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  c_job constant text := 'done-checks';
  v_day date := (now() AT TIME ZONE 'America/Los_Angeles')::date;
  v_t0 timestamptz := clock_timestamp();
  c record; v_t timestamptz; v_left bigint; v_of bigint; v_err text; v_cut boolean := false; v_counted int := 0;
  v_reading jsonb; v_bad boolean; v_items int := 0; v_left_open int := 0; v_ring int := 0; v_at timestamptz;
BEGIN
  FOR c IN SELECT d.key, d.count_sql FROM public.done_checks d
            WHERE d.closed_at IS NULL AND NOT EXISTS (SELECT 1 FROM public.done_check_runs u WHERE u.key = d.key AND u.run_day = v_day)
            ORDER BY (SELECT max(u.measured_at) FROM public.done_check_runs u WHERE u.key = d.key) NULLS FIRST, d.key
  LOOP
    EXIT WHEN v_cut OR clock_timestamp() - v_t0 > interval '15 seconds';   -- the next hour takes the rest
    v_t := clock_timestamp(); v_left := NULL; v_of := NULL; v_err := NULL;
    BEGIN
      PERFORM set_config('transaction_read_only', 'on', true);             -- until this block ends
      EXECUTE 'SELECT x.left_n::bigint, x.of_n::bigint FROM (' || c.count_sql || E'\n) x' INTO STRICT v_left, v_of;
      IF v_left IS NULL THEN v_err := 'the count is empty'; END IF;
    EXCEPTION
      WHEN query_canceled THEN v_left := NULL; v_err := 'cut off by the time limit'; v_cut := true;
      WHEN OTHERS THEN v_left := NULL; v_err := left(SQLSTATE || ' ' || SQLERRM, 200);
    END;
    INSERT INTO public.done_check_runs (key, run_day, left_n, of_n, error, ms)
    VALUES (c.key, v_day, v_left, v_of, v_err, (extract(epoch FROM clock_timestamp() - v_t) * 1000)::int);
    v_counted := v_counted + 1;
  END LOOP;

  FOR c IN SELECT * FROM public.v_done_checks WHERE state <> 'new' ORDER BY key LOOP
    v_bad := c.state IN ('stuck', 'not_counted');
    v_reading := jsonb_strip_nulls(jsonb_build_object('status', CASE WHEN v_bad THEN 'failed' ELSE 'passed' END, 'reason', c.state,
      'expectation', c.expectation, 'left_n', c.left_n, 'of_n', c.of_n, 'days_stalled', c.days_stalled, 'said_done_in', c.said_done_in,
      'error', c.error, 'count_sql', left(c.count_sql, 900), 'checked_at', c.counted_at));
    -- Dated from when it last moved.
    IF v_bad THEN PERFORM public.job_health_failure_step(c_job, 'item:' || c.key, true, c.moved_at, v_reading); END IF;
    PERFORM public.job_health_failure_step(c_job, 'item:' || c.key, v_bad, coalesce(c.counted_at, v_t0), v_reading);
    CONTINUE WHEN c.state = 'closed';
    v_items := v_items + 1; v_at := greatest(v_at, c.counted_at);
    v_left_open := v_left_open + (c.state <> 'done')::int; v_ring := v_ring + v_bad::int;
  END LOOP;
  v_reading := jsonb_build_object('status', CASE WHEN v_left_open = 0 THEN 'passed' ELSE 'partial' END, 'items', v_items,
                                  'unfinished', v_left_open, 'ringing', v_ring, 'counted_now', v_counted, 'checked_at', coalesce(v_at, v_t0));
  INSERT INTO public.job_assay_readings AS j (jobname, reading, assayed_at, elapsed_ms, attempted_at, refresh_every, fresh_for)
  VALUES (c_job, v_reading, coalesce(v_at, v_t0), (extract(epoch FROM clock_timestamp() - v_t0) * 1000)::int, v_t0, interval '1 day', interval '27 hours')
  ON CONFLICT (jobname) DO UPDATE SET reading = EXCLUDED.reading, assayed_at = EXCLUDED.assayed_at, elapsed_ms = EXCLUDED.elapsed_ms,
    attempted_at = EXCLUDED.attempted_at, attempt_error = NULL, refresh_every = EXCLUDED.refresh_every, fresh_for = EXCLUDED.fresh_for;
  RETURN v_reading;
END
$fn$;
REVOKE ALL ON FUNCTION public.done_checks_record() FROM PUBLIC, anon, authenticated, service_role;
COMMENT ON FUNCTION public.done_checks_record() IS
  'Counts each open done_checks row once a day, read only, and opens or closes its episode item:<key> in job_health_failures. Job done-checks.';

INSERT INTO public.done_checks (key, expectation, said_done_in, stall_days, count_sql) VALUES
  ('chassis-numbers-without-padding', 'No car carries a chassis number padded out with zeros.', '#5432; DONE.md 2026-12-24 [data]', 0,
   $q$SELECT count(*) FILTER (WHERE v.vin ~ '^0000.{13}$') AS left_n, count(*) AS of_n
        FROM public.vehicles v WHERE v.vin >= '0000' AND v.vin < '0001' AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL$q$),
  -- sale_event_day_problem() over a whole house, set-based: the same 937 of 8,994 on the first 9,000 rows, in a quarter of the time.
  ('sale-days-inside-their-event', 'Every auction sale has a day inside the sale event that its lot page names.', '#5545; DONE.md 2026-12-25 [data]', 0,
   $q$SELECT count(*) FILTER (WHERE CASE WHEN s.ends_on IS NOT NULL THEN a.d < coalesce(s.starts_on, s.ends_on) - 3 OR a.d > s.ends_on + 3
                                         WHEN substring(a.k FROM '(?:19|20)[0-9]{2}')::int <> extract(year FROM a.d)::int THEN true
                                         ELSE a.d IN (a.l, (now() AT TIME ZONE 'UTC')::date) END) AS left_n, count(*) AS of_n
        FROM (SELECT (e.auction_end_date AT TIME ZONE 'UTC')::date AS d, (e.created_at AT TIME ZONE 'UTC')::date AS l, r.source_slug,
                     substring(lower(e.source_url) FROM r.url_pattern) AS k
                FROM public.auction_events e JOIN public.sale_event_url_rules r ON r.source_slug = e.source AND r.enabled
               WHERE e.source = ANY (ARRAY(SELECT u.source_slug FROM public.sale_event_url_rules u WHERE u.enabled))
                 AND e.duplicate_of IS NULL AND e.auction_end_date IS NOT NULL) a
        LEFT JOIN public.sale_events s ON s.source_slug = a.source_slug AND s.sale_event_key = a.k$q$),
  ('approved-duplicates-merged', 'Two records of one car that were approved for merging are one record.', '#5429; DONE.md 2026-12-23 [profiles]', 0,
   $q$SELECT count(*) FILTER (WHERE a.id IS NOT NULL AND b.id IS NOT NULL) AS left_n, count(*) AS of_n
        FROM public.merge_proposals p
        LEFT JOIN public.vehicles a ON a.id = p.vehicle_a_id AND a.deleted_at IS NULL AND a.merged_into_vehicle_id IS NULL
        LEFT JOIN public.vehicles b ON b.id = p.vehicle_b_id AND b.deleted_at IS NULL AND b.merged_into_vehicle_id IS NULL
       WHERE p.status = 'approved' AND p.executed_at IS NULL$q$),
  ('cars-at-auction-with-an-estimate', 'Every public car at auction in the next 14 days has an estimate beside its bid.', '#5450; owner, 2026-11-03', 3,
   $q$SELECT count(*) FILTER (WHERE NOT EXISTS (SELECT 1 FROM public.nuke_estimates_v2 e WHERE e.vehicle_id = a.vehicle_id
                                 AND e.run_id = (SELECT c.value FROM public.pricing_config c WHERE c.key = 'scoring_v2_run'))) AS left_n, count(*) AS of_n
        FROM (SELECT DISTINCT x.vehicle_id FROM public.auction_events x JOIN public.vehicles v ON v.id = x.vehicle_id
               WHERE v.is_public AND v.deleted_at IS NULL AND v.year IS NOT NULL AND x.duplicate_of IS NULL
                 AND x.auction_end_date > now() AND x.auction_end_date < now() + interval '14 days') a$q$)
ON CONFLICT (key) DO NOTHING;

INSERT INTO public.job_health_alarm_rules (jobname, alarm_after, report_keys, basis) VALUES
  ('done-checks', interval '0', ARRAY['left_n', 'of_n', 'days_stalled'],
   'v_done_checks already waits stall_days. 8 of 28 random entries logged as done in December 2026 had left something that nobody counted again.')
ON CONFLICT (jobname) DO UPDATE SET alarm_after = EXCLUDED.alarm_after, report_keys = EXCLUDED.report_keys, basis = EXCLUDED.basis;
INSERT INTO public.job_run_streak_rules (jobname, failed_in_row, alarm_after, basis) VALUES
  ('done-checks', 3, interval '4 hours', 'Hourly. Under the default rule, pausing or removing the job would close every alarm it opened.')
ON CONFLICT (jobname) DO NOTHING;

SELECT cron.schedule('done-checks', '13 * * * *',
  $cmd$SET client_min_messages = error; SET statement_timeout = '45s'; SET lock_timeout = '2s'; SELECT public.done_checks_record()$cmd$);
SELECT public.job_registry_register('done-checks', 'ops',
  'Counts once a day what finished work left behind (done_checks) and rings when it stops going down.',
  60000, 2, 0.34, interval '48 hours', 0.01,
  'Measured on production 2026-12-30: the four first counts take at most 2, 10, 11 and 3 s, once a day; the other runs of the day read two small tables. It starts no count after 15 s and the statement limit is 45 s.',
  'migration 20261230091500_done_checks', false, 3, 'supabase/migrations/20261230091500_done_checks.sql');
COMMIT;

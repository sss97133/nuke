-- done_checks: judge a row by the days it was really counted, and by one and the same query.
--
-- WHY. An independent review of 20261230091500 ran it day by day and found eight ways in which the register could stop or say something untrue:
--   1  One count below zero (a target that was passed) broke the insert, and with it every later run: no row was counted, others kept 'done'.
--   2  The estimate row counted "the next 14 days", so cars that were auctioned without an estimate left the count, and that read as progress.
--   3  A day whose count failed was treated as a counted one: a zero from last week read 'done' again, a falling row read 'stuck'.
--   4  Nothing to count (0 of 0, a source that stopped) read 'done'.
--   5  The alarm of a row that was taken out never ended.
--   6  When a count is corrected, its readings were compared with those of the old query: a narrower query read as progress.
--   7  Finished work that came undone read 'moving' while it got worse.
--   8  Two expectations said more than their query counts.
--   And its undo could not run: job_registry refuses every delete.
-- WHAT.
--   done_check_runs.sql_md5  which query gave the reading; one reading per row, day and query. A rewritten count is counted again the same day, the
--                            old reading stays, and the stall keeps its date: rewriting a count neither ends an alarm nor starts the clock anew.
--   v_done_checks            compares counted days of one query only. 'moving' is said only on a day it went down; 'waiting' is the time before stall_days
--                            is over. 'unverified' (20261230103000) and the other states stay.
--   done_checks_record()     a count that is below zero, says no population or more than its population is a failed count, not a broken run; an open
--                            alarm whose row is gone is closed.
--   three counts, four expectations: see the end of this file.
-- Tables written: done_checks (4 rows), done_check_runs (one new column, new primary key). No reading is changed or removed.
-- Contract: supabase/sql/test_done_checks_counted_days.sql. Undo: supabase/rollbacks/20261230113000_done_checks_counted_days_down.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

ALTER TABLE public.done_check_runs ADD COLUMN IF NOT EXISTS sql_md5 text;
UPDATE public.done_check_runs u SET sql_md5 = md5(c.count_sql) FROM public.done_checks c WHERE c.key = u.key AND u.sql_md5 IS NULL;
ALTER TABLE public.done_check_runs ALTER COLUMN sql_md5 SET NOT NULL;
ALTER TABLE public.done_check_runs DROP CONSTRAINT IF EXISTS done_check_runs_pkey;
ALTER TABLE public.done_check_runs ADD CONSTRAINT done_check_runs_pkey PRIMARY KEY (key, run_day, sql_md5);
COMMENT ON TABLE public.done_check_runs IS 'One reading of a done_checks row per day (America/Los_Angeles) and query. Written only by done_checks_record().';
COMMENT ON COLUMN public.done_check_runs.sql_md5 IS 'md5 of the count_sql that gave this reading. Only readings of the same query are compared.';
COMMENT ON COLUMN public.done_check_runs.run_day IS 'Counting day in America/Los_Angeles. At most one attempt per check and query on this day, including failures.';
COMMENT ON COLUMN public.done_checks.expectation IS 'What is true when it is finished, in the words of someone using Nuke, and no wider than what count_sql counts.';
COMMENT ON COLUMN public.done_checks.count_sql IS
  'One SELECT returning left_n and of_n over the same rows, run once a day by done_checks_record(). left_n goes down only because the work gets done: count from a fixed day, not a window that moves with now(), and return no number when nothing is there to count and that does not mean finished. Never a source of authority to repair individual records.';

CREATE OR REPLACE VIEW public.v_done_checks WITH (security_invoker = true) AS
WITH today AS (SELECT (now() AT TIME ZONE 'America/Los_Angeles')::date AS day),
days AS (
  SELECT u.key, u.run_day, u.left_n, u.of_n, u.error, u.measured_at, u.left_n IS NOT NULL AS counted, u.sql_md5 = md5(c.count_sql) AS present,
         min(u.left_n) OVER three AS left_then, lag(u.left_n) OVER run AS left_1, lag(u.left_n, 2) OVER run AS left_2
    FROM public.done_check_runs u JOIN public.done_checks c ON c.key = u.key CROSS JOIN today t
   WHERE u.run_day > t.day - 90
  WINDOW run AS (PARTITION BY u.key, u.sql_md5, u.left_n IS NULL ORDER BY u.run_day), three AS (run ROWS BETWEEN 3 PRECEDING AND 1 PRECEDING)
), k AS (
  SELECT d.key, max(d.run_day) AS tried_day, bool_or(d.present) AS tried,
         max(d.run_day) FILTER (WHERE d.present AND d.counted) AS last_day,
         -- By any query: rewriting a count does not start the clock anew.
         min(d.run_day) FILTER (WHERE d.counted) AS first_day, max(d.run_day) FILTER (WHERE m.yes) AS moved_day,
         coalesce(max(d.measured_at) FILTER (WHERE m.yes), min(d.measured_at) FILTER (WHERE d.counted), min(d.measured_at)) AS moved_at,
         (array_agg(d.left_n ORDER BY d.run_day DESC) FILTER (WHERE d.present AND d.counted))[1] AS left_n,
         (array_agg(d.of_n ORDER BY d.run_day DESC) FILTER (WHERE d.present AND d.counted))[1] AS of_n,
         (array_agg(d.left_n ORDER BY d.run_day) FILTER (WHERE d.present AND d.counted))[1] AS first_left_n,
         max(d.measured_at) FILTER (WHERE d.present AND d.counted) AS counted_at,
         (array_agg(d.error ORDER BY d.run_day DESC) FILTER (WHERE d.present))[1] AS error
    FROM days d
   CROSS JOIN LATERAL (SELECT d.left_n = 0 OR d.left_n < d.left_then OR (d.left_n < d.left_1 AND d.left_1 < d.left_2) AS yes) m
   GROUP BY d.key
)
SELECT c.key, c.expectation,
       CASE WHEN c.closed_at IS NOT NULL THEN 'closed'
            WHEN k.tried IS NOT TRUE THEN CASE WHEN c.added_at < now() - interval '1 day' AND (k.key IS NULL OR k.tried_day < t.day - 1) THEN 'not_counted' ELSE 'new' END
            WHEN k.last_day IS NULL OR k.last_day < t.day - 1 THEN 'not_counted'
            WHEN k.left_n = 0 AND k.error IS NOT NULL THEN 'unverified'
            WHEN k.left_n = 0 THEN 'done'
            WHEN k.moved_day = k.last_day THEN 'moving'
            WHEN k.last_day - coalesce(k.moved_day, k.first_day) < c.stall_days THEN 'waiting'
            ELSE 'stuck' END AS state,
       k.left_n, k.of_n, k.first_left_n, greatest(k.last_day - coalesce(k.moved_day, k.first_day), 0) AS days_stalled, k.counted_at, coalesce(k.moved_at, c.added_at) AS moved_at,
       k.error, c.said_done_in, c.stall_days, c.count_sql, c.added_at, c.closed_reason
  FROM public.done_checks c CROSS JOIN today t LEFT JOIN k ON k.key = c.key;
COMMENT ON VIEW public.v_done_checks IS
  'One check per expectation, judged by the days it was counted with its present query. done: a successful zero. unverified: one failed count after a zero. moving: fewer left at the last count than on each of the three before, or down two counts running. waiting: something is left and has not gone down, for fewer than stall_days. stuck: the same for longer. not_counted: no successful count since before yesterday. new: awaits its first count, or the first with a rewritten query. closed has a reason. left_n, of_n and counted_at belong to the last successful count; first_left_n is the oldest of the last 90 days.';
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
  FOR c IN SELECT d.key, d.count_sql, md5(d.count_sql) AS sql_md5 FROM public.done_checks d
            WHERE d.closed_at IS NULL
              AND NOT EXISTS (SELECT 1 FROM public.done_check_runs u WHERE u.key = d.key AND u.run_day = v_day AND u.sql_md5 = md5(d.count_sql))
            ORDER BY (SELECT max(u.measured_at) FROM public.done_check_runs u WHERE u.key = d.key AND u.sql_md5 = md5(d.count_sql)) NULLS FIRST, d.key
  LOOP
    EXIT WHEN v_cut OR clock_timestamp() - v_t0 > interval '15 seconds';   -- the next hour takes the rest
    v_t := clock_timestamp(); v_left := NULL; v_of := NULL; v_err := NULL;
    BEGIN
      PERFORM set_config('transaction_read_only', 'on', true);             -- until this block ends
      EXECUTE 'SELECT x.left_n::bigint, x.of_n::bigint FROM (' || c.count_sql || E'\n) x' INTO STRICT v_left, v_of;
      v_err := CASE WHEN v_left IS NULL THEN 'the count is empty' WHEN v_left < 0 THEN 'the count is below zero'
                    WHEN v_of IS NULL THEN 'the count does not say of how many' WHEN v_of < v_left THEN 'more are left than there are' END;
    EXCEPTION
      WHEN query_canceled THEN v_err := 'cut off by the time limit'; v_cut := true;
      WHEN assert_failure OR OTHERS THEN v_err := left(SQLSTATE || ' ' || SQLERRM, 200);
    END;
    IF v_err IS NOT NULL THEN v_left := NULL; v_of := NULL; END IF;        -- a failed count keeps no number, and never stops the others
    INSERT INTO public.done_check_runs (key, run_day, sql_md5, left_n, of_n, error, ms)
    VALUES (c.key, v_day, c.sql_md5, v_left, v_of, v_err, (extract(epoch FROM clock_timestamp() - v_t) * 1000)::int);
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
  -- A row that was taken out takes its alarm with it.
  FOR c IN SELECT f.check_key FROM public.job_health_failures f
            WHERE f.jobname = c_job AND f.check_key LIKE 'item:%' AND f.cleared_at IS NULL
              AND NOT EXISTS (SELECT 1 FROM public.done_checks d WHERE 'item:' || d.key = f.check_key)
  LOOP
    PERFORM public.job_health_failure_step(c_job, c.check_key, false, v_t0, NULL);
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

-- The four rows. Counted on production 2026-12-30 with this text: 5,622 of 51,103; 126 of 11,656; 211 of 2,995.
-- The count takes numbers of 17 characters only, as #5432 did; 68 of other lengths also start with four zeros, and vin_is_word() takes 62 of them for serials.
UPDATE public.done_checks SET expectation = 'No car carries a chassis number padded out with zeros to 17 characters.' WHERE key = 'chassis-numbers-without-padding';
-- A sale without any day counts as left (63), and a calendar that is switched off is not a finished one.
UPDATE public.done_checks SET expectation = 'Every sale of a house whose sale calendar we hold (Barrett-Jackson so far) has a day, inside the sale event that its lot page names.',
  count_sql =
   $q$SELECT CASE WHEN count(*) > 0 THEN count(*) FILTER (WHERE CASE WHEN a.d IS NULL THEN true
                                         WHEN s.ends_on IS NOT NULL THEN a.d < coalesce(s.starts_on, s.ends_on) - 3 OR a.d > s.ends_on + 3
                                         WHEN substring(a.k FROM '(?:19|20)[0-9]{2}')::int <> extract(year FROM a.d)::int THEN true
                                         ELSE a.d IN (a.l, (now() AT TIME ZONE 'UTC')::date) END) END AS left_n, count(*) AS of_n
        FROM (SELECT (e.auction_end_date AT TIME ZONE 'UTC')::date AS d, (e.created_at AT TIME ZONE 'UTC')::date AS l, r.source_slug,
                     substring(lower(e.source_url) FROM r.url_pattern) AS k
                FROM public.auction_events e JOIN public.sale_event_url_rules r ON r.source_slug = e.source AND r.enabled
               WHERE e.source = ANY (ARRAY(SELECT u.source_slug FROM public.sale_event_url_rules u WHERE u.enabled))
                 AND e.duplicate_of IS NULL) a
        LEFT JOIN public.sale_events s ON s.source_slug = a.source_slug AND s.sale_event_key = a.k$q$
 WHERE key = 'sale-days-inside-their-event';
-- An approval of today is not late: the merging jobs take new ones for hours. A pair whose one record was deleted instead of merged is not one record.
-- Merged records are looked up in their own small index: the first count of 2026-12-30 joined the whole table twice and took 15.1 s, the run's whole time.
UPDATE public.done_checks SET expectation = 'Two records of one car that were approved for merging more than a day ago are one record.',
  count_sql =
   $q$SELECT count(*) FILTER (WHERE coalesce(p.reviewed_at, p.created_at) < now() - interval '1 day'
                 AND NOT EXISTS (SELECT 1 FROM public.vehicles m WHERE m.id = p.vehicle_b_id AND m.merged_into_vehicle_id IS NOT NULL)
                 AND NOT EXISTS (SELECT 1 FROM public.vehicles m WHERE m.id = p.vehicle_a_id AND m.merged_into_vehicle_id IS NOT NULL)
                 AND EXISTS (SELECT 1 FROM public.vehicles a, public.vehicles b WHERE a.id = p.vehicle_a_id AND b.id = p.vehicle_b_id
                                AND (a.deleted_at IS NULL OR b.deleted_at IS NULL))) AS left_n, count(*) AS of_n
        FROM public.merge_proposals p WHERE p.status = 'approved' AND p.executed_at IS NULL$q$
 WHERE key = 'approved-duplicates-merged';
-- From a fixed day, so a car leaves this count only by getting its estimate; the scorer keeps trying a lot for 30 days after its sale. The set grows by
-- over a thousand cars a week, so move the day forward in a migration once the count has reached 0.
UPDATE public.done_checks SET expectation = 'Every public car at auction since December 24, 2026, and in the next 14 days, has an estimate beside its bid.',
  count_sql =
   $q$SELECT CASE WHEN count(*) > 0 THEN count(*) FILTER (WHERE NOT EXISTS (SELECT 1 FROM public.nuke_estimates_v2 e WHERE e.vehicle_id = a.vehicle_id
                                 AND e.run_id = (SELECT c.value FROM public.pricing_config c WHERE c.key = 'scoring_v2_run'))) END AS left_n, count(*) AS of_n
        FROM (SELECT DISTINCT x.vehicle_id FROM public.auction_events x JOIN public.vehicles v ON v.id = x.vehicle_id
               WHERE v.is_public AND v.deleted_at IS NULL AND v.year IS NOT NULL AND x.duplicate_of IS NULL
                 AND x.auction_end_date >= '2026-12-24' AND x.auction_end_date < now() + interval '14 days') a$q$
 WHERE key = 'cars-at-auction-with-an-estimate';
COMMIT;

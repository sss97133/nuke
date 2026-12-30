-- Undo of 20261230113000_done_checks_counted_days.sql: the state, the recorder and the four rows as after 20261230103000.
-- The readings of the queries it brought are left out of the old state, which knows one query a row; they are deleted, the older ones stay.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

UPDATE public.done_checks SET expectation = 'No car carries a chassis number padded out with zeros.', count_sql =
   $q$SELECT count(*) FILTER (WHERE v.vin ~ '^0000.{13}$') AS left_n, count(*) AS of_n
        FROM public.vehicles v WHERE v.vin >= '0000' AND v.vin < '0001' AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL$q$
 WHERE key = 'chassis-numbers-without-padding';
UPDATE public.done_checks SET expectation = 'Every auction sale has a day inside the sale event that its lot page names.', count_sql =
   $q$SELECT count(*) FILTER (WHERE CASE WHEN s.ends_on IS NOT NULL THEN a.d < coalesce(s.starts_on, s.ends_on) - 3 OR a.d > s.ends_on + 3
                                         WHEN substring(a.k FROM '(?:19|20)[0-9]{2}')::int <> extract(year FROM a.d)::int THEN true
                                         ELSE a.d IN (a.l, (now() AT TIME ZONE 'UTC')::date) END) AS left_n, count(*) AS of_n
        FROM (SELECT (e.auction_end_date AT TIME ZONE 'UTC')::date AS d, (e.created_at AT TIME ZONE 'UTC')::date AS l, r.source_slug,
                     substring(lower(e.source_url) FROM r.url_pattern) AS k
                FROM public.auction_events e JOIN public.sale_event_url_rules r ON r.source_slug = e.source AND r.enabled
               WHERE e.source = ANY (ARRAY(SELECT u.source_slug FROM public.sale_event_url_rules u WHERE u.enabled))
                 AND e.duplicate_of IS NULL AND e.auction_end_date IS NOT NULL) a
        LEFT JOIN public.sale_events s ON s.source_slug = a.source_slug AND s.sale_event_key = a.k$q$
 WHERE key = 'sale-days-inside-their-event';
UPDATE public.done_checks SET expectation = 'Two records of one car that were approved for merging are one record.', count_sql =
   $q$SELECT count(*) FILTER (WHERE a.id IS NOT NULL AND b.id IS NOT NULL) AS left_n, count(*) AS of_n
        FROM public.merge_proposals p
        LEFT JOIN public.vehicles a ON a.id = p.vehicle_a_id AND a.deleted_at IS NULL AND a.merged_into_vehicle_id IS NULL
        LEFT JOIN public.vehicles b ON b.id = p.vehicle_b_id AND b.deleted_at IS NULL AND b.merged_into_vehicle_id IS NULL
       WHERE p.status = 'approved' AND p.executed_at IS NULL$q$
 WHERE key = 'approved-duplicates-merged';
UPDATE public.done_checks SET expectation = 'Every public car at auction in the next 14 days has an estimate beside its bid.', count_sql =
   $q$SELECT count(*) FILTER (WHERE NOT EXISTS (SELECT 1 FROM public.nuke_estimates_v2 e WHERE e.vehicle_id = a.vehicle_id
                                 AND e.run_id = (SELECT c.value FROM public.pricing_config c WHERE c.key = 'scoring_v2_run'))) AS left_n, count(*) AS of_n
        FROM (SELECT DISTINCT x.vehicle_id FROM public.auction_events x JOIN public.vehicles v ON v.id = x.vehicle_id
               WHERE v.is_public AND v.deleted_at IS NULL AND v.year IS NOT NULL AND x.duplicate_of IS NULL
                 AND x.auction_end_date > now() AND x.auction_end_date < now() + interval '14 days') a$q$
 WHERE key = 'cars-at-auction-with-an-estimate';

DELETE FROM public.done_check_runs u USING public.done_checks c WHERE c.key = u.key AND u.sql_md5 <> md5(c.count_sql);

DROP VIEW public.v_done_checks;
ALTER TABLE public.done_check_runs DROP CONSTRAINT done_check_runs_pkey;
ALTER TABLE public.done_check_runs ADD CONSTRAINT done_check_runs_pkey PRIMARY KEY (key, run_day);
ALTER TABLE public.done_check_runs DROP COLUMN sql_md5;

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
         (array_agg(d.measured_at ORDER BY d.run_day DESC) FILTER (WHERE d.left_n IS NOT NULL))[1] AS counted_at, (array_agg(d.error ORDER BY d.run_day DESC))[1] AS error
    FROM days d
   CROSS JOIN LATERAL (SELECT d.left_n = 0 OR d.left_n < d.left_then OR (d.left_n < d.left_1 AND d.left_1 < d.left_2) AS yes) m
   GROUP BY d.key
)
SELECT c.key, c.expectation,
       CASE WHEN c.closed_at IS NOT NULL THEN 'closed'
            WHEN k.key IS NULL THEN CASE WHEN c.added_at < now() - interval '1 day' THEN 'not_counted' ELSE 'new' END
            WHEN k.uncounted OR k.last_day < t.day - 1 THEN 'not_counted'
            WHEN k.left_n = 0 AND k.error IS NOT NULL THEN 'unverified'
            WHEN k.left_n = 0 THEN 'done'
            WHEN k.moved_day = k.last_day OR k.last_day - coalesce(k.moved_day, k.first_day) < c.stall_days THEN 'moving'
            ELSE 'stuck' END AS state,
       k.left_n, k.of_n, k.first_left_n, k.last_day - coalesce(k.moved_day, k.first_day) AS days_stalled, k.counted_at, coalesce(k.moved_at, c.added_at) AS moved_at,
       k.error, c.said_done_in, c.stall_days, c.count_sql, c.added_at, c.closed_reason
  FROM public.done_checks c CROSS JOIN today t LEFT JOIN k ON k.key = c.key;
COMMENT ON VIEW public.v_done_checks IS
  'One check per expectation. A successful zero is done. One failed count after a recent zero is unverified until the next count. Repeated failures or stale checks are not_counted. Moving and stuck track remaining work. New awaits a first count. Closed has a reason. The last valid values, denominator and counted_at travel together. See done_check_runs for each attempted reading.';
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

COMMENT ON TABLE public.done_check_runs IS 'One reading of a done_checks row per day (America/Los_Angeles). Written only by done_checks_record().';
COMMENT ON COLUMN public.done_check_runs.run_day IS 'Counting day in America/Los_Angeles. At most one attempt per check on this day, including failures.';
COMMENT ON COLUMN public.done_checks.expectation IS 'What is true when it is finished, in the words of someone using Nuke.';
COMMENT ON COLUMN public.done_checks.count_sql IS 'Reviewed SELECT for one expectation. Run by done_checks_record. Return left_n and of_n for the same population. Never a source of authority to repair individual records.';
COMMIT;

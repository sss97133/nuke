-- ops_session_guard: a server-side limit on tagged ad hoc reads, a log of every other long statement, and a gauge.
--
-- WHY. 2026-12-13 15:52Z-16:10Z the database host stalled and was rebooted. Postgres logged no OOM kill, signal 9,
-- PANIC or recovery: its log went from 116 lines a minute to none (last ordinary line 15:52:14Z), the checkpoint
-- started 15:50:53Z never completed, pg_cron launched 0 jobs 15:53-15:55Z. In the minutes before, cron started
-- 23-27 jobs a minute and finished 3-14, while ad hoc sessions on the postgres role ran regex joins for up to
-- 221 s. Nothing on the server bounded an ad hoc read, and nothing recorded how many sessions were running, so the
-- trigger could not be proven afterwards. The client-side limits (pq.sh: one read, 90 s) hold only on one Mac.
-- WHAT.
--   1. ops_session_guard_rule: one row per application_name ('*' = every other client backend).
--        cancel: pg_cancel_backend on an active statement over max_seconds, beyond max_concurrent (oldest kept),
--                or older than cron_pressure_age_seconds while cron_pressure_sessions or more pg_cron sessions
--                are active.
--        log:    never cancelled; one row in ops_session_guard_log once active over max_seconds.
--        exempt: never cancelled, never logged (pg_cron, supabase_deploy).
--      Rows: agent_read (pq.sh)  cancel 90 s, 1 at a time, 10 s under 24 cron sessions
--            repo_q (scripts/data/q.sh) cancel 90 s (no concurrency limit: the merge train and launchd jobs use it)
--            pg_cron, supabase_deploy   exempt
--            *                          log over 120 s
--   2. ops_session_guard_log: one row per (pid, query_start) seen or cancelled; seen_at moves while it stays active.
--   3. ops_session_gauge: one row per guard run (active pg_cron sessions, other active client sessions,
--      DataFileRead waiters, active agent_read sessions); 7 days kept. ops_session_gauge_minute folds it per minute.
--   4. ops_session_guard(): writes the gauge row, then applies the rules. Job ops-session-guard, every 20 seconds,
--      statement_timeout 5 s.
-- Names are what pg_stat_activity reports: through the pooler every session is 'Supavisor' until it runs
-- SET application_name; pg_cron sessions report 'pg_cron' (role postgres, non-null client_addr), measured 16:17Z.
-- Read:     SELECT * FROM ops_session_gauge_minute ORDER BY minute DESC LIMIT 60;
--           SELECT * FROM ops_session_guard_log ORDER BY seen_at DESC LIMIT 50;
-- Reversal: SELECT cron.unschedule('ops-session-guard');  -- or set a rule row's action to 'log'.

BEGIN;
SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

CREATE TABLE IF NOT EXISTS public.ops_session_guard_rule (
  application_name          text PRIMARY KEY,
  action                    text NOT NULL CHECK (action IN ('cancel', 'log', 'exempt')),
  max_seconds               integer CHECK (max_seconds > 0),
  max_concurrent            integer CHECK (max_concurrent > 0),
  cron_pressure_sessions    integer CHECK (cron_pressure_sessions > 0),
  cron_pressure_age_seconds integer CHECK (cron_pressure_age_seconds >= 0),
  note                      text,
  CHECK (action = 'exempt' OR max_seconds IS NOT NULL),
  CHECK ((cron_pressure_sessions IS NULL) = (cron_pressure_age_seconds IS NULL)),
  CHECK (action = 'cancel' OR (max_concurrent IS NULL AND cron_pressure_sessions IS NULL)),
  CHECK (application_name <> '*' OR action <> 'cancel')
);
COMMENT ON TABLE public.ops_session_guard_rule IS
  'What ops_session_guard() does to an active client statement, keyed by the application_name pg_stat_activity reports (''*'' = every other name; it can log, never cancel). 20261213162300.';

INSERT INTO public.ops_session_guard_rule
  (application_name, action, max_seconds, max_concurrent, cron_pressure_sessions, cron_pressure_age_seconds, note)
VALUES
  ('agent_read',      'cancel', 90,   1,    24,   10,   'pq.sh ad hoc reads (SET application_name=agent_read)'),
  ('repo_q',          'cancel', 90,   NULL, NULL, NULL, 'scripts/data/q.sh; no concurrency limit: merge train and launchd jobs call it'),
  ('pg_cron',         'exempt', NULL, NULL, NULL, NULL, 'scheduled jobs; bounded by their own statement_timeout'),
  ('supabase_deploy', 'exempt', NULL, NULL, NULL, NULL, 'scripts/ci/psql-session.sh (migration apply)'),
  ('*',               'log',    120,  NULL, NULL, NULL, 'every other client backend: recorded, not cancelled')
ON CONFLICT (application_name) DO NOTHING;

CREATE TABLE IF NOT EXISTS public.ops_session_guard_log (
  pid              integer     NOT NULL,
  query_start      timestamptz NOT NULL,
  application_name text,
  usename          text,
  client_addr      inet,
  query_head       text,
  action           text        NOT NULL CHECK (action IN ('seen', 'cancelled')),
  reason           text        NOT NULL,
  age_seconds      integer,
  first_seen_at    timestamptz NOT NULL DEFAULT now(),
  seen_at          timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (pid, query_start)
);
CREATE INDEX IF NOT EXISTS ops_session_guard_log_seen_at ON public.ops_session_guard_log (seen_at);
COMMENT ON TABLE public.ops_session_guard_log IS
  'One row per client statement ops_session_guard() saw over its rule (action seen) or cancelled; query_head is the first 200 characters. 30 days kept. 20261213162300.';

CREATE TABLE IF NOT EXISTS public.ops_session_gauge (
  seen_at              timestamptz PRIMARY KEY DEFAULT clock_timestamp(),
  cron_active          integer NOT NULL,
  client_active        integer NOT NULL,
  datafileread_waiters integer NOT NULL,
  agent_read_active    integer NOT NULL
);
COMMENT ON TABLE public.ops_session_gauge IS
  'One row per ops_session_guard() run (every 20 s): active pg_cron sessions (the guard''s own excluded), other active client backends, sessions waiting on DataFileRead, active agent_read sessions. 7 days kept. 20261213162300.';

CREATE OR REPLACE VIEW public.ops_session_gauge_minute
WITH (security_invoker = true) AS
SELECT date_trunc('minute', g.seen_at) AS minute,
       count(*)                        AS samples,
       max(g.cron_active)              AS cron_active_max,
       max(g.client_active)            AS client_active_max,
       max(g.datafileread_waiters)     AS datafileread_waiters_max,
       max(g.agent_read_active)        AS agent_read_active_max
  FROM public.ops_session_gauge g
 GROUP BY 1;
COMMENT ON VIEW public.ops_session_gauge_minute IS
  'ops_session_gauge per minute: the maximum of each count over the minute''s samples. 20261213162300.';

ALTER TABLE public.ops_session_guard_rule ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ops_session_guard_log  ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ops_session_gauge      ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.ops_session_guard_rule, public.ops_session_guard_log, public.ops_session_gauge,
              public.ops_session_gauge_minute FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.ops_session_guard_rule, public.ops_session_guard_log, public.ops_session_gauge,
                public.ops_session_gauge_minute TO service_role;

CREATE OR REPLACE FUNCTION public.ops_session_guard()
RETURNS jsonb
LANGUAGE plpgsql
SET search_path = public, pg_catalog
AS $fn$
DECLARE
  v_now       timestamptz := clock_timestamp();
  v_self      integer := pg_backend_pid();
  v_cron      integer;
  v_client    integer;
  v_dfr       integer;
  v_agent     integer;
  v_cancelled integer := 0;
  v_seen      integer := 0;
  v_errors    integer := 0;
  r           record;
BEGIN
  SELECT count(*) FILTER (WHERE a.application_name = 'pg_cron' AND a.state = 'active'),
         count(*) FILTER (WHERE a.backend_type = 'client backend' AND a.state = 'active'
                            AND a.application_name IS DISTINCT FROM 'pg_cron'),
         count(*) FILTER (WHERE a.wait_event = 'DataFileRead'),
         count(*) FILTER (WHERE a.application_name = 'agent_read' AND a.state = 'active')
    INTO v_cron, v_client, v_dfr, v_agent
    FROM pg_stat_activity a
   WHERE a.pid <> v_self;

  -- The gauge row first: a failure below must not lose the sample.
  INSERT INTO public.ops_session_gauge (seen_at, cron_active, client_active, datafileread_waiters, agent_read_active)
  VALUES (v_now, v_cron, v_client, v_dfr, v_agent)
  ON CONFLICT (seen_at) DO NOTHING;

  FOR r IN
    WITH s AS (
      SELECT a.pid, a.query_start, a.application_name, a.usename::text AS usename, a.client_addr,
             left(a.query, 200) AS query_head,
             extract(epoch FROM v_now - a.query_start) AS age,
             ru.action, ru.max_seconds, ru.max_concurrent, ru.cron_pressure_sessions, ru.cron_pressure_age_seconds,
             row_number() OVER (PARTITION BY a.application_name ORDER BY a.query_start, a.pid) AS rn
        FROM pg_stat_activity a
        JOIN LATERAL (
               SELECT x.* FROM public.ops_session_guard_rule x
                WHERE x.application_name IN (coalesce(a.application_name, ''), '*')
                ORDER BY (x.application_name = '*')
                LIMIT 1
             ) ru ON true
       WHERE a.backend_type = 'client backend'
         AND a.state = 'active'
         AND a.pid <> v_self
         AND a.query_start IS NOT NULL
         AND ru.action <> 'exempt'
    )
    SELECT s.*,
           CASE
             WHEN s.action = 'cancel' AND s.age > s.max_seconds THEN 'over_max_seconds'
             WHEN s.action = 'cancel' AND s.rn > s.max_concurrent THEN 'over_max_concurrent'
             WHEN s.action = 'cancel' AND v_cron >= s.cron_pressure_sessions
                  AND s.age > s.cron_pressure_age_seconds THEN 'cron_pressure'
             WHEN s.action = 'log' AND s.age > s.max_seconds THEN 'over_max_seconds'
           END AS reason
      FROM s
  LOOP
    CONTINUE WHEN r.reason IS NULL;
    -- One session's failure (a cancel this role may not send, a log row that will not write) is counted and
    -- does not undo the gauge row or the other sessions.
    BEGIN
      IF r.action = 'cancel' THEN
        CONTINUE WHEN NOT pg_cancel_backend(r.pid);
        v_cancelled := v_cancelled + 1;
      ELSE
        v_seen := v_seen + 1;
      END IF;
      INSERT INTO public.ops_session_guard_log
        (pid, query_start, application_name, usename, client_addr, query_head, action, reason, age_seconds,
         first_seen_at, seen_at)
      VALUES (r.pid, r.query_start, r.application_name, r.usename, r.client_addr, r.query_head,
              CASE WHEN r.action = 'cancel' THEN 'cancelled' ELSE 'seen' END, r.reason, r.age::integer, v_now, v_now)
      ON CONFLICT (pid, query_start) DO UPDATE
        SET seen_at = excluded.seen_at, age_seconds = excluded.age_seconds;
    EXCEPTION WHEN query_canceled THEN
      RAISE;
    WHEN OTHERS THEN
      v_errors := v_errors + 1;
    END;
  END LOOP;

  -- Retention, once a minute's first run is enough; both deletes walk a seen_at index.
  IF extract(second FROM v_now) < 20 THEN
    DELETE FROM public.ops_session_gauge     WHERE seen_at < v_now - interval '7 days';
    DELETE FROM public.ops_session_guard_log WHERE seen_at < v_now - interval '30 days';
  END IF;

  RETURN jsonb_build_object('cron_active', v_cron, 'client_active', v_client, 'datafileread_waiters', v_dfr,
                            'agent_read_active', v_agent, 'cancelled', v_cancelled, 'seen', v_seen, 'errors', v_errors);
END
$fn$;
COMMENT ON FUNCTION public.ops_session_guard() IS
  'Writes one ops_session_gauge row, then applies ops_session_guard_rule to active client statements: cancels the tagged ones over their rule, logs the rest once over theirs. Job ops-session-guard, every 20 s. 20261213162300.';
REVOKE ALL ON FUNCTION public.ops_session_guard() FROM PUBLIC, anon, authenticated;

DO $job$
BEGIN
  PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'ops-session-guard';
  PERFORM cron.schedule('ops-session-guard', '20 seconds',
    $cmd$SET client_min_messages = error; SET lock_timeout = '1s'; SET statement_timeout = '5s'; SELECT public.ops_session_guard();$cmd$);
END
$job$;

COMMIT;

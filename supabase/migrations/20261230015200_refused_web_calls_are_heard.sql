-- A web call that keeps being refused raises an alarm.
--
-- WHY. A pg_cron job that calls an edge function with net.http_post "succeeds" as soon as the request is queued. Of the 262 active
-- jobs on 2026-12-30, 74 do only that. The answer lands in net._http_response for six hours and nowhere else. v_cron_http_non2xx has
-- shown the refused ones since 2026-10-16 and nothing read it. On 2026-12-30 it held five answers of 401 an hour, at :23, in each
-- of the six hours kept, while the job that sends them read succeeded.
--
-- WHAT.
--   web_call_refusals          one row per kind of refused answer: the status and the first 90 characters, ids and numbers as '#'.
--                              First and last seen, how many, and the minutes of the hour they came at, which point to the job (the
--                              answer does not name it). A row leaves when it has not come back for 26 hours, so a daily job counts.
--   web_call_refusals_fold()   every 30 minutes: adds the answers since the last run and opens the episode 'call:<key>' in
--                              job_health_failures for a 4xx that has come back for a day, or a 5xx that has for two. A 4xx is
--                              refused as sent, so the same call cannot work later; a 5xx can. No answer (a timeout) is not counted:
--                              pg_net stops waiting after 5 s by default and the function finishes its work.
--   job_health_alarm_rules     'web-call-refusals', due at once: the fold has already waited.
--   job_health_failures        check_key also takes 'call:<key>'.
-- Tables written: web_call_refusals (new), job_health_failures, job_health_alarm_rules (1 row), cron.job and job_registry (1 job).
-- Needs 20261230012100.
--
-- UNDO. SELECT cron.unschedule('web-call-refusals'); DELETE FROM public.job_health_alarm_rules WHERE jobname = 'web-call-refusals';
-- Contract: supabase/sql/test_refused_web_calls_are_heard.sql
DO $guard$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint
                  WHERE conrelid = 'public.job_health_failures'::regclass AND conname = 'job_health_failures_check_key_check'
                    AND pg_get_constraintdef(oid) ~ '\^item:') THEN
    RAISE EXCEPTION 'refused_web_calls_are_heard: job_health_failures does not take item: keys yet (20261230012100)';
  END IF;
END
$guard$;

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

ALTER TABLE public.job_health_failures DROP CONSTRAINT IF EXISTS job_health_failures_check_key_check;
ALTER TABLE public.job_health_failures ADD CONSTRAINT job_health_failures_check_key_check
  CHECK (check_key = ANY (ARRAY['assay', 'runs']) OR check_key ~ '^flow:[a-z0-9_-]+:[a-z_]+$' OR check_key ~ '^item:[a-z0-9_-]+$'
         OR check_key ~ '^call:[0-9a-f]{8}$');

INSERT INTO public.job_health_alarm_rules (jobname, alarm_after, report_keys, basis) VALUES
  ('web-call-refusals', interval '0', ARRAY['http_status', 'answers'],
   'web_call_refusals_fold() opens an episode only after a day (4xx) or two (5xx) of the same refused answer.')
ON CONFLICT (jobname) DO UPDATE SET alarm_after = EXCLUDED.alarm_after, report_keys = EXCLUDED.report_keys, basis = EXCLUDED.basis;

CREATE TABLE IF NOT EXISTS public.web_call_refusals (
  answer_key  text PRIMARY KEY CHECK (answer_key ~ '^[0-9a-f]{8}$'),
  status_code integer NOT NULL,
  answer_head text NOT NULL,
  first_seen  timestamptz NOT NULL,
  last_seen   timestamptz NOT NULL CHECK (last_seen >= first_seen),
  answers     bigint NOT NULL CHECK (answers > 0),
  minutes     integer[] NOT NULL
);
ALTER TABLE public.web_call_refusals ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.web_call_refusals FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.web_call_refusals TO service_role;
COMMENT ON TABLE public.web_call_refusals IS
  'Refused answers (not 2xx) to the web calls pg_net sends for scheduled jobs and triggers, one row per kind of answer still coming. Written only by web_call_refusals_fold(); a row leaves 26 hours after its last answer.';
COMMENT ON COLUMN public.web_call_refusals.answer_key IS 'First 8 hex digits of md5(status_code and answer_head).';
COMMENT ON COLUMN public.web_call_refusals.answer_head IS 'First 90 characters of the answer, white space collapsed, ids and numbers replaced by #.';
COMMENT ON COLUMN public.web_call_refusals.minutes IS 'Minutes of the hour the answers came at. Compare with cron.job.schedule to find the job.';

CREATE OR REPLACE FUNCTION public.web_call_refusals_fold()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  c_job constant text := 'web-call-refusals';
  r record;
  v_reading jsonb;
  v_kinds int := 0; v_lasting int := 0;
BEGIN
  INSERT INTO public.web_call_refusals AS w (answer_key, status_code, answer_head, first_seen, last_seen, answers, minutes)
  SELECT k.answer_key, min(k.status_code), min(k.head), min(k.created), max(k.created), count(*),
         array_agg(DISTINCT extract(minute FROM k.created)::integer)
    FROM (SELECT left(md5(h.status_code || ' ' || n.head), 8) AS answer_key, h.status_code, n.head, h.created
            FROM net._http_response h
           CROSS JOIN LATERAL (SELECT left(regexp_replace(regexp_replace(left(coalesce(h.content, ''), 600), '\s+', ' ', 'g'),
                                 '[0-9a-f]{8}-[0-9a-f-]{27}|[0-9]+(\.[0-9]+)?', '#', 'g'), 90) AS head) n
           WHERE h.status_code NOT BETWEEN 200 AND 299) k
    LEFT JOIN public.web_call_refusals seen ON seen.answer_key = k.answer_key
   WHERE k.created > coalesce(seen.last_seen, '-infinity'::timestamptz)
   GROUP BY k.answer_key
  ON CONFLICT (answer_key) DO UPDATE
     SET last_seen = EXCLUDED.last_seen, answers = w.answers + EXCLUDED.answers,
         minutes = ARRAY(SELECT DISTINCT m FROM unnest(w.minutes || EXCLUDED.minutes) m ORDER BY m);

  FOR r IN
    SELECT t.*, t.last_seen >= now() - interval '26 hours' AS coming,
           t.last_seen - t.first_seen >= CASE WHEN t.status_code BETWEEN 400 AND 499 THEN interval '23 hours'
                                              ELSE interval '47 hours' END AS lasting
      FROM public.web_call_refusals t ORDER BY t.answer_key
  LOOP
    v_reading := jsonb_build_object('status', CASE WHEN r.coming AND r.lasting THEN 'failed' ELSE 'passed' END,
      'http_status', r.status_code, 'answer', r.answer_head, 'answers', r.answers, 'minutes_of_the_hour', to_jsonb(r.minutes),
      'first_seen', r.first_seen, 'last_seen', r.last_seen, 'checked_at', now());
    IF r.coming AND r.lasting THEN
      PERFORM public.job_health_failure_step(c_job, 'call:' || r.answer_key, true, r.first_seen, v_reading);
      PERFORM public.job_health_failure_step(c_job, 'call:' || r.answer_key, true, r.last_seen, v_reading);
      v_lasting := v_lasting + 1;
    ELSE
      PERFORM public.job_health_failure_step(c_job, 'call:' || r.answer_key, false, now(), v_reading);
    END IF;
    v_kinds := v_kinds + r.coming::int;
  END LOOP;
  DELETE FROM public.web_call_refusals t WHERE t.last_seen < now() - interval '26 hours';
  RETURN jsonb_build_object('kinds', v_kinds, 'lasting', v_lasting);
END
$fn$;
COMMENT ON FUNCTION public.web_call_refusals_fold() IS
  'Adds the refused web-call answers since its last run to web_call_refusals and opens a failure episode (check_key call:<key>) for one that has come back for a day (4xx) or two (5xx); closes it 26 hours after the last. Reads net._http_response. Scheduled as web-call-refusals.';
REVOKE ALL ON FUNCTION public.web_call_refusals_fold() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.web_call_refusals_fold() TO service_role;

SELECT cron.schedule('web-call-refusals', '13,43 * * * *', 'SELECT public.web_call_refusals_fold();');
SELECT public.job_registry_register('web-call-refusals', 'ops',
  'Remembers refused answers to queued web calls and raises an alarm for one that keeps coming back.',
  5000, 2, 0.2, interval '1 day', 0.01,
  'Two runs an hour. Its query read 4,800 kept answers in 49 ms, read-only, 2026-12-30.',
  'migration 20261230015200_refused_web_calls_are_heard', false, 3,
  'supabase/migrations/20261230015200_refused_web_calls_are_heard.sql');

SELECT public.web_call_refusals_fold();
COMMIT;

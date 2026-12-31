-- Contract for 20261231155600: the hourly feed watch opens one alarm per source that stopped, the alert mail among them, and an
-- open one hides no other. Fixture: the alarm tables and functions as test_job_run_alarm_default.sql builds them. Run from the
-- repo root in an empty database named dm_refinement_<name>.
\ir test_job_run_alarm_default.sql
\set ON_ERROR_STOP on
DELETE FROM public.job_health_failures;
-- The 'item:' key, as 20261230012100 allows it.
DO $$ DECLARE c text; BEGIN
  SELECT conname INTO c FROM pg_constraint WHERE conrelid = 'public.job_health_failures'::regclass AND contype = 'c' AND pg_get_constraintdef(oid) ~ 'flow:';
  EXECUTE format('ALTER TABLE public.job_health_failures DROP CONSTRAINT %I', c);
END $$;
ALTER TABLE public.job_health_failures ADD CONSTRAINT job_health_failures_check_key_check
  CHECK (check_key = ANY (ARRAY['assay', 'runs']) OR check_key ~ '^flow:[a-z0-9_-]+:[a-z_]+$' OR check_key ~ '^item:[a-z0-9_-]+$');
INSERT INTO cron.job (jobname, active) VALUES ('listing-feed-watch', true);
CREATE TABLE public.listing_feeds(id uuid PRIMARY KEY, source_slug text, enabled boolean, error_count integer, last_error text, last_polled_at timestamptz,
  created_at timestamptz DEFAULT now(), poll_interval_minutes integer, search_criteria jsonb);
CREATE TABLE public.alert_email_log(id bigserial PRIMARY KEY, source_slug text, created_at timestamptz NOT NULL);
INSERT INTO public.listing_feeds VALUES
  ('aaaaaaaa-0000-0000-0000-000000000001', 'gmtv_garage', true, 0, NULL, now(), now(), 60, '{"alarm_after_failures": 4}'),
  ('bbbbbbbb-0000-0000-0000-000000000002', 'house.b', true, 0, NULL, now(), now(), 60, '{"alarm_after_failures": 4}'),
  ('cccccccc-0000-0000-0000-000000000003', 'unwatched', true, 99, 'HTTP 500', now(), now(), 60, '{}');

\ir ../migrations/20261231155600_alert_mail_silence_watch.sql

CREATE FUNCTION public.fixture_open() RETURNS text LANGUAGE sql AS
  $$ SELECT coalesce(string_agg(check_key, ' ' ORDER BY check_key), 'none') FROM public.job_health_failures WHERE jobname = 'listing-feed-watch' AND cleared_at IS NULL $$;
CREATE FUNCTION public.fixture_due() RETURNS text LANGUAGE sql AS
  $$ SELECT coalesce(string_agg(check_key, ' ' ORDER BY check_key), 'none') FROM public.job_health_alarms_due() WHERE jobname = 'listing-feed-watch' $$;

DO $$ DECLARE r jsonb; BEGIN
  r := public.listing_feed_watch_record();
  ASSERT r ->> 'status' = 'passed' AND r ->> 'watched' = '2' AND public.fixture_open() = 'none', 'an empty mail log is not a stopped source';
  INSERT INTO public.alert_email_log(source_slug, created_at) VALUES ('bat', now() - interval '9 days'), ('bat', now() - interval '47 hours');
  r := public.listing_feed_watch_record();
  ASSERT r ->> 'watched' = '3' AND public.fixture_open() = 'none', 'the newest mail decides';

  UPDATE public.alert_email_log SET created_at = created_at - interval '6 days';
  PERFORM public.listing_feed_watch_record();
  ASSERT public.fixture_open() = 'item:alert-mail' AND public.fixture_due() = 'item:alert-mail', 'the silent mail is one alarm, due at once';
  ASSERT (SELECT numbers ->> 'source' = 'alert-mail' AND numbers ->> 'reason' = 'no_mail_from_outside_sender' AND (numbers ->> 'silent_hours')::int = 191
            AND failing_for BETWEEN interval '5 days 22 hours' AND interval '6 days'
          FROM public.job_health_alarms_due() WHERE check_key = 'item:alert-mail'), 'it says what, why and since when';

  -- The point: a second and a third source stop while the first alarm is open.
  UPDATE public.listing_feeds SET error_count = 4, last_error = 'secret words' WHERE source_slug = 'house.b';
  PERFORM public.listing_feed_watch_record();
  ASSERT public.fixture_open() = 'item:alert-mail item:house-b-bbbbbbbb' AND public.fixture_due() = 'item:alert-mail', 'its own episode; due after an hour';
  UPDATE public.job_health_failures SET first_failed_at = now() - interval '61 minutes' WHERE check_key = 'item:house-b-bbbbbbbb';
  UPDATE public.listing_feeds SET last_polled_at = now() - interval '6 hours' WHERE source_slug = 'gmtv_garage';
  PERFORM public.listing_feed_watch_record();
  ASSERT public.fixture_due() = 'item:alert-mail item:gmtv_garage-aaaaaaaa item:house-b-bbbbbbbb', 'three stopped sources, three alarms: ' || public.fixture_due();
  ASSERT NOT EXISTS (SELECT 1 FROM public.job_health_alarms_due() WHERE numbers::text ~ 'secret'), 'the text of an error stays inside';
  ASSERT (SELECT count(*) = 3 FROM public.job_health_failures), 'a second look extends an episode, it opens no other';

  -- The mail returns: only its alarm closes.
  INSERT INTO public.alert_email_log(source_slug, created_at) VALUES ('bat', now());
  PERFORM public.listing_feed_watch_record();
  ASSERT public.fixture_open() = 'item:gmtv_garage-aaaaaaaa item:house-b-bbbbbbbb', 'the mail is back, the feeds are not';
  UPDATE public.listing_feeds SET enabled = false WHERE source_slug = 'house.b';
  UPDATE public.listing_feeds SET last_polled_at = now() WHERE source_slug = 'gmtv_garage';
  PERFORM public.listing_feed_watch_record();
  ASSERT public.fixture_open() = 'none' AND public.fixture_due() = 'none', 'a feed switched off is no longer watched';
  ASSERT NOT has_function_privilege('anon', 'public.listing_feed_watch_record()', 'EXECUTE')
     AND NOT has_function_privilege('authenticated', 'public.listing_feed_watch_record()', 'EXECUTE'), 'the service only';
END $$;

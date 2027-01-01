-- source_flow_daily_check: name a listing source the day it goes quiet or its feed starts erroring, and retire the feed
-- rows that fail only because another reader does their job.
--
-- WHY. Measured 2026-12-25 over market_source_hours: Facebook Marketplace landed nothing 10-28 to 12-01, Cars & Bids
-- 10-19 to 12-10, Barrett-Jackson 10-24 to 12-09, Broad Arrow 10-21 to 12-09, KSL 10-15 to 12-04, and McCormick's refused
-- every reading from 11-16. Every pg_cron run read "succeeded" the whole time. v_job_health says whether a job ran, not
-- whether a source landed anything, and nothing compared the two.
--
-- BESIDE IT. listing-feed-watch (20261231155600) watches the polls of the feeds that ask for it, two on 2027-01-01, and the
-- alert mail. source-delivery-watch (20261231151500) watches which fields the cars that arrive carry. Neither reads whether a
-- house landed anything, and most houses have no feed row. This reads landings; it changes neither of the two.
--
-- WHAT. Rows, a reader, a fold, a report, a job:
--   source_flow_rules        source_key (market_source_hours) -> quiet_after, with its basis.
--   source_flow_readings()   per rule: landing = the newest hour with a landed record is older than quiet_after.
--                            per source_slug with enabled feeds: feed = at least a fifth of its feeds (one, for a small
--                            source) have been failing for a day or more, or were not polled when due.
--                            If the hourly rollup itself is stale it returns that one reading, never "all quiet".
--   source_flow_fold()       steps each reading into job_health_failures (jobname source-flow-daily, check_key
--                            flow:<source>:landing | flow:<source>:feed), so an episode has a start and an end.
--   source_flow_report()     what the daily post reads: open episodes, and which are new since yesterday.
--   cron source-flow-daily   11:40 UTC.
--
-- Tables touched: source_flow_rules (new), job_health_failures (rows, through its own step function), listing_feeds
-- (8 rows: enabled, last_error, updated_at), job_registry (1 row), job_health_alarm_rules (1 row), reference_table_registry (1 row). No testimony table, no grants on public readers.
--
-- REVERT. cron.unschedule('source-flow-daily'); drop the three functions and source_flow_rules;
--   DELETE FROM job_health_alarm_rules WHERE jobname = 'source-flow-daily';
--   UPDATE listing_feeds SET enabled = true WHERE last_error LIKE 'retired 2027-01-01:%' OR last_error LIKE 'off 2027-01-01:%';
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

CREATE TABLE IF NOT EXISTS public.source_flow_rules (
  source_key   text        PRIMARY KEY CHECK (source_key ~ '^[a-z0-9]+$'),
  display_name text        NOT NULL,
  quiet_after  interval    NOT NULL CHECK (quiet_after >= interval '1 day'),
  active       boolean     NOT NULL DEFAULT true,
  basis        text        NOT NULL CHECK (length(btrim(basis)) >= 20),
  created_at   timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.source_flow_rules ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.source_flow_rules FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.source_flow_rules TO service_role;
COMMENT ON TABLE public.source_flow_rules IS
'One row per listing source that should keep landing records: how long it may land nothing before source_flow_readings() calls it quiet. source_key is market_source_hours.source_key. Migration 20270101211500.';

COMMENT ON COLUMN public.source_flow_rules.source_key IS 'The source as market_source_hours.source_key spells it; one rule each.';
COMMENT ON COLUMN public.source_flow_rules.display_name IS 'The source as a person names it. The daily post prints this.';
COMMENT ON COLUMN public.source_flow_rules.quiet_after IS 'How long the source may land no record before it is called quiet. At least a day.';
COMMENT ON COLUMN public.source_flow_rules.active IS 'False stops the landing check for this source and closes its open episode at the next fold.';
COMMENT ON COLUMN public.source_flow_rules.basis IS 'What was measured to choose quiet_after, with its dates.';
COMMENT ON COLUMN public.source_flow_rules.created_at IS 'When the rule was added.';

INSERT INTO public.source_flow_rules (source_key, display_name, quiet_after, basis) VALUES
  ('facebookmarketplace', 'Facebook Marketplace', interval '2 days',  'Lands daily; longest working gap under 2 days. Silent 2026-10-28 to 12-01 unreported.'),
  ('craigslist',          'Craigslist',           interval '2 days',  'Lands hourly; longest gap 1.3 days in the 75 days to 2026-12-25.'),
  ('ebaymotors',          'eBay Motors',          interval '2 days',  'Lands hourly; one 3.6 day gap 2026-10-15 to 10-19, none since.'),
  ('bat',                 'Bring a Trailer',      interval '2 days',  'Lands hourly; longest gap 1.3 days in the 75 days to 2026-12-25.'),
  ('classiccars',         'ClassicCars.com',      interval '3 days',  'Lands daily; longest gap 1.3 days in the 75 days to 2026-12-25.'),
  ('mecum',               'Mecum',                interval '5 days',  'Roster read every 6 hours; longest gap 3.0 days in the 75 days to 2026-12-25.'),
  ('barrettjackson',      'Barrett-Jackson',      interval '5 days',  'Docket read every 5 minutes since 2026-12-09, landing daily; silent 10-24 to 12-09 unreported.'),
  ('collectingcars',      'Collecting Cars',      interval '5 days',  'Live board read every 10 minutes; longest gap 2.8 days since 2026-11-09.'),
  ('carsandbids',         'Cars & Bids',          interval '5 days',  'Daily index read since 2026-12-10; silent 2026-10-19 to 12-10 unreported.'),
  ('bonhams',             'Bonhams',              interval '7 days',  'Longest gap 4.4 days in the 75 days to 2026-12-25.'),
  ('pcarmarket',          'PCarMarket',           interval '7 days',  'Longest gap 3.3 days in the 75 days to 2026-12-25.'),
  ('purplewave',          'Purple Wave',          interval '7 days',  'Lands daily since 2026-12-01; silent 11-13 to 12-01 unreported.'),
  ('hagerty',             'Hagerty',              interval '7 days',  'Longest gap since 2026-11-24 is under 7 days; three silent spells of 11 to 13 days before it.'),
  ('rmsothebys',          'RM Sotheby''s',        interval '10 days', 'Lots arrive by sale; longest gap 7.5 days in the 75 days to 2026-12-25.'),
  ('broadarrow',          'Broad Arrow',          interval '14 days', 'Lots arrive by sale; silent 2026-10-21 to 12-09 unreported.'),
  ('ksl',                 'KSL Cars',             interval '14 days', 'One paid search page a week, so two missed weeks is a failure.'),
  ('gooding',             'Gooding Christie''s',  interval '30 days', 'Few sales a year; longest gap 20.7 days in the 75 days to 2026-12-25.')
ON CONFLICT (source_key) DO NOTHING;

DO $$ BEGIN
  IF to_regprocedure('public.register_reference_table(text,text,text,text,text,text)') IS NOT NULL THEN
    PERFORM public.register_reference_table('source_flow_rules', 'enforced', 'policy', 'basis');
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.source_flow_readings()
RETURNS TABLE (check_key text, display_name text, failed boolean, reading jsonb)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $f$
  WITH clock AS (
    SELECT max(recorded_at) AS rolled_at,
           coalesce(max(recorded_at) < now() - interval '3 hours', true) AS stale
      FROM public.market_source_hours WHERE hour > now() - interval '7 days'
  ), landing AS (
    SELECT r.source_key, r.display_name, r.quiet_after, h.last_landed
      FROM public.source_flow_rules r
      LEFT JOIN LATERAL (SELECT max(m.hour) AS last_landed FROM public.market_source_hours m
                          WHERE m.source_key = r.source_key AND m.records > 0) h ON true
     WHERE r.active
  ), feed_rows AS (
    SELECT f.source_slug, f.display_name, f.last_error, f.last_polled_at,
           -- A feed its site refuses, or that has no paid pages left, is tried again after 6, 12, 18, then every 24 hours
           -- (selectIntakeFeeds), so four failures in a row are more than a day whatever its interval says.
           f.error_count >= 3 AND f.error_count * f.poll_interval_minutes >= 1440
             OR f.error_count >= 4 AND coalesce(f.last_error, '') ~* '^intake_backoff: (billing|blocked)|billing_or_usage|no credits|insufficient.?(credit|quota)|payment required|blocked by site|forbidden|access denied|captcha|cloudflare|\m(401|402|403|451)\M'
             AS erroring,
           coalesce(f.last_polled_at, f.created_at)
             < now() - greatest(interval '1 day', 3 * make_interval(mins => f.poll_interval_minutes)) AS unpolled,
           round(f.error_count * f.poll_interval_minutes / 1440.0, 1) AS failing_days
      FROM public.listing_feeds f WHERE f.enabled
  ), feeds AS (
    SELECT source_slug, count(*) AS feeds, count(*) FILTER (WHERE erroring OR unpolled) AS failing,
           max(failing_days) FILTER (WHERE erroring) AS failing_days,
           (array_agg(display_name ORDER BY failing_days DESC NULLS LAST) FILTER (WHERE erroring OR unpolled))[1] AS worst_feed,
           (array_agg(CASE WHEN unpolled THEN 'not polled since ' || coalesce(to_char(last_polled_at, 'YYYY-MM-DD'), 'it was added')
                           ELSE last_error END ORDER BY failing_days DESC NULLS LAST) FILTER (WHERE erroring OR unpolled))[1] AS last_error
      FROM feed_rows GROUP BY source_slug
  )
  SELECT 'flow:market-source-hours:landing', 'The hourly landing count', true,
         jsonb_build_object('status', 'failed', 'reason', 'rollup_stale', 'rolled_at', c.rolled_at)
    FROM clock c WHERE c.stale
  UNION ALL
  SELECT 'flow:' || l.source_key || ':landing', l.display_name,
         l.last_landed IS NULL OR l.last_landed < now() - l.quiet_after,
         jsonb_build_object('status', CASE WHEN l.last_landed IS NULL OR l.last_landed < now() - l.quiet_after THEN 'failed' ELSE 'passed' END,
                            'reason', CASE WHEN l.last_landed IS NULL OR l.last_landed < now() - l.quiet_after THEN 'quiet' END,
                            'last_landed', l.last_landed, 'quiet_after_days', extract(epoch FROM l.quiet_after) / 86400)
    FROM landing l, clock c WHERE NOT c.stale
  UNION ALL
  SELECT 'flow:' || lower(f.source_slug) || ':feed', coalesce(f.worst_feed, f.source_slug),
         f.failing >= greatest(1, 0.2 * f.feeds),
         jsonb_build_object('status', CASE WHEN f.failing >= greatest(1, 0.2 * f.feeds) THEN 'failed' ELSE 'passed' END,
                            'reason', CASE WHEN f.failing >= greatest(1, 0.2 * f.feeds) THEN 'feed_erroring' END,
                            'feeds', f.feeds, 'failing', f.failing, 'failing_days_at_least', f.failing_days,
                            'last_error', left(f.last_error, 300))
    FROM feeds f
$f$;
REVOKE ALL ON FUNCTION public.source_flow_readings() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.source_flow_readings() TO service_role;

CREATE OR REPLACE FUNCTION public.source_flow_fold()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $f$
DECLARE
  r record; v_at timestamptz := clock_timestamp(); v_failed text[] := '{}'; v_seen text[] := '{}'; v_stale boolean := false;
BEGIN
  FOR r IN SELECT * FROM public.source_flow_readings() ORDER BY 1 LOOP
    PERFORM public.job_health_failure_step('source-flow-daily', r.check_key, r.failed, v_at,
                                           r.reading || jsonb_build_object('source', r.display_name, 'checked_at', v_at));
    v_seen := v_seen || r.check_key;
    IF r.failed THEN v_failed := v_failed || r.check_key; END IF;
    v_stale := v_stale OR r.check_key = 'flow:market-source-hours:landing';
  END LOOP;
  -- An episode whose check is gone (a retired feed, a rule switched off, the rollup fresh again) is over. While the
  -- rollup is stale no source was read, so nothing about a source is closed.
  PERFORM public.job_health_failure_step('source-flow-daily', f.check_key, false, v_at, NULL)
     FROM public.job_health_failures f
    WHERE f.jobname = 'source-flow-daily' AND f.cleared_at IS NULL AND NOT (f.check_key = ANY (v_seen))
      AND NOT (v_stale AND f.check_key LIKE '%:landing');
  RETURN jsonb_build_object('checked_at', v_at, 'checks', cardinality(v_seen), 'failed', to_jsonb(v_failed));
END
$f$;
REVOKE ALL ON FUNCTION public.source_flow_fold() FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.source_flow_report()
RETURNS TABLE (source text, problem text, since timestamptz, is_new boolean, last_landed timestamptz, last_error text, checked_at timestamptz)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $f$
  SELECT f.last_reading->>'source', f.last_reading->>'reason', f.first_failed_at,
         f.first_failed_at > now() - interval '26 hours',
         (f.last_reading->>'last_landed')::timestamptz, f.last_reading->>'last_error', f.last_seen_at
    FROM public.job_health_failures f
   WHERE f.jobname = 'source-flow-daily' AND f.cleared_at IS NULL
   ORDER BY f.first_failed_at DESC, 1
$f$;
REVOKE ALL ON FUNCTION public.source_flow_report() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.source_flow_report() TO service_role;
COMMENT ON FUNCTION public.source_flow_report() IS
'What the daily source post reads: each listing source that is quiet or whose feed is erroring, since when, and whether it is new since yesterday. Empty means every source is landing. Migration 20270101211500.';

-- Feed rows that fail because the sale is over or another job reads the house now. The row, its counters and its config stay.
UPDATE public.listing_feeds f SET enabled = false, last_error = v.why, updated_at = now()
  FROM (VALUES
    ('https://www.barrett-jackson.com/2026-las-vegas/docket/vehicles', 'retired 2027-01-01: sale over; job bj-docket-sync reads every open docket'),
    ('https://www.barrett-jackson.com/results?type=Vehicles',          'retired 2027-01-01: job bj-docket-sync reads the results of every ended docket'),
    ('https://rmsothebys.com/auctions/mo26/lots/',                     'retired 2027-01-01: sale over; job rmsothebys-discovery reads every sale'),
    ('https://www.mecum.com/newest-lots/',                             'retired 2027-01-01: jobs mecum-upcoming-roster and mecum-sale-roster read every open sale'),
    ('https://collectingcars.com/sitemap.xml',                         'off 2027-01-01: paid lot pages switched off 2026-12-09 (migration 20261209155500); job sync-live-cc lands live lots'),
    ('https://collectingcars.com/sold',                                'off 2027-01-01: paid lot pages switched off 2026-12-09 (migration 20261209155500); collecting-cars-results lands sales'),
    ('https://www.govdeals.com/automobiles-cars',                      'off 2027-01-01: page needs paid rendering; 16 vehicles landed in all, none preferred'),
    ('https://www.govdeals.com/trucks',                                'off 2027-01-01: page needs paid rendering; 16 vehicles landed in all, none preferred')
  ) AS v(feed_url, why)
 WHERE f.feed_url = v.feed_url AND f.enabled;

DO $cron$
BEGIN
  IF to_regnamespace('cron') IS NOT NULL THEN
    PERFORM cron.schedule('source-flow-daily', '40 11 * * *',
      $c$SET client_min_messages = error; SET statement_timeout = '30s'; SET lock_timeout = '5s'; SELECT public.source_flow_fold()$c$);
  END IF;
  -- The findings go to the owner in one daily post, so an issue for a source opens only after a week: it is there if the
  -- post stops or nobody acts on it. The '*' rule would open one the next day. The job failing to run is the 'runs' check.
  IF to_regclass('public.job_health_alarm_rules') IS NOT NULL THEN
    INSERT INTO public.job_health_alarm_rules (jobname, alarm_after, report_keys, basis) VALUES
      ('source-flow-daily', interval '7 days', ARRAY['failing', 'feeds'],
       'Posted to the owner once a day from source_flow_report(). Four houses were silent for 34 to 52 days before 2026-12-25 with no report: a week is late for a post and early for an outage.')
    ON CONFLICT (jobname) DO NOTHING;
  END IF;
  IF to_regproc('public.job_registry_register') IS NULL THEN RETURN; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'source-flow-daily') THEN
    PERFORM public.job_registry_register('source-flow-daily', 'skylar',
      'Names a listing source the day it lands nothing for longer than its rule allows, or its feed has been erroring for a day.',
      10000, 1, 0.34, interval '7 days', 0.01,
      'source-flow-daily: one read of market_source_hours by source and one of listing_feeds (about 2,400 rows), once a day.',
      'migration 20270101211500_source_flow_daily_check', false, 3,
      'supabase/migrations/20270101211500_source_flow_daily_check.sql');
  END IF;
END
$cron$;

COMMIT;

\set ON_ERROR_STOP on
-- Run on a disposable database: psql -f supabase/sql/test_source_flow_daily_check.sql (name must be dm_refinement_*).
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' THEN RAISE EXCEPTION 'disposable database only'; END IF;
END $$;
DO $$ DECLARE r text; BEGIN
  FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I', r); END IF;
  END LOOP;
END $$;
CREATE TABLE public.market_source_hours (hour timestamptz, source_key text, records integer, recorded_at timestamptz, PRIMARY KEY (hour, source_key));
CREATE TABLE public.listing_feeds (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), source_slug text, display_name text, feed_url text UNIQUE,
  search_criteria jsonb, enabled boolean, poll_interval_minutes integer, last_polled_at timestamptz, error_count integer DEFAULT 0,
  last_error text, created_at timestamptz DEFAULT now(), updated_at timestamptz DEFAULT now());
-- The live table and step function (migration 20261125090700).
CREATE TABLE public.job_health_failures (id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, jobname text NOT NULL,
  check_key text NOT NULL CHECK (check_key IN ('assay','runs') OR check_key ~ '^flow:[a-z0-9_-]+:[a-z_]+$'),
  first_failed_at timestamptz NOT NULL, last_seen_at timestamptz NOT NULL, cleared_at timestamptz, last_reading jsonb,
  CHECK (last_seen_at >= first_failed_at), CHECK (cleared_at IS NULL OR cleared_at >= last_seen_at));
CREATE UNIQUE INDEX job_health_failures_open_uniq ON public.job_health_failures (jobname, check_key) WHERE cleared_at IS NULL;
CREATE FUNCTION public.job_health_failure_step(p_jobname text, p_check text, p_failed boolean, p_at timestamptz, p_reading jsonb)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public AS $f$
BEGIN
  IF p_failed THEN
    UPDATE public.job_health_failures SET last_seen_at = greatest(last_seen_at, p_at), last_reading = p_reading
     WHERE jobname = p_jobname AND check_key = p_check AND cleared_at IS NULL;
    IF NOT FOUND THEN
      INSERT INTO public.job_health_failures (jobname, check_key, first_failed_at, last_seen_at, last_reading)
      VALUES (p_jobname, p_check, p_at, p_at, p_reading) ON CONFLICT (jobname, check_key) WHERE cleared_at IS NULL DO NOTHING;
    END IF;
  ELSE
    UPDATE public.job_health_failures SET cleared_at = greatest(p_at, last_seen_at)
     WHERE jobname = p_jobname AND check_key = p_check AND cleared_at IS NULL;
  END IF;
END $f$;

INSERT INTO public.listing_feeds (source_slug, display_name, feed_url, enabled, poll_interval_minutes, last_polled_at, error_count, last_error) VALUES
 ('barrettjackson','BJ docket','https://www.barrett-jackson.com/2026-las-vegas/docket/vehicles',true,1440,now(),90,'404'),
 ('govdeals','GovDeals trucks','https://www.govdeals.com/trucks',true,120,now(),766,'parsed_zero'),
 ('mccormicks','McCormick','https://www.classic-carauction.com/Home',true,15,now(),1932,'mccormick_duplicate_sale_identity'),
 ('bat','BaT','https://bringatrailer.com/feed/',true,60,now(),2,'one bad hour'),
 ('refused','Refused feed','https://refused.example/',true,15,now()-interval '1 hour',4,'fetch_failed: direct: Access denied (403)'),
 ('refused_once','Newly refused feed','https://refused-once.example/',true,15,now()-interval '1 hour',3,'fetch_failed: direct: Access denied (403)'),
 ('slow','Four quick failures','https://slow.example/',true,15,now()-interval '1 hour',4,'parsed_zero'),
 ('stuck','Stuck feed','https://stuck.example/',true,60,now()-interval '3 days',0,NULL),
 ('weekly','Weekly feed','https://weekly.example/',true,10080,now()-interval '6 days',0,NULL),
 ('off','Already off','https://off.example/',false,60,now()-interval '90 days',500,'defunct');
INSERT INTO public.listing_feeds (source_slug, display_name, feed_url, enabled, poll_interval_minutes, last_polled_at, error_count, last_error)
 SELECT 'craigslist','CL '||g,'https://cl.example/'||g,true,60,now(),CASE WHEN g<=5 THEN 40 ELSE 0 END,CASE WHEN g<=5 THEN 'parsed_zero' END FROM generate_series(1,100) g;

\ir ../migrations/20270101211500_source_flow_daily_check.sql
\ir ../migrations/20270101211500_source_flow_daily_check.sql

-- Retired rows are off, keep their counters, and leave every other feed alone.
DO $$ BEGIN
  IF (SELECT count(*) FROM public.listing_feeds WHERE NOT enabled) <> 3 THEN RAISE EXCEPTION 'wrong feeds retired'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.listing_feeds WHERE feed_url LIKE '%govdeals%' AND NOT enabled AND error_count=766 AND last_error LIKE 'off 2027-01-01:%')
    THEN RAISE EXCEPTION 'retired feed lost its history or reason'; END IF;
  IF (SELECT last_error FROM public.listing_feeds WHERE source_slug='off') <> 'defunct' THEN RAISE EXCEPTION 'earlier hold rewritten'; END IF;
END $$;

-- Every ruled source landed an hour ago, except Facebook (3 days) and Mecum (4 days, inside its 5).
INSERT INTO public.market_source_hours SELECT date_trunc('hour', now()) - interval '1 hour', source_key, 3, now()
  FROM public.source_flow_rules WHERE source_key NOT IN ('facebookmarketplace','mecum');
INSERT INTO public.market_source_hours VALUES (now()-interval '3 days','facebookmarketplace',9,now()-interval '3 days'),
  (now()-interval '4 days','mecum',9,now()-interval '4 days'), (now()-interval '1 hour','facebookmarketplace',0,now());
SELECT public.source_flow_fold();
DO $$ DECLARE got text[]; BEGIN
  SELECT array_agg(check_key ORDER BY check_key) INTO got FROM public.job_health_failures WHERE cleared_at IS NULL;
  IF got <> ARRAY['flow:facebookmarketplace:landing','flow:mccormicks:feed','flow:refused:feed','flow:stuck:feed'] THEN RAISE EXCEPTION 'named %', got; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.source_flow_report() WHERE source='McCormick' AND problem='feed_erroring' AND is_new
                   AND last_error='mccormick_duplicate_sale_identity') THEN RAISE EXCEPTION 'report lost the cause'; END IF;
END $$;

-- The rollup stops: one reading says so, no source is called quiet, and the open Facebook episode stays open.
UPDATE public.market_source_hours SET recorded_at = now() - interval '4 hours';
SELECT public.source_flow_fold();
DO $$ DECLARE got text[]; BEGIN
  SELECT array_agg(check_key ORDER BY check_key) INTO got FROM public.job_health_failures WHERE cleared_at IS NULL;
  IF got <> ARRAY['flow:facebookmarketplace:landing','flow:market-source-hours:landing','flow:mccormicks:feed','flow:refused:feed','flow:stuck:feed'] THEN RAISE EXCEPTION 'stale rollup named %', got; END IF;
END $$;

-- Everything recovers: every episode closes and the report is empty.
UPDATE public.market_source_hours SET recorded_at = now();
INSERT INTO public.market_source_hours VALUES (date_trunc('hour', now()),'facebookmarketplace',4,now());
UPDATE public.listing_feeds SET error_count=0, last_error=NULL, last_polled_at=now() WHERE enabled;
SELECT public.source_flow_fold();
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM public.source_flow_report()) THEN RAISE EXCEPTION 'recovered sources still named'; END IF;
  IF (SELECT count(*) FROM public.job_health_failures WHERE cleared_at IS NOT NULL) <> 5 THEN RAISE EXCEPTION 'episodes lost'; END IF;
END $$;
\echo source_flow_daily_check: ok

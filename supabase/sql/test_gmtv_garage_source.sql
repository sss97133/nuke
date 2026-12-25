-- Empty disposable Postgres only. The registration is idempotent and refuses a second owner of the site; the watch passes
-- while its feed is read, fails when the feed stops either way, and never speaks for a feed that did not ask.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF to_regrole('anon') IS NULL THEN CREATE ROLE anon; END IF;
  IF to_regrole('authenticated') IS NULL THEN CREATE ROLE authenticated; END IF;
  IF to_regrole('service_role') IS NULL THEN CREATE ROLE service_role; END IF;
END $$;
CREATE TYPE public.source_species AS ENUM ('dealer', 'aggregator');
CREATE TYPE public.observation_kind AS ENUM ('listing', 'sale_result');
CREATE TABLE public.observation_sources (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), slug text UNIQUE NOT NULL, display_name text NOT NULL,
  category text NOT NULL, base_url text, supported_observations public.observation_kind[], species public.source_species,
  species_set public.source_species[], species_evidence jsonb);
CREATE TABLE public.listing_feeds (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), source_slug text NOT NULL, display_name text NOT NULL, feed_url text UNIQUE NOT NULL,
  feed_type text NOT NULL, search_criteria jsonb DEFAULT '{}', enabled boolean NOT NULL DEFAULT true, poll_interval_minutes integer NOT NULL DEFAULT 15,
  last_polled_at timestamptz, error_count integer DEFAULT 0, last_error text, created_at timestamptz DEFAULT now(), updated_at timestamptz DEFAULT now());
CREATE TABLE public.classified_ask_sources (source_platform text PRIMARY KEY, observation_source_id uuid NOT NULL REFERENCES public.observation_sources (id),
  admitted boolean NOT NULL DEFAULT true, requires_price boolean NOT NULL DEFAULT false, admit_unpriced_with_photo boolean NOT NULL DEFAULT false,
  sweep_every_hours integer, basis text NOT NULL, updated_at timestamptz DEFAULT now());
CREATE TABLE public.job_run_streak_rules (jobname text PRIMARY KEY, failed_in_row integer NOT NULL, alarm_after interval NOT NULL, basis text NOT NULL);
-- A feed that has been failing for weeks and never asked to be watched.
INSERT INTO public.listing_feeds (source_slug, display_name, feed_url, feed_type, error_count) VALUES ('unwatched', 'Unwatched', 'https://unwatched.invalid', 'html', 82);

\ir ../migrations/20261225143000_gmtv_garage_source.sql

DO $$
DECLARE f public.listing_feeds; r jsonb;
BEGIN
  IF (SELECT count(*) FROM public.observation_sources WHERE slug = 'gmtv-garage' AND species = 'dealer' AND jsonb_array_length(species_evidence -> 'examined') = 4) <> 1
    THEN RAISE EXCEPTION 'source not registered with its evidence'; END IF;
  SELECT * INTO f FROM public.listing_feeds WHERE source_slug = 'gmtv_garage';
  -- The feed's pattern takes each car's page, without the closing slash, and not the listings index.
  IF (SELECT array_agg(m[1]) FROM regexp_matches('<loc>https://www.gmtvgarage.com/listings/10973/</loc><loc>https://www.gmtvgarage.com/listings/</loc>',
        '(' || (f.search_criteria ->> 'listing_url_regex') || ')', 'g') m) IS DISTINCT FROM ARRAY['https://www.gmtvgarage.com/listings/10973']
    THEN RAISE EXCEPTION 'listing pattern reads the wrong pages'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.classified_ask_sources c JOIN public.observation_sources o ON o.id = c.observation_source_id
                  WHERE c.source_platform = 'GMTV Garage' AND o.slug = 'gmtv-garage' AND c.admit_unpriced_with_photo) THEN RAISE EXCEPTION 'board admission missing'; END IF;

  r := public.assay_watched_listing_feeds();
  IF r ->> 'status' <> 'passed' OR (r ->> 'watched')::integer <> 1 THEN RAISE EXCEPTION 'a new feed must pass: %', r; END IF;
  UPDATE public.listing_feeds SET last_polled_at = now(), error_count = 3 WHERE id = f.id;
  IF public.assay_watched_listing_feeds(false) ->> 'status' <> 'passed' THEN RAISE EXCEPTION 'three failures are under the feed''s own limit of four'; END IF;
  UPDATE public.listing_feeds SET error_count = 4, last_error = 'blocked: dealer public inventory unavailable' WHERE id = f.id;
  BEGIN
    PERFORM public.assay_watched_listing_feeds();
    RAISE EXCEPTION 'watch stayed silent';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM !~ '^1 of 1 watched listing feeds have stopped: gmtv_garage: 4 failed polls in a row, last blocked' THEN RAISE; END IF;
  END;
  UPDATE public.listing_feeds SET error_count = 0, last_error = NULL, last_polled_at = now() - interval '25 hours' WHERE id = f.id;
  IF public.assay_watched_listing_feeds(false) ->> 'status' <> 'stopped' THEN RAISE EXCEPTION 'four missed polls went unnoticed'; END IF;
  UPDATE public.listing_feeds SET enabled = false WHERE id = f.id;
  IF public.assay_watched_listing_feeds(false) ->> 'status' <> 'passed' THEN RAISE EXCEPTION 'a disabled feed is not a stopped one'; END IF;
  IF has_function_privilege('anon', 'public.assay_watched_listing_feeds(boolean)', 'EXECUTE') THEN RAISE EXCEPTION 'anon can run the watch'; END IF;
END $$;

-- Run again over its own rows: nothing is duplicated and a hand-set value stays.
DROP FUNCTION public.assay_watched_listing_feeds(boolean);
\ir ../migrations/20261225143000_gmtv_garage_source.sql
DO $$ BEGIN
  IF (SELECT count(*) FROM public.listing_feeds) <> 2 OR (SELECT count(*) FROM public.observation_sources) <> 1 THEN RAISE EXCEPTION 'a second run duplicated rows'; END IF;
  IF (SELECT enabled FROM public.listing_feeds WHERE source_slug = 'gmtv_garage') THEN RAISE EXCEPTION 'a second run turned the feed back on'; END IF;
END $$;
\ir revert_20261225143000_gmtv_garage_source.sql
DO $$ BEGIN
  IF to_regprocedure('public.assay_watched_listing_feeds(boolean)') IS NOT NULL OR EXISTS (SELECT 1 FROM public.job_run_streak_rules) THEN RAISE EXCEPTION 'revert left the watch'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.observation_sources WHERE slug = 'gmtv-garage') THEN RAISE EXCEPTION 'revert removed the source'; END IF;
END $$;

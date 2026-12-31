-- Empty disposable Postgres only. Contract for 20261231161000: species with evidence, one feed, one registered job, safe to run twice.
\set ON_ERROR_STOP on
CREATE TYPE public.source_species AS ENUM ('dealer', 'timed_auction');
CREATE TYPE public.observation_kind AS ENUM ('listing', 'sale_result');
CREATE TABLE public.observation_sources (slug text PRIMARY KEY, species public.source_species, species_set public.source_species[], species_evidence jsonb,
  supported_observations public.observation_kind[], updated_at timestamptz);
INSERT INTO public.observation_sources (slug) VALUES ('dupontregistry'), ('dupont-registry');
CREATE TABLE public.listing_feeds (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), source_slug text NOT NULL, display_name text NOT NULL, feed_url text UNIQUE NOT NULL,
  feed_type text NOT NULL, search_criteria jsonb, enabled boolean, poll_interval_minutes integer);
CREATE SCHEMA IF NOT EXISTS cron;
CREATE TABLE cron.job (jobname text PRIMARY KEY, schedule text, command text);
CREATE FUNCTION cron.schedule(text, text, text) RETURNS bigint LANGUAGE sql AS
  $$ INSERT INTO cron.job VALUES ($1, $2, $3) ON CONFLICT (jobname) DO UPDATE SET schedule = $2, command = $3; SELECT 1::bigint $$;
CREATE TABLE public.registered (jobname text PRIMARY KEY);
CREATE FUNCTION public.job_registry_register(text, text, text, integer, integer, numeric, interval, numeric, text, text, boolean, integer, text) RETURNS void LANGUAGE sql AS
  $$ INSERT INTO public.registered VALUES ($1) ON CONFLICT DO NOTHING $$;

\ir ../migrations/20261231161000_dupont_live_feed.sql
\ir ../migrations/20261231161000_dupont_live_feed.sql

DO $$
DECLARE f public.listing_feeds; page text := 'href="/auction/2019-ferrari-portofino-5615" \"href\":\"/auction/1990-ferrari-f40-5279\" https://live.dupontregistry.com/auction/2011-bmw-1m-5538?x=1 /auction/archive /about-5';
BEGIN
  ASSERT (SELECT count(*) FROM public.listing_feeds) = 1, 'one feed';
  SELECT * INTO f FROM public.listing_feeds;
  ASSERT f.enabled AND f.poll_interval_minutes = 240 AND (f.search_criteria ->> 'alarm_after_failures')::int = 2, 'every 4 hours, watched';
  ASSERT (SELECT array_agg(m[1] ORDER BY m[1] COLLATE "C") FROM regexp_matches(page, '(' || (f.search_criteria ->> 'listing_url_regex') || ')', 'g') m)
    = ARRAY['/auction/1990-ferrari-f40-5279', '/auction/2019-ferrari-portofino-5615', 'https://live.dupontregistry.com/auction/2011-bmw-1m-5538'], 'only lot pages';
  ASSERT (SELECT species = 'timed_auction' AND jsonb_array_length(species_evidence -> 'examined') = 3 FROM public.observation_sources WHERE slug = 'dupontregistry'), 'species with evidence';
  ASSERT (SELECT species IS NULL FROM public.observation_sources WHERE slug = 'dupont-registry'), 'the dealer ads stay as they are';
  ASSERT (SELECT count(*) FROM cron.job j JOIN public.registered USING (jobname) WHERE j.jobname = 'extract-dupont-live' AND j.schedule = '43 */4 * * *') = 1, 'one registered job';
END $$;
UPDATE public.observation_sources SET species = 'dealer' WHERE slug = 'dupontregistry';
\set ON_ERROR_STOP off
\ir ../migrations/20261231161000_dupont_live_feed.sql
ROLLBACK;
\set ON_ERROR_STOP on
DO $$ BEGIN ASSERT (SELECT species = 'dealer' FROM public.observation_sources WHERE slug = 'dupontregistry'), 'another species is refused, not overwritten'; END $$;

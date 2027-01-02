-- Empty disposable Postgres only. Fourteen registered sources get a feed, a board row, a type map and a quiet rule each, once.
\set ON_ERROR_STOP on
CREATE TYPE public.source_species AS ENUM ('dealer', 'aggregator');
CREATE TYPE public.observation_kind AS ENUM ('listing', 'sale_result');
CREATE TABLE public.observation_sources (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), slug text UNIQUE NOT NULL, display_name text NOT NULL,
  category text NOT NULL, base_url text, supported_observations public.observation_kind[], species public.source_species,
  species_set public.source_species[], species_evidence jsonb, updated_at timestamptz DEFAULT now());
CREATE TABLE public.listing_feeds (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), source_slug text NOT NULL, display_name text NOT NULL, feed_url text UNIQUE NOT NULL,
  feed_type text NOT NULL, search_criteria jsonb DEFAULT '{}', enabled boolean NOT NULL DEFAULT true, poll_interval_minutes integer NOT NULL DEFAULT 15);
CREATE TABLE public.classified_ask_sources (source_platform text PRIMARY KEY, observation_source_id uuid NOT NULL REFERENCES public.observation_sources (id),
  requires_price boolean NOT NULL DEFAULT false, admit_unpriced_with_photo boolean NOT NULL DEFAULT false, sweep_every_hours integer, basis text NOT NULL);
CREATE TABLE public.field_evidence_source_type_map (raw_source_type text PRIMARY KEY, observation_source_slug text, method text NOT NULL, artifact_kind text NOT NULL,
  provenance_role text NOT NULL, basis text NOT NULL, mapped_by text NOT NULL);
CREATE TABLE public.source_flow_rules (source_key text PRIMARY KEY CHECK (source_key ~ '^[a-z0-9]+$'), display_name text NOT NULL,
  quiet_after interval NOT NULL CHECK (quiet_after >= interval '1 day'), basis text NOT NULL CHECK (length(btrim(basis)) >= 20));
INSERT INTO public.observation_sources (slug, display_name, category, species, species_set, species_evidence, supported_observations, base_url)
SELECT s, s, 'dealer', 'dealer', '{dealer}', '{"examined":["home"],"seen":"what was seen","examined_at":"2026-12-09"}',
       CASE s WHEN 'grand-prix-classics' THEN '{listing,sale_result}'::public.observation_kind[] END, CASE s WHEN 'fantasy-junction' THEN 'https://www.fantasyjunction.com' END
  FROM unnest(ARRAY['111-motorcars', 'casciomotors', 'city-of-cars', 'garage-kept-motors', 'blue-chip-fleet', 'motorcars-international', 'the-shop-clubs', 'fantasy-junction', 'mohr-imports', 'grand-prix-classics', 'wob', 'hartek', 'griots-motors']) s;

-- One source missing: nothing is written.
\set ON_ERROR_STOP off
\ir ../migrations/20270102003000_read_thirteen_dealers_and_jamesedition.sql
\set ON_ERROR_STOP on
DO $$ BEGIN IF EXISTS (SELECT 1 FROM public.listing_feeds) THEN RAISE EXCEPTION 'a half registration was kept'; END IF; END $$;

INSERT INTO public.observation_sources (slug, display_name, category, species, species_set, species_evidence, supported_observations, base_url)
VALUES ('jamesedition', 'JamesEdition', 'aggregator', 'aggregator', '{aggregator}', '{"examined":["x"],"seen":"y","examined_at":"2026-10-19"}', '{listing,sale_result}', 'https://www.jamesedition.com/cars');
\ir ../migrations/20270102003000_read_thirteen_dealers_and_jamesedition.sql
UPDATE public.listing_feeds SET enabled = false WHERE source_slug = 'hartek';
\ir ../migrations/20270102003000_read_thirteen_dealers_and_jamesedition.sql

DO $$
DECLARE v text;
BEGIN
  IF (SELECT count(*) FROM public.listing_feeds) <> 14 OR (SELECT count(*) FROM public.classified_ask_sources) <> 14
    OR (SELECT count(*) FROM public.field_evidence_source_type_map) <> 14 OR (SELECT count(*) FROM public.source_flow_rules) <> 14 THEN RAISE EXCEPTION 'rows are missing or doubled'; END IF;
  IF (SELECT enabled FROM public.listing_feeds WHERE source_slug = 'hartek') THEN RAISE EXCEPTION 'a second run turned a feed back on'; END IF;
  IF EXISTS (SELECT 1 FROM public.observation_sources WHERE base_url IS NULL OR NOT 'listing' = ANY (supported_observations)
      OR species_evidence ->> 'extractor' <> 'dealer_flow_v1' OR species_evidence -> 'before' ->> 'extractor' IS NOT NULL OR jsonb_array_length(species_evidence -> 'examined') <> 2)
    THEN RAISE EXCEPTION 'a source is half registered or its old evidence was lost'; END IF;
  SELECT supported_observations::text || base_url INTO v FROM public.observation_sources o WHERE slug = 'grand-prix-classics';
  IF v NOT LIKE '{listing,sale_result}%' THEN RAISE EXCEPTION 'a kind was dropped: %', v; END IF;
  IF (SELECT base_url FROM public.observation_sources WHERE slug = 'fantasy-junction') <> 'https://www.fantasyjunction.com' THEN RAISE EXCEPTION 'an address was overwritten'; END IF;
  IF (SELECT jsonb_array_length(search_criteria -> 'rotate') FROM public.listing_feeds WHERE source_slug = 'jamesedition') <> 3 THEN RAISE EXCEPTION 'JamesEdition lists are missing'; END IF;
END $$;

\ir revert_20270102003000_read_thirteen_dealers_and_jamesedition.sql
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM public.listing_feeds) OR EXISTS (SELECT 1 FROM public.classified_ask_sources) OR EXISTS (SELECT 1 FROM public.source_flow_rules)
    OR (SELECT count(*) FROM public.observation_sources) <> 14 THEN RAISE EXCEPTION 'revert is wrong'; END IF;
END $$;

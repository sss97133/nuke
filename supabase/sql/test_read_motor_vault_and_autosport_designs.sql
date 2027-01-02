-- Empty disposable Postgres only. Two registered dealers get a feed, a board row, a type map and a quiet rule each, once.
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
INSERT INTO public.observation_sources (slug, display_name, category, species, species_evidence, supported_observations)
VALUES ('motor-vault', 'Motor Vault', 'dealer', 'dealer', '{"examined":["x"],"seen":"what was seen"}', '{sale_result}'), ('autosport-designs', 'Autosport Designs', 'dealer', 'dealer', NULL, NULL);
\ir ../migrations/20270102013000_read_motor_vault_and_autosport_designs.sql
\ir ../migrations/20270102013000_read_motor_vault_and_autosport_designs.sql
DO $$ BEGIN
  IF (SELECT count(*) FROM public.listing_feeds) <> 2 OR (SELECT count(*) FROM public.classified_ask_sources) <> 2
    OR (SELECT count(*) FROM public.field_evidence_source_type_map) <> 2 OR (SELECT count(*) FROM public.source_flow_rules) <> 2 THEN RAISE EXCEPTION 'rows are missing or doubled'; END IF;
  IF (SELECT search_criteria ->> 'newest_first' FROM public.listing_feeds WHERE source_slug = 'autosport_designs') <> 'true' THEN RAISE EXCEPTION 'old sold cars would be read first'; END IF;
  IF (SELECT supported_observations::text || (species_evidence ->> 'seen') FROM public.observation_sources WHERE slug = 'motor-vault') <> '{sale_result,listing}what was seen' THEN RAISE EXCEPTION 'what the source said before was lost'; END IF;
END $$;
\ir revert_20270102013000_read_motor_vault_and_autosport_designs.sql
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM public.listing_feeds) OR EXISTS (SELECT 1 FROM public.classified_ask_sources) OR EXISTS (SELECT 1 FROM public.source_flow_rules)
    OR (SELECT count(*) FROM public.observation_sources) <> 2 THEN RAISE EXCEPTION 'revert is wrong'; END IF;
END $$;

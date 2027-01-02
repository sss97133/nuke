-- Empty disposable Postgres only. Registers the three sources once, keeps what was there, and is undone by its revert.
\set ON_ERROR_STOP on
CREATE TYPE public.source_species AS ENUM ('dealer', 'classifieds');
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
INSERT INTO public.observation_sources (slug, display_name, category, species, species_set, species_evidence)
VALUES ('affordable-classics', 'Affordable Classics', 'dealer', 'dealer', '{dealer}', '{"examined":["home"],"seen":"x","examined_at":"2026-12-09"}');

\ir ../migrations/20270102020000_fourbie_maple_affordable_sources.sql
UPDATE public.listing_feeds SET enabled = false WHERE source_slug = 'maple_motors';
\ir ../migrations/20270102020000_fourbie_maple_affordable_sources.sql

DO $$
DECLARE r record; v_read text[];
BEGIN
  IF (SELECT count(*) FROM public.observation_sources) <> 3 OR (SELECT count(*) FROM public.listing_feeds) <> 3
    OR (SELECT count(*) FROM public.classified_ask_sources) <> 3 OR (SELECT count(*) FROM public.source_flow_rules) <> 3
    THEN RAISE EXCEPTION 'rows are missing or doubled'; END IF;
  IF (SELECT enabled FROM public.listing_feeds WHERE source_slug = 'maple_motors') THEN RAISE EXCEPTION 'a second run turned a feed back on'; END IF;
  IF (SELECT species_evidence -> 'before' ->> 'examined_at' FROM public.observation_sources WHERE slug = 'affordable-classics') <> '2026-12-09'
    THEN RAISE EXCEPTION 'the evidence of 2026-12-09 was lost'; END IF;
  -- Feed, source, board and type map name the same thing.
  FOR r IN SELECT f.source_slug, f.search_criteria ->> 'listing_url_regex' AS pattern, o.id, c.source_platform, m.raw_source_type
             FROM public.listing_feeds f LEFT JOIN public.observation_sources o ON o.slug = replace(f.source_slug, '_', '-')
             LEFT JOIN public.classified_ask_sources c ON c.observation_source_id = o.id
             LEFT JOIN public.field_evidence_source_type_map m ON m.raw_source_type = f.source_slug AND m.observation_source_slug = o.slug LOOP
    IF r.id IS NULL OR r.source_platform IS NULL OR r.raw_source_type IS NULL THEN RAISE EXCEPTION '% is half registered', r.source_slug; END IF;
    SELECT array_agg(m[1]) INTO v_read FROM regexp_matches(CASE r.source_slug
      WHEN 'fourbie_exchange' THEN '<loc>https://www.fourbieexchange.com/listings</loc><loc>https://www.fourbieexchange.com/listing/1985-K10</loc>'
      WHEN 'maple_motors' THEN '<loc>https://www.maplemotors.com/inventory</loc><loc>https://www.maplemotors.com/inventory/1972-c-10-3795</loc>'
      ELSE '<loc>https://www.affordableclassicsinc.com/inventory</loc><loc>https://www.affordableclassicsinc.com/vehicle/1018239/1969-CAMARO/</loc>' END, '(' || r.pattern || ')', 'g') m;
    IF cardinality(v_read) IS DISTINCT FROM 1 THEN RAISE EXCEPTION '% reads the wrong pages: %', r.source_slug, v_read; END IF;
  END LOOP;
END $$;

\ir revert_20270102020000_fourbie_maple_affordable_sources.sql
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM public.listing_feeds) OR EXISTS (SELECT 1 FROM public.classified_ask_sources) OR EXISTS (SELECT 1 FROM public.source_flow_rules)
    OR (SELECT count(*) FROM public.observation_sources) <> 3 THEN RAISE EXCEPTION 'revert is wrong'; END IF;
END $$;

-- A site that another source already owns is refused.
UPDATE public.observation_sources SET slug = 'maple' WHERE slug = 'maple-motors';
\set ON_ERROR_STOP off
\ir ../migrations/20270102020000_fourbie_maple_affordable_sources.sql
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM public.listing_feeds) THEN RAISE EXCEPTION 'a second owner of a site was accepted'; END IF;
END $$;

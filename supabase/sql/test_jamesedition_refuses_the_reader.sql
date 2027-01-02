-- Empty disposable Postgres only. One feed and one rule go off, another source's stay on, and the revert brings both back.
\set ON_ERROR_STOP on
CREATE TABLE public.listing_feeds (source_slug text, enabled boolean, error_count integer, last_error text, search_criteria jsonb, updated_at timestamptz);
CREATE TABLE public.source_flow_rules (source_key text PRIMARY KEY, active boolean NOT NULL DEFAULT true);
INSERT INTO public.listing_feeds VALUES ('jamesedition', true, 1, 'x', '{"fetch_strategy":"dealer_sitemap","rotate":[1]}', now()), ('hartek', true, 0, NULL, '{"fetch_strategy":"dealer_sitemap"}', now());
INSERT INTO public.source_flow_rules (source_key) VALUES ('jamesedition'), ('hartek');
\ir ../migrations/20270102012000_jamesedition_refuses_the_reader.sql
DO $$ BEGIN
  IF (SELECT string_agg(source_slug, ',') FROM public.listing_feeds WHERE enabled) <> 'hartek' OR (SELECT string_agg(source_key, ',') FROM public.source_flow_rules WHERE active) <> 'hartek' THEN RAISE EXCEPTION 'the wrong source is off'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.listing_feeds WHERE search_criteria ? 'rotate') THEN RAISE EXCEPTION 'settings were lost'; END IF;
END $$;
\ir revert_20270102012000_jamesedition_refuses_the_reader.sql
DO $$ BEGIN
  IF (SELECT count(*) FROM public.listing_feeds WHERE enabled) <> 2 OR (SELECT count(*) FROM public.source_flow_rules WHERE active) <> 2 THEN RAISE EXCEPTION 'revert is wrong'; END IF;
END $$;

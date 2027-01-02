-- Empty disposable Postgres only. Two dealers come round sooner, one already sooner and one outside the list keep theirs, and the revert restores them.
\set ON_ERROR_STOP on
CREATE TABLE public.listing_feeds (source_slug text, poll_interval_minutes integer, search_criteria jsonb, updated_at timestamptz);
INSERT INTO public.listing_feeds SELECT s, m, '{"fetch_strategy":"dealer_sitemap"}', now() FROM (VALUES ('motorcars_111', 360), ('hartek', 720), ('mohr_imports', 30), ('gateway', 720)) v(s, m);
\ir ../migrations/20270102012100_read_new_dealers_hourly.sql
DO $$ BEGIN
  IF (SELECT string_agg(source_slug || poll_interval_minutes, ',' ORDER BY source_slug) FROM public.listing_feeds) <> 'gateway720,hartek180,mohr_imports30,motorcars_11160' THEN RAISE EXCEPTION 'intervals are wrong'; END IF;
END $$;
\ir revert_20270102012100_read_new_dealers_hourly.sql
DO $$ BEGIN
  IF (SELECT string_agg(source_slug || poll_interval_minutes, ',' ORDER BY source_slug) FROM public.listing_feeds) <> 'gateway720,hartek720,mohr_imports360,motorcars_111360' THEN RAISE EXCEPTION 'revert is wrong'; END IF;
END $$;

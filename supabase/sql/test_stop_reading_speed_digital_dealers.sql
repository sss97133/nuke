-- Empty disposable Postgres only. Three dealers stop, nothing else does, and the revert brings back only what this turned off.
\set ON_ERROR_STOP on
CREATE TABLE public.listing_feeds (source_slug text, feed_url text UNIQUE, enabled boolean, last_error text, search_criteria jsonb, updated_at timestamptz);
INSERT INTO public.listing_feeds VALUES ('gr_auto_gallery', 'a', true, 'x', '{"k":1}', now()), ('vanguard_motors', 'b', true, NULL, '{}', now()),
  ('streetside_classics', 'c', true, 'x', '{}', now()), ('streetside_classics', 'd', false, 'retired before', '{}', now()), ('gateway_classics', 'e', true, NULL, '{}', now());
\ir ../migrations/20270102003200_stop_reading_speed_digital_dealers.sql
\ir ../migrations/20270102003200_stop_reading_speed_digital_dealers.sql
DO $$ BEGIN
  IF (SELECT string_agg(feed_url, '' ORDER BY feed_url) FROM public.listing_feeds WHERE enabled) <> 'e' THEN RAISE EXCEPTION 'the wrong feeds are on'; END IF;
  IF (SELECT search_criteria ->> 'k' FROM public.listing_feeds WHERE feed_url = 'a') <> '1' THEN RAISE EXCEPTION 'settings were lost'; END IF;
END $$;
\ir revert_20270102003200_stop_reading_speed_digital_dealers.sql
DO $$ BEGIN
  IF (SELECT string_agg(feed_url, '' ORDER BY feed_url) FROM public.listing_feeds WHERE enabled) <> 'abce' THEN RAISE EXCEPTION 'the revert is wrong'; END IF;
END $$;

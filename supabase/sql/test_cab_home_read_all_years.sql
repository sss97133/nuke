\set ON_ERROR_STOP on
-- 20261231155200: the C&B home page feed takes every year, and its Firecrawl allowance is 0 at the balance floor.
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' THEN RAISE EXCEPTION 'Disposable contract database required'; END IF;
END $$;
CREATE TABLE public.firecrawl_params(key text PRIMARY KEY, value numeric, text_value text, note text NOT NULL, set_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE public.firecrawl_source_params(source text PRIMARY KEY, paused jsonb);
CREATE TABLE public.firecrawl_balance_log(id bigserial PRIMARY KEY, read_at timestamptz NOT NULL, remaining_credits numeric);
CREATE TABLE public.firecrawl_target_allocation(source text, vehicle_group text, monthly_credits numeric, computed_at timestamptz);
CREATE TABLE public.firecrawl_spend_log(source text, credits numeric, spent_at timestamptz, historical boolean NOT NULL DEFAULT false);
CREATE FUNCTION public.firecrawl_param(p_key text, p_default numeric) RETURNS numeric LANGUAGE sql STABLE AS
  $$ SELECT coalesce((SELECT value FROM public.firecrawl_params WHERE key = p_key), p_default) $$;
CREATE TABLE public.listing_feeds(id uuid PRIMARY KEY, source_slug text, feed_url text, enabled boolean, poll_interval_minutes integer, search_criteria jsonb, updated_at timestamptz);
INSERT INTO public.firecrawl_params(key, value, note) VALUES ('account_capacity_cars_and_bids', 1, 'x'), ('account_capacity_collecting-cars', 1, 'x');
INSERT INTO public.listing_feeds VALUES
  ('2b0fa29b-30ed-42ce-8677-0a9eebe6d13b', 'carsandbids', 'https://carsandbids.com/', true, 1440,
   '{"slug_year_max": 1991, "slug_year_min": 1964, "fetch_strategy": "firecrawl_html", "listing_url_regex": "r"}', now()),
  ('00000000-0000-0000-0000-000000000001', 'other', 'https://example.com/', true, 1440, '{"slug_year_max": 1991, "slug_year_min": 1964}', now());

\ir ../migrations/20261231155200_cab_home_read_all_years.sql

DO $$ BEGIN
  ASSERT (SELECT poll_interval_minutes = 240 AND search_criteria = '{"fetch_strategy": "firecrawl_html", "listing_url_regex": "r"}'::jsonb
          FROM public.listing_feeds WHERE source_slug = 'carsandbids'), 'every year, every 4 hours, nothing else changed';
  ASSERT (SELECT poll_interval_minutes = 1440 AND search_criteria ? 'slug_year_min' FROM public.listing_feeds WHERE source_slug = 'other'), 'another feed is untouched';
  ASSERT public.firecrawl_allowance('cars_and_bids') = 1, 'no balance logged: as before';
  INSERT INTO public.firecrawl_balance_log(read_at, remaining_credits) VALUES (now() - interval '2 hours', 50), (now() - interval '1 hour', 8036);
  ASSERT public.firecrawl_allowance('cars_and_bids') = 1, 'the newest balance decides, not an older low one';
  INSERT INTO public.firecrawl_balance_log(read_at, remaining_credits) VALUES (now(), 100);
  ASSERT public.firecrawl_allowance('cars_and_bids') = 0, 'at the floor: refused';
  ASSERT public.firecrawl_allowance('collecting-cars') = 1, 'the floor is Cars & Bids only';
  UPDATE public.firecrawl_balance_log SET remaining_credits = 101 WHERE remaining_credits = 100;
  ASSERT public.firecrawl_allowance('cars_and_bids') = 1, 'above the floor: allowed';
  INSERT INTO public.firecrawl_source_params VALUES ('cars_and_bids', '{"reason": "x"}');
  ASSERT public.firecrawl_allowance('cars_and_bids') = 0, 'a pause still refuses';
END $$;

-- A feed that is no longer the row this was written for is refused, and nothing of the run stays.
UPDATE public.listing_feeds SET poll_interval_minutes = 60 WHERE source_slug = 'carsandbids';
DELETE FROM public.firecrawl_params WHERE key = 'account_floor_cars_and_bids';
\set ON_ERROR_STOP off
\ir ../migrations/20261231155200_cab_home_read_all_years.sql
\set ON_ERROR_STOP on
DO $$ BEGIN
  ASSERT (SELECT poll_interval_minutes = 60 FROM public.listing_feeds WHERE source_slug = 'carsandbids'), 'a changed feed keeps its interval';
  ASSERT NOT EXISTS (SELECT 1 FROM public.firecrawl_params WHERE key = 'account_floor_cars_and_bids'), 'the whole run was rolled back';
END $$;

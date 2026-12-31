-- The feed a person gets is made from what that person does. app_events is the log (track.ts writes it, signed in or out);
-- feed_pool is what can be shown, each live ad with how its ask compares with ads like it; feed_next folds one session's
-- own events into leanings and returns the next ads, with the reason for each. What a person asks the marble for is an
-- event too (feed.want), so the log is the only state.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

CREATE TABLE IF NOT EXISTS public.feed_pool (
  listing_id uuid PRIMARY KEY,
  vehicle_id uuid NOT NULL REFERENCES public.vehicles (id) ON DELETE CASCADE,
  model_year int NOT NULL,
  make text NOT NULL,
  model text NOT NULL,
  family text NOT NULL,
  ask int NOT NULL CHECK (ask > 0),
  peers int NOT NULL,
  cheaper int NOT NULL,
  location text,
  state text,
  url text,
  platform text,
  first_seen_at timestamptz,
  words text NOT NULL
);
CREATE INDEX IF NOT EXISTS feed_pool_vehicle_id_idx ON public.feed_pool (vehicle_id);
COMMENT ON TABLE public.feed_pool IS 'What the feed can show: one row per vehicle with a live ad seen in the last 14 days, and how its ask compares with ads like it. Computed from marketplace_listings and vehicles by feed_pool_refresh(); never edited by hand.';
COMMENT ON COLUMN public.feed_pool.listing_id IS 'marketplace_listings.id of the ad.';
COMMENT ON COLUMN public.feed_pool.vehicle_id IS 'vehicles.id the ad is keyed to.';
COMMENT ON COLUMN public.feed_pool.model_year IS 'vehicles.year.';
COMMENT ON COLUMN public.feed_pool.make IS 'vehicles.make in title case, so one brand is one value.';
COMMENT ON COLUMN public.feed_pool.model IS 'vehicles.model as stored.';
COMMENT ON COLUMN public.feed_pool.family IS 'First word of the model in lower case, such as bronco. Ads are compared inside make, family and a six-year band.';
COMMENT ON COLUMN public.feed_pool.ask IS 'Asking price in US dollars. Placeholder prices such as 1234 are left out of the pool.';
COMMENT ON COLUMN public.feed_pool.peers IS 'How many pool ads share its make, family and six-year band, itself included.';
COMMENT ON COLUMN public.feed_pool.cheaper IS 'How many of those peers ask less.';
COMMENT ON COLUMN public.feed_pool.location IS 'Town and state as the ad gives them. Blank when the ad has none.';
COMMENT ON COLUMN public.feed_pool.state IS 'Two-letter state read from the end of location. Blank when it is not there.';
COMMENT ON COLUMN public.feed_pool.url IS 'Link to the ad.';
COMMENT ON COLUMN public.feed_pool.platform IS 'Where the ad is, as marketplace_listings.platform.';
COMMENT ON COLUMN public.feed_pool.first_seen_at IS 'When Nuke first saw the ad.';
COMMENT ON COLUMN public.feed_pool.words IS 'Title and ad text in lower case, for matching a request. Never returned to a visitor: ad text can hold contact details.';
ALTER TABLE public.feed_pool ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.feed_pool FROM anon, authenticated;

CREATE OR REPLACE FUNCTION public.feed_pool_refresh() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' SET statement_timeout = '180s' AS $f$
DECLARE v_up int; v_out int;
BEGIN
  CREATE TEMP TABLE _feed_pool ON COMMIT DROP AS
  WITH ad AS (
    SELECT DISTINCT ON (m.vehicle_id) m.id AS listing_id, m.vehicle_id, v.year AS model_year, initcap(lower(btrim(v.make))) AS make,
      btrim(v.model) AS model, lower(split_part(btrim(v.model), ' ', 1)) AS family, coalesce(m.current_price, m.price)::int AS ask,
      m.location, substring(m.location FROM ',\s*([A-Z]{2})\s*$') AS state, m.url, m.platform, m.first_seen_at,
      left(lower(coalesce(m.title, '') || ' ' || m.description), 1500) AS words
    FROM public.marketplace_listings m JOIN public.vehicles v ON v.id = m.vehicle_id
    WHERE m.last_seen_at > now() - interval '14 days' AND lower(m.status) IN ('active', 'available') AND m.removed_at IS NULL
      AND length(m.description) > 40 AND coalesce(m.current_price, m.price) BETWEEN 500 AND 500000
      AND coalesce(m.current_price, m.price) NOT IN (1111, 1234, 11111, 12345, 111111, 123456)
      AND v.is_public AND v.year BETWEEN 1900 AND 2028 AND v.make IS NOT NULL AND length(btrim(v.model)) > 0
    ORDER BY m.vehicle_id, m.last_seen_at DESC
  ), told AS (
    SELECT ad.*, (count(*) OVER w)::int AS peers, (rank() OVER (w ORDER BY ask) - 1)::int AS cheaper, avg(ask) OVER w AS peer_avg
    FROM ad WINDOW w AS (PARTITION BY make, family, model_year / 6)
  )
  -- an ask under an eighth of its peers' average is a deposit, a part or bait, not a car's price
  SELECT * FROM told WHERE peers < 8 OR ask >= peer_avg * 0.125;

  INSERT INTO public.feed_pool AS p (listing_id, vehicle_id, model_year, make, model, family, ask, peers, cheaper, location, state, url, platform, first_seen_at, words)
  SELECT listing_id, vehicle_id, model_year, make, model, family, ask, peers, cheaper, location, state, url, platform, first_seen_at, words FROM _feed_pool
  ON CONFLICT (listing_id) DO UPDATE SET (vehicle_id, model_year, make, model, family, ask, peers, cheaper, location, state, url, words) =
    (excluded.vehicle_id, excluded.model_year, excluded.make, excluded.model, excluded.family, excluded.ask, excluded.peers, excluded.cheaper, excluded.location, excluded.state, excluded.url, excluded.words)
  WHERE (p.ask, p.peers, p.cheaper, p.vehicle_id, p.model, p.words) IS DISTINCT FROM (excluded.ask, excluded.peers, excluded.cheaper, excluded.vehicle_id, excluded.model, excluded.words);
  GET DIAGNOSTICS v_up = ROW_COUNT;
  -- an empty read is a failed read: keep the last good pool
  IF EXISTS (SELECT 1 FROM _feed_pool) THEN
    DELETE FROM public.feed_pool p WHERE NOT EXISTS (SELECT 1 FROM _feed_pool n WHERE n.listing_id = p.listing_id);
    GET DIAGNOSTICS v_out = ROW_COUNT;
  END IF;
  DROP TABLE _feed_pool;
  RETURN jsonb_build_object('written', v_up, 'left', coalesce(v_out, 0));
END $f$;
COMMENT ON FUNCTION public.feed_pool_refresh() IS 'Recomputes feed_pool from live ads; writes only rows that changed. Run hourly by cron feed-pool-refresh.';
REVOKE ALL ON FUNCTION public.feed_pool_refresh() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.feed_pool_refresh() TO service_role;

CREATE OR REPLACE FUNCTION public.feed_next(p_session text, p_limit int DEFAULT 6)
RETURNS TABLE (listing_id uuid, vehicle_id uuid, model_year int, make text, model text, family text, ask int, peers int, cheaper int,
  location text, state text, url text, platform text, first_seen_at timestamptz, image text, because text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $f$
WITH me AS MATERIALIZED (
  SELECT e.event, e.props, least(e.created_at, now()) AS at FROM public.app_events e
  WHERE length(p_session) BETWEEN 20 AND 64 AND e.session_key = p_session AND e.event LIKE 'feed.%' AND e.created_at > now() - interval '45 days'
  ORDER BY e.created_at DESC LIMIT 4000
), seen AS (SELECT DISTINCT props->>'id' AS id FROM me WHERE event = 'feed.see'),
want AS (SELECT props->'filter' AS f FROM me WHERE event = 'feed.want' ORDER BY at DESC LIMIT 1),
act AS (
  -- a pause counts by how long, a flick past counts against, a deliberate act counts most, and all of it fades
  SELECT props->>'make' AS make, props->>'family' AS family, props->>'state' AS state,
    CASE WHEN props->>'year' ~ '^\d{4}$' THEN (props->>'year')::int / 10 END AS decade,
    CASE WHEN props->>'ask' ~ '^\d{3,6}$' THEN floor(ln((props->>'ask')::numeric) * 2)::int END AS band,
    exp(-extract(epoch FROM now() - at) / 864000.0) * CASE event
      WHEN 'feed.dwell' THEN CASE WHEN props->>'ms' ~ '^\d{1,7}$' THEN ln(1 + least((props->>'ms')::numeric, 60000) / 1000) - 1.1 ELSE 0 END
      WHEN 'feed.photo' THEN 1 WHEN 'feed.open' THEN 3 WHEN 'feed.more' THEN 5 WHEN 'feed.save' THEN 6 WHEN 'feed.share' THEN 6 WHEN 'feed.less' THEN -7 ELSE 0 END AS w
  FROM me WHERE event IN ('feed.dwell', 'feed.photo', 'feed.open', 'feed.more', 'feed.save', 'feed.share', 'feed.less')
), by_make AS (SELECT make, greatest(-8, least(8, sum(w))) AS w FROM act GROUP BY 1),
by_family AS (SELECT make, family, greatest(-14, least(10, sum(w) * 1.5)) AS w FROM act GROUP BY 1, 2),
by_decade AS (SELECT decade, greatest(-5, least(5, sum(w) * .6)) AS w FROM act GROUP BY 1),
by_band AS (SELECT band, greatest(-5, least(5, sum(w) * .6)) AS w FROM act GROUP BY 1),
by_state AS (SELECT state, greatest(-3, least(4, sum(w) * .4)) AS w FROM act GROUP BY 1),
scored AS (
  SELECT p.*, coalesce(bf.w, 0) AS wf, coalesce(bm.w, 0) AS wm,
    coalesce((SELECT f <> '{}'::jsonb
      AND (f->>'make' IS NULL OR lower(p.make) = lower(f->>'make'))
      AND (f->>'family' IS NULL OR p.family = lower(f->>'family'))
      AND (jsonb_typeof(f->'q') IS DISTINCT FROM 'array' OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements_text(f->'q') t(x) WHERE position(lower(t.x) IN p.words) = 0))
      AND (f->>'state' IS NULL OR p.state = upper(f->>'state'))
      AND (f->>'max' IS NULL OR (f->>'max' ~ '^\d{1,7}$' AND p.ask <= (f->>'max')::int))
      AND (f->>'min' IS NULL OR (f->>'min' ~ '^\d{1,7}$' AND p.ask >= (f->>'min')::int))
      AND (f->>'from' IS NULL OR (f->>'from' ~ '^\d{4}$' AND p.model_year >= (f->>'from')::int))
      AND (f->>'to' IS NULL OR (f->>'to' ~ '^\d{4}$' AND p.model_year <= (f->>'to')::int))
      FROM want), false) AS asked,
    CASE WHEN p.peers >= 8 THEN (1 - p.cheaper::numeric / p.peers) * 4 ELSE 1 END
      + CASE WHEN p.model_year < 1996 THEN 3 ELSE 0 END + CASE WHEN p.first_seen_at > now() - interval '2 days' THEN 1.5 ELSE 0 END
      + coalesce(bf.w, 0) + coalesce(bm.w, 0) + coalesce(bd.w, 0) + coalesce(bb.w, 0) + coalesce(bs.w, 0)
      + abs(hashtext(p.listing_id::text || p_session) % 100) / 40.0 AS s
  FROM public.feed_pool p
  LEFT JOIN by_make bm ON bm.make = p.make LEFT JOIN by_family bf ON bf.make = p.make AND bf.family = p.family
  LEFT JOIN by_decade bd ON bd.decade = p.model_year / 10 LEFT JOIN by_band bb ON bb.band = floor(ln(p.ask::numeric) * 2)::int
  LEFT JOIN by_state bs ON bs.state = p.state
  WHERE NOT EXISTS (SELECT 1 FROM seen WHERE seen.id = p.listing_id::text)
), spread AS (
  -- the same model twice in a row gets dull, unless it was asked for
  SELECT scored.*, s + CASE WHEN asked THEN 40 ELSE -2.5 * (row_number() OVER (PARTITION BY scored.make, scored.family ORDER BY s DESC) - 1) END AS rank
  FROM scored
), top AS MATERIALIZED (SELECT * FROM spread ORDER BY rank DESC, listing_id LIMIT least(greatest(p_limit, 1), 20) * 4)
SELECT t.listing_id, t.vehicle_id, t.model_year, t.make, t.model, t.family, t.ask, t.peers, t.cheaper, t.location, t.state, t.url, t.platform, t.first_seen_at,
  coalesce(i.medium_url, i.image_url, i.thumbnail_url),
  CASE WHEN t.asked THEN 'asked' WHEN t.wf >= 3 THEN 'family' WHEN t.peers >= 8 AND t.cheaper <= t.peers * .1 THEN 'low' WHEN t.wm >= 3 THEN 'make' WHEN t.first_seen_at > now() - interval '2 days' THEN 'new' ELSE 'try' END
FROM top t JOIN public.vehicle_card_images((SELECT array_agg(top.vehicle_id) FROM top)) i ON i.vehicle_id = t.vehicle_id
WHERE coalesce(i.medium_url, i.image_url, i.thumbnail_url) IS NOT NULL
ORDER BY t.rank DESC, t.listing_id LIMIT least(greatest(p_limit, 1), 20)
$f$;
COMMENT ON FUNCTION public.feed_next(text, int) IS 'The next ads for one session, ranked by that session''s own feed.* events in app_events, never repeating one it has seen. because: asked, family, low, make, new or try. Returns no ad text and no seller.';
GRANT EXECUTE ON FUNCTION public.feed_next(text, int) TO anon, authenticated, service_role;

-- The marble's reader. It runs as the person asking, so row security and column grants decide what it can see, and the
-- transaction is read-only before their query starts, which Postgres does not let the query undo.
CREATE OR REPLACE FUNCTION public.marble_query(p_sql text) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = 'public' AS $f$
DECLARE v jsonb;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'sign in first' USING errcode = '28000'; END IF;
  IF length(p_sql) > 6000 OR p_sql !~* '^\s*(select|with)\M' OR position(';' IN p_sql) > 0 THEN
    RAISE EXCEPTION 'one select, no semicolon, under 6000 characters' USING errcode = '22023';
  END IF;
  PERFORM set_config('transaction_read_only', 'on', true);
  EXECUTE 'SELECT coalesce(jsonb_agg(to_jsonb(r)), ''[]''::jsonb) FROM (SELECT * FROM (' || p_sql || E'\n) q LIMIT 50) r' INTO v;
  RETURN v;
END $f$;
COMMENT ON FUNCTION public.marble_query(text) IS 'One read-only select, run as the caller under row security, at most 50 rows. The marble in the feed calls it through agent-chat.';
REVOKE ALL ON FUNCTION public.marble_query(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.marble_query(text) TO authenticated;

SELECT cron.schedule('feed-pool-refresh', '41 * * * *', $c$SET client_min_messages = error; SELECT public.feed_pool_refresh();$c$);
COMMIT;

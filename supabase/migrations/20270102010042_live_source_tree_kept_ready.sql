-- live_source_tree: keep the tree ready to read, and read the auction lots once an hour.
--
-- WHY. Measured on prod 2027-01-02, after 20270102003401's first run:
--   * live_source_listings_refresh() took 42.7 s and added 993 rows. Its reads, not its writes, spent the time: the auction
--     lots 12 s cold (12,675 rows), and the sources with no rule yet 16 s for 0 rows, because it filtered every listing of the
--     week (65,567) by a computed key.
--   * live_source_tree() took 0.49 s for 98,152 buffers, on the home page's first read.
-- WHAT.
--   * live_source_tree_now holds the tree the refresh made. live_source_tree() returns that row, and builds the tree itself
--     only when the row is over an hour old or missing, so a stopped job can not freeze the page.
--   * live_source_tree_build() is the old live_source_tree() body, with the holdings read once.
--   * live_source_listings_refresh() reads the lots in the run of each hour's first quarter and carries them in the others,
--     and finds the ads of a source with no rule by the (source_platform, event_type, event_status, updated_at) index.
-- Tables touched: live_source_tree_now (new, 1 row). No testimony table, no grant on an existing table.
-- REVERT. DROP FUNCTION live_source_listings_refresh(integer, interval, boolean), live_source_tree_build(); DROP TABLE
--   live_source_tree_now; and re-create live_source_listings_refresh and live_source_tree from 20270102003401.
-- Contract: supabase/sql/test_live_source_tree.sql.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

CREATE TABLE IF NOT EXISTS public.live_source_tree_now (
  one     boolean PRIMARY KEY DEFAULT true CHECK (one),
  tree    jsonb NOT NULL,
  made_at timestamptz NOT NULL,
  lots_at timestamptz
);
ALTER TABLE public.live_source_tree_now ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.live_source_tree_now FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.live_source_tree_now TO service_role;
COMMENT ON TABLE public.live_source_tree_now IS 'One row: the source tree as live_source_listings_refresh() last made it, for live_source_tree(). Derived, never testimony.';
COMMENT ON COLUMN public.live_source_tree_now.one IS 'Always true: the table holds one row.';
COMMENT ON COLUMN public.live_source_tree_now.tree IS 'What live_source_tree() returns; its shape is on that function.';
COMMENT ON COLUMN public.live_source_tree_now.made_at IS 'When the tree was made.';
COMMENT ON COLUMN public.live_source_tree_now.lots_at IS 'When the auction lots were last read from vehicle_events.';

CREATE OR REPLACE FUNCTION public.live_source_tree_build()
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $fn$
  WITH map AS MATERIALIZED (
    SELECT raw_key, canon_key FROM public.browse_source_key_map()
  ), src AS MATERIALIZED (
    SELECT DISTINCT ON (k.nslug) k.nslug, o.slug, o.species::text AS species, o.business_id, b.logo_url, b.business_type,
           coalesce(nullif(btrim(regexp_replace(o.display_name, '\s*\([^)]*\)\s*$', '')), ''), nullif(btrim(b.name), ''), o.slug) AS name
      FROM public.browse_source_keys() k
      JOIN public.observation_sources o
        ON o.market_slug IS NULL AND o.species IS NOT NULL AND regexp_replace(lower(o.slug), '[^a-z0-9]', '', 'g') = k.nslug
      LEFT JOIN public.organizations b ON b.id = o.business_id
     ORDER BY k.nslug, o.created_at, o.slug
  ), hold AS MATERIALIZED (
    SELECT h.nslug, h.episodes, h.last_seen FROM public.mv_source_holdings h
     WHERE h.level = 0 AND h.nslug = ANY (ARRAY(SELECT s.nslug FROM src s))
  ), live AS (
    SELECT l.nslug, count(*) AS live, count(*) FILTER (WHERE l.kind = 'bidding') AS bidding,
           count(*) FILTER (WHERE l.kind = 'upcoming') AS upcoming,
           count(*) FILTER (WHERE l.kind = 'upcoming' AND l.ends_at IS NULL) AS undated,
           count(*) FILTER (WHERE l.taste >= 60) AS preferred
      FROM public.live_source_listings l
     WHERE l.ends_at IS NULL OR l.ends_at > now()
     GROUP BY 1
  ), hours AS (
    SELECT coalesce(m.canon_key, h.source_key) AS nslug, max(h.hour) AS last_landed,
           coalesce(sum(h.records) FILTER (WHERE h.hour > now() - interval '24 hours'), 0) AS new_24h
      FROM public.market_source_hours h LEFT JOIN map m ON m.raw_key = h.source_key
     WHERE h.records > 0
     GROUP BY 1
  ), rules AS (
    SELECT coalesce(m.canon_key, r.source_key) AS nslug, max(r.quiet_after) AS quiet_after
      FROM public.source_flow_rules r LEFT JOIN map m ON m.raw_key = r.source_key
     WHERE r.active GROUP BY 1
  ), elsewhere AS (
    -- a dealer's own cars open at an auction source now, already counted there
    SELECT s.nslug, count(DISTINCT l.vehicle_id) AS lots
      FROM public.live_source_listings l
      JOIN public.organization_vehicles ov ON ov.vehicle_id = l.vehicle_id AND ov.listing_status = 'for_sale'
                                          AND ov.hidden_from_public IS NOT TRUE
      JOIN src s ON s.business_id = ov.organization_id AND s.species = 'dealer' AND s.nslug <> l.nslug
     WHERE l.kind IN ('bidding', 'upcoming') AND (l.ends_at IS NULL OR l.ends_at > now())
     GROUP BY 1
  ), row_ AS (
    SELECT s.*, coalesce(l.live, 0) AS live, coalesce(l.bidding, 0) AS bidding, coalesce(l.upcoming, 0) AS upcoming,
           coalesce(l.undated, 0) AS undated, coalesce(l.preferred, 0) AS preferred, coalesce(h.new_24h, 0) AS new_24h,
           greatest(h.last_landed, hold.last_seen) AS last_landed, e.lots AS elsewhere,
           greatest(h.last_landed, hold.last_seen) < now() - coalesce(r.quiet_after, interval '7 days') AS late
      FROM src s
      LEFT JOIN live l ON l.nslug = s.nslug
      LEFT JOIN hours h ON h.nslug = s.nslug
      LEFT JOIN rules r ON r.nslug = s.nslug
      LEFT JOIN elsewhere e ON e.nslug = s.nslug
      LEFT JOIN hold ON hold.nslug = s.nslug
     WHERE l.live > 0 OR h.last_landed IS NOT NULL OR hold.episodes > 0
  ), groups AS (
    SELECT r.species, coalesce(g.ord, 99) AS ord,
           sum(r.live) AS live, sum(r.preferred) AS preferred, count(*) FILTER (WHERE r.live > 0) AS live_sources,
           coalesce(jsonb_agg(jsonb_build_object(
             'slug', r.slug, 'name', r.name, 'logo_url', r.logo_url, 'business_type', r.business_type, 'live', r.live,
             'bidding', r.bidding, 'upcoming', r.upcoming, 'undated', r.undated, 'preferred', r.preferred, 'new_24h', r.new_24h,
             'last_landed', r.last_landed, 'late', coalesce(r.late, false)) ORDER BY r.live DESC, r.name)
             FILTER (WHERE r.live > 0), '[]'::jsonb) AS sources,
           coalesce(jsonb_agg(jsonb_build_object('slug', r.slug, 'name', r.name, 'last_landed', r.last_landed)
             ORDER BY r.last_landed DESC NULLS LAST, r.name) FILTER (WHERE r.live = 0 AND r.elsewhere IS NULL), '[]'::jsonb) AS quiet,
           coalesce(jsonb_agg(jsonb_build_object('slug', r.slug, 'name', r.name, 'lots', r.elsewhere)
             ORDER BY r.elsewhere DESC, r.name) FILTER (WHERE r.elsewhere IS NOT NULL), '[]'::jsonb) AS elsewhere
      FROM row_ r
      LEFT JOIN (SELECT x.value ->> 'species' AS species, x.ordinality AS ord
                   FROM jsonb_array_elements(public.source_species_groups()) WITH ORDINALITY x) g ON g.species = r.species
     GROUP BY 1, 2
  )
  SELECT jsonb_build_object(
    'as_of', now(),
    'folded_at', (SELECT max(folded_at) FROM public.live_source_listings),
    'live', coalesce(sum(g.live), 0), 'preferred', coalesce(sum(g.preferred), 0), 'sources', coalesce(sum(g.live_sources), 0),
    'quiet', coalesce(sum(jsonb_array_length(g.quiet)), 0),
    'groups', coalesce(jsonb_agg(jsonb_build_object(
      'species', g.species, 'label', public.source_species_label(g.species::public.source_species), 'live', g.live,
      'preferred', g.preferred, 'sources', g.sources, 'quiet', g.quiet, 'elsewhere', g.elsewhere)
      ORDER BY (g.live > 0) DESC, g.live DESC, g.ord), '[]'::jsonb))
  FROM groups g
$fn$;
REVOKE ALL ON FUNCTION public.live_source_tree_build() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.live_source_tree_build() TO service_role;
COMMENT ON FUNCTION public.live_source_tree_build() IS 'Makes the source tree from live_source_listings; read it through live_source_tree().';

CREATE OR REPLACE FUNCTION public.live_source_tree()
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $fn$
  SELECT coalesce((SELECT n.tree FROM public.live_source_tree_now n WHERE n.made_at > now() - interval '1 hour'),
                  public.live_source_tree_build())
$fn$;

DROP FUNCTION IF EXISTS public.live_source_listings_refresh(integer, interval);
CREATE OR REPLACE FUNCTION public.live_source_listings_refresh(p_new_max integer DEFAULT 30000, p_budget interval DEFAULT interval '30 seconds',
  p_lots boolean DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $fn$
DECLARE
  t0 timestamptz := clock_timestamp();
  v_want integer; v_asks integer; v_gone integer; v_changed integer; v_new integer; v_left integer;
  v_last integer; v_at integer; v_batch integer;
  v_lots boolean := coalesce(p_lots, extract(minute FROM now()) < 15
    OR NOT EXISTS (SELECT 1 FROM public.live_source_tree_now n WHERE n.lots_at > now() - interval '70 minutes'));
BEGIN
  CREATE TEMP TABLE _live_keys ON COMMIT DROP AS
    SELECT k.nslug, o.species
      FROM public.browse_source_keys() k
      CROSS JOIN LATERAL (
        SELECT s.species::text AS species FROM public.observation_sources s
         WHERE s.market_slug IS NULL AND s.species IS NOT NULL
           AND regexp_replace(lower(s.slug), '[^a-z0-9]', '', 'g') = k.nslug
         ORDER BY s.created_at, s.slug LIMIT 1) o;

  CREATE TEMP TABLE _live_map ON COMMIT DROP AS SELECT m.raw_key, m.canon_key FROM public.browse_source_key_map() m;
  CREATE UNIQUE INDEX ON _live_map (raw_key);
  -- Every spelling the registry and the holdings fold know of a source, as vehicle_events.source_platform holds it.
  CREATE TEMP TABLE _live_spelled ON COMMIT DROP AS
    SELECT DISTINCT k.nslug, k.species, x.spelling
      FROM (SELECT unnest(h.source_slugs) AS spelling FROM public.mv_source_holdings h
             WHERE h.level = 0 AND h.nslug = ANY (ARRAY(SELECT j.nslug FROM _live_keys j))
            UNION SELECT o.slug FROM public.observation_sources o WHERE o.slug IS NOT NULL
            UNION SELECT o.display_name FROM public.observation_sources o WHERE o.display_name IS NOT NULL) x
      CROSS JOIN LATERAL (SELECT regexp_replace(lower(x.spelling), '[^a-z0-9]', '', 'g') AS raw) r
      LEFT JOIN _live_map m ON m.raw_key = r.raw
      JOIN _live_keys k ON k.nslug = coalesce(m.canon_key, r.raw);

  CREATE TEMP TABLE _live_want (
    event_id uuid PRIMARY KEY, vehicle_id uuid NOT NULL, nslug text NOT NULL, kind text NOT NULL,
    price numeric, taste integer, listed_at timestamptz NOT NULL, ends_at timestamptz
  ) ON COMMIT DROP;

  -- Ads: the live asks as the classified fold already decides them.
  INSERT INTO _live_want
  SELECT a.event_id, a.vehicle_id, k.nslug, 'ask', a.current_price, a.taste, a.listed_at, a.ends_at
    FROM public.classified_asks_live a
    JOIN (SELECT s.source_platform, coalesce(m.canon_key, r.raw) AS nslug
            FROM public.classified_ask_sources s
            CROSS JOIN LATERAL (SELECT regexp_replace(lower(s.source_platform), '[^a-z0-9]', '', 'g') AS raw) r
            LEFT JOIN public.browse_source_key_map() m ON m.raw_key = r.raw) p USING (source_platform)
    JOIN _live_keys k ON k.nslug = p.nslug
   WHERE a.live_until > now();
  GET DIAGNOSTICS v_asks = ROW_COUNT;

  -- Auction lots: read from the record once an hour (12 s cold on 2027-01-02, 12,675 rows), and carried from the last fold in
  -- the runs between. The listings reader takes price and status from the live row either way.
  IF v_lots THEN
  INSERT INTO _live_want
  SELECT DISTINCT ON (x.nslug, x.vehicle_id) x.event_id, x.vehicle_id, x.nslug, x.kind, x.price, NULL, x.listed_at, x.ends_at
    FROM (
      SELECT e.id AS event_id, e.vehicle_id, p.nslug, c.ends_at,
             coalesce(nullif(e.current_price, 0), nullif(e.high_bid, 0)) AS price,
             coalesce(e.started_at, e.created_at) AS listed_at, e.updated_at,
             CASE
               WHEN c.ends_at <= now() THEN NULL
               WHEN e.event_status IN ('active', 'live', 'open') THEN
                 CASE WHEN c.ends_at IS NOT NULL
                        OR greatest(e.updated_at, public.browse_source_when(e.metadata ->> 'source_observed_at')) > now() - interval '3 days'
                      THEN 'bidding' END
               WHEN c.ends_at IS NOT NULL THEN 'upcoming'
               WHEN p.species = 'block_house' AND e.created_at > now() - interval '60 days' THEN 'upcoming'
             END AS kind
        FROM (
          SELECT x.nslug, x.species, x.spelling FROM _live_spelled x WHERE x.species IN ('timed_auction', 'block_house')
        ) p
        JOIN public.vehicle_events e
          ON e.source_platform = p.spelling AND e.event_type = 'auction'
         AND e.event_status IN ('active', 'live', 'open', 'listed', 'upcoming', 'pending')
         AND (e.ended_at IS NULL OR e.ended_at > now())
        CROSS JOIN LATERAL (
          SELECT coalesce(e.ended_at, public.browse_source_when(e.metadata ->> 'listing_ends_at', true),
                          public.browse_source_when(e.metadata ->> 'sale_ends_on', true),
                          public.browse_source_when(e.metadata ->> 'auction_date', true),
                          public.browse_source_when(e.metadata ->> 'auction_end_date', true)) AS ends_at) c
       WHERE e.vehicle_id IS NOT NULL AND e.sold_at IS NULL AND e.duplicate_of_event_id IS NULL
    ) x
   WHERE x.kind IS NOT NULL
   ORDER BY x.nslug, x.vehicle_id, x.updated_at DESC, x.event_id
  ON CONFLICT (event_id) DO NOTHING;
  ELSE
    INSERT INTO _live_want
    SELECT l.event_id, l.vehicle_id, l.nslug, l.kind, l.price, l.taste, l.listed_at, l.ends_at
      FROM public.live_source_listings l
     WHERE l.kind <> 'ask' AND (l.ends_at IS NULL OR l.ends_at > now())
    ON CONFLICT (event_id) DO NOTHING;
  END IF;

  -- A source with no rule yet in classified_ask_sources: its unclosed ads seen in the last 7 days, that table's default.
  -- By index, one spelling at a time, and only for a source whose landings of the last 8 days say it has something.
  INSERT INTO _live_want
  SELECT DISTINCT ON (n.nslug, e.vehicle_id) e.id, e.vehicle_id, n.nslug, 'ask', nullif(e.current_price, 0), NULL,
         coalesce(e.started_at, e.created_at), public.browse_source_when(e.metadata ->> 'listing_ends_at', true)
    FROM (
      SELECT x.nslug, x.spelling FROM _live_spelled x
       WHERE x.species NOT IN ('timed_auction', 'block_house')
         AND x.nslug IN (SELECT coalesce(m.canon_key, h.source_key) FROM public.market_source_hours h
                           LEFT JOIN _live_map m ON m.raw_key = h.source_key
                          WHERE h.hour > now() - interval '8 days' AND h.records > 0)
         AND x.nslug NOT IN (SELECT coalesce(m.canon_key, r.raw) FROM public.classified_ask_sources s
                               CROSS JOIN LATERAL (SELECT regexp_replace(lower(s.source_platform), '[^a-z0-9]', '', 'g') AS raw) r
                               LEFT JOIN _live_map m ON m.raw_key = r.raw)
    ) n
    -- OFFSET 0 keeps the spelling in the index condition; joined plainly, the planner reads the whole week's listings
    CROSS JOIN LATERAL (
      SELECT v.* FROM public.vehicle_events v
       WHERE v.source_platform = n.spelling AND v.event_type = 'listing'
         AND v.event_status IN ('active', 'live', 'open', 'listed', 'unknown') AND v.updated_at > now() - interval '7 days'
      OFFSET 0) e
   WHERE e.created_at > now() - interval '7 days' AND e.vehicle_id IS NOT NULL AND e.sold_at IS NULL AND (e.ended_at IS NULL OR e.ended_at > now())
     AND coalesce(public.browse_source_when(e.metadata ->> 'listing_ends_at', true) > now(), true)
   ORDER BY n.nslug, e.vehicle_id, e.created_at DESC, e.id
  ON CONFLICT (event_id) DO NOTHING;

  SELECT count(*) INTO v_want FROM _live_want;
  IF v_want = 0 AND EXISTS (SELECT 1 FROM public.live_source_listings) THEN
    RAISE EXCEPTION 'live_source_listings_refresh read no live listing; the last fold stays';
  END IF;
  ANALYZE _live_want;

  -- Closed listings leave, and with them the oldest day-old rows, which the insert below re-reads with their car as it is now.
  DELETE FROM public.live_source_listings l WHERE NOT EXISTS (SELECT 1 FROM _live_want w WHERE w.event_id = l.event_id);
  GET DIAGNOSTICS v_gone = ROW_COUNT;
  DELETE FROM public.live_source_listings l
   USING (SELECT o.event_id FROM public.live_source_listings o WHERE o.folded_at < now() - interval '1 day'
           ORDER BY o.folded_at LIMIT 1000) old
   WHERE l.event_id = old.event_id;

  UPDATE public.live_source_listings l
     SET price = w.price, kind = w.kind, ends_at = w.ends_at, nslug = w.nslug
    FROM _live_want w
   WHERE w.event_id = l.event_id
     AND (l.price, l.kind, l.ends_at, l.nslug) IS DISTINCT FROM (w.price, w.kind, w.ends_at, w.nslug);
  GET DIAGNOSTICS v_changed = ROW_COUNT;

  -- New listings in batches, the lots and the preferred cars first, until this run's time is spent; the next run carries on.
  -- Numbered once, so a car that is not public is passed over and never holds a place in the next batch.
  CREATE TEMP TABLE _live_new ON COMMIT DROP AS
    SELECT row_number() OVER (ORDER BY (w.kind <> 'ask' OR coalesce(w.taste, 0) >= 60) DESC, w.listed_at DESC, w.event_id) AS rn, w.*
      FROM _live_want w
     WHERE NOT EXISTS (SELECT 1 FROM public.live_source_listings l WHERE l.event_id = w.event_id);
  CREATE UNIQUE INDEX ON _live_new (rn);
  ANALYZE _live_new;
  SELECT least(count(*), greatest(p_new_max, 1)) INTO v_last FROM _live_new;
  v_new := 0; v_at := 0;
  WHILE v_at < v_last AND (v_at = 0 OR clock_timestamp() < t0 + p_budget) LOOP
    INSERT INTO public.live_source_listings (event_id, vehicle_id, nslug, kind, year, make, make_key, model, price, taste, listed_at, ends_at)
    SELECT n.event_id, n.vehicle_id, n.nslug, n.kind, v.year, btrim(v.make), lower(btrim(v.make)), nullif(btrim(v.model), ''), n.price,
           coalesce(n.taste, public.compute_taste_score(concat_ws(' ', v.year, v.make, v.model), v.year, v.make, v.model))::smallint,
           n.listed_at, n.ends_at
      FROM _live_new n
      JOIN public.vehicles v ON v.id = n.vehicle_id
     WHERE n.rn > v_at AND n.rn <= least(v_at + 1000, v_last)
       AND v.is_public IS TRUE AND v.deleted_at IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
       AND btrim(v.make) <> ''
    ON CONFLICT (event_id) DO NOTHING;
    GET DIAGNOSTICS v_batch = ROW_COUNT;
    v_new := v_new + v_batch; v_at := v_at + 1000;
  END LOOP;

  SELECT count(*) INTO v_left FROM public.live_source_listings;
  DROP TABLE _live_new;
  DROP TABLE _live_want;
  DROP TABLE _live_keys;
  DROP TABLE _live_spelled;
  DROP TABLE _live_map;
  INSERT INTO public.live_source_tree_now AS n (one, tree, made_at, lots_at)
  VALUES (true, public.live_source_tree_build(), now(), CASE WHEN v_lots THEN now() END)
  ON CONFLICT (one) DO UPDATE SET tree = excluded.tree, made_at = excluded.made_at, lots_at = coalesce(excluded.lots_at, n.lots_at);
  RETURN jsonb_build_object('live', v_left, 'lots_read', v_lots, 'wanted', v_want, 'asks', v_asks, 'gone', v_gone, 'changed', v_changed, 'new', v_new,
                            'seconds', round(extract(epoch FROM clock_timestamp() - t0)::numeric, 1));
END
$fn$;
REVOKE ALL ON FUNCTION public.live_source_listings_refresh(integer, interval, boolean) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.live_source_listings_refresh(integer, interval, boolean) TO service_role;
COMMENT ON FUNCTION public.live_source_listings_refresh(integer, interval, boolean) IS
'Works the difference between the listings open now and live_source_listings, then makes the tree. p_lots: read the auction lots again (default: once an hour). Returns {live, lots_read, wanted, asks, gone, changed, new, seconds}; wanted above live is the first fill still going, or cars that are not public. Migration 20270102010042.';

COMMIT;

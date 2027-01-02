-- live_source_tree: every source with listings open now, by kind of source, down to the listings themselves.
--
-- WHY. Owner, 2027-01-01: "We need more sources and they don't show in the main page. All sources should be findable right?
-- Like a tree down of all live sources of active listings". Read that day (prod, read-only):
--   * The home page's Sources board prints "live now" from market_sources_read(), which counts monitored auctions, dealers'
--     lots on one auction site, and listings landed in the last 24 h that state their own end. Craigslist and Facebook
--     Marketplace state none, so both read 0 live, while classified_asks_live held 32,502 and 18,764 live asks of theirs; eBay
--     Motors read 2,497 of 40,728. ClassicCars.com and GR Auto Gallery read 0 of 95 and 44.
--   * The block houses read 0 live. Their catalogued lots with a sale day ahead (Mecum 4,547, RM 279, Bonhams 84, Broad Arrow
--     77, Gooding 25, McCormick's 16) and Barrett-Jackson's 1,691 Scottsdale lots with no recorded sale day were nowhere.
--   * /browse?source= opens everything a source ever listed by make and model, from a fold made once a day. Nothing opened
--     what is for sale now.
--
-- WHAT. One fold, one job, two readers. No source is named here: a source comes from the registry (browse_source_keys(), a
-- market row of observation_sources with a species), so one added tomorrow appears when its first listing lands.
--   live_source_listings           one row per open listing. A live listing is:
--     ask        a for-sale ad that classified_asks_live holds (the existing rule: seen within the time that source's ads
--                last, classified_ask_sources.live_hours, and not ended), one per car; or, for a source with no row in
--                classified_ask_sources, an ad nobody closed that was seen in the last 7 days (that table's own default).
--     bidding    an auction lot its source calls active, live or open, whose end is ahead; or, with no end recorded, one the
--                source still showed open in the last 3 days.
--     upcoming   a lot entered in a sale (upcoming, listed, pending) whose sale day is ahead; or, at a block house only, one
--                entered in the last 60 days with no sale day recorded (ends_at NULL, and the page says so).
--   live_source_listings_refresh() works the difference every 15 minutes, 5 minutes after classified-asks-live-fold: gone
--                listings leave, changed prices and ends are updated, new ones are joined to their car. New rows go
--                in by the thousand, auction lots and preferred cars first, until p_budget (30 s) is spent; the next run carries on,
--                so the first fill takes about two hours. Rows over a day old are re-read 1,000 a run, so a corrected make or
--                model arrives within about a day.
--   live_source_tree()             groups (kind of source) -> sources with their counts, and the quiet ones with the last day
--                each landed anything. A live source has at least one live listing. A quiet one has held listings and has none.
--   live_source_listings_read()    one source's live listings: its makes with counts, and a page of listings, preferred first
--                (compute_taste_score of 60 or more, the threshold intake uses) or newest first. Visibility, price and status
--                are read from the live car and event rows, never from the fold.
-- A dealer's lots on an auction site are that site's listings; the tree prints them apart (elsewhere) and never adds them.
--
-- ALSO. browse_source_key_map() gains one alias: 'bhcc', the spelling 88 listings landed under 2026-12-05 to 12-06, is
-- beverlyhillscarclub. Its body is otherwise the live one of 2027-01-01.
--
-- Tables touched: live_source_listings (new), job_registry (1 row). No testimony table, no grant on an existing table.
-- REVERT. SELECT cron.unschedule('live-source-listings'); DROP FUNCTION live_source_tree(), live_source_listings_read(text,
--   text, text, integer, integer), live_source_listings_refresh(integer, interval); DROP TABLE live_source_listings; and re-create
--   browse_source_key_map() from 20261021193000_source_holdings_fold.sql.
-- Contract: supabase/sql/test_live_source_tree.sql.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.browse_source_key_map()
RETURNS TABLE (raw_key text, canon_key text)
LANGUAGE sql
STABLE
PARALLEL SAFE
ROWS 250
SET search_path = public, pg_temp
AS $fn$
  SELECT DISTINCT ON (u.raw_key) u.raw_key, u.canon_key
  FROM (
    SELECT 1 AS pri,
           regexp_replace(lower(o.slug), '[^a-z0-9]', '', 'g') AS raw_key,
           regexp_replace(lower(o.market_slug), '[^a-z0-9]', '', 'g') AS canon_key
    FROM public.observation_sources o
    WHERE o.slug IS NOT NULL AND o.market_slug IS NOT NULL
    UNION ALL
    -- The board's own alias spellings: mapping data, spelled as the board spells them.
    SELECT 2, a.raw_key, a.canon_key
    FROM (VALUES ('classiccars', 'classiccarscom'),
                 ('bringatrailer', 'bat'),
                 ('hagerty', 'hagertymarketplace'),
                 ('sbx', 'sbxcars'),
                 ('ebay', 'ebaymotors'),
                 ('bhcc', 'beverlyhillscarclub'),
                 ('wwwoldcaronlinecom', 'oldcaronline'),
                 ('wwwvanguardmotorsalescom', 'vanguardmotorsales'),
                 ('wwwgatewayclassiccarscom', 'gatewayclassiccars'),
                 ('wwwvelocityrestorationscom', 'velocityrestorations')) a(raw_key, canon_key)
    UNION ALL
    SELECT 3,
           regexp_replace(lower(o.slug), '[^a-z0-9]', '', 'g'),
           regexp_replace(lower(o.slug), '[^a-z0-9]', '', 'g')
    FROM public.observation_sources o
    WHERE o.slug IS NOT NULL AND o.market_slug IS NULL
  ) u
  WHERE u.raw_key <> '' AND u.canon_key <> ''
  ORDER BY u.raw_key, u.pri, u.canon_key
$fn$;

CREATE TABLE IF NOT EXISTS public.live_source_listings (
  event_id   uuid PRIMARY KEY REFERENCES public.vehicle_events(id) ON DELETE CASCADE,
  vehicle_id uuid NOT NULL REFERENCES public.vehicles(id) ON DELETE CASCADE,
  nslug      text NOT NULL,
  kind       text NOT NULL CHECK (kind IN ('ask', 'bidding', 'upcoming')),
  year       integer,
  make       text NOT NULL,
  make_key   text NOT NULL,
  model      text,
  price      numeric,
  taste      smallint,
  listed_at  timestamptz NOT NULL,
  ends_at    timestamptz,
  folded_at  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS live_source_listings_source ON public.live_source_listings (nslug, make_key, listed_at DESC, event_id)
  INCLUDE (kind, taste, ends_at);
CREATE INDEX IF NOT EXISTS live_source_listings_vehicle ON public.live_source_listings (vehicle_id);
CREATE INDEX IF NOT EXISTS live_source_listings_folded ON public.live_source_listings (folded_at);
ALTER TABLE public.live_source_listings ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.live_source_listings FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.live_source_listings TO service_role;
COMMENT ON TABLE public.live_source_listings IS
'Fold: one row per listing open now, of every browsable source (grain: one vehicle_events row). Derived, never testimony: rows leave when the listing closes. Written only by live_source_listings_refresh() (job live-source-listings, every 15 minutes); read by live_source_tree() and live_source_listings_read(). Migration 20270102003401.';
COMMENT ON COLUMN public.live_source_listings.event_id IS 'The vehicle_events row the listing is.';
COMMENT ON COLUMN public.live_source_listings.vehicle_id IS 'The car listed.';
COMMENT ON COLUMN public.live_source_listings.nslug IS 'The source, as browse_source_key_map().canon_key spells it.';
COMMENT ON COLUMN public.live_source_listings.kind IS 'ask: a for-sale ad. bidding: an auction open for bids. upcoming: a lot entered in a sale still to come.';
COMMENT ON COLUMN public.live_source_listings.year IS 'Model year of the car when folded.';
COMMENT ON COLUMN public.live_source_listings.make IS 'Make of the car when folded, trimmed.';
COMMENT ON COLUMN public.live_source_listings.make_key IS 'make in lower case: what the tree groups by.';
COMMENT ON COLUMN public.live_source_listings.model IS 'Model of the car when folded, trimmed.';
COMMENT ON COLUMN public.live_source_listings.price IS 'Ask or current bid when folded; NULL when the source showed none.';
COMMENT ON COLUMN public.live_source_listings.taste IS 'compute_taste_score of the car; 60 or more is preferred, the threshold intake uses.';
COMMENT ON COLUMN public.live_source_listings.listed_at IS 'The day the source listed it, else the day it was first recorded. Orders newest first.';
COMMENT ON COLUMN public.live_source_listings.ends_at IS 'When the listing or its sale ends. NULL when the source stated none.';
COMMENT ON COLUMN public.live_source_listings.folded_at IS 'When this row was last joined to its car.';

CREATE OR REPLACE FUNCTION public.live_source_listings_refresh(p_new_max integer DEFAULT 30000, p_budget interval DEFAULT interval '30 seconds')
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $fn$
DECLARE
  t0 timestamptz := clock_timestamp();
  v_want integer; v_asks integer; v_gone integer; v_changed integer; v_new integer; v_left integer;
  v_last integer; v_at integer; v_batch integer;
BEGIN
  CREATE TEMP TABLE _live_keys ON COMMIT DROP AS
    SELECT k.nslug, o.species
      FROM public.browse_source_keys() k
      CROSS JOIN LATERAL (
        SELECT s.species::text AS species FROM public.observation_sources s
         WHERE s.market_slug IS NULL AND s.species IS NOT NULL
           AND regexp_replace(lower(s.slug), '[^a-z0-9]', '', 'g') = k.nslug
         ORDER BY s.created_at, s.slug LIMIT 1) o;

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

  -- Auction lots, by every spelling the registry and the holdings fold know of an auction source.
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
          SELECT DISTINCT k.nslug, k.species, s.spelling
            FROM _live_keys k
            JOIN (SELECT unnest(h.source_slugs) AS spelling FROM public.mv_source_holdings h WHERE h.level = 0
                  UNION SELECT o.slug FROM public.observation_sources o WHERE o.slug IS NOT NULL
                  UNION SELECT o.display_name FROM public.observation_sources o WHERE o.display_name IS NOT NULL) s
              ON k.nslug = coalesce((SELECT m.canon_key FROM public.browse_source_key_map() m
                                      WHERE m.raw_key = regexp_replace(lower(s.spelling), '[^a-z0-9]', '', 'g')),
                                    regexp_replace(lower(s.spelling), '[^a-z0-9]', '', 'g'))
           WHERE k.species IN ('timed_auction', 'block_house')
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

  -- A source with no rule yet in classified_ask_sources: its unclosed ads seen in the last 7 days, that table's default.
  -- The keys are read first from the hourly landing counts, so with every source under a rule no event is read.
  INSERT INTO _live_want
  SELECT DISTINCT ON (n.nslug, e.vehicle_id) e.id, e.vehicle_id, n.nslug, 'ask', nullif(e.current_price, 0), NULL,
         coalesce(e.started_at, e.created_at), public.browse_source_when(e.metadata ->> 'listing_ends_at', true)
    FROM (
      SELECT k.nslug, array_agg(DISTINCT h.source_key) AS keys
        FROM public.market_source_hours h
        LEFT JOIN public.browse_source_key_map() m ON m.raw_key = h.source_key
        JOIN _live_keys k ON k.nslug = coalesce(m.canon_key, h.source_key)
       WHERE h.hour > now() - interval '8 days' AND h.records > 0 AND k.species NOT IN ('timed_auction', 'block_house')
         AND NOT EXISTS (
           SELECT 1 FROM public.classified_ask_sources s
             LEFT JOIN public.browse_source_key_map() m2
               ON m2.raw_key = regexp_replace(lower(s.source_platform), '[^a-z0-9]', '', 'g')
            WHERE coalesce(m2.canon_key, regexp_replace(lower(s.source_platform), '[^a-z0-9]', '', 'g')) = k.nslug)
       GROUP BY 1
    ) n
    JOIN public.vehicle_events e
      ON e.created_at > now() - interval '7 days' AND e.event_type = 'listing'
     AND regexp_replace(regexp_replace(lower(e.source_platform), '^www\.([a-z0-9-]+)\.(com|net|org)$', '\1'), '[^a-z0-9]', '', 'g') = ANY (n.keys)
   WHERE e.vehicle_id IS NOT NULL AND e.sold_at IS NULL AND (e.ended_at IS NULL OR e.ended_at > now())
     AND coalesce(e.event_status, 'unknown') IN ('active', 'live', 'open', 'listed', 'unknown')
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
  RETURN jsonb_build_object('live', v_left, 'wanted', v_want, 'asks', v_asks, 'gone', v_gone, 'changed', v_changed, 'new', v_new,
                            'seconds', round(extract(epoch FROM clock_timestamp() - t0)::numeric, 1));
END
$fn$;
REVOKE ALL ON FUNCTION public.live_source_listings_refresh(integer, interval) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.live_source_listings_refresh(integer, interval) TO service_role;
COMMENT ON FUNCTION public.live_source_listings_refresh(integer, interval) IS
'Works the difference between the listings open now and live_source_listings. Returns {live, wanted, asks, gone, changed, new, seconds}; wanted above live is the first fill still going, or cars that are not public. Migration 20270102003401.';

CREATE OR REPLACE FUNCTION public.live_source_tree()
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
      LEFT JOIN public.mv_source_holdings hold ON hold.nslug = s.nslug AND hold.level = 0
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
REVOKE ALL ON FUNCTION public.live_source_tree() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.live_source_tree() TO anon, authenticated, service_role;
COMMENT ON FUNCTION public.live_source_tree() IS
'Every browsable source (browse_source_keys()) grouped by kind, for the home page: {as_of, folded_at, live, preferred, sources, quiet, groups [{species, label, live, preferred, sources [{slug, name, logo_url, business_type, live, bidding, upcoming, undated, preferred, new_24h, last_landed, late}], quiet [{slug, name, last_landed}], elsewhere [{slug, name, lots}]}]}. live counts live_source_listings not past their end. late: nothing landed for longer than source_flow_rules.quiet_after, or 7 days where there is no rule. quiet: held or landed listings once and has none open now. elsewhere: how many of a dealer''s own cars are open at an auction source now, counted there. Counts only, no car. SECURITY DEFINER, anon-callable. Migration 20270102003401.';

CREATE OR REPLACE FUNCTION public.live_source_listings_read(
  p_source text, p_make text DEFAULT NULL, p_sort text DEFAULT 'preferred', p_page integer DEFAULT 1, p_page_size integer DEFAULT 12)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $fn$
  WITH arg AS MATERIALIZED (
    SELECT coalesce((SELECT m.canon_key FROM public.browse_source_key_map() m WHERE m.raw_key = r.raw), r.raw) AS nslug,
           nullif(lower(btrim(p_make)), '') AS make_key, least(greatest(coalesce(p_page, 1), 1), 10000) AS page,
           least(greatest(coalesce(p_page_size, 12), 1), 48) AS size, coalesce(p_sort, '') = 'newest' AS newest
      FROM (SELECT regexp_replace(lower(coalesce(p_source, '')), '[^a-z0-9]', '', 'g') AS raw) r
  ), mine AS MATERIALIZED (
    SELECT l.event_id, l.vehicle_id, l.make, l.make_key, l.kind, l.taste, l.listed_at, l.ends_at
      FROM arg a
      JOIN public.browse_source_keys() k ON k.nslug = a.nslug
      JOIN public.live_source_listings l ON l.nslug = a.nslug
     WHERE l.ends_at IS NULL OR l.ends_at > now()
  ), makes AS (
    SELECT m.make_key, mode() WITHIN GROUP (ORDER BY m.make) AS make, count(*) AS n, count(*) FILTER (WHERE m.taste >= 60) AS preferred
      FROM mine m GROUP BY 1
  ), page AS MATERIALIZED (
    SELECT m.*, row_number() OVER (ORDER BY CASE WHEN a.newest THEN NULL ELSE coalesce(m.taste, 0) >= 60 END DESC NULLS LAST,
                                            m.listed_at DESC, m.event_id) AS rn
      FROM mine m CROSS JOIN arg a WHERE a.make_key IS NULL OR m.make_key = a.make_key
  ), shown AS MATERIALIZED (
    SELECT p.* FROM page p CROSS JOIN arg a WHERE p.rn > (a.page - 1) * a.size AND p.rn <= a.page * a.size
  ), photo AS MATERIALIZED (
    -- through the photo gate, one call for the page; never vehicles.primary_image_url
    SELECT DISTINCT ON (g.vehicle_id) g.vehicle_id,
           coalesce(nullif(btrim(g.thumbnail_url), ''), nullif(btrim(g.medium_url), ''), nullif(btrim(g.image_url), '')) AS url
      FROM public.vehicle_card_images((SELECT array_agg(DISTINCT s.vehicle_id) FROM shown s)) g
     ORDER BY g.vehicle_id, g.is_primary DESC NULLS LAST, g.created_at
  )
  SELECT jsonb_build_object(
    'as_of', now(), 'make', (SELECT a.make_key FROM arg a), 'page', (SELECT a.page FROM arg a), 'page_size', (SELECT a.size FROM arg a),
    'total', (SELECT count(*) FROM page),
    'makes', coalesce((SELECT jsonb_agg(jsonb_build_object('make', k.make, 'n', k.n, 'preferred', k.preferred) ORDER BY k.n DESC, k.make)
                         FROM makes k), '[]'::jsonb),
    'rows', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
               'event_id', s.event_id, 'vehicle_id', s.vehicle_id, 'year', v.year, 'make', btrim(v.make), 'model', btrim(v.model),
               'kind', s.kind, 'price', coalesce(nullif(e.current_price, 0), nullif(e.high_bid, 0)), 'currency', e.currency_code,
               'preferred', coalesce(s.taste, 0) >= 60, 'listed_at', s.listed_at, 'ends_at', s.ends_at,
               'seen_at', greatest(c.seen_at, e.updated_at),
               'place', nullif(concat_ws(', ', nullif(c.card ->> 'city', ''), nullif(c.card ->> 'region', '')), ''),
               'image_url', ph.url, 'listing_url', CASE WHEN e.source_url ~* '^https?://\S+$' THEN e.source_url END) ORDER BY s.rn)
        FROM shown s
        JOIN public.vehicles v ON v.id = s.vehicle_id AND v.is_public IS TRUE AND v.deleted_at IS NULL
                              AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
        JOIN public.vehicle_events e ON e.id = s.event_id AND coalesce(e.event_status, 'unknown') NOT IN ('sold', 'ended', 'removed')
        LEFT JOIN public.classified_asks_live c ON c.event_id = s.event_id
        LEFT JOIN photo ph ON ph.vehicle_id = s.vehicle_id), '[]'::jsonb))
$fn$;
REVOKE ALL ON FUNCTION public.live_source_listings_read(text, text, text, integer, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.live_source_listings_read(text, text, text, integer, integer) TO anon, authenticated, service_role;
COMMENT ON FUNCTION public.live_source_listings_read(text, text, text, integer, integer) IS
'One source''s listings open now: {as_of, make, page, page_size, total, makes [{make, n, preferred}], rows [{event_id, vehicle_id, year, make, model, kind (ask, bidding, upcoming), price, currency, preferred, listed_at, ends_at, seen_at, place, image_url, listing_url}]}. p_sort preferred (default: taste 60 or more first, newest within) or newest; page size 1 to 48. Only a browsable source answers; any other slug returns no makes and no rows. A row is left out when its car is no longer public or its event has closed since the fold, so a page can come back short of page_size. SECURITY DEFINER, anon-callable. Migration 20270102003401.';

DO $cron$
BEGIN
  IF to_regnamespace('cron') IS NOT NULL THEN
    PERFORM cron.schedule('live-source-listings', '12-59/15 * * * *',
      $c$SET client_min_messages = error; SET statement_timeout = '50s'; SET lock_timeout = '5s'; SELECT public.live_source_listings_refresh()$c$);
  END IF;
  IF to_regproc('public.job_registry_register') IS NULL THEN RETURN; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.job_registry WHERE jobname = 'live-source-listings') THEN
    PERFORM public.job_registry_register('live-source-listings', 'skylar',
      'Keeps the listings open now of every source, for the source tree on the home page.',
      50000, 4, 0.34, interval '1 day', 0.03,
      'Read-only on prod 2027-01-01: the live asks (92,140 rows, index only) 0.05 s, the auction lots 2.8 s cold, a car 1.2 ms cold; then only new, changed and closed listings are written (about 9,000 new a day). New rows stop after 30 s a run, so the first fill takes about seven runs.',
      'migration 20270102003401_live_source_tree', false, 3,
      'supabase/migrations/20270102003401_live_source_tree.sql');
  END IF;
END
$cron$;

COMMIT;

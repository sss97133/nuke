-- Sale-event coverage: how much of each auction house's own roster the ledger holds, per sale event.
--
-- Defect (measured 2026-12-09, read-only): the homepage colors a family by its sales in the last 12 months against the 12
-- before at Bring a Trailer, Mecum and Bonhams, and nothing says whether the ledger held the same share of each house's
-- sales in both windows. Mecum's own index (Algolia wp_posts_lot, snapshot 2026-10-15) lists 1,348 sold vehicle lots at
-- Las Vegas Motorcycles 2025 and the ledger holds 263 of them as sales (19.5%); at Las Vegas Motorcycles 2026 it holds
-- 1,588 of 1,624 (97.8%). Every other Mecum sale of 2025-26 is held at 87.7% to 100% of its sold lots. That one
-- auction is the whole of "Biggest gain: Harley-Davidson ▲71%, 364 -> 622 sold".
--
-- Keys and rows (extends the house roster already in source_targets, one row per house x lot URL, sale_at since
-- 20261018020000):
--   source_targets  + sale_event_key  the house's own key of the sale the lot is in (Mecum: the auction_tax slug)
--                   + lot_kind        the house's own lot type, lower case (Mecum: auto, motorcycle, tractor, road art, ...)
--                   + roster_result   the house's stated result: sold, bid_goes_on, not_sold; NULL until the sale has run
--                   + roster_read_at  when the house roster was last read for the row
--   sale_events     one row per house x sale event (grain: source_slug, sale_event_key): name, series_key, dates, the
--                   house's stated lot count, when it was read and whether the read came after the sale (results_read).
--   record_sale_event_roster(source_slug, method, events, lots)  the one writer of both (service role only). Loaders:
--                   scripts/market/mecum-sale-roster.mjs (the 2026-10-15 index snapshot) and extract-mecum action
--                   sale_roster (Mecum's live index, daily, job mecum-sale-roster).
--   sale_series_key(source_slug, name)  the series a sale belongs to, so a renamed series still pairs (Mecum "Dallas
--                   2025" and "Dallas/Fort Worth 2026"; "Las Vegas Motorcycles 2026" and "LV Motorcycles 2027"); the
--                   same rule as seriesKey() in supabase/functions/extract-mecum/indexLot.ts.
-- Folds and readers:
--   mv_sale_event_coverage   one row per house x sale event: roster lots, vehicle lots, stated sold, lots held, sales
--                            held, and the event's capture with its basis. Mecum: sales held / sold vehicle lots, known
--                            only once the roster was read after the sale. Bring a Trailer runs continuously, so its sale
--                            event is a calendar month of source_targets + bat_listings lots; it has no stated result per
--                            lot for most months, so its capture is lots held / roster vehicle lots (basis 'held').
--                            Bonhams: not measured here yet (its roster in source_targets is undated for 109,025 of
--                            143,162 lots and carries no lot type), so it has no row and no capture.
--                            Refreshed daily by job refresh-sale-event-coverage (09:23 UTC, after mecum-sale-roster at 08:47 and before refresh-family-market at 09:50).
--   v_sale_series_coverage   one row per house x series over the two 12-month windows the homepage compares (an event
--                            belongs to the window its last day falls in): events, expected, captured, events with no
--                            known capture, capture in each window, and passes = held at >= 80% in both windows with
--                            no unknown event. This is the like-for-like gate the market fold reads.
--   market_house_capture()   one row per dated house for the homepage strip: capture in each window over its series,
--                            series passing, sales whose lot closed in the last 24 h and the newest such close.
-- All counts are of public records (is_public, not deleted, not merged, as mv_treemap_outcomes). Nothing here writes a
-- vehicle, an event or any testimony row.

BEGIN;
SET LOCAL lock_timeout = '10s';
SET LOCAL statement_timeout = '15min';

-- 1. The house roster gains the sale each lot is in, its type and the house's stated result.
ALTER TABLE public.source_targets
  ADD COLUMN IF NOT EXISTS sale_event_key text,
  ADD COLUMN IF NOT EXISTS lot_kind text,
  ADD COLUMN IF NOT EXISTS roster_result text,
  ADD COLUMN IF NOT EXISTS roster_read_at timestamptz;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'source_targets_roster_result_check') THEN
    ALTER TABLE public.source_targets ADD CONSTRAINT source_targets_roster_result_check
      CHECK (roster_result IS NULL OR roster_result IN ('sold', 'bid_goes_on', 'not_sold')) NOT VALID;
  END IF;
END $$;
COMMENT ON COLUMN public.source_targets.sale_event_key IS 'The house''s own key of the sale event the lot is in (Mecum: taxonomies.auction_tax slug, e.g. kissimmee-2026); sale_events(source_slug, sale_event_key). Written by record_sale_event_roster. NULL = not read from a sale roster.';
COMMENT ON COLUMN public.source_targets.lot_kind IS 'The house''s own lot type, lower case (Mecum taxonomies.lot_type: auto, motorcycle, tractor, road art, boat, ...). Written by record_sale_event_roster.';
COMMENT ON COLUMN public.source_targets.roster_result IS 'The house''s stated result for the lot at roster_read_at: sold, bid_goes_on, not_sold (sale run, neither stated); NULL before the sale ran. Written by record_sale_event_roster.';
COMMENT ON COLUMN public.source_targets.roster_read_at IS 'When the house roster was last read for this lot (record_sale_event_roster).';
CREATE INDEX IF NOT EXISTS source_targets_sale_event_idx ON public.source_targets (source_slug, sale_event_key)
  WHERE sale_event_key IS NOT NULL;

-- 2. Sale events.
CREATE TABLE IF NOT EXISTS public.sale_events (
  source_slug     text NOT NULL,
  sale_event_key  text NOT NULL,
  name            text NOT NULL,
  series_key      text NOT NULL,
  starts_on       date,
  ends_on         date NOT NULL,
  stated_lots     integer,
  roster_method   text NOT NULL,
  first_read_at   timestamptz NOT NULL DEFAULT now(),
  read_at         timestamptz NOT NULL,
  PRIMARY KEY (source_slug, sale_event_key),
  CHECK (stated_lots IS NULL OR stated_lots >= 0),
  CHECK (starts_on IS NULL OR starts_on <= ends_on)
);
COMMENT ON TABLE public.sale_events IS 'One row per auction house x sale event as the house''s own roster states it (grain: source_slug, sale_event_key; the lots are source_targets rows with the same sale_event_key). series_key pairs the editions of a recurring sale (sale_series_key). stated_lots = the house''s count for the sale at read_at (Mecum: index nbHits). Writer: record_sale_event_roster only. 20261210071100.';
COMMENT ON COLUMN public.sale_events.read_at IS 'When the roster of this sale was last read. A read after ends_on holds the sale''s results (mv_sale_event_coverage.results_read).';
COMMENT ON COLUMN public.sale_events.roster_method IS 'How the roster was read: mecum_algolia_snapshot (the 2026-10-15 index pull), mecum_algolia_live (extract-mecum sale_roster).';
ALTER TABLE public.sale_events ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS sale_events_public_read ON public.sale_events;
CREATE POLICY sale_events_public_read ON public.sale_events FOR SELECT TO anon, authenticated USING (true);
REVOKE ALL ON public.sale_events FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.sale_events TO anon, authenticated;
GRANT ALL ON public.sale_events TO service_role;

-- 3. The series of a sale (mirror of seriesKey() in supabase/functions/extract-mecum/indexLot.ts).
CREATE OR REPLACE FUNCTION public.sale_series_key(p_source_slug text, p_name text)
RETURNS text LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
  SELECT lower(coalesce(p_source_slug, '')) || ':' || regexp_replace(
           regexp_replace(
             regexp_replace(
               regexp_replace(lower(btrim(coalesce(p_name, ''))), '\s+\d{4}$', ''),
               '/?\s*fort worth', ''),
             '^lv\y', 'las vegas'),
           '[^a-z0-9]', '', 'g')
$$;
COMMENT ON FUNCTION public.sale_series_key(text, text) IS 'The series of a sale event, so its editions pair across years: source slug, then the sale name without its year, reduced to letters and digits ("Dallas/Fort Worth 2026" -> mecum:dallas, "LV Motorcycles 2027" -> mecum:lasvegasmotorcycles). Same rule as seriesKey() in extract-mecum/indexLot.ts.';

-- 4. The writer: events, then lots (update the target by its key, insert the ones the roster adds).
CREATE OR REPLACE FUNCTION public.record_sale_event_roster(p_source_slug text, p_method text, p_events jsonb, p_lots jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_events int := 0;
  v_updated int := 0;
  v_inserted int := 0;
  v_unknown_event int := 0;
BEGIN
  IF p_source_slug IS NULL OR p_source_slug !~ '^[a-z0-9-]+$' THEN
    RAISE EXCEPTION 'record_sale_event_roster: bad source_slug %', p_source_slug;
  END IF;
  IF p_method IS NULL OR btrim(p_method) = '' THEN
    RAISE EXCEPTION 'record_sale_event_roster: method is required';
  END IF;
  IF jsonb_typeof(coalesce(p_events, '[]'::jsonb)) <> 'array' OR jsonb_typeof(coalesce(p_lots, '[]'::jsonb)) <> 'array' THEN
    RAISE EXCEPTION 'record_sale_event_roster: events and lots must be arrays';
  END IF;
  IF jsonb_array_length(coalesce(p_lots, '[]'::jsonb)) > 5000 THEN
    RAISE EXCEPTION 'record_sale_event_roster: at most 5000 lots a call';
  END IF;

  WITH e AS (
    SELECT x.sale_event_key, x.name, x.starts_on, x.ends_on, x.stated_lots, coalesce(x.read_at, now()) AS read_at
    FROM jsonb_to_recordset(coalesce(p_events, '[]'::jsonb))
      AS x(sale_event_key text, name text, starts_on date, ends_on date, stated_lots int, read_at timestamptz)
    WHERE x.sale_event_key IS NOT NULL AND x.name IS NOT NULL AND x.ends_on IS NOT NULL
  ), up AS (
    INSERT INTO public.sale_events AS s (source_slug, sale_event_key, name, series_key, starts_on, ends_on, stated_lots,
                                         roster_method, read_at)
    SELECT p_source_slug, e.sale_event_key, e.name, public.sale_series_key(p_source_slug, e.name), e.starts_on, e.ends_on,
           e.stated_lots, p_method, e.read_at
    FROM e
    ON CONFLICT (source_slug, sale_event_key) DO UPDATE
      SET name = EXCLUDED.name, series_key = EXCLUDED.series_key, starts_on = EXCLUDED.starts_on,
          ends_on = EXCLUDED.ends_on, stated_lots = EXCLUDED.stated_lots, roster_method = EXCLUDED.roster_method,
          read_at = EXCLUDED.read_at
      WHERE s.read_at <= EXCLUDED.read_at
    RETURNING 1
  )
  SELECT count(*) INTO v_events FROM up;

  CREATE TEMP TABLE IF NOT EXISTS _roster_lots (k text PRIMARY KEY, url text, sale_event_key text, sale_at timestamptz,
                                                lot_kind text, roster_result text, read_at timestamptz) ON COMMIT DROP;
  TRUNCATE _roster_lots;
  INSERT INTO _roster_lots
  SELECT DISTINCT ON (public.source_target_key(x.url))
         public.source_target_key(x.url), x.url, x.sale_event_key, x.sale_at, lower(nullif(btrim(x.lot_kind), '')),
         CASE WHEN x.roster_result IN ('sold', 'bid_goes_on', 'not_sold') THEN x.roster_result END,
         coalesce(x.read_at, now())
  FROM jsonb_to_recordset(coalesce(p_lots, '[]'::jsonb))
    AS x(url text, sale_event_key text, sale_at timestamptz, lot_kind text, roster_result text, read_at timestamptz)
  WHERE x.url ~* '^https?://' AND x.sale_event_key IS NOT NULL
  ORDER BY public.source_target_key(x.url), x.read_at DESC NULLS LAST;
  ANALYZE _roster_lots;

  SELECT count(*) INTO v_unknown_event FROM _roster_lots l
  WHERE NOT EXISTS (SELECT 1 FROM public.sale_events s WHERE s.source_slug = p_source_slug AND s.sale_event_key = l.sale_event_key);
  IF v_unknown_event > 0 THEN
    RAISE EXCEPTION 'record_sale_event_roster: % lots name a sale event with no sale_events row', v_unknown_event;
  END IF;

  WITH upd AS (
    UPDATE public.source_targets t
       SET sale_event_key = l.sale_event_key,
           lot_kind = coalesce(l.lot_kind, t.lot_kind),
           roster_result = coalesce(l.roster_result, t.roster_result),
           roster_read_at = l.read_at,
           sale_at = coalesce(l.sale_at, t.sale_at),
           sale_at_source = CASE WHEN l.sale_at IS NOT NULL THEN coalesce(t.sale_at_source, p_source_slug || '_roster_run_date')
                                 ELSE t.sale_at_source END,
           last_seen_at = greatest(t.last_seen_at, l.read_at)
      FROM _roster_lots l
     WHERE t.source_slug = p_source_slug
       AND public.source_target_key(t.listing_url) = l.k
       AND (t.roster_read_at IS NULL OR t.roster_read_at <= l.read_at)
    RETURNING l.k
  )
  SELECT count(*) INTO v_updated FROM upd;

  WITH ins AS (
    INSERT INTO public.source_targets (source_slug, listing_url, sitemap_file, first_discovered_at, last_seen_at, sale_at,
                                       sale_at_source, sale_event_key, lot_kind, roster_result, roster_read_at)
    SELECT p_source_slug, l.url, 'sale_roster:' || p_method, l.read_at, l.read_at, l.sale_at,
           CASE WHEN l.sale_at IS NOT NULL THEN p_source_slug || '_roster_run_date' END,
           l.sale_event_key, l.lot_kind, l.roster_result, l.read_at
    FROM _roster_lots l
    -- Only vehicle lots become new targets: extract-mecum's target walk (mecum-targets-landing) lands every Mecum row
    -- it has not landed, and road art, guitars and boats are not vehicles. Other lots are measured only when held.
    WHERE lower(l.lot_kind) IN ('auto', 'motorcycle', 'tractor')
      AND NOT EXISTS (SELECT 1 FROM public.source_targets t
                       WHERE t.source_slug = p_source_slug AND public.source_target_key(t.listing_url) = l.k)
    ON CONFLICT (listing_url) DO NOTHING
    RETURNING 1
  )
  SELECT count(*) INTO v_inserted FROM ins;

  RETURN jsonb_build_object('source_slug', p_source_slug, 'method', p_method, 'events', v_events,
                            'lots', (SELECT count(*) FROM _roster_lots), 'lots_updated', v_updated,
                            'lots_inserted', v_inserted);
END $$;
COMMENT ON FUNCTION public.record_sale_event_roster(text, text, jsonb, jsonb) IS 'The writer of sale_events and of source_targets'' sale_event_key / lot_kind / roster_result / roster_read_at: upserts each event (a newer read wins), then updates each lot''s target by source_target_key (a newer read wins) and inserts lots the roster adds (sitemap_file = sale_roster:<method>). Lots must name an event that exists. Service role only. 20261210071100.';
REVOKE ALL ON FUNCTION public.record_sale_event_roster(text, text, jsonb, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_sale_event_roster(text, text, jsonb, jsonb) TO service_role;

-- 5. The fold: capture per house x sale event.
DROP MATERIALIZED VIEW IF EXISTS public.mv_sale_event_coverage CASCADE;
CREATE MATERIALIZED VIEW public.mv_sale_event_coverage AS
WITH mecum_roster AS (
  SELECT t.sale_event_key, public.source_target_key(t.listing_url) AS k,
         (t.lot_kind IN ('auto', 'motorcycle', 'tractor')) AS vehicle, t.roster_result
  FROM public.source_targets t
  WHERE t.source_slug = 'mecum' AND t.sale_event_key IS NOT NULL
), mecum_held AS (
  SELECT public.source_target_key(v.listing_url) AS k, bool_or(o.outcome = 'sold') AS sold
  FROM public.mv_treemap_outcomes o
  JOIN public.vehicles v ON v.id = o.id
  WHERE o.source_name = 'Mecum' AND v.listing_url ~* 'mecum\.com/lots/'
  GROUP BY 1
), mecum AS (
  SELECT 'Mecum'::text AS house, 'mecum'::text AS source_slug, s.sale_event_key, s.name, s.series_key, s.starts_on, s.ends_on,
         s.stated_lots, s.read_at AS roster_read_at, (s.read_at::date > s.ends_on) AS results_read,
         count(r.k)::int AS roster_lots,
         count(r.k) FILTER (WHERE r.vehicle)::int AS roster_vehicle_lots,
         count(r.k) FILTER (WHERE r.vehicle AND r.roster_result = 'sold')::int AS roster_sold,
         count(h.k) FILTER (WHERE r.vehicle)::int AS held_lots,
         count(h.k) FILTER (WHERE r.vehicle AND h.sold)::int AS held_sales,
         count(h.k) FILTER (WHERE r.vehicle AND h.sold AND r.roster_result = 'sold')::int AS held_sold_lots
  FROM public.sale_events s
  LEFT JOIN mecum_roster r ON r.sale_event_key = s.sale_event_key
  LEFT JOIN mecum_held h ON h.k = r.k
  WHERE s.source_slug = 'mecum'
  GROUP BY s.sale_event_key, s.name, s.series_key, s.starts_on, s.ends_on, s.stated_lots, s.read_at
), bat_roster AS (
  SELECT k, min(d) AS d, bool_or(result = 'sold') AS sold, bool_or(result IS NOT NULL) AS result_known
  FROM (
    SELECT public.source_target_key(t.listing_url) AS k, t.sale_at::date AS d, NULL::text AS result
    FROM public.source_targets t
    WHERE t.source_slug = 'bat' AND t.sale_at IS NOT NULL AND t.listing_url ~ '/listing/(19|20)[0-9]{2}-'
    UNION ALL
    SELECT public.source_target_key(b.bat_listing_url), coalesce(b.sale_date, b.auction_end_date::date),
           CASE WHEN b.listing_status = 'sold' THEN 'sold' WHEN b.listing_status = 'ended' THEN 'not_sold' END
    FROM public.bat_listings b
    WHERE b.bat_listing_url ~ '/listing/(19|20)[0-9]{2}-'
      AND coalesce(b.sale_date, b.auction_end_date::date) <= current_date
  ) u
  WHERE d IS NOT NULL
  GROUP BY k
), bat_held AS (
  SELECT DISTINCT public.source_target_key(v.listing_url) AS k
  FROM public.vehicles v
  WHERE v.listing_url LIKE 'https://bringatrailer.com/listing/%'
    AND v.is_public IS TRUE AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
), bat_sold AS (
  SELECT DISTINCT public.source_target_key(v.listing_url) AS k
  FROM public.mv_treemap_outcomes o
  JOIN public.vehicles v ON v.id = o.id
  WHERE o.source_name = 'Bring a Trailer' AND o.outcome = 'sold' AND v.listing_url IS NOT NULL
), bat AS (
  SELECT 'Bring a Trailer'::text AS house, 'bat'::text AS source_slug, to_char(r.d, 'YYYY-MM') AS sale_event_key,
         'Bring a Trailer ' || to_char(r.d, 'Mon YYYY') AS name, 'bat:continuous'::text AS series_key,
         min(r.d) AS starts_on, max(r.d) AS ends_on, NULL::int AS stated_lots, NULL::timestamptz AS roster_read_at,
         true AS results_read,
         count(*)::int AS roster_lots, count(*)::int AS roster_vehicle_lots,
         count(*) FILTER (WHERE r.sold)::int AS roster_sold,
         count(h.k)::int AS held_lots,
         count(s.k)::int AS held_sales,
         count(s.k) FILTER (WHERE r.sold)::int AS held_sold_lots,
         count(*) FILTER (WHERE r.result_known)::int AS results_known
  FROM bat_roster r
  LEFT JOIN bat_held h ON h.k = r.k
  LEFT JOIN bat_sold s ON s.k = r.k
  GROUP BY to_char(r.d, 'YYYY-MM'), 'Bring a Trailer ' || to_char(r.d, 'Mon YYYY')
)
SELECT house, source_slug, sale_event_key, name, series_key, starts_on, ends_on, stated_lots, roster_read_at, results_read,
       roster_lots, roster_vehicle_lots, roster_sold, held_lots, held_sales, held_sold_lots,
       'sold'::text AS capture_basis,
       CASE WHEN results_read AND roster_sold > 0 THEN roster_sold END AS expected,
       CASE WHEN results_read AND roster_sold > 0 THEN held_sold_lots END AS captured,
       CASE WHEN results_read AND roster_sold > 0 THEN round(held_sold_lots::numeric / roster_sold, 4) END AS capture,
       NULL::numeric AS sold_capture,
       now() AS as_of
FROM mecum
UNION ALL
SELECT house, source_slug, sale_event_key, name, series_key, starts_on, ends_on, stated_lots, roster_read_at, results_read,
       roster_lots, roster_vehicle_lots, roster_sold, held_lots, held_sales, held_sold_lots,
       'held'::text,
       roster_vehicle_lots,
       held_lots,
       round(held_lots::numeric / nullif(roster_vehicle_lots, 0), 4),
       -- Where bat_listings states a result for (nearly) every lot of the month, the sold capture as well.
       CASE WHEN results_known >= 0.95 * roster_vehicle_lots AND roster_sold > 0
            THEN round(held_sold_lots::numeric / roster_sold, 4) END,
       now()
FROM bat;
CREATE UNIQUE INDEX mv_sale_event_coverage_key ON public.mv_sale_event_coverage (source_slug, sale_event_key);
COMMENT ON MATERIALIZED VIEW public.mv_sale_event_coverage IS 'Capture per auction house x sale event (20261210071100). Roster = the house''s own lots (source_targets by sale_event_key; Bring a Trailer: source_targets + bat_listings lots by calendar month, vehicle = listing slug starting with a model year). held_lots = roster vehicle lots with a public vehicle record (Mecum: with a known outcome in mv_treemap_outcomes); held_sales = of those, held as a sale; held_sold_lots = held as a sale where the house states sold. capture_basis sold (Mecum): capture = held_sold_lots / roster_sold, known only when the roster was read after the sale (results_read). capture_basis held (Bring a Trailer, no stated result per lot for most months): capture = held_lots / roster_vehicle_lots; sold_capture = held_sold_lots / roster_sold where bat_listings states a result for >= 95% of the month. expected / captured are the gate''s denominator and numerator (v_sale_series_coverage). Bonhams is not measured yet. Daily: job refresh-sale-event-coverage.';
REVOKE ALL ON public.mv_sale_event_coverage FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.mv_sale_event_coverage TO anon, authenticated;
GRANT ALL ON public.mv_sale_event_coverage TO service_role;

-- 6. The gate: a series is compared like for like only when it was held at >= 80% in both windows.
CREATE OR REPLACE VIEW public.v_sale_series_coverage WITH (security_invoker = true) AS
WITH e AS (
  SELECT c.*,
         CASE WHEN c.ends_on > current_date - 365 AND c.ends_on <= current_date THEN '12m'
              WHEN c.ends_on > current_date - 730 AND c.ends_on <= current_date - 365 THEN 'prior' END AS w
  FROM public.mv_sale_event_coverage c
), s AS (
  SELECT house, source_slug, series_key,
         string_agg(name, ' · ' ORDER BY ends_on) FILTER (WHERE w = '12m') AS events_12m_names,
         string_agg(name, ' · ' ORDER BY ends_on) FILTER (WHERE w = 'prior') AS events_prior_names,
         count(*) FILTER (WHERE w = '12m')::int AS events_12m,
         count(*) FILTER (WHERE w = 'prior')::int AS events_prior_12m,
         count(*) FILTER (WHERE w = '12m' AND capture IS NULL)::int AS unknown_12m,
         count(*) FILTER (WHERE w = 'prior' AND capture IS NULL)::int AS unknown_prior_12m,
         coalesce(sum(expected) FILTER (WHERE w = '12m'), 0)::bigint AS expected_12m,
         coalesce(sum(captured) FILTER (WHERE w = '12m'), 0)::bigint AS captured_12m,
         coalesce(sum(expected) FILTER (WHERE w = 'prior'), 0)::bigint AS expected_prior_12m,
         coalesce(sum(captured) FILTER (WHERE w = 'prior'), 0)::bigint AS captured_prior_12m,
         min(capture_basis) AS capture_basis,
         max(as_of) AS as_of
  FROM e
  WHERE w IS NOT NULL
  GROUP BY house, source_slug, series_key
)
SELECT house, source_slug, series_key, capture_basis,
       events_12m, events_prior_12m, unknown_12m, unknown_prior_12m,
       expected_12m, captured_12m, expected_prior_12m, captured_prior_12m,
       round(captured_12m::numeric / nullif(expected_12m, 0), 4) AS capture_12m,
       round(captured_prior_12m::numeric / nullif(expected_prior_12m, 0), 4) AS capture_prior_12m,
       0.80::numeric AS floor,
       (events_12m > 0 AND events_prior_12m > 0 AND unknown_12m = 0 AND unknown_prior_12m = 0
        AND captured_12m >= 0.80 * expected_12m AND captured_prior_12m >= 0.80 * expected_prior_12m
        AND expected_12m > 0 AND expected_prior_12m > 0) AS passes,
       CASE WHEN events_12m = 0 OR events_prior_12m = 0 THEN 'unpaired'
            WHEN unknown_12m > 0 OR unknown_prior_12m > 0 THEN 'capture_unknown'
            WHEN captured_12m < 0.80 * expected_12m OR captured_prior_12m < 0.80 * expected_prior_12m THEN 'under_floor'
            ELSE 'held' END AS status,
       events_12m_names, events_prior_names, as_of
FROM s;
COMMENT ON VIEW public.v_sale_series_coverage IS 'Like-for-like gate per auction house x sale series over the homepage''s two windows (last 365 days, the 365 before; an event belongs to the window its last day falls in). passes = the series has an event in each window, every one with a known capture, and the house''s roster was held at >= 80% in each window (Mecum: sold lots held as sales / sold lots stated; Bring a Trailer: roster lots held / roster lots). status says why not: unpaired (an edition in one window only: a new or discontinued sale), capture_unknown (results not read), under_floor. Read by the market fold (mv_family_market) and market_house_capture(). 20261210071100.';
REVOKE ALL ON public.v_sale_series_coverage FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.v_sale_series_coverage TO anon, authenticated, service_role;

-- 7. The homepage strip: one row per dated house.
CREATE OR REPLACE FUNCTION public.market_house_capture()
RETURNS TABLE(house text, capture_basis text, series integer, series_passing integer, expected_12m bigint, captured_12m bigint,
              capture_12m numeric, expected_prior_12m bigint, captured_prior_12m bigint, capture_prior_12m numeric,
              sold_24h bigint, newest_sale_at timestamptz, as_of timestamptz)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  WITH houses(house, ord) AS (VALUES ('Bring a Trailer', 1), ('Mecum', 2), ('Bonhams', 3)),
  sc AS (
    SELECT house, min(capture_basis) AS capture_basis, count(*)::int AS series, count(*) FILTER (WHERE passes)::int AS passing,
           sum(expected_12m)::bigint AS e12, sum(captured_12m)::bigint AS c12,
           sum(expected_prior_12m)::bigint AS ep, sum(captured_prior_12m)::bigint AS cp, max(as_of) AS as_of
    FROM public.v_sale_series_coverage
    GROUP BY house
  ), fresh AS (
    SELECT public.market_venue_label(ev.source_platform) AS house,
           count(*) FILTER (WHERE ev.ended_at > now() - interval '24 hours')::bigint AS sold_24h,
           max(ev.ended_at) AS newest
    FROM public.vehicle_events ev
    JOIN public.vehicles v ON v.id = ev.vehicle_id
    WHERE ev.ended_at > now() - interval '45 days' AND ev.ended_at <= now()
      AND ev.event_status = 'sold'
      AND v.is_public IS TRUE AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
    GROUP BY 1
  )
  SELECT h.house, sc.capture_basis, coalesce(sc.series, 0), coalesce(sc.passing, 0),
         sc.e12, sc.c12, round(sc.c12::numeric / nullif(sc.e12, 0), 4),
         sc.ep, sc.cp, round(sc.cp::numeric / nullif(sc.ep, 0), 4),
         coalesce(f.sold_24h, 0), f.newest, sc.as_of
  FROM houses h
  LEFT JOIN sc ON sc.house = h.house
  LEFT JOIN fresh f ON f.house = h.house
  ORDER BY h.ord
$$;
COMMENT ON FUNCTION public.market_house_capture() IS 'The homepage coverage strip: one row per dated house (Bring a Trailer, Mecum, Bonhams). capture_12m / capture_prior_12m = captured / expected over the house''s sale series in each window (v_sale_series_coverage; NULL = the house has no measured roster, Bonhams today); series_passing = series held at >= 80% in both windows; sold_24h = sold lots of public records whose close (vehicle_events.ended_at) is in the last 24 hours; newest_sale_at = the latest such close in 45 days. 20261210071100.';
REVOKE ALL ON FUNCTION public.market_house_capture() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.market_house_capture() TO anon, authenticated, service_role;

-- 8. Daily refresh, before the market fold (refresh-family-market 09:50 UTC).
DO $$ BEGIN
  PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'refresh-sale-event-coverage';
  PERFORM cron.schedule('refresh-sale-event-coverage', '23 9 * * *',
    $cmd$SET client_min_messages = error; SET statement_timeout = '10min'; SET lock_timeout = '5s'; REFRESH MATERIALIZED VIEW CONCURRENTLY public.mv_sale_event_coverage$cmd$);
  -- Mecum's live roster: sales that ended in the last 120 days or run in the next 60, read whole, before the refresh.
  PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'mecum-sale-roster';
  PERFORM cron.schedule('mecum-sale-roster', '47 8 * * *',
    $cmd$SET client_min_messages = error; SELECT net.http_post(
      url := get_service_url() || '/functions/v1/extract-mecum',
      headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || get_service_role_key_for_cron()),
      body := '{"action": "sale_roster", "since_days": 120, "until_days": 60}'::jsonb,
      timeout_milliseconds := 150000)$cmd$);
END $$;

COMMIT;

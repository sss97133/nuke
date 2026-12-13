-- Bonhams joins the market fold's like-for-like gate, and a sale whose lots are still landing reads "not settled".
--
-- Measured read-only 2026-12-10:
--   * Bonhams was 'unmeasured' in mv_family_outcomes (20261210153100): every Bonhams sale sat outside the like-for-like
--     counts. Its own search index states every car lot and its result per sale (extract-bonhams-typesense sale_roster,
--     #4748): 35 car sales 2024-12..2026-10, held as sales in mv_treemap_outcomes at 93% of the lots it states sold
--     (e.g. 32045 The Zoute Sale: 52 of 53; 32353 National Automobile Museum: 120 of 121).
--   * Mecum Kansas City 2026 (closed 2026-12-05, 350 of 504 sold lots held as sales; 87 more held without a result)
--     and Las Vegas 2026 (closed 2026-11-14, 282 of 377) read under_floor, so their families read "coverage changed"
--     while the results land. Dallas/Fort Worth 2026 (closed 2026-10-24, 494 of 806, ~190 sold lots never landed, no
--     new record since 2026-10-16) is a coverage gap, not settling, and stays under_floor.
--
-- Rows, keys, folds:
--   mv_sale_event_coverage   + Bonhams sales (sale_events / source_targets source_slug bonhams, key bonhams-<auctionId>),
--                            held by the lot key of the landed vehicle (source_target_key(listing_url)); series
--                            bonhams:house (the house's calendar is irregular, editions do not pair by name);
--                            + settling (appended): closed within 30 days with capture unknown or under 0.80.
--   v_sale_series_coverage   status not_settled: the series fails only because of settling sales (prior window held,
--                            the rest of the last 12 months held); passes stays false until they land.
--                            + settling_12m (appended).
--   mv_family_outcomes       Bonhams vehicles carry their sale (sale_events by the auction id in listing_url) and the
--                            series bonhams:house; with no roster sale they are 'unplaced', as Mecum.
--   mv_family_market         + unsettled_12m, unsettled_prior_12m (appended): window sales whose series is not_settled.
--   market_not_settled()     a tile excluded by market_coverage_changed() whose exclusion is the settling sales: with
--                            them set aside it would not be excluded.
--   readers                  treemap_brand_market, treemap_brand_family_map, treemap_brand_families + not_settled
--                            (coverage_changed keeps its meaning: the move is not like-for-like and is left out of the
--                            headline and the lists; not_settled says the reason is lots still landing).
--   market_house_capture()   + next_sale_on: the house's next sale on its roster (Bonhams: none from 2026-10-30 to
--                            2027-02-05, the strip's "newest 41 d ago" is the calendar).
-- Dependents rebuilt from their live definitions (md5-checked): mv_family_sales, v_market_house_coverage,
-- v_family_sales_by_venue, v_market_measurement_coverage(_bak, _prev).
-- Job bonhams-sale-roster (08:53 UTC) reads the last 60 days and next 120 of Bonhams car sales before
-- refresh-sale-event-coverage (09:23).
BEGIN;
SET LOCAL lock_timeout = '10s';
SET LOCAL statement_timeout = '20min';

-- Refuse until Bonhams' roster is loaded (extract-bonhams-typesense sale_roster): without it every Bonhams sale is
-- unplaced and nothing here is measured for it.
DO $$
BEGIN
  IF (SELECT count(*) FROM public.sale_events
       WHERE source_slug = 'bonhams' AND read_at::date > ends_on AND ends_on > current_date - 730) < 10 THEN
    RAISE EXCEPTION '20261210203300: sale_events holds under 10 Bonhams sales read after their close: load the roster first';
  END IF;
END $$;

-- Refuse when a definition rebuilt here is not the one this migration was written from.
DO $$
DECLARE r record;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('mv_sale_event_coverage', 'b402e20013fc0ce0b0cc338f67f05940'),
    ('v_sale_series_coverage', '113ee9f267c5eeab1d58ad041cda92ad'),
    ('mv_family_outcomes', 'a034282c39a92168876b189ee3fffaa2'),
    ('mv_family_market', '43dfc28ae221d96d45852b25ec325d6b'),
    ('mv_family_sales', '67a3fec1f86822053c0af09d038a003b'),
    ('v_market_house_coverage', '00ed4c9a882b38a4e4865a658a2c6260'),
    ('v_family_sales_by_venue', '881ff9631b5f9f267dd3ee96f57037d5'),
    ('v_market_measurement_coverage', '38c2ca08af06ca208b11dcf7c36970b5'),
    ('v_market_measurement_coverage_bak', '5d79f97668ba8800bce64f0599142fba'),
    ('v_market_measurement_coverage_prev', '32dda9aa3c23794bcc85ba3ecbdf6fd9')) v(n, h)
  LOOP
    IF to_regclass('public.' || r.n) IS NULL OR md5(pg_get_viewdef(('public.' || r.n)::regclass)) <> r.h THEN
      RAISE EXCEPTION '20261210203300: public.% is not the definition this migration was written from', r.n;
    END IF;
  END LOOP;
  FOR r IN SELECT * FROM (VALUES
    ('market_house_capture', '714c82828ad8090f29cef7ed277c79bb'),
    ('treemap_brand_families', '3b14797f9c5def959349d6f0787ded08'),
    ('treemap_brand_family_map', '66edb5ce5ce538ed450105112933f999'),
    ('treemap_brand_market', '1726f338f2879a0b5269daf652d477ce')) v(n, h)
  LOOP
    IF (SELECT count(*) FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = r.n
          AND md5(pg_get_functiondef(p.oid)) = r.h) <> 1 THEN
      RAISE EXCEPTION '20261210203300: public.%() is not the definition this migration was written from', r.n;
    END IF;
  END LOOP;
END $$;

-- The comments of the objects dropped and recreated below, kept to put back.
CREATE TEMP TABLE _kept_comments ON COMMIT DROP AS
SELECT 'VIEW'::text AS kind, 'public.' || c.relname AS ident, obj_description(c.oid, 'pg_class') AS body
FROM pg_class c
WHERE c.relnamespace = 'public'::regnamespace
  AND c.relname IN ('v_market_house_coverage', 'v_family_sales_by_venue', 'v_market_measurement_coverage',
                    'v_market_measurement_coverage_bak', 'v_market_measurement_coverage_prev')
UNION ALL
SELECT 'MATERIALIZED VIEW', 'public.mv_family_sales', obj_description('public.mv_family_sales'::regclass, 'pg_class')
UNION ALL
SELECT 'FUNCTION', p.oid::regprocedure::text, obj_description(p.oid, 'pg_proc')
FROM pg_proc p
WHERE p.pronamespace = 'public'::regnamespace
  AND p.proname IN ('treemap_brand_market', 'treemap_brand_family_map', 'treemap_brand_families', 'market_house_capture');

-- 1. Capture per house x sale event, with Bonhams and the settling flag; the series gate reads it.
CREATE MATERIALIZED VIEW public.mv_sale_event_coverage_next AS
WITH lot_roster AS (
  SELECT t.source_slug, t.sale_event_key, public.source_target_key(t.listing_url) AS k,
         (t.lot_kind = ANY (ARRAY['auto', 'motorcycle', 'tractor'])) AS vehicle, t.roster_result
  FROM public.source_targets t
  WHERE t.source_slug = ANY (ARRAY['mecum', 'bonhams']) AND t.sale_event_key IS NOT NULL
), lot_held AS (
  SELECT CASE o.source_name WHEN 'Mecum' THEN 'mecum' ELSE 'bonhams' END AS source_slug,
         public.source_target_key(v.listing_url) AS k, bool_or(o.outcome = 'sold') AS sold
  FROM public.mv_treemap_outcomes o
  JOIN public.vehicles v ON v.id = o.id
  WHERE (o.source_name = 'Mecum' AND v.listing_url ~* 'mecum\.com/lots/')
     OR (o.source_name = 'Bonhams' AND v.listing_url ~* 'bonhams\.com/auction/[0-9]+/lot/')
  GROUP BY 1, 2
), lots AS (
  -- A house with a sale-and-lot roster (Mecum; Bonhams from 20261210203300). Bonhams' calendar is irregular (a sale
  -- renamed, moved or held once), so its sales are one series, the house: bonhams:house.
  SELECT CASE s.source_slug WHEN 'mecum' THEN 'Mecum' ELSE 'Bonhams' END AS house, s.source_slug, s.sale_event_key,
         s.name, CASE s.source_slug WHEN 'bonhams' THEN 'bonhams:house' ELSE s.series_key END AS series_key,
         s.starts_on, s.ends_on, s.stated_lots, s.read_at AS roster_read_at, (s.read_at::date > s.ends_on) AS results_read,
         count(r.k)::int AS roster_lots,
         count(r.k) FILTER (WHERE r.vehicle)::int AS roster_vehicle_lots,
         count(r.k) FILTER (WHERE r.vehicle AND r.roster_result = 'sold')::int AS roster_sold,
         count(h.k) FILTER (WHERE r.vehicle)::int AS held_lots,
         count(h.k) FILTER (WHERE r.vehicle AND h.sold)::int AS held_sales,
         count(h.k) FILTER (WHERE r.vehicle AND h.sold AND r.roster_result = 'sold')::int AS held_sold_lots
  FROM public.sale_events s
  LEFT JOIN lot_roster r ON r.source_slug = s.source_slug AND r.sale_event_key = s.sale_event_key
  LEFT JOIN lot_held h ON h.source_slug = r.source_slug AND h.k = r.k
  WHERE s.source_slug = ANY (ARRAY['mecum', 'bonhams'])
  GROUP BY s.source_slug, s.sale_event_key, s.name, s.series_key, s.starts_on, s.ends_on, s.stated_lots, s.read_at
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
), ev AS (
  SELECT house, source_slug, sale_event_key, name, series_key, starts_on, ends_on, stated_lots, roster_read_at, results_read,
         roster_lots, roster_vehicle_lots, roster_sold, held_lots, held_sales, held_sold_lots,
         'sold'::text AS capture_basis,
         CASE WHEN results_read AND roster_sold > 0 THEN roster_sold END AS expected,
         CASE WHEN results_read AND roster_sold > 0 THEN held_sold_lots END AS captured,
         CASE WHEN results_read AND roster_sold > 0 THEN round(held_sold_lots::numeric / roster_sold, 4) END AS capture,
         NULL::numeric AS sold_capture,
         now() AS as_of
  FROM lots
  UNION ALL
  SELECT house, source_slug, sale_event_key, name, series_key, starts_on, ends_on, stated_lots, roster_read_at, results_read,
         roster_lots, roster_vehicle_lots, roster_sold, held_lots, held_sales, held_sold_lots,
         'held'::text,
         roster_vehicle_lots,
         held_lots,
         round(held_lots::numeric / nullif(roster_vehicle_lots, 0), 4),
         CASE WHEN results_known >= 0.95 * roster_vehicle_lots AND roster_sold > 0
              THEN round(held_sold_lots::numeric / roster_sold, 4) END,
         now()
  FROM bat
)
SELECT ev.*,
       -- Settling: the sale closed within the last 30 days and its capture is not known or under the 0.80 floor, so its
       -- lots and results may still be landing. 30 days: the median sold Mecum episode of Jun-Nov 2026 was written 21 days
       -- after its close (vehicle_events.created_at - ended_at, n = 3,328, read 2026-12-10).
       (ev.ends_on > current_date - 30 AND ev.ends_on <= current_date AND coalesce(ev.capture, 0) < 0.80) AS settling
FROM ev;
CREATE UNIQUE INDEX mv_sale_event_coverage_next_key ON public.mv_sale_event_coverage_next (source_slug, sale_event_key);

CREATE OR REPLACE VIEW public.v_sale_series_coverage WITH (security_invoker = true) AS
WITH e AS (
  SELECT c.*,
         CASE WHEN c.ends_on > current_date - 365 AND c.ends_on <= current_date THEN '12m'
              WHEN c.ends_on > current_date - 730 AND c.ends_on <= current_date - 365 THEN 'prior' END AS w
  FROM public.mv_sale_event_coverage_next c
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
         count(*) FILTER (WHERE w = '12m' AND settling)::int AS settling_12m,
         count(*) FILTER (WHERE w = '12m' AND NOT settling AND capture IS NULL)::int AS unknown_settled_12m,
         coalesce(sum(expected) FILTER (WHERE w = '12m' AND NOT settling), 0)::bigint AS expected_settled_12m,
         coalesce(sum(captured) FILTER (WHERE w = '12m' AND NOT settling), 0)::bigint AS captured_settled_12m,
         min(capture_basis) AS capture_basis,
         max(as_of) AS as_of
  FROM e
  WHERE w IS NOT NULL
  GROUP BY house, source_slug, series_key
), g AS (
  SELECT s.*,
         (events_12m > 0 AND events_prior_12m > 0 AND unknown_12m = 0 AND unknown_prior_12m = 0
          AND captured_12m >= 0.80 * expected_12m AND captured_prior_12m >= 0.80 * expected_prior_12m
          AND expected_12m > 0 AND expected_prior_12m > 0) AS passes,
         -- What fails is only the settling sales: the prior window is held, and the last 12 months are held once the
         -- settling sales are set aside.
         (settling_12m > 0 AND unknown_prior_12m = 0 AND expected_prior_12m > 0
          AND captured_prior_12m >= 0.80 * expected_prior_12m
          AND unknown_settled_12m = 0 AND captured_settled_12m >= 0.80 * expected_settled_12m) AS only_settling
  FROM s
)
SELECT house, source_slug, series_key, capture_basis,
       events_12m, events_prior_12m, unknown_12m, unknown_prior_12m,
       expected_12m, captured_12m, expected_prior_12m, captured_prior_12m,
       round(captured_12m::numeric / nullif(expected_12m, 0), 4) AS capture_12m,
       round(captured_prior_12m::numeric / nullif(expected_prior_12m, 0), 4) AS capture_prior_12m,
       0.80::numeric AS floor,
       passes,
       CASE WHEN events_12m = 0 OR events_prior_12m = 0 THEN 'unpaired'
            WHEN NOT passes AND only_settling THEN 'not_settled'
            WHEN unknown_12m > 0 OR unknown_prior_12m > 0 THEN 'capture_unknown'
            WHEN captured_12m < 0.80 * expected_12m OR captured_prior_12m < 0.80 * expected_prior_12m THEN 'under_floor'
            ELSE 'held' END AS status,
       events_12m_names, events_prior_names, as_of,
       settling_12m
FROM g;

DROP MATERIALIZED VIEW public.mv_sale_event_coverage;
ALTER MATERIALIZED VIEW public.mv_sale_event_coverage_next RENAME TO mv_sale_event_coverage;
ALTER INDEX public.mv_sale_event_coverage_next_key RENAME TO mv_sale_event_coverage_key;
COMMENT ON MATERIALIZED VIEW public.mv_sale_event_coverage IS 'Capture per auction house x sale event (20261210071100; Bonhams and settling from 20261210203300). Roster = the house''s own lots (source_targets by sale_event_key: Mecum from its lot index, Bonhams from its search index, series bonhams:house; Bring a Trailer: source_targets + bat_listings lots by calendar month). held_lots = roster vehicle lots held with a known outcome (mv_treemap_outcomes, by the lot key of vehicles.listing_url); held_sales = of those, held as a sale; held_sold_lots = held as a sale where the house states sold. capture_basis sold (Mecum, Bonhams): capture = held_sold_lots / roster_sold, known only when the roster was read after the sale (results_read). capture_basis held (Bring a Trailer): capture = held_lots / roster_vehicle_lots. settling = closed within 30 days with capture unknown or under 0.80. Daily: job refresh-sale-event-coverage.';
REVOKE ALL ON public.mv_sale_event_coverage FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.mv_sale_event_coverage TO anon, authenticated;
GRANT ALL ON public.mv_sale_event_coverage TO service_role;
COMMENT ON VIEW public.v_sale_series_coverage IS 'Like-for-like gate per auction house x sale series over the homepage''s two windows (last 365 days, the 365 before; an event belongs to the window its last day falls in). passes = the series has an event in each window, every one with a known capture, and the house''s roster was held at >= 80% in each window. status says why not: unpaired (an edition in one window only), not_settled (only sales closed within 30 days fall short: their lots and results are still landing; 20261210203300), capture_unknown (results not read), under_floor. Bonhams is one series (bonhams:house). Read by mv_family_outcomes and market_house_capture(). 20261210071100, 20261210203300.';

CREATE OR REPLACE FUNCTION public.market_not_settled(p_raw_12m numeric, p_lfl_12m numeric, p_raw_prior numeric, p_lfl_prior numeric,
                                                     p_unsettled_12m numeric, p_unsettled_prior numeric)
RETURNS boolean LANGUAGE sql IMMUTABLE PARALLEL SAFE SET search_path = public, pg_temp AS $f$
  SELECT public.market_coverage_changed(p_raw_12m, p_lfl_12m, p_raw_prior, p_lfl_prior)
     AND NOT public.market_coverage_changed(coalesce(p_raw_12m, 0) - coalesce(p_unsettled_12m, 0), p_lfl_12m,
                                            coalesce(p_raw_prior, 0) - coalesce(p_unsettled_prior, 0), p_lfl_prior);
$f$;
COMMENT ON FUNCTION public.market_not_settled(numeric, numeric, numeric, numeric, numeric, numeric) IS
  'A tile left out of the like-for-like move (market_coverage_changed) only because of sales in series that are not_settled (v_sale_series_coverage): with those sales set aside, the rest is like-for-like. The map hatches it "not settled", not "coverage changed". 20261210203300.';
GRANT EXECUTE ON FUNCTION public.market_not_settled(numeric, numeric, numeric, numeric, numeric, numeric) TO anon, authenticated, service_role;

-- 2. The fold, rebuilt under new names, then swapped in.
CREATE MATERIALIZED VIEW public.mv_family_outcomes_next AS
WITH name_map AS MATERIALIZED (
         SELECT u.make_k,
            u.model_l,
            (array_agg(u.family_id ORDER BY u.ord, u.vehicles DESC NULLS LAST, u.family_id))[1] AS family_id,
            (array_agg(u.family ORDER BY u.ord, u.vehicles DESC NULLS LAST, u.family_id))[1] AS family,
            (array_agg(u.year_start ORDER BY u.ord, u.vehicles DESC NULLS LAST, u.family_id))[1] AS year_start,
            (array_agg(u.year_end ORDER BY u.ord, u.vehicles DESC NULLS LAST, u.family_id))[1] AS year_end
           FROM ( SELECT n.make_l AS make_k,
                    n.model_l,
                    n.family_id,
                    n.family,
                    n.year_start,
                    n.year_end,
                    n.vehicles,
                    1 AS ord
                   FROM mv_model_family_names n
                  WHERE (n.family_id IS NOT NULL)
                UNION ALL
                 SELECT lower(n.make) AS make_k,
                    n.model_l,
                    n.family_id,
                    n.family,
                    n.year_start,
                    n.year_end,
                    n.vehicles,
                    2 AS ord
                   FROM mv_model_family_names n
                  WHERE ((n.family_id IS NOT NULL) AND (n.make IS NOT NULL) AND (lower(n.make) <> n.make_l))) u
          GROUP BY u.make_k, u.model_l
        ), mecum_event AS MATERIALIZED (
         SELECT DISTINCT ON (o_1.id) o_1.id,
            st.sale_event_key
           FROM ((mv_treemap_outcomes o_1
             JOIN vehicles v ON ((v.id = o_1.id)))
             JOIN source_targets st ON (((st.source_slug = 'mecum'::text) AND (source_target_key(st.listing_url) = source_target_key(v.listing_url)))))
          WHERE ((o_1.source_name = 'Mecum'::text) AND (v.listing_url ~* 'mecum\.com/lots/'::text) AND (st.sale_event_key IS NOT NULL) AND (COALESCE(v.sale_date, v.bat_sale_date) > (CURRENT_DATE - 730)))
          ORDER BY o_1.id, st.roster_read_at DESC NULLS LAST
        ), bonhams_event AS MATERIALIZED (
         SELECT o_1.id,
            se_1.sale_event_key
           FROM ((mv_treemap_outcomes o_1
             JOIN vehicles v ON ((v.id = o_1.id)))
             JOIN sale_events se_1 ON (((se_1.source_slug = 'bonhams'::text) AND (se_1.sale_event_key = ('bonhams-'::text || substring(v.listing_url FROM 'bonhams\.com/auction/([0-9]+)/lot/'::text))))))
          WHERE ((o_1.source_name = 'Bonhams'::text) AND (COALESCE(v.sale_date, v.bat_sale_date) > (CURRENT_DATE - 730)))
        ), series AS MATERIALIZED (
         SELECT v_sale_series_coverage.series_key,
            v_sale_series_coverage.passes,
            v_sale_series_coverage.status
           FROM v_sale_series_coverage
        ), o AS (
         SELECT o_1.id,
            o_1.brand_name,
            o_1.model,
            o_1.outcome,
            o_1.sold_amount,
            o_1.year,
            COALESCE(v.sale_date, v.bat_sale_date) AS sale_date,
            lower(o_1.brand_name) AS brand_l,
            lower(v.make) AS make_l,
            lower(btrim(COALESCE(o_1.model, ''::text))) AS model_l,
                CASE
                    WHEN (o_1.source_name = ANY (ARRAY['Bring a Trailer'::text, 'Mecum'::text, 'Bonhams'::text])) THEN o_1.source_name
                    ELSE NULL::text
                END AS house,
            ((o_1.source_name = ANY (ARRAY['Bring a Trailer'::text, 'Mecum'::text, 'Bonhams'::text])) AND (o_1.sold_amount > (0)::numeric)) AS bat,
            ((o_1.source_name = ANY (ARRAY['Bring a Trailer'::text, 'Mecum'::text, 'Bonhams'::text])) AND (o_1.outcome = 'sold'::text)) AS bat_sale,
            COALESCE(me.sale_event_key, be.sale_event_key) AS sale_event_key,
                CASE o_1.source_name
                    WHEN 'Bring a Trailer'::text THEN 'bat:continuous'::text
                    WHEN 'Mecum'::text THEN se.series_key
                    WHEN 'Bonhams'::text THEN
                    CASE
                        WHEN (be.sale_event_key IS NOT NULL) THEN 'bonhams:house'::text
                        ELSE NULL::text
                    END
                    ELSE NULL::text
                END AS series_key
           FROM ((((mv_treemap_outcomes o_1
             JOIN vehicles v ON ((v.id = o_1.id)))
             LEFT JOIN mecum_event me ON ((me.id = o_1.id)))
             LEFT JOIN bonhams_event be ON ((be.id = o_1.id)))
             LEFT JOIN sale_events se ON (((se.source_slug = 'mecum'::text) AND (se.sale_event_key = me.sale_event_key))))
        )
 SELECT o.id AS vehicle_id,
    o.brand_name AS brand,
        CASE
            WHEN ((COALESCE(nb.family_id, nm.family_id) IS NOT NULL) AND ((o.year IS NULL) OR (COALESCE(nb.year_start, nm.year_start) IS NULL) OR (o.year >= (COALESCE(nb.year_start, nm.year_start) - 1))) AND ((o.year IS NULL) OR (COALESCE(nb.year_end, nm.year_end) IS NULL) OR (o.year <= (COALESCE(nb.year_end, nm.year_end) + 1)))) THEN COALESCE(nb.family_id, nm.family_id)
            ELSE NULL::uuid
        END AS family_id,
    COALESCE(nb.family, nm.family) AS family,
    o.model,
    o.model_l AS model_key,
    o.outcome,
    o.sold_amount,
    o.year,
    o.sale_date,
    o.house,
    o.bat,
    o.bat_sale,
    o.sale_event_key,
    o.series_key,
        CASE
            WHEN (o.house IS NULL) THEN NULL::text
            WHEN ((o.house = ANY (ARRAY['Mecum'::text, 'Bonhams'::text])) AND (o.sale_event_key IS NULL)) THEN 'unplaced'::text
            ELSE COALESCE(s.status, 'unmeasured'::text)
        END AS coverage_status,
    ((o.house IS NOT NULL) AND COALESCE(s.passes, false)) AS like_for_like,
    now() AS as_of
   FROM (((o
     LEFT JOIN name_map nb ON (((nb.make_k = o.brand_l) AND (nb.model_l = o.model_l))))
     LEFT JOIN name_map nm ON (((nm.make_k = o.make_l) AND (nm.model_l = o.model_l))))
     LEFT JOIN series s ON ((s.series_key = o.series_key)));
CREATE UNIQUE INDEX mv_family_outcomes_next_vehicle ON public.mv_family_outcomes_next (vehicle_id);
CREATE INDEX mv_family_outcomes_next_brand_family ON public.mv_family_outcomes_next (brand, family_id);

CREATE MATERIALIZED VIEW public.mv_family_market_next AS
WITH g AS (
         SELECT f.brand AS brand_name,
            f.family_id,
            f.model_key,
            mode() WITHIN GROUP (ORDER BY f.model) AS model,
            min(f.family) FILTER (WHERE (f.family_id IS NOT NULL)) AS family,
            count(*) FILTER (WHERE (f.sold_amount > (0)::numeric)) AS sold,
            count(*) FILTER (WHERE (f.outcome = 'sold'::text)) AS sold_any,
            count(*) AS offered,
            (sum(f.sold_amount) FILTER (WHERE (f.sold_amount > (0)::numeric)))::bigint AS usd,
            count(*) FILTER (WHERE f.bat) AS bat_dated,
            count(*) FILTER (WHERE (f.bat_sale AND f.like_for_like AND (f.sale_date > (CURRENT_DATE - 365)) AND (f.sale_date <= CURRENT_DATE))) AS bat_sold_12m,
            count(*) FILTER (WHERE (f.bat_sale AND f.like_for_like AND (f.sale_date > (CURRENT_DATE - 730)) AND (f.sale_date <= (CURRENT_DATE - 365)))) AS bat_sold_prior_12m,
            (sum(f.sold_amount) FILTER (WHERE (f.bat AND f.like_for_like AND (f.sale_date > (CURRENT_DATE - 365)) AND (f.sale_date <= CURRENT_DATE))))::bigint AS bat_usd_12m,
            (sum(f.sold_amount) FILTER (WHERE (f.bat AND f.like_for_like AND (f.sale_date > (CURRENT_DATE - 730)) AND (f.sale_date <= (CURRENT_DATE - 365)))))::bigint AS bat_usd_prior_12m,
            count(*) FILTER (WHERE (f.bat_sale AND (f.sale_date > (CURRENT_DATE - 365)) AND (f.sale_date <= CURRENT_DATE))) AS raw_sold_12m,
            count(*) FILTER (WHERE (f.bat_sale AND (f.sale_date > (CURRENT_DATE - 730)) AND (f.sale_date <= (CURRENT_DATE - 365)))) AS raw_sold_prior_12m,
            count(*) FILTER (WHERE (f.bat_sale AND (f.coverage_status = 'not_settled'::text) AND (f.sale_date > (CURRENT_DATE - 365)) AND (f.sale_date <= CURRENT_DATE))) AS unsettled_12m,
            count(*) FILTER (WHERE (f.bat_sale AND (f.coverage_status = 'not_settled'::text) AND (f.sale_date > (CURRENT_DATE - 730)) AND (f.sale_date <= (CURRENT_DATE - 365)))) AS unsettled_prior_12m
           FROM mv_family_outcomes_next f
          GROUP BY f.brand, f.family_id, f.model_key
        ), k AS (
         SELECT g.brand_name,
            g.family_id,
            g.model_key,
            g.model,
            g.family,
            g.sold,
            g.sold_any,
            g.offered,
            g.usd,
            g.bat_dated,
            g.bat_sold_12m,
            g.bat_sold_prior_12m,
            g.bat_usd_12m,
            g.bat_usd_prior_12m,
            g.raw_sold_12m,
            g.raw_sold_prior_12m,
            g.unsettled_12m,
            g.unsettled_prior_12m,
            ((g.family_id IS NULL) OR (sum(g.sold) OVER (PARTITION BY g.brand_name, g.family_id) < (3)::numeric)) AS other
           FROM g
        )
 SELECT brand_name AS brand,
        CASE
            WHEN other THEN 'other'::text
            ELSE (family_id)::text
        END AS family_key,
        CASE
            WHEN other THEN NULL::text
            ELSE max(family)
        END AS family,
    model_key,
    mode() WITHIN GROUP (ORDER BY k.model) AS model,
    (sum(sold))::bigint AS sold,
    (sum(sold_any))::bigint AS sold_any,
    (sum(offered))::bigint AS offered,
    (sum(usd))::bigint AS usd,
    (sum(bat_dated))::bigint AS bat_dated,
    (sum(bat_sold_12m))::bigint AS bat_sold_12m,
    (sum(bat_sold_prior_12m))::bigint AS bat_sold_prior_12m,
    (sum(bat_usd_12m))::bigint AS bat_usd_12m,
    (sum(bat_usd_prior_12m))::bigint AS bat_usd_prior_12m,
    now() AS as_of,
    (sum(raw_sold_12m))::bigint AS raw_sold_12m,
    (sum(raw_sold_prior_12m))::bigint AS raw_sold_prior_12m,
    (sum(unsettled_12m))::bigint AS unsettled_12m,
    (sum(unsettled_prior_12m))::bigint AS unsettled_prior_12m
   FROM k
  GROUP BY brand_name, other,
        CASE
            WHEN other THEN 'other'::text
            ELSE (family_id)::text
        END, model_key;
CREATE UNIQUE INDEX mv_family_market_next_key ON public.mv_family_market_next (brand, family_key, model_key);

CREATE MATERIALIZED VIEW public.mv_family_sales_next AS
WITH name_map AS MATERIALIZED (
         SELECT u.make_k,
            u.model_l,
            (array_agg(u.family_id ORDER BY u.ord, u.vehicles DESC NULLS LAST, u.family_id))[1] AS family_id,
            (array_agg(u.year_start ORDER BY u.ord, u.vehicles DESC NULLS LAST, u.family_id))[1] AS year_start,
            (array_agg(u.year_end ORDER BY u.ord, u.vehicles DESC NULLS LAST, u.family_id))[1] AS year_end
           FROM ( SELECT n.make_l AS make_k,
                    n.model_l,
                    n.family_id,
                    n.year_start,
                    n.year_end,
                    n.vehicles,
                    1 AS ord
                   FROM mv_model_family_names n
                  WHERE (n.family_id IS NOT NULL)
                UNION ALL
                 SELECT lower(n.make) AS make_k,
                    n.model_l,
                    n.family_id,
                    n.year_start,
                    n.year_end,
                    n.vehicles,
                    2 AS ord
                   FROM mv_model_family_names n
                  WHERE ((n.family_id IS NOT NULL) AND (n.make IS NOT NULL) AND (lower(n.make) <> n.make_l))) u
          GROUP BY u.make_k, u.model_l
        ), o AS (
         SELECT o.id,
            o.brand_name,
            o.model,
            o.year,
            o.source_name,
            o.sold_amount,
            COALESCE(v.sale_date, v.bat_sale_date) AS sale_date,
            lower(o.brand_name) AS brand_l,
            lower(v.make) AS make_l,
            lower(btrim(COALESCE(o.model, ''::text))) AS model_l
           FROM (mv_treemap_outcomes o
             JOIN vehicles v ON ((v.id = o.id)))
          WHERE ((o.sold_amount > (0)::numeric) AND (COALESCE(v.sale_date, v.bat_sale_date) IS NOT NULL))
        ), f AS (
         SELECT o.id,
            o.brand_name,
            o.model,
            o.year,
            o.source_name,
            o.sold_amount,
            o.sale_date,
            o.brand_l,
            o.make_l,
            o.model_l,
                CASE
                    WHEN ((COALESCE(nb.family_id, nm.family_id) IS NOT NULL) AND ((o.year IS NULL) OR (COALESCE(nb.year_start, nm.year_start) IS NULL) OR (o.year >= (COALESCE(nb.year_start, nm.year_start) - 1))) AND ((o.year IS NULL) OR (COALESCE(nb.year_end, nm.year_end) IS NULL) OR (o.year <= (COALESCE(nb.year_end, nm.year_end) + 1)))) THEN (COALESCE(nb.family_id, nm.family_id))::text
                    ELSE NULL::text
                END AS family_id
           FROM ((o
             LEFT JOIN name_map nb ON (((nb.make_k = o.brand_l) AND (nb.model_l = o.model_l))))
             LEFT JOIN name_map nm ON (((nm.make_k = o.make_l) AND (nm.model_l = o.model_l))))
        ), named AS (
         SELECT DISTINCT mv_family_market_next.brand,
            mv_family_market_next.family_key
           FROM mv_family_market_next
          WHERE (mv_family_market_next.family_key <> 'other'::text)
        )
 SELECT f.id AS vehicle_id,
    f.brand_name AS brand,
    COALESCE(named.family_key, 'other'::text) AS family_key,
    f.model,
    f.year,
    f.source_name AS source,
    (f.sold_amount)::bigint AS usd,
    f.sale_date
   FROM (f
     LEFT JOIN named ON (((named.brand = f.brand_name) AND (named.family_key = f.family_id))));
CREATE UNIQUE INDEX mv_family_sales_next_vehicle ON public.mv_family_sales_next (vehicle_id);
CREATE INDEX mv_family_sales_next_family_date ON public.mv_family_sales_next (brand, family_key, sale_date DESC);

-- 3. Swap. Readers whose result gains not_settled are dropped and created; views over the fold are recreated.
DROP VIEW public.v_market_measurement_coverage;
DROP VIEW public.v_market_measurement_coverage_bak;
DROP VIEW public.v_market_measurement_coverage_prev;
DROP VIEW public.v_market_house_coverage;
DROP VIEW public.v_family_sales_by_venue;
DROP FUNCTION public.treemap_brand_market();
DROP FUNCTION public.treemap_brand_family_map(integer, integer, numeric);
DROP FUNCTION public.treemap_brand_families(text);
DROP FUNCTION public.market_house_capture();
DROP MATERIALIZED VIEW public.mv_family_sales;
DROP MATERIALIZED VIEW public.mv_family_market;
DROP MATERIALIZED VIEW public.mv_family_outcomes;
ALTER MATERIALIZED VIEW public.mv_family_outcomes_next RENAME TO mv_family_outcomes;
ALTER INDEX public.mv_family_outcomes_next_vehicle RENAME TO mv_family_outcomes_vehicle;
ALTER INDEX public.mv_family_outcomes_next_brand_family RENAME TO mv_family_outcomes_brand_family;
ALTER MATERIALIZED VIEW public.mv_family_market_next RENAME TO mv_family_market;
ALTER INDEX public.mv_family_market_next_key RENAME TO mv_family_market_key;
ALTER MATERIALIZED VIEW public.mv_family_sales_next RENAME TO mv_family_sales;
ALTER INDEX public.mv_family_sales_next_vehicle RENAME TO mv_family_sales_vehicle;
ALTER INDEX public.mv_family_sales_next_family_date RENAME TO mv_family_sales_family_date;
GRANT SELECT ON public.mv_family_outcomes, public.mv_family_market, public.mv_family_sales TO anon, authenticated;
GRANT ALL ON public.mv_family_outcomes, public.mv_family_market, public.mv_family_sales TO service_role;
COMMENT ON MATERIALIZED VIEW public.mv_family_outcomes IS 'One row per public vehicle with a known outcome (mv_treemap_outcomes), keyed vehicle_id: family keying, the house, its sale event (Mecum: source_targets by lot key; Bonhams: the auction id in listing_url, from 20261210203300), the sale series (bat:continuous, the Mecum sale series, bonhams:house), coverage_status (v_sale_series_coverage status; unplaced = no roster sale) and like_for_like (the series passes). 20261210153100, 20261210203300.';
COMMENT ON MATERIALIZED VIEW public.mv_family_market IS 'The market map fold per brand x family x model key, folded from mv_family_outcomes. bat_sold_12m, bat_sold_prior_12m and bat_usd_* count like-for-like sales only (series held at >= 80% in both windows); raw_sold_* count every sale; unsettled_12m / unsettled_prior_12m count the sales in series that are not_settled (20261210203300). 20261210153100.';
COMMENT ON COLUMN public.mv_family_market.unsettled_12m IS 'Sales in the last 365 days whose sale series is not_settled (v_sale_series_coverage): left out of bat_sold_12m until the settling sale lands. 20261210203300.';

CREATE VIEW public.v_market_house_coverage AS
WITH pop AS (
         SELECT DISTINCT ON ((market_venue_label(o_1.slug))) o_1.slug AS source_slug,
            market_venue_label(o_1.slug) AS house,
            c.universe_total,
            c.census_method,
            c.census_confidence,
            c.census_at
           FROM (source_census c
             JOIN observation_sources o_1 ON ((o_1.id = c.source_id)))
          WHERE ((market_venue_label(o_1.slug) IS NOT NULL) AND ((c.universe_total IS NULL) OR (c.universe_historical IS NOT NULL)))
          ORDER BY (market_venue_label(o_1.slug)), c.census_at DESC
        ), byr AS (
         SELECT DISTINCT ON ((market_venue_label(o_1.slug))) market_venue_label(o_1.slug) AS house,
            c.universe_total AS by_year_total,
                CASE
                    WHEN ((jsonb_typeof(c.by_year) = 'object'::text) AND (c.by_year <> '{}'::jsonb)) THEN c.by_year
                    ELSE NULL::jsonb
                END AS by_year
           FROM (source_census c
             JOIN observation_sources o_1 ON ((o_1.id = c.source_id)))
          WHERE ((market_venue_label(o_1.slug) IS NOT NULL) AND (c.by_year IS NOT NULL) AND (c.by_year <> '{}'::jsonb))
          ORDER BY (market_venue_label(o_1.slug)), c.census_at DESC
        ), lan AS (
         SELECT market_venue_label(mv_source_target_landed.source_slug) AS house,
            max(mv_source_target_landed.landed) AS landed_targets,
            max(mv_source_target_landed.landed_lots) AS landed_lots
           FROM mv_source_target_landed
          WHERE (market_venue_label(mv_source_target_landed.source_slug) IS NOT NULL)
          GROUP BY (market_venue_label(mv_source_target_landed.source_slug))
        ), outc AS (
         SELECT mv_treemap_outcomes.source_name AS house,
            count(*) FILTER (WHERE (mv_treemap_outcomes.sold_amount > (0)::numeric)) AS confirmed_sold,
            (sum(mv_treemap_outcomes.sold_amount) FILTER (WHERE (mv_treemap_outcomes.sold_amount > (0)::numeric)))::bigint AS confirmed_usd
           FROM mv_treemap_outcomes
          WHERE (mv_treemap_outcomes.source_name IS NOT NULL)
          GROUP BY mv_treemap_outcomes.source_name
        ), dated AS (
         SELECT mv_family_sales.source AS house,
            count(*) AS dated_sold,
            count(*) FILTER (WHERE ((mv_family_sales.sale_date > (CURRENT_DATE - 365)) AND (mv_family_sales.sale_date <= CURRENT_DATE))) AS sold_12m,
            count(*) FILTER (WHERE ((mv_family_sales.sale_date > (CURRENT_DATE - 730)) AND (mv_family_sales.sale_date <= (CURRENT_DATE - 365)))) AS sold_prior_12m,
            (sum(mv_family_sales.usd) FILTER (WHERE ((mv_family_sales.sale_date > (CURRENT_DATE - 365)) AND (mv_family_sales.sale_date <= CURRENT_DATE))))::bigint AS usd_12m,
            (sum(mv_family_sales.usd) FILTER (WHERE ((mv_family_sales.sale_date > (CURRENT_DATE - 730)) AND (mv_family_sales.sale_date <= (CURRENT_DATE - 365)))))::bigint AS usd_prior_12m
           FROM mv_family_sales
          GROUP BY mv_family_sales.source
        )
 SELECT o.house,
    p.source_slug,
    COALESCE(b.by_year_total, p.universe_total) AS census_total,
    p.census_method,
    p.census_confidence,
    l.landed_lots,
    round(((100.0 * (l.landed_lots)::numeric) / (NULLIF(COALESCE(b.by_year_total, p.universe_total), 0))::numeric), 1) AS landed_pct,
    (b.by_year IS NOT NULL) AS has_by_year,
    o.confirmed_sold,
    o.confirmed_usd,
    COALESCE(d.dated_sold, (0)::bigint) AS dated_sold,
    round(((100.0 * (COALESCE(d.dated_sold, (0)::bigint))::numeric) / (NULLIF(o.confirmed_sold, 0))::numeric), 1) AS dated_pct,
    COALESCE(d.sold_12m, (0)::bigint) AS sold_12m,
    COALESCE(d.sold_prior_12m, (0)::bigint) AS sold_prior_12m,
    COALESCE(d.usd_12m, (0)::bigint) AS usd_12m,
    COALESCE(d.usd_prior_12m, (0)::bigint) AS usd_prior_12m,
    ((b.by_year IS NOT NULL) AND (COALESCE(b.by_year_total, p.universe_total) > 0) AND ((l.landed_lots)::numeric >= (0.90 * (COALESCE(b.by_year_total, p.universe_total))::numeric))) AS qualified_measured
   FROM ((((outc o
     LEFT JOIN pop p ON ((p.house = o.house)))
     LEFT JOIN byr b ON ((b.house = o.house)))
     LEFT JOIN lan l ON ((l.house = o.house)))
     LEFT JOIN dated d ON ((d.house = o.house)))
  ORDER BY o.confirmed_sold DESC, o.house;
CREATE VIEW public.v_family_sales_by_venue AS
SELECT s.vehicle_id,
    s.brand,
    s.family_key,
    s.model,
    s.year,
    COALESCE(sv.venue, s.source) AS source,
    s.usd,
    s.sale_date
   FROM (mv_family_sales s
     LEFT JOIN vehicle_sale_venue sv ON ((sv.vehicle_id = s.vehicle_id)));

CREATE FUNCTION public.treemap_brand_market()
 RETURNS TABLE(name text, sold bigint, sold_any bigint, offered bigint, usd bigint, p10 bigint, p50 bigint, p90 bigint, year_p50 integer, dated bigint, sold_12m bigint, sold_prior_12m bigint, usd_12m bigint, usd_prior_12m bigint, as_of timestamp with time zone, raw_sold_12m bigint, raw_sold_prior_12m bigint, coverage_changed boolean, not_settled boolean)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  WITH bat AS (
    SELECT brand, sum(bat_dated)::bigint AS dated, sum(bat_sold_12m)::bigint AS sold_12m,
           sum(bat_sold_prior_12m)::bigint AS sold_prior_12m, sum(bat_usd_12m)::bigint AS usd_12m,
           sum(bat_usd_prior_12m)::bigint AS usd_prior_12m,
           sum(raw_sold_12m)::bigint AS raw_sold_12m, sum(raw_sold_prior_12m)::bigint AS raw_sold_prior_12m,
           sum(unsettled_12m)::bigint AS unsettled_12m, sum(unsettled_prior_12m)::bigint AS unsettled_prior_12m
    FROM public.mv_family_market
    GROUP BY brand
  )
  SELECT m.name, m.sold, m.sold_any, m.offered, m.usd, m.p10, m.p50, m.p90, m.year_p50,
         coalesce(b.dated, 0)::bigint, b.sold_12m, b.sold_prior_12m, b.usd_12m, b.usd_prior_12m, m.as_of,
         b.raw_sold_12m, b.raw_sold_prior_12m,
         public.market_coverage_changed(b.raw_sold_12m, b.sold_12m, b.raw_sold_prior_12m, b.sold_prior_12m),
         public.market_not_settled(b.raw_sold_12m, b.sold_12m, b.raw_sold_prior_12m, b.sold_prior_12m, b.unsettled_12m, b.unsettled_prior_12m)
  FROM public.mv_brand_market m
  LEFT JOIN bat b ON b.brand = m.name
  -- treemap_make_resolve_v1_20261203: marques only, as treemap_by_brand()
  WHERE EXISTS (SELECT 1 FROM public.canonical_makes c WHERE c.display_name = m.name)
  ORDER BY m.usd DESC NULLS LAST, m.name;
$function$;
CREATE FUNCTION public.treemap_brand_family_map(p_brands integer DEFAULT 60, p_families integer DEFAULT 12, p_min_share numeric DEFAULT NULL::numeric)
 RETURNS TABLE(brand text, brand_usd bigint, brand_rank integer, family_key text, family text, usd bigint, sold bigint, sold_any bigint, offered bigint, dated bigint, sold_12m bigint, sold_prior_12m bigint, usd_12m bigint, usd_prior_12m bigint, families integer, raw_sold_12m bigint, raw_sold_prior_12m bigint, coverage_changed boolean, not_settled boolean)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  WITH f AS MATERIALIZED (
    SELECT brand, family_key, max(family) AS family, sum(usd)::bigint AS usd, sum(sold)::bigint AS sold,
           sum(sold_any)::bigint AS sold_any, sum(offered)::bigint AS offered, sum(bat_dated)::bigint AS dated,
           sum(bat_sold_12m)::bigint AS s12, sum(bat_sold_prior_12m)::bigint AS sp,
           sum(bat_usd_12m)::bigint AS u12, sum(bat_usd_prior_12m)::bigint AS up,
           sum(raw_sold_12m)::bigint AS r12, sum(raw_sold_prior_12m)::bigint AS rp,
           sum(unsettled_12m)::bigint AS n12, sum(unsettled_prior_12m)::bigint AS np
    FROM public.mv_family_market
    GROUP BY brand, family_key
  ), b AS (
    SELECT brand, sum(usd)::bigint AS busd, count(*) FILTER (WHERE family_key <> 'other')::integer AS families,
           row_number() OVER (ORDER BY sum(usd) DESC NULLS LAST, brand)::integer AS r
    FROM f GROUP BY brand
  ), top AS (
    SELECT b.* FROM b WHERE b.r <= least(greatest(p_brands, 1), 120)
  ), named AS (
    SELECT f.*,
           row_number() OVER (PARTITION BY f.brand ORDER BY f.usd DESC NULLS LAST, f.family_key) AS fr,
           top.busd
    FROM f JOIN top USING (brand) WHERE f.family_key <> 'other'
  ), kept AS (
    -- the top p_families (at most 30), plus every family at or above p_min_share of its make (at most 200 in all)
    SELECT named.*,
           (fr <= least(greatest(p_families, 1), 30)
            OR (p_min_share IS NOT NULL AND fr <= 200 AND usd >= p_min_share * busd)) AS is_named
    FROM named
  ), rows AS (
    SELECT brand, family_key, family, usd, sold, sold_any, offered, dated, s12, sp, u12, up, r12, rp, n12, np
    FROM kept WHERE is_named
    UNION ALL
    -- the brand's remaining named families, as one tile
    SELECT brand, 'more', NULL, sum(usd)::bigint, sum(sold)::bigint, sum(sold_any)::bigint, sum(offered)::bigint,
           sum(dated)::bigint, sum(s12)::bigint, sum(sp)::bigint, sum(u12)::bigint, sum(up)::bigint,
           sum(r12)::bigint, sum(rp)::bigint, sum(n12)::bigint, sum(np)::bigint
    FROM kept WHERE NOT is_named
    GROUP BY brand
    UNION ALL
    SELECT f.brand, 'other', NULL, f.usd, f.sold, f.sold_any, f.offered, f.dated, f.s12, f.sp, f.u12, f.up, f.r12, f.rp, f.n12, f.np
    FROM f JOIN top USING (brand) WHERE f.family_key = 'other'
  )
  SELECT r.brand, t.busd, t.r, r.family_key, r.family, r.usd, r.sold, r.sold_any, r.offered, r.dated, r.s12, r.sp,
         r.u12, r.up, t.families, r.r12, r.rp, public.market_coverage_changed(r.r12, r.s12, r.rp, r.sp),
         public.market_not_settled(r.r12, r.s12, r.rp, r.sp, r.n12, r.np)
  FROM rows r JOIN top t USING (brand)
  ORDER BY t.r, (r.family_key IN ('more', 'other')), r.usd DESC NULLS LAST, r.family_key;
$function$;
CREATE FUNCTION public.treemap_brand_families(p_brand text)
 RETURNS TABLE(family_key text, family text, models bigint, sold bigint, sold_any bigint, offered bigint, usd bigint, dated bigint, sold_12m bigint, sold_prior_12m bigint, usd_12m bigint, usd_prior_12m bigint, as_of timestamp with time zone, raw_sold_12m bigint, raw_sold_prior_12m bigint, coverage_changed boolean, not_settled boolean)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  -- 20261210093700: models counts keyed sub-models (model_name_decodes.sub_model_key); a name not decoded yet counts
  -- under its raw key
  SELECT m.family_key, max(m.family), count(DISTINCT coalesce(d.sub_model_key, m.model_key)) FILTER (WHERE m.sold > 0),
         sum(m.sold)::bigint, sum(m.sold_any)::bigint, sum(m.offered)::bigint, sum(m.usd)::bigint, sum(m.bat_dated)::bigint,
         sum(m.bat_sold_12m)::bigint, sum(m.bat_sold_prior_12m)::bigint, sum(m.bat_usd_12m)::bigint, sum(m.bat_usd_prior_12m)::bigint,
         max(m.as_of), sum(m.raw_sold_12m)::bigint, sum(m.raw_sold_prior_12m)::bigint,
         public.market_coverage_changed(sum(m.raw_sold_12m), sum(m.bat_sold_12m), sum(m.raw_sold_prior_12m), sum(m.bat_sold_prior_12m)),
         public.market_not_settled(sum(m.raw_sold_12m), sum(m.bat_sold_12m), sum(m.raw_sold_prior_12m), sum(m.bat_sold_prior_12m),
                                   sum(m.unsettled_12m), sum(m.unsettled_prior_12m))
  FROM public.mv_family_market m
  LEFT JOIN public.model_name_decodes d ON d.brand = m.brand AND d.family_key = m.family_key AND d.model_key = m.model_key
  WHERE m.brand = p_brand
  GROUP BY m.family_key
  ORDER BY (m.family_key = 'other'), sum(m.usd) DESC NULLS LAST, max(m.family);
$function$;
CREATE FUNCTION public.market_house_capture()
 RETURNS TABLE(house text, capture_basis text, series integer, series_passing integer, expected_12m bigint, captured_12m bigint, capture_12m numeric, expected_prior_12m bigint, captured_prior_12m bigint, capture_prior_12m numeric, sold_24h bigint, newest_sale_at timestamp with time zone, as_of timestamp with time zone, series_settling integer, next_sale_on date, next_sale text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  WITH houses(house, slug, ord) AS (VALUES ('Bring a Trailer', 'bat', 1), ('Mecum', 'mecum', 2), ('Bonhams', 'bonhams', 3)),
  sc AS (
    SELECT house, min(capture_basis) AS capture_basis, count(*)::int AS series, count(*) FILTER (WHERE passes)::int AS passing,
           count(*) FILTER (WHERE status = 'not_settled')::int AS settling,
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
  ), nxt AS (
    -- The next sale on the house's own roster that holds a vehicle lot (sale_events with a roster lot of kind auto,
    -- motorcycle or tractor; a sale of models or memorabilia is not a sale of vehicles).
    SELECT DISTINCT ON (s.source_slug) s.source_slug, s.ends_on, s.name
    FROM public.sale_events s
    WHERE s.ends_on >= current_date
      AND EXISTS (SELECT 1 FROM public.source_targets t
                  WHERE t.source_slug = s.source_slug AND t.sale_event_key = s.sale_event_key
                    AND t.lot_kind = ANY (ARRAY['auto', 'motorcycle', 'tractor']))
    ORDER BY s.source_slug, s.ends_on, s.name
  )
  SELECT h.house, sc.capture_basis, coalesce(sc.series, 0), coalesce(sc.passing, 0),
         sc.e12, sc.c12, round(sc.c12::numeric / nullif(sc.e12, 0), 4),
         sc.ep, sc.cp, round(sc.cp::numeric / nullif(sc.ep, 0), 4),
         coalesce(f.sold_24h, 0), f.newest, sc.as_of,
         coalesce(sc.settling, 0), n.ends_on, n.name
  FROM houses h
  LEFT JOIN sc ON sc.house = h.house
  LEFT JOIN fresh f ON f.house = h.house
  LEFT JOIN nxt n ON n.source_slug = h.slug
  ORDER BY h.ord
$function$;
CREATE VIEW public.v_market_measurement_coverage AS
WITH hc AS (
         SELECT count(*) AS total_houses,
            count(*) FILTER (WHERE v_market_house_coverage.qualified_measured) AS measured_houses,
            (sum(v_market_house_coverage.confirmed_sold))::bigint AS total_sold,
            (sum(v_market_house_coverage.dated_sold))::bigint AS total_dated_sold,
            (sum(v_market_house_coverage.confirmed_sold) FILTER (WHERE v_market_house_coverage.qualified_measured))::bigint AS measured_house_sold,
            (sum(v_market_house_coverage.dated_sold) FILTER (WHERE v_market_house_coverage.qualified_measured))::bigint AS measured_house_dated_sold
           FROM v_market_house_coverage
        ), outc_id AS (
         SELECT count(*) FILTER (WHERE (mv_treemap_outcomes.sold_amount > (0)::numeric)) AS sold_total,
            count(*) FILTER (WHERE ((mv_treemap_outcomes.sold_amount > (0)::numeric) AND (NULLIF(btrim(mv_treemap_outcomes.model), ''::text) IS NOT NULL))) AS sold_with_model,
            count(*) FILTER (WHERE ((mv_treemap_outcomes.sold_amount > (0)::numeric) AND (NULLIF(btrim(mv_treemap_outcomes.model), ''::text) IS NULL))) AS sold_null_model
           FROM mv_treemap_outcomes
        ), fam_cov AS (
         SELECT (sum(m.sold))::bigint AS total_sold,
            (sum(m.sold) FILTER (WHERE (m.family_key <> 'other'::text)))::bigint AS keyed_sold,
            (sum(m.usd))::bigint AS total_usd,
            (sum(m.usd) FILTER (WHERE (m.family_key <> 'other'::text)))::bigint AS keyed_usd,
            count(DISTINCT ROW(m.brand, m.family_key)) FILTER (WHERE (m.family_key <> 'other'::text)) AS total_families,
            count(DISTINCT ROW(m.brand, m.family_key)) FILTER (WHERE ((m.family_key <> 'other'::text) AND (m.f_sold_12m >= (20)::numeric) AND (m.f_sold_prior_12m >= (20)::numeric))) AS families_passing_count,
            count(DISTINCT ROW(m.brand, m.family_key)) FILTER (WHERE ((m.family_key <> 'other'::text) AND (m.f_sold_12m >= (20)::numeric) AND (m.f_sold_prior_12m >= (20)::numeric) AND (m.f_dated >= (0.5 * m.f_sold)))) AS families_colored
           FROM ( SELECT mv_family_market.brand,
                    mv_family_market.family_key,
                    mv_family_market.sold,
                    mv_family_market.usd,
                    sum(mv_family_market.sold) OVER (PARTITION BY mv_family_market.brand, mv_family_market.family_key) AS f_sold,
                    sum(mv_family_market.bat_dated) OVER (PARTITION BY mv_family_market.brand, mv_family_market.family_key) AS f_dated,
                    sum(mv_family_market.bat_sold_12m) OVER (PARTITION BY mv_family_market.brand, mv_family_market.family_key) AS f_sold_12m,
                    sum(mv_family_market.bat_sold_prior_12m) OVER (PARTITION BY mv_family_market.brand, mv_family_market.family_key) AS f_sold_prior_12m
                   FROM mv_family_market) m
        ), brand_cov AS (
         SELECT count(*) AS total_brands,
            count(*) FILTER (WHERE ((treemap_brand_market.sold_12m >= 20) AND (treemap_brand_market.sold_prior_12m >= 20))) AS brands_passing_count,
            count(*) FILTER (WHERE ((treemap_brand_market.sold_12m >= 20) AND (treemap_brand_market.sold_prior_12m >= 20) AND ((treemap_brand_market.dated)::numeric >= (0.5 * (treemap_brand_market.sold)::numeric)))) AS brands_colored
           FROM treemap_brand_market() treemap_brand_market(name, sold, sold_any, offered, usd, p10, p50, p90, year_p50, dated, sold_12m, sold_prior_12m, usd_12m, usd_prior_12m, as_of, raw_sold_12m, raw_sold_prior_12m, coverage_changed, not_settled)
        ), hed_cov AS (
         SELECT count(*) AS eligible_families,
            ( SELECT count(*) AS count
                   FROM family_price_change
                  WHERE ((family_price_change.method = 'hedonic_v1'::text) AND (family_price_change.change_12m IS NOT NULL))) AS fitted_families
           FROM ( SELECT mv_family_sales.brand,
                    mv_family_sales.family_key
                   FROM mv_family_sales
                  WHERE ((mv_family_sales.family_key <> 'other'::text) AND (mv_family_sales.usd >= 500) AND (mv_family_sales.sale_date >= '2016-01-01'::date) AND (mv_family_sales.sale_date <= CURRENT_DATE))
                  GROUP BY mv_family_sales.brand, mv_family_sales.family_key
                 HAVING ((count(*) >= 150) AND (count(*) FILTER (WHERE (mv_family_sales.sale_date > (CURRENT_DATE - 365))) >= 30) AND (count(*) FILTER (WHERE ((mv_family_sales.sale_date > (CURRENT_DATE - 730)) AND (mv_family_sales.sale_date <= (CURRENT_DATE - 365)))) >= 30))) e
        )
 SELECT layer,
    measure,
    numerator,
    denominator,
    round(((100.0 * (numerator)::numeric) / (NULLIF(denominator, 0))::numeric), 1) AS pct,
    grain
   FROM ( SELECT 'baseline'::text AS layer,
            'auction houses qualified as measured (>=90% census & by_year)'::text AS measure,
            hc.measured_houses AS numerator,
            hc.total_houses AS denominator,
            'houses'::text AS grain
           FROM hc
        UNION ALL
         SELECT 'log'::text AS text,
            'confirmed sales carrying a sale_date on vehicles'::text AS text,
            hc.total_dated_sold,
            hc.total_sold,
            'sales'::text AS text
           FROM hc
        UNION ALL
         SELECT 'log'::text AS text,
            'confirmed sales at measured houses carrying a sale_date'::text AS text,
            hc.measured_house_dated_sold,
            hc.measured_house_sold,
            'sales'::text AS text
           FROM hc
        UNION ALL
         SELECT 'dimension'::text AS text,
            'confirmed sales carrying a non-null model'::text AS text,
            outc_id.sold_with_model,
            outc_id.sold_total,
            'sales'::text AS text
           FROM outc_id
        UNION ALL
         SELECT 'residual'::text AS text,
            'confirmed sales missing model (must approach 0)'::text AS text,
            outc_id.sold_null_model,
            outc_id.sold_total,
            'sales'::text AS text
           FROM outc_id
        UNION ALL
         SELECT 'key'::text AS text,
            'confirmed sales keyed to a named canonical model family'::text AS text,
            fam_cov.keyed_sold,
            fam_cov.total_sold,
            'sales'::text AS text
           FROM fam_cov
        UNION ALL
         SELECT 'key'::text AS text,
            'confirmed sale dollars keyed to a named canonical model family'::text AS text,
            fam_cov.keyed_usd,
            fam_cov.total_usd,
            'usd'::text AS text
           FROM fam_cov
        UNION ALL
         SELECT 'fold'::text AS text,
            'brands with >=20 sales/yr passing the 50% measured-house share gate'::text AS text,
            brand_cov.brands_colored,
            brand_cov.brands_passing_count,
            'brands'::text AS text
           FROM brand_cov
        UNION ALL
         SELECT 'fold'::text AS text,
            'named families with >=20 sales/yr passing the 50% measured-house share gate'::text AS text,
            fam_cov.families_colored,
            fam_cov.families_passing_count,
            'families'::text AS text
           FROM fam_cov
        UNION ALL
         SELECT 'prediction'::text AS text,
            'eligible model families (30/30/150 floor) fitted with hedonic_v1 price index'::text AS text,
            hed_cov.fitted_families,
            hed_cov.eligible_families,
            'families'::text AS text
           FROM hed_cov) s;
CREATE VIEW public.v_market_measurement_coverage_bak AS
WITH hc AS (
         SELECT count(*) AS total_houses,
            count(*) FILTER (WHERE v_market_house_coverage_bak.qualified_measured) AS measured_houses,
            (sum(v_market_house_coverage_bak.confirmed_sold))::bigint AS total_sold,
            (sum(v_market_house_coverage_bak.dated_sold))::bigint AS total_dated_sold,
            (sum(v_market_house_coverage_bak.confirmed_sold) FILTER (WHERE v_market_house_coverage_bak.qualified_measured))::bigint AS measured_house_sold,
            (sum(v_market_house_coverage_bak.dated_sold) FILTER (WHERE v_market_house_coverage_bak.qualified_measured))::bigint AS measured_house_dated_sold
           FROM v_market_house_coverage_bak
        ), outc_id AS (
         SELECT count(*) FILTER (WHERE (mv_treemap_outcomes_bak.sold_amount > (0)::numeric)) AS sold_total,
            count(*) FILTER (WHERE ((mv_treemap_outcomes_bak.sold_amount > (0)::numeric) AND (NULLIF(btrim(mv_treemap_outcomes_bak.model), ''::text) IS NOT NULL))) AS sold_with_model,
            count(*) FILTER (WHERE ((mv_treemap_outcomes_bak.sold_amount > (0)::numeric) AND (NULLIF(btrim(mv_treemap_outcomes_bak.model), ''::text) IS NULL))) AS sold_null_model
           FROM mv_treemap_outcomes_bak
        ), fam_cov AS (
         SELECT (sum(m.sold))::bigint AS total_sold,
            (sum(m.sold) FILTER (WHERE (m.family_key <> 'other'::text)))::bigint AS keyed_sold,
            (sum(m.usd))::bigint AS total_usd,
            (sum(m.usd) FILTER (WHERE (m.family_key <> 'other'::text)))::bigint AS keyed_usd,
            count(DISTINCT ROW(m.brand, m.family_key)) FILTER (WHERE (m.family_key <> 'other'::text)) AS total_families,
            count(DISTINCT ROW(m.brand, m.family_key)) FILTER (WHERE ((m.family_key <> 'other'::text) AND (m.f_sold_12m >= (20)::numeric) AND (m.f_sold_prior_12m >= (20)::numeric))) AS families_passing_count,
            count(DISTINCT ROW(m.brand, m.family_key)) FILTER (WHERE ((m.family_key <> 'other'::text) AND (m.f_sold_12m >= (20)::numeric) AND (m.f_sold_prior_12m >= (20)::numeric) AND (m.f_dated >= (0.5 * m.f_sold)))) AS families_colored
           FROM ( SELECT mv_family_market_bak.brand,
                    mv_family_market_bak.family_key,
                    mv_family_market_bak.sold,
                    mv_family_market_bak.usd,
                    sum(mv_family_market_bak.sold) OVER (PARTITION BY mv_family_market_bak.brand, mv_family_market_bak.family_key) AS f_sold,
                    sum(mv_family_market_bak.bat_dated) OVER (PARTITION BY mv_family_market_bak.brand, mv_family_market_bak.family_key) AS f_dated,
                    sum(mv_family_market_bak.bat_sold_12m) OVER (PARTITION BY mv_family_market_bak.brand, mv_family_market_bak.family_key) AS f_sold_12m,
                    sum(mv_family_market_bak.bat_sold_prior_12m) OVER (PARTITION BY mv_family_market_bak.brand, mv_family_market_bak.family_key) AS f_sold_prior_12m
                   FROM mv_family_market_bak) m
        ), brand_cov AS (
         SELECT count(*) AS total_brands,
            count(*) FILTER (WHERE ((treemap_brand_market.sold_12m >= 20) AND (treemap_brand_market.sold_prior_12m >= 20))) AS brands_passing_count,
            count(*) FILTER (WHERE ((treemap_brand_market.sold_12m >= 20) AND (treemap_brand_market.sold_prior_12m >= 20) AND ((treemap_brand_market.dated)::numeric >= (0.5 * (treemap_brand_market.sold)::numeric)))) AS brands_colored
           FROM treemap_brand_market() treemap_brand_market(name, sold, sold_any, offered, usd, p10, p50, p90, year_p50, dated, sold_12m, sold_prior_12m, usd_12m, usd_prior_12m, as_of, raw_sold_12m, raw_sold_prior_12m, coverage_changed, not_settled)
        ), hed_cov AS (
         SELECT count(*) AS eligible_families,
            ( SELECT count(*) AS count
                   FROM family_price_change
                  WHERE ((family_price_change.method = 'hedonic_v1'::text) AND (family_price_change.change_12m IS NOT NULL))) AS fitted_families
           FROM ( SELECT mv_family_sales_bak.brand,
                    mv_family_sales_bak.family_key
                   FROM mv_family_sales_bak
                  WHERE ((mv_family_sales_bak.family_key <> 'other'::text) AND (mv_family_sales_bak.usd >= 500) AND (mv_family_sales_bak.sale_date >= '2016-01-01'::date) AND (mv_family_sales_bak.sale_date <= CURRENT_DATE))
                  GROUP BY mv_family_sales_bak.brand, mv_family_sales_bak.family_key
                 HAVING ((count(*) >= 150) AND (count(*) FILTER (WHERE (mv_family_sales_bak.sale_date > (CURRENT_DATE - 365))) >= 30) AND (count(*) FILTER (WHERE ((mv_family_sales_bak.sale_date > (CURRENT_DATE - 730)) AND (mv_family_sales_bak.sale_date <= (CURRENT_DATE - 365)))) >= 30))) e
        )
 SELECT layer,
    measure,
    numerator,
    denominator,
    round(((100.0 * (numerator)::numeric) / (NULLIF(denominator, 0))::numeric), 1) AS pct,
    grain
   FROM ( SELECT 'baseline'::text AS layer,
            'auction houses qualified as measured (>=90% census & by_year)'::text AS measure,
            hc.measured_houses AS numerator,
            hc.total_houses AS denominator,
            'houses'::text AS grain
           FROM hc
        UNION ALL
         SELECT 'log'::text AS text,
            'confirmed sales carrying a sale_date on vehicles'::text AS text,
            hc.total_dated_sold,
            hc.total_sold,
            'sales'::text AS text
           FROM hc
        UNION ALL
         SELECT 'log'::text AS text,
            'confirmed sales at measured houses carrying a sale_date'::text AS text,
            hc.measured_house_dated_sold,
            hc.measured_house_sold,
            'sales'::text AS text
           FROM hc
        UNION ALL
         SELECT 'dimension'::text AS text,
            'confirmed sales carrying a non-null model'::text AS text,
            outc_id.sold_with_model,
            outc_id.sold_total,
            'sales'::text AS text
           FROM outc_id
        UNION ALL
         SELECT 'residual'::text AS text,
            'confirmed sales missing model (must approach 0)'::text AS text,
            outc_id.sold_null_model,
            outc_id.sold_total,
            'sales'::text AS text
           FROM outc_id
        UNION ALL
         SELECT 'key'::text AS text,
            'confirmed sales keyed to a named canonical model family'::text AS text,
            fam_cov.keyed_sold,
            fam_cov.total_sold,
            'sales'::text AS text
           FROM fam_cov
        UNION ALL
         SELECT 'key'::text AS text,
            'confirmed sale dollars keyed to a named canonical model family'::text AS text,
            fam_cov.keyed_usd,
            fam_cov.total_usd,
            'usd'::text AS text
           FROM fam_cov
        UNION ALL
         SELECT 'fold'::text AS text,
            'brands with >=20 sales/yr passing the 50% measured-house share gate'::text AS text,
            brand_cov.brands_colored,
            brand_cov.brands_passing_count,
            'brands'::text AS text
           FROM brand_cov
        UNION ALL
         SELECT 'fold'::text AS text,
            'named families with >=20 sales/yr passing the 50% measured-house share gate'::text AS text,
            fam_cov.families_colored,
            fam_cov.families_passing_count,
            'families'::text AS text
           FROM fam_cov
        UNION ALL
         SELECT 'prediction'::text AS text,
            'eligible model families (30/30/150 floor) fitted with hedonic_v1 price index'::text AS text,
            hed_cov.fitted_families,
            hed_cov.eligible_families,
            'families'::text AS text
           FROM hed_cov) s;
CREATE VIEW public.v_market_measurement_coverage_prev AS
WITH hc AS (
         SELECT count(*) AS total_houses,
            count(*) FILTER (WHERE v_market_house_coverage_prev.qualified_measured) AS measured_houses,
            (sum(v_market_house_coverage_prev.confirmed_sold))::bigint AS total_sold,
            (sum(v_market_house_coverage_prev.dated_sold))::bigint AS total_dated_sold,
            (sum(v_market_house_coverage_prev.confirmed_sold) FILTER (WHERE v_market_house_coverage_prev.qualified_measured))::bigint AS measured_house_sold,
            (sum(v_market_house_coverage_prev.dated_sold) FILTER (WHERE v_market_house_coverage_prev.qualified_measured))::bigint AS measured_house_dated_sold
           FROM v_market_house_coverage_prev
        ), outc_id AS (
         SELECT count(*) FILTER (WHERE (mv_treemap_outcomes_prev.sold_amount > (0)::numeric)) AS sold_total,
            count(*) FILTER (WHERE ((mv_treemap_outcomes_prev.sold_amount > (0)::numeric) AND (NULLIF(btrim(mv_treemap_outcomes_prev.model), ''::text) IS NOT NULL))) AS sold_with_model,
            count(*) FILTER (WHERE ((mv_treemap_outcomes_prev.sold_amount > (0)::numeric) AND (NULLIF(btrim(mv_treemap_outcomes_prev.model), ''::text) IS NULL))) AS sold_null_model
           FROM mv_treemap_outcomes_prev
        ), fam_cov AS (
         SELECT (sum(m.sold))::bigint AS total_sold,
            (sum(m.sold) FILTER (WHERE (m.family_key <> 'other'::text)))::bigint AS keyed_sold,
            (sum(m.usd))::bigint AS total_usd,
            (sum(m.usd) FILTER (WHERE (m.family_key <> 'other'::text)))::bigint AS keyed_usd,
            count(DISTINCT ROW(m.brand, m.family_key)) FILTER (WHERE (m.family_key <> 'other'::text)) AS total_families,
            count(DISTINCT ROW(m.brand, m.family_key)) FILTER (WHERE ((m.family_key <> 'other'::text) AND (m.f_sold_12m >= (20)::numeric) AND (m.f_sold_prior_12m >= (20)::numeric))) AS families_passing_count,
            count(DISTINCT ROW(m.brand, m.family_key)) FILTER (WHERE ((m.family_key <> 'other'::text) AND (m.f_sold_12m >= (20)::numeric) AND (m.f_sold_prior_12m >= (20)::numeric) AND (m.f_dated >= (0.5 * m.f_sold)))) AS families_colored
           FROM ( SELECT mv_family_market_prev.brand,
                    mv_family_market_prev.family_key,
                    mv_family_market_prev.sold,
                    mv_family_market_prev.usd,
                    sum(mv_family_market_prev.sold) OVER (PARTITION BY mv_family_market_prev.brand, mv_family_market_prev.family_key) AS f_sold,
                    sum(mv_family_market_prev.bat_dated) OVER (PARTITION BY mv_family_market_prev.brand, mv_family_market_prev.family_key) AS f_dated,
                    sum(mv_family_market_prev.bat_sold_12m) OVER (PARTITION BY mv_family_market_prev.brand, mv_family_market_prev.family_key) AS f_sold_12m,
                    sum(mv_family_market_prev.bat_sold_prior_12m) OVER (PARTITION BY mv_family_market_prev.brand, mv_family_market_prev.family_key) AS f_sold_prior_12m
                   FROM mv_family_market_prev) m
        ), brand_cov AS (
         SELECT count(*) AS total_brands,
            count(*) FILTER (WHERE ((treemap_brand_market.sold_12m >= 20) AND (treemap_brand_market.sold_prior_12m >= 20))) AS brands_passing_count,
            count(*) FILTER (WHERE ((treemap_brand_market.sold_12m >= 20) AND (treemap_brand_market.sold_prior_12m >= 20) AND ((treemap_brand_market.dated)::numeric >= (0.5 * (treemap_brand_market.sold)::numeric)))) AS brands_colored
           FROM treemap_brand_market() treemap_brand_market(name, sold, sold_any, offered, usd, p10, p50, p90, year_p50, dated, sold_12m, sold_prior_12m, usd_12m, usd_prior_12m, as_of, raw_sold_12m, raw_sold_prior_12m, coverage_changed, not_settled)
        ), hed_cov AS (
         SELECT count(*) AS eligible_families,
            ( SELECT count(*) AS count
                   FROM family_price_change
                  WHERE ((family_price_change.method = 'hedonic_v1'::text) AND (family_price_change.change_12m IS NOT NULL))) AS fitted_families
           FROM ( SELECT mv_family_sales_prev.brand,
                    mv_family_sales_prev.family_key
                   FROM mv_family_sales_prev
                  WHERE ((mv_family_sales_prev.family_key <> 'other'::text) AND (mv_family_sales_prev.usd >= 500) AND (mv_family_sales_prev.sale_date >= '2016-01-01'::date) AND (mv_family_sales_prev.sale_date <= CURRENT_DATE))
                  GROUP BY mv_family_sales_prev.brand, mv_family_sales_prev.family_key
                 HAVING ((count(*) >= 150) AND (count(*) FILTER (WHERE (mv_family_sales_prev.sale_date > (CURRENT_DATE - 365))) >= 30) AND (count(*) FILTER (WHERE ((mv_family_sales_prev.sale_date > (CURRENT_DATE - 730)) AND (mv_family_sales_prev.sale_date <= (CURRENT_DATE - 365)))) >= 30))) e
        )
 SELECT layer,
    measure,
    numerator,
    denominator,
    round(((100.0 * (numerator)::numeric) / (NULLIF(denominator, 0))::numeric), 1) AS pct,
    grain
   FROM ( SELECT 'baseline'::text AS layer,
            'auction houses qualified as measured (>=90% census & by_year)'::text AS measure,
            hc.measured_houses AS numerator,
            hc.total_houses AS denominator,
            'houses'::text AS grain
           FROM hc
        UNION ALL
         SELECT 'log'::text AS text,
            'confirmed sales carrying a sale_date on vehicles'::text AS text,
            hc.total_dated_sold,
            hc.total_sold,
            'sales'::text AS text
           FROM hc
        UNION ALL
         SELECT 'log'::text AS text,
            'confirmed sales at measured houses carrying a sale_date'::text AS text,
            hc.measured_house_dated_sold,
            hc.measured_house_sold,
            'sales'::text AS text
           FROM hc
        UNION ALL
         SELECT 'dimension'::text AS text,
            'confirmed sales carrying a non-null model'::text AS text,
            outc_id.sold_with_model,
            outc_id.sold_total,
            'sales'::text AS text
           FROM outc_id
        UNION ALL
         SELECT 'residual'::text AS text,
            'confirmed sales missing model (must approach 0)'::text AS text,
            outc_id.sold_null_model,
            outc_id.sold_total,
            'sales'::text AS text
           FROM outc_id
        UNION ALL
         SELECT 'key'::text AS text,
            'confirmed sales keyed to a named canonical model family'::text AS text,
            fam_cov.keyed_sold,
            fam_cov.total_sold,
            'sales'::text AS text
           FROM fam_cov
        UNION ALL
         SELECT 'key'::text AS text,
            'confirmed sale dollars keyed to a named canonical model family'::text AS text,
            fam_cov.keyed_usd,
            fam_cov.total_usd,
            'usd'::text AS text
           FROM fam_cov
        UNION ALL
         SELECT 'fold'::text AS text,
            'brands with >=20 sales/yr passing the 50% measured-house share gate'::text AS text,
            brand_cov.brands_colored,
            brand_cov.brands_passing_count,
            'brands'::text AS text
           FROM brand_cov
        UNION ALL
         SELECT 'fold'::text AS text,
            'named families with >=20 sales/yr passing the 50% measured-house share gate'::text AS text,
            fam_cov.families_colored,
            fam_cov.families_passing_count,
            'families'::text AS text
           FROM fam_cov
        UNION ALL
         SELECT 'prediction'::text AS text,
            'eligible model families (30/30/150 floor) fitted with hedonic_v1 price index'::text AS text,
            hed_cov.fitted_families,
            hed_cov.eligible_families,
            'families'::text AS text
           FROM hed_cov) s;

GRANT EXECUTE ON FUNCTION public.treemap_brand_market() TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.treemap_brand_family_map(integer, integer, numeric) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.treemap_brand_families(text) TO anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.market_house_capture() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.market_house_capture() TO anon, authenticated, service_role;
GRANT SELECT ON public.v_market_house_coverage, public.v_market_measurement_coverage, public.v_market_measurement_coverage_bak,
                public.v_market_measurement_coverage_prev TO anon, authenticated;
GRANT ALL ON public.v_market_house_coverage, public.v_market_measurement_coverage, public.v_market_measurement_coverage_bak,
             public.v_market_measurement_coverage_prev, public.v_family_sales_by_venue TO service_role;
REVOKE ALL ON public.v_family_sales_by_venue FROM PUBLIC, anon, authenticated;

-- The comments kept above; the three readers and the strip's reader say what they gained.
DO $$
DECLARE r record;
BEGIN
  FOR r IN SELECT * FROM _kept_comments WHERE body IS NOT NULL LOOP
    EXECUTE format('COMMENT ON %s %s IS %L', r.kind, r.ident,
      r.body || CASE WHEN r.kind = 'FUNCTION' AND r.ident <> 'market_house_capture()'
                     THEN ' not_settled (20261210203300): left out of the like-for-like move only because of sales still landing (market_not_settled); coverage_changed stays true for those rows.'
                     WHEN r.ident = 'market_house_capture()'
                     THEN ' series_settling, next_sale_on, next_sale (20261210203300): series reading not_settled, and the next sale with a vehicle lot on the house''s roster (sale_events).'
                     ELSE '' END);
  END LOOP;
END $$;

-- 4. Bonhams' roster, daily, before the coverage refresh (09:23).
DO $$
BEGIN
  PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'bonhams-sale-roster';
  PERFORM cron.schedule('bonhams-sale-roster', '53 8 * * *',
    $job$SET client_min_messages = error; SELECT net.http_post(
      url := get_service_url() || '/functions/v1/extract-bonhams-typesense',
      headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || get_service_role_key_for_cron()),
      body := '{"mode": "sale_roster", "since_days": 60, "until_days": 120}'::jsonb,
      timeout_milliseconds := 150000)$job$);
END $$;

-- 5. Checks on the new fold.
DO $$
DECLARE v_bad int;
BEGIN
  SELECT count(*) INTO v_bad FROM public.mv_family_outcomes WHERE house = 'Bonhams' AND coverage_status = 'unmeasured' AND series_key IS NOT NULL;
  IF v_bad > 0 THEN RAISE EXCEPTION '20261210203300: % Bonhams outcomes on a measured series read unmeasured', v_bad; END IF;
  IF (SELECT count(*) FROM public.v_sale_series_coverage WHERE status = 'not_settled' AND passes) > 0 THEN
    RAISE EXCEPTION '20261210203300: a not_settled series passes';
  END IF;
  IF (SELECT sum(raw_sold_12m) FROM public.mv_family_market) < (SELECT sum(bat_sold_12m) + sum(unsettled_12m) FROM public.mv_family_market) THEN
    RAISE EXCEPTION '20261210203300: unsettled sales are not a subset of the excluded ones';
  END IF;
  IF (SELECT count(*) FROM public.treemap_brand_market() WHERE not_settled AND NOT coverage_changed) > 0 THEN
    RAISE EXCEPTION '20261210203300: a not_settled brand is not left out of the move';
  END IF;
END $$;

COMMIT;

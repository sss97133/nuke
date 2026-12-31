-- STATUS: PR for review only. NOT deployed. Deploy (merge + supabase-deploy
-- dispatch) is a separate founder call.
-- ============================================================================
-- film aggregate readers migration (drafted 2026-12-20,
-- run_id film-aggregate-readers-20261220)
--
-- What it closes (verified against the live schema 2026-12-20):
--   The figure registry (film_figure_columns) covers one-lot and
--   one-statement figures. Aggregate figures — a month's hammer count, the
--   month's top hammer, a sell-through rate, a make leaderboard, a season
--   split — are not rows in any table, so no plan could cite them and the
--   auction-count cuts (hammers_last_month, seven_figure_club,
--   volume_leaderboard, summer_winter) had no reader to cite. This migration
--   adds one reader function per aggregate figure family, modeled on
--   vehicle_hold(uuid): a STABLE SQL function that returns the figure WITH
--   its population — what was counted, how many, what was left out — which
--   is what the source zone requires of every stated figure.
--
-- SOURCE TABLE — auction_events, not vehicle_events. The 2026-12-20
-- measurable inventory's monthly figures live in auction_events and
-- reproduce there exactly (Jan 2026: 13,626 lots closed, 9,299 rows
-- carrying a hammer, top hammer $35,000,000; May 2026 top $16,500,000;
-- Aug 2026 top $13,250,000). In vehicle_events the same month reads
-- 10,408 rows / 6,132 hammers by ended_at and the $35,000,000 lot (a Mecum
-- Ferrari 250 GTO) is absent entirely — vehicle_events' January coverage
-- is the online-venue slice, not the tent-sale archive. The hammers_last_
-- month cut's own source_note also names auction_events.hammer_price.
-- vehicle_hold's one-lot precedent is unaffected: film_lot_row_rule still
-- validates single-lot citations on either table.
--
-- THE CITABLE POPULATION. Every reader counts a hammer only when the lot
-- would pass film_lot_figure_rule as a sale figure on auction_events:
-- outcome = 'sold', not typed-not-sold (auction_event_typed_not_sold),
-- price_basis hammer or gross_incl_premium, price_basis_conflict off,
-- price_kind sale or unset, currency USD or an fx_to_usd rate stored —
-- and duplicate_of IS NULL, because auction_events stores some lots twice
-- (the $35,000,000 GTO is two rows, one vehicle each, URLs differing by a
-- trailing slash; Jan 2026 carries 174 duplicate rows). Raw column counts
-- are NOT citable figures: Jan 2026 has 9,299 rows carrying a hammer value
-- but 6,841 citable sale hammers. Each reader returns both, so the gap is
-- stated, never hidden.
--
-- KNOWN COVERAGE FACT the readers surface rather than hide: high-end live
-- lots (Mecum especially) often store currency_code NULL with no fx rate.
-- Of Jan 2026's 46 deduped sold lots at $1,000,000 or more, 25 fail only
-- the currency leg and are excluded from citable figures until the data
-- carries a currency. auction_period_population counts them separately.
--
-- GRAIN AND UNIT EXTENSIONS. film_figure_columns.grain gains 'one_period'
-- (a figure computed over a period population; the existing grains are
-- one_lot, one_statement, series) and .unit gains 'percent' (a rate is
-- none of usd/count/cents). Both CHECKs are widened, nothing re-valued.
--
-- WHAT THIS DOES NOT BUILD. A convertible (or any body-style) seasonality
-- figure cannot be honestly built today: lot_category is populated on
-- 4,583 of 380,086 auction_events hammer rows (1.2%) and neither events
-- table carries a body-style column. summer_winter is therefore served as
-- its stored spec — hammer counts by make x season — and no reader here
-- claims a body style the data does not carry.
-- ============================================================================

SET lock_timeout = '5s';
SET statement_timeout = '30s';

-- ----------------------------------------------------------------------------
-- 0. Registry vocabulary: one_period grain, percent unit.
-- ----------------------------------------------------------------------------
ALTER TABLE public.film_figure_columns
    DROP CONSTRAINT film_figure_columns_grain_check;
ALTER TABLE public.film_figure_columns
    ADD CONSTRAINT film_figure_columns_grain_check
    CHECK ((grain = ANY (ARRAY['one_lot'::text, 'series'::text,
                               'one_statement'::text, 'one_period'::text])));

ALTER TABLE public.film_figure_columns
    DROP CONSTRAINT film_figure_columns_unit_check;
ALTER TABLE public.film_figure_columns
    ADD CONSTRAINT film_figure_columns_unit_check
    CHECK ((unit = ANY (ARRAY['usd'::text, 'count'::text,
                              'cents'::text, 'percent'::text])));

-- ----------------------------------------------------------------------------
-- 1. auction_month(p_month) — one calendar month of hammers.
--    Serves hammers_last_month ("Count every hammer that fell") and the
--    top-hammer figure. The citable count is the figure; lots_closed and
--    hammer_rows are the population it was taken over, and the two excluded
--    counters say what was left out and why.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.auction_month(p_month date)
 RETURNS TABLE(period_start date, period_end date, lots_closed integer,
               hammer_rows integer, hammer_count integer,
               top_hammer_usd numeric, top_lot_id uuid, top_vehicle_id uuid,
               excluded_duplicate_rows integer,
               excluded_uncitable_hammer_rows integer)
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  WITH m AS (
    SELECT date_trunc('month', p_month)::date AS ps,
           (date_trunc('month', p_month) + interval '1 month')::date AS pe
  ), lots AS (
    SELECT e.*
      FROM public.auction_events e, m
     WHERE e.auction_end_date >= m.ps AND e.auction_end_date < m.pe
  ), dedup AS (
    SELECT * FROM lots WHERE duplicate_of IS NULL
  ), cit AS (
    SELECT * FROM dedup
     WHERE hammer_price IS NOT NULL
       AND outcome = 'sold'
       AND NOT public.auction_event_typed_not_sold(vehicle_id, source_url)
       AND price_basis IN ('hammer', 'gross_incl_premium')
       AND price_basis_conflict IS NOT TRUE
       AND (price_kind IS NULL OR price_kind = 'sale')
       AND (currency_code = 'USD' OR fx_to_usd IS NOT NULL)
  )
  SELECT m.ps, m.pe,
         (SELECT count(*)::int FROM dedup),
         (SELECT count(hammer_price)::int FROM dedup),
         (SELECT count(*)::int FROM cit),
         (SELECT max(hammer_price) FROM cit),
         (SELECT id FROM cit ORDER BY hammer_price DESC, id LIMIT 1),
         (SELECT vehicle_id FROM cit ORDER BY hammer_price DESC, id LIMIT 1),
         (SELECT count(*)::int FROM lots WHERE duplicate_of IS NOT NULL),
         (SELECT count(hammer_price)::int FROM dedup) - (SELECT count(*)::int FROM cit)
    FROM m;
$function$;

-- ----------------------------------------------------------------------------
-- 2. auction_threshold_months(p_year, p_threshold_usd) — one row per month
--    of a year: how many citable hammers reached the threshold.
--    Serves seven_figure_club. The threshold is a PARAMETER, stated in every
--    returned row, because the cut's title says seven figures ($1,000,000)
--    while its stored source_note says $100,000; the reader states whichever
--    threshold it was asked for and the plan must name the same one.
--    Jan 2026, tested: >= $1,000,000 -> 21 citable (61 rows carry the value;
--    15 are duplicate rows, 25 of the rest fail only the currency leg).
--    >= $100,000 -> 822 citable (1,240 rows carry the value).
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.auction_threshold_months(p_year integer,
                                                           p_threshold_usd numeric)
 RETURNS TABLE(period_start date, lots_at_or_above integer,
               hammer_count integer, threshold_usd numeric)
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  WITH months AS (
    SELECT generate_series(make_date(p_year, 1, 1),
                           make_date(p_year, 12, 1),
                           interval '1 month')::date AS ps
  ), cit AS (
    SELECT e.auction_end_date, e.hammer_price
      FROM public.auction_events e
     WHERE e.auction_end_date >= make_date(p_year, 1, 1)
       AND e.auction_end_date <  make_date(p_year + 1, 1, 1)
       AND e.duplicate_of IS NULL
       AND e.hammer_price IS NOT NULL
       AND e.outcome = 'sold'
       AND NOT public.auction_event_typed_not_sold(e.vehicle_id, e.source_url)
       AND e.price_basis IN ('hammer', 'gross_incl_premium')
       AND e.price_basis_conflict IS NOT TRUE
       AND (e.price_kind IS NULL OR e.price_kind = 'sale')
       AND (e.currency_code = 'USD' OR e.fx_to_usd IS NOT NULL)
  )
  SELECT m.ps,
         count(c.hammer_price) FILTER (WHERE c.hammer_price >= p_threshold_usd)::int,
         count(c.hammer_price)::int,
         p_threshold_usd
    FROM months m
    LEFT JOIN cit c
      ON c.auction_end_date >= m.ps
     AND c.auction_end_date < (m.ps + interval '1 month')::date
   GROUP BY m.ps
   ORDER BY m.ps;
$function$;

-- ----------------------------------------------------------------------------
-- 3. auction_sell_through(p_from, p_to) — sold share of resolved lots over
--    any period. Resolved = sold + reserve_not_met + no_sale. bid_to,
--    pending, live and cancelled lots are unresolved and counted as such,
--    never silently dropped. Population is outcome-based, so no hammer
--    citability filter applies; duplicate rows are excluded.
--    All-time, tested 2026-12-20: 87.04% on the deduped population
--    (the inventory's ~87.4% is the same rate before dedupe).
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.auction_sell_through(p_from date, p_to date)
 RETURNS TABLE(period_start date, period_end date, sold_count integer,
               reserve_not_met_count integer, no_sale_count integer,
               resolved_count integer, unresolved_count integer,
               sell_through_pct numeric, unmeasured_reason text)
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  WITH pop AS (
    SELECT outcome
      FROM public.auction_events
     WHERE duplicate_of IS NULL
       AND auction_end_date >= p_from AND auction_end_date < p_to
  ), agg AS (
    SELECT count(*) FILTER (WHERE outcome = 'sold')::int AS sold,
           count(*) FILTER (WHERE outcome = 'reserve_not_met')::int AS rnm,
           count(*) FILTER (WHERE outcome = 'no_sale')::int AS nosale,
           count(*)::int AS total
      FROM pop
  )
  SELECT p_from, p_to, sold, rnm, nosale,
         (sold + rnm + nosale),
         (total - sold - rnm - nosale),
         CASE WHEN (sold + rnm + nosale) > 0
              THEN round(100.0 * sold / (sold + rnm + nosale), 2) END,
         CASE WHEN (sold + rnm + nosale) = 0 THEN 'no_resolved_lots' END
    FROM agg;
$function$;

-- ----------------------------------------------------------------------------
-- 4. auction_make_totals(p_from, p_to) — citable hammer totals by make.
--    Serves volume_leaderboard ("SUM of hammer_price by make, totals
--    only"). Lots whose vehicle carries no make are excluded from every
--    row; auction_period_population counts them. Jan 2026, tested:
--    Chevrolet $78,631,477 over 964 lots; Ferrari $60,146,200 over 61;
--    Ford $48,329,366 over 610; Porsche $37,241,753 over 380.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.auction_make_totals(p_from date, p_to date)
 RETURNS TABLE(make text, total_hammer_usd numeric, n_lots integer)
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  SELECT v.make,
         sum(e.hammer_price),
         count(*)::int
    FROM public.auction_events e
    JOIN public.vehicles v ON v.id = e.vehicle_id
   WHERE e.auction_end_date >= p_from AND e.auction_end_date < p_to
     AND e.duplicate_of IS NULL
     AND e.hammer_price IS NOT NULL
     AND e.outcome = 'sold'
     AND NOT public.auction_event_typed_not_sold(e.vehicle_id, e.source_url)
     AND e.price_basis IN ('hammer', 'gross_incl_premium')
     AND e.price_basis_conflict IS NOT TRUE
     AND (e.price_kind IS NULL OR e.price_kind = 'sale')
     AND (e.currency_code = 'USD' OR e.fx_to_usd IS NOT NULL)
     AND v.make IS NOT NULL
   GROUP BY v.make
   ORDER BY sum(e.hammer_price) DESC, v.make;
$function$;

-- ----------------------------------------------------------------------------
-- 5. auction_make_seasons(p_from, p_to) — citable hammer counts by make x
--    season. Serves summer_winter as stored ("Hammer counts by make x
--    season"). Season is read off the lot's end month: summer = Jun-Aug,
--    winter = Dec-Feb, shoulder = the rest, and the returned rows name the
--    season so a plan states the same split. This reader says nothing about
--    body style: no citable convertible figure exists (see header).
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.auction_make_seasons(p_from date, p_to date)
 RETURNS TABLE(make text, season text, hammer_count integer,
               total_hammer_usd numeric)
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  SELECT v.make,
         CASE WHEN extract(month FROM e.auction_end_date) IN (6, 7, 8) THEN 'summer'
              WHEN extract(month FROM e.auction_end_date) IN (12, 1, 2) THEN 'winter'
              ELSE 'shoulder' END,
         count(*)::int,
         sum(e.hammer_price)
    FROM public.auction_events e
    JOIN public.vehicles v ON v.id = e.vehicle_id
   WHERE e.auction_end_date >= p_from AND e.auction_end_date < p_to
     AND e.duplicate_of IS NULL
     AND e.hammer_price IS NOT NULL
     AND e.outcome = 'sold'
     AND NOT public.auction_event_typed_not_sold(e.vehicle_id, e.source_url)
     AND e.price_basis IN ('hammer', 'gross_incl_premium')
     AND e.price_basis_conflict IS NOT TRUE
     AND (e.price_kind IS NULL OR e.price_kind = 'sale')
     AND (e.currency_code = 'USD' OR e.fx_to_usd IS NOT NULL)
     AND v.make IS NOT NULL
   GROUP BY v.make,
         CASE WHEN extract(month FROM e.auction_end_date) IN (6, 7, 8) THEN 'summer'
              WHEN extract(month FROM e.auction_end_date) IN (12, 1, 2) THEN 'winter'
              ELSE 'shoulder' END
   ORDER BY v.make, 2;
$function$;

-- ----------------------------------------------------------------------------
-- 6. auction_period_population(p_from, p_to) — the population block for any
--    period figure: what was in the archive, what dedupe removed, how many
--    hammers are citable, and the two named coverage gaps (no make, no
--    currency). A plan's source line is built from this row.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.auction_period_population(p_from date, p_to date)
 RETURNS TABLE(period_start date, period_end date, lots_closed integer,
               lots_after_dedupe integer, hammer_rows integer,
               citable_hammers integer, citable_without_make integer,
               hammer_rows_without_currency integer)
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  WITH lots AS (
    SELECT e.*
      FROM public.auction_events e
     WHERE e.auction_end_date >= p_from AND e.auction_end_date < p_to
  ), dedup AS (
    SELECT * FROM lots WHERE duplicate_of IS NULL
  ), cit AS (
    SELECT d.*, v.make
      FROM dedup d
      LEFT JOIN public.vehicles v ON v.id = d.vehicle_id
     WHERE d.hammer_price IS NOT NULL
       AND d.outcome = 'sold'
       AND NOT public.auction_event_typed_not_sold(d.vehicle_id, d.source_url)
       AND d.price_basis IN ('hammer', 'gross_incl_premium')
       AND d.price_basis_conflict IS NOT TRUE
       AND (d.price_kind IS NULL OR d.price_kind = 'sale')
       AND (d.currency_code = 'USD' OR d.fx_to_usd IS NOT NULL)
  ), nocur AS (
    SELECT * FROM dedup
     WHERE hammer_price IS NOT NULL
       AND outcome = 'sold'
       AND NOT public.auction_event_typed_not_sold(vehicle_id, source_url)
       AND price_basis IN ('hammer', 'gross_incl_premium')
       AND price_basis_conflict IS NOT TRUE
       AND (price_kind IS NULL OR price_kind = 'sale')
       AND currency_code IS DISTINCT FROM 'USD'
       AND fx_to_usd IS NULL
  )
  SELECT p_from, p_to,
         (SELECT count(*)::int FROM lots),
         (SELECT count(*)::int FROM dedup),
         (SELECT count(hammer_price)::int FROM dedup),
         (SELECT count(*)::int FROM cit),
         (SELECT count(*)::int FROM cit WHERE make IS NULL),
         (SELECT count(*)::int FROM nocur);
$function$;

-- ----------------------------------------------------------------------------
-- 7. Figure registrations. Grain 'one_period': the figure is computed over
--    a period population and is citable only with that population attached
--    (the reader returns it in the same row). Population columns the readers
--    return alongside (n, lots_closed, exclusion counters) are descriptors,
--    not figures, and are not registered — same as vehicle_hold's n_buy /
--    n_sell.
-- ----------------------------------------------------------------------------
INSERT INTO public.film_figure_columns
    (column_key, relation_name, column_name, grain, unit, fees, purpose, run_id)
VALUES
    ('auction_month.hammer_count', 'auction_month', 'hammer_count',
     'one_period', 'count', 'not_money',
     'Citable sale hammers that fell in one calendar month, on auction_events. The figure a count of hammers may state; the raw hammer-column count (9,299 in Jan 2026 against 6,841 citable) may not.',
     'film-aggregate-readers-20261220'),
    ('auction_month.top_hammer_usd', 'auction_month', 'top_hammer_usd',
     'one_period', 'usd', 'excluded',
     'The largest citable hammer in one calendar month, on auction_events. The same row names the lot (top_lot_id) so the piece can cite the lot itself. Jan 2026: $35,000,000.',
     'film-aggregate-readers-20261220'),
    ('auction_month.lots_closed', 'auction_month', 'lots_closed',
     'one_period', 'count', 'not_money',
     'Lots whose auction ended in the month, duplicate rows removed, whether or not they sold or carried a citable hammer. Context for the month''s counts, not a sales figure.',
     'film-aggregate-readers-20261220'),
    ('auction_threshold_months.lots_at_or_above', 'auction_threshold_months', 'lots_at_or_above',
     'one_period', 'count', 'not_money',
     'Citable hammers at or above a stated threshold in one month of a year. The threshold is a reader parameter echoed in every row; a plan states the count only with the same threshold named.',
     'film-aggregate-readers-20261220'),
    ('auction_sell_through.sell_through_pct', 'auction_sell_through', 'sell_through_pct',
     'one_period', 'percent', 'not_money',
     'Sold share of resolved lots (sold + reserve_not_met + no_sale) ending in the period, duplicate rows removed. Unresolved lots are counted in the same row, never dropped.',
     'film-aggregate-readers-20261220'),
    ('auction_sell_through.sold_count', 'auction_sell_through', 'sold_count',
     'one_period', 'count', 'not_money',
     'Lots sold in the period, duplicate rows removed. The numerator of the sell-through rate.',
     'film-aggregate-readers-20261220'),
    ('auction_sell_through.resolved_count', 'auction_sell_through', 'resolved_count',
     'one_period', 'count', 'not_money',
     'Lots in the period with a final outcome (sold, reserve_not_met or no_sale), duplicate rows removed. The denominator of the sell-through rate.',
     'film-aggregate-readers-20261220'),
    ('auction_make_totals.total_hammer_usd', 'auction_make_totals', 'total_hammer_usd',
     'one_period', 'usd', 'excluded',
     'Sum of citable hammers for one make over a period, on auction_events joined to the vehicle''s make. Lots with no make on their vehicle are excluded and counted by auction_period_population.',
     'film-aggregate-readers-20261220'),
    ('auction_make_totals.n_lots', 'auction_make_totals', 'n_lots',
     'one_period', 'count', 'not_money',
     'How many citable lots the make''s period total rests on.',
     'film-aggregate-readers-20261220'),
    ('auction_make_seasons.hammer_count', 'auction_make_seasons', 'hammer_count',
     'one_period', 'count', 'not_money',
     'Citable hammers for one make in one season (summer Jun-Aug, winter Dec-Feb, shoulder the rest) over a period. A count by season of sale; it says nothing about body style.',
     'film-aggregate-readers-20261220'),
    ('auction_make_seasons.total_hammer_usd', 'auction_make_seasons', 'total_hammer_usd',
     'one_period', 'usd', 'excluded',
     'Sum of citable hammers for one make in one season over a period.',
     'film-aggregate-readers-20261220');

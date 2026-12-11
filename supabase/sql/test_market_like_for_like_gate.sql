-- Empty disposable PG17 only, from the repository root: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_market_gate -f this-file.sql
-- Contract for the market map's like-for-like gate: 20261210153100_market_fold_like_for_like_gate.sql and
-- 20261210203300_market_gate_bonhams_and_settling.sql. Synthetic rows only; never production.
-- The functions and the view are read out of the migration files themselves (awk over their CREATE blocks), so the
-- contract runs the shipped text:
--   * market_coverage_changed(): a move is left out when more than 25% of either window's sales are not like-for-like;
--   * market_not_settled(): left out only because of sales still landing (with them set aside, it is like-for-like);
--   * v_sale_series_coverage: held, under_floor, unpaired, capture_unknown and not_settled (a sale closed within 30 days
--     is the only shortfall; a stuck sale older than that, or a short prior window, stays under_floor); passes is false
--     for a not_settled series;
--   * family_sale_capture(): a tile's sales by house x sale event with the event's capture, a Bring a Trailer month as
--     one event, a Mecum sale with no roster lot named as such, the 'other' tile; anon may run the readers.
-- guardrail-allow(center-key-fk): mv_family_outcomes.vehicle_id: disposable stub of the live materialized view, which cannot carry a foreign key
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
     OR current_setting('server_version_num')::int / 10000 <> 17
     OR to_regclass('public.mv_family_outcomes') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 dm_refinement_* database';
  END IF;
END $$;
SET statement_timeout = '60s';
SET lock_timeout = '3s';
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;

CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
  RAISE NOTICE 'PASS %', label;
END $$;

-- The objects the shipped blocks read, as tables with their live columns (pg_attribute, 2026-12-10).
CREATE TABLE public.mv_family_market (brand text, family_key text, model_key text);
CREATE TABLE public.mv_family_outcomes (vehicle_id uuid, brand text, family_id uuid, house text, sale_event_key text,
  series_key text, coverage_status text, like_for_like boolean, bat_sale boolean, sale_date date, as_of timestamptz);
CREATE TABLE public.mv_sale_event_coverage (house text, source_slug text, sale_event_key text, name text, series_key text,
  starts_on date, ends_on date, stated_lots int, roster_read_at timestamptz, results_read boolean, roster_lots int,
  roster_vehicle_lots int, roster_sold int, held_lots int, held_sales int, held_sold_lots int, capture_basis text,
  expected int, captured int, capture numeric, sold_capture numeric, as_of timestamptz);
CREATE TABLE public.mv_sale_event_coverage_next (LIKE public.mv_sale_event_coverage);
ALTER TABLE public.mv_sale_event_coverage_next ADD COLUMN settling boolean;
GRANT SELECT ON public.mv_family_market, public.mv_family_outcomes, public.mv_sale_event_coverage TO anon, authenticated;

\set gate_fns '/tmp/market_like_for_like_gate_fns.sql'
\! awk '/^CREATE OR REPLACE FUNCTION public.market_coverage_changed/,/^GRANT EXECUTE ON FUNCTION public.market_coverage_changed/; /^CREATE OR REPLACE FUNCTION public.family_sale_capture/,/^GRANT EXECUTE ON FUNCTION public.family_sale_capture/' supabase/migrations/20261210153100_market_fold_like_for_like_gate.sql > /tmp/market_like_for_like_gate_fns.sql
\! awk '/^CREATE OR REPLACE FUNCTION public.market_not_settled/,/^GRANT EXECUTE ON FUNCTION public.market_not_settled/; /^CREATE OR REPLACE VIEW public.v_sale_series_coverage/,/^FROM g;/' supabase/migrations/20261210203300_market_gate_bonhams_and_settling.sql >> /tmp/market_like_for_like_gate_fns.sql
\i :gate_fns
SELECT pg_temp.ok('the four shipped blocks were read from the migrations',
  to_regprocedure('public.market_coverage_changed(numeric,numeric,numeric,numeric)') IS NOT NULL
  AND to_regprocedure('public.market_not_settled(numeric,numeric,numeric,numeric,numeric,numeric)') IS NOT NULL
  AND to_regprocedure('public.family_sale_capture(text,text)') IS NOT NULL
  AND to_regclass('public.v_sale_series_coverage') IS NOT NULL);

-- market_coverage_changed(raw 12m, like-for-like 12m, raw prior, like-for-like prior)
SELECT pg_temp.ok('20% excluded in each window is still like-for-like', NOT public.market_coverage_changed(100, 80, 100, 80));
SELECT pg_temp.ok('26% excluded in the last 12 months is coverage changed', public.market_coverage_changed(100, 74, 100, 100));
SELECT pg_temp.ok('26% excluded in the prior window is coverage changed', public.market_coverage_changed(100, 100, 100, 74));
SELECT pg_temp.ok('no sales is not coverage changed', NOT public.market_coverage_changed(0, 0, 0, 0)
  AND NOT public.market_coverage_changed(NULL, NULL, NULL, NULL));
-- the Harley case of 20261210153100: 622 raw against 364 raw, the 2025 Las Vegas Motorcycles sale unheld
SELECT pg_temp.ok('a tile whose sales sit in an unheld series is coverage changed', public.market_coverage_changed(622, 250, 364, 120));

-- market_not_settled(raw 12m, lfl 12m, raw prior, lfl prior, unsettled 12m, unsettled prior)
SELECT pg_temp.ok('excluded only by sales still landing: not settled', public.market_not_settled(100, 50, 100, 100, 50, 0));
SELECT pg_temp.ok('settling sales on both sides of the year: not settled', public.market_not_settled(100, 60, 100, 60, 40, 40));
SELECT pg_temp.ok('excluded beyond the settling sales: coverage changed, not "not settled"', NOT public.market_not_settled(100, 50, 100, 100, 10, 0));
SELECT pg_temp.ok('a like-for-like tile is not "not settled"', NOT public.market_not_settled(100, 90, 100, 90, 10, 0));

-- v_sale_series_coverage over events. A helper writes one event: series, days since close, expected, captured.
CREATE FUNCTION pg_temp.ev(p_series text, p_key text, p_days int, p_expected int, p_captured int) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.mv_sale_event_coverage_next (house, source_slug, sale_event_key, name, series_key, ends_on, results_read,
    roster_sold, held_sold_lots, capture_basis, expected, captured, capture, as_of, settling)
  SELECT 'Mecum', 'mecum', p_key, p_key, p_series, current_date - p_days, p_expected IS NOT NULL, p_expected, p_captured, 'sold',
         p_expected, p_captured, round(p_captured::numeric / nullif(p_expected, 0), 4), now(),
         (current_date - p_days > current_date - 30 AND coalesce(round(p_captured::numeric / nullif(p_expected, 0), 4), 0) < 0.80);
$$;
SELECT pg_temp.ev('mecum:kissimmee', 'kissimmee-2026', 330, 2000, 1950), pg_temp.ev('mecum:kissimmee', 'kissimmee-2025', 695, 2000, 1900);
-- Kansas City: closed 5 days ago with 350 of 504 held, the year before held
SELECT pg_temp.ev('mecum:kansascity', 'kansas-city-2026', 5, 504, 350), pg_temp.ev('mecum:kansascity', 'kansas-city-2025', 370, 559, 550);
-- Dallas: closed 47 days ago with 494 of 806 held: past settling
SELECT pg_temp.ev('mecum:dallas', 'dallas-2026', 47, 806, 494), pg_temp.ev('mecum:dallas', 'dallas-2025', 412, 867, 866);
-- Las Vegas Motorcycles: the 2025 edition unheld (264 of 1,348), the 2026 edition settling
SELECT pg_temp.ev('mecum:lvmoto', 'lvmoto-2026', 10, 1624, 900), pg_temp.ev('mecum:lvmoto', 'lvmoto-2025', 375, 1348, 264);
-- a new sale (one edition), and a sale whose results were not read
SELECT pg_temp.ev('mecum:newsale', 'newsale-2026', 100, 300, 290);
SELECT pg_temp.ev('mecum:unread', 'unread-2026', 200, NULL, NULL), pg_temp.ev('mecum:unread', 'unread-2025', 560, 100, 99);

SELECT pg_temp.ok('a series held in both windows passes',
  (SELECT passes AND status = 'held' FROM public.v_sale_series_coverage WHERE series_key = 'mecum:kissimmee'));
SELECT pg_temp.ok('a sale closed 5 days ago short of the floor is not settled, and does not pass',
  (SELECT NOT passes AND status = 'not_settled' AND settling_12m = 1 FROM public.v_sale_series_coverage WHERE series_key = 'mecum:kansascity'));
SELECT pg_temp.ok('a sale closed 47 days ago short of the floor is under the floor, not settling',
  (SELECT NOT passes AND status = 'under_floor' AND settling_12m = 0 FROM public.v_sale_series_coverage WHERE series_key = 'mecum:dallas'));
SELECT pg_temp.ok('a settling sale beside an unheld prior window is under the floor',
  (SELECT NOT passes AND status = 'under_floor' FROM public.v_sale_series_coverage WHERE series_key = 'mecum:lvmoto'));
SELECT pg_temp.ok('one edition is unpaired',
  (SELECT NOT passes AND status = 'unpaired' FROM public.v_sale_series_coverage WHERE series_key = 'mecum:newsale'));
SELECT pg_temp.ok('results not read is capture unknown',
  (SELECT NOT passes AND status = 'capture_unknown' FROM public.v_sale_series_coverage WHERE series_key = 'mecum:unread'));
-- the lots land: Kansas City 2026 reaches 480 of 504 and the hatch goes
UPDATE public.mv_sale_event_coverage_next SET captured = 480, held_sold_lots = 480, capture = round(480 / 504.0, 4), settling = false
WHERE sale_event_key = 'kansas-city-2026';
SELECT pg_temp.ok('once its lots land the series is held',
  (SELECT passes AND status = 'held' FROM public.v_sale_series_coverage WHERE series_key = 'mecum:kansascity'));

-- family_sale_capture(): a Mecum sale with its capture, a Bring a Trailer month, a Mecum sale with no roster lot.
INSERT INTO public.mv_family_market VALUES ('Alpha', '11111111-1111-4111-8111-111111111111', 'a1');
INSERT INTO public.mv_sale_event_coverage (house, source_slug, sale_event_key, name, ends_on, capture_basis, expected, captured, capture)
VALUES ('Mecum', 'mecum', 'kansas-city-2026', 'Kansas City 2026', current_date - 5, 'sold', 504, 350, 0.6944),
       ('Bring a Trailer', 'bat', to_char(current_date - 3, 'YYYY-MM'), 'Bring a Trailer month', current_date - 3, 'held', 4000, 3700, 0.925);
INSERT INTO public.mv_family_outcomes (vehicle_id, brand, family_id, house, sale_event_key, series_key, coverage_status, like_for_like, bat_sale, sale_date, as_of)
SELECT gen_random_uuid(), 'Alpha', '11111111-1111-4111-8111-111111111111', h, k, s, st, l, true, d, now()
FROM (VALUES ('Mecum', 'kansas-city-2026', 'mecum:kansascity', 'not_settled', false, current_date - 5),
             ('Mecum', 'kansas-city-2026', 'mecum:kansascity', 'not_settled', false, current_date - 5),
             ('Bring a Trailer', NULL, 'bat:continuous', 'held', true, current_date - 3),
             ('Mecum', NULL, NULL, 'unplaced', false, current_date - 400)) v(h, k, s, st, l, d);
INSERT INTO public.mv_family_outcomes (vehicle_id, brand, family_id, house, coverage_status, like_for_like, bat_sale, sale_date, as_of)
VALUES (gen_random_uuid(), 'Alpha', NULL, 'Bring a Trailer', 'held', true, true, current_date - 3, now());

SET ROLE anon;
SELECT pg_temp.ok('anon reads the family split: the Mecum sale with its capture and status',
  (SELECT sold_12m = 2 AND sold_prior_12m = 0 AND capture = 0.6944 AND expected = 504 AND coverage_status = 'not_settled' AND NOT like_for_like
   FROM public.family_sale_capture('Alpha', '11111111-1111-4111-8111-111111111111') WHERE sale_event_key = 'kansas-city-2026'));
SELECT pg_temp.ok('a Bring a Trailer sale is its calendar month, with that month''s capture',
  (SELECT sold_12m = 1 AND capture = 0.925 AND like_for_like
   FROM public.family_sale_capture('Alpha', '11111111-1111-4111-8111-111111111111') WHERE house = 'Bring a Trailer'));
SELECT pg_temp.ok('a Mecum sale with no roster lot is named so, in the prior window',
  (SELECT sale_event = 'Mecum, no roster lot' AND sold_prior_12m = 1 AND coverage_status = 'unplaced'
   FROM public.family_sale_capture('Alpha', '11111111-1111-4111-8111-111111111111') WHERE house = 'Mecum' AND sale_event_key IS NULL));
SELECT pg_temp.ok('the make''s other tile holds its unassigned sales only',
  (SELECT count(*) = 1 AND sum(sold_12m) = 1 FROM public.family_sale_capture('Alpha', 'other')));
SELECT pg_temp.ok('the whole make holds every sale',
  (SELECT sum(sold_12m) + sum(sold_prior_12m) = 5 FROM public.family_sale_capture('Alpha')));
SELECT pg_temp.ok('anon runs the rule functions',
  public.market_coverage_changed(10, 1, 10, 10) AND public.market_not_settled(10, 1, 10, 10, 9, 0));
RESET ROLE;

\! rm -f /tmp/market_like_for_like_gate_fns.sql

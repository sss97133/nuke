-- Contract: what a villa costs a night by date, the rates left out of it and why, and the page that must say the same (20261230124500, 20261230140500, 20261230163500).
-- Run in a fresh database. Dates count from tonight on the island, so the contract holds on any day.
\set ON_ERROR_STOP on
SET client_min_messages = warning;
DO $$
DECLARE r text;
BEGIN
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated', 'service_role'] LOOP
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I', r); END IF;
  END LOOP;
END
$$;
-- grants as on the server: new tables in public open to the app's roles, the island schema open to service_role only
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO anon, authenticated;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO service_role;
CREATE SCHEMA island;
GRANT USAGE ON SCHEMA island TO service_role;
CREATE TABLE island.villa (id uuid PRIMARY KEY, villa_key text UNIQUE, canonical_name text, area text, bedrooms int2, legacy_property_id uuid, superseded_by uuid);
CREATE TABLE island.host (code text PRIMARY KEY, name text, organization_id uuid);
CREATE TABLE public.properties (id uuid PRIMARY KEY, listing_host text, source_url text);
CREATE TABLE island.listing_villa (property_id uuid REFERENCES public.properties, villa_id uuid REFERENCES island.villa, superseded_by uuid);
CREATE TABLE island.rate_period (property_id uuid REFERENCES public.properties, source text, fetched_at timestamptz, ordinal integer, label text, start_on date, end_on date,
  amount numeric(14,2), currency text, per text, bedrooms smallint, min_nights smallint, PRIMARY KEY (property_id, source, fetched_at, ordinal));
CREATE TABLE island.booking_event_rate (event_id uuid, property_id uuid, rate_source text, rate_fetched_at timestamptz, rate_ordinal integer);
CREATE VIEW public.v_villa AS SELECT NULL::text AS villa_key, NULL::text AS lead_image, NULL::int AS sleeps;
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobid bigserial PRIMARY KEY, jobname text UNIQUE, schedule text, command text);
CREATE FUNCTION cron.schedule(n text, s text, c text) RETURNS bigint LANGUAGE sql AS
$$ INSERT INTO cron.job (jobname, schedule, command) VALUES (n, s, c) RETURNING jobid $$;
CREATE FUNCTION cron.unschedule(i bigint) RETURNS boolean LANGUAGE sql AS $$ DELETE FROM cron.job WHERE jobid = i RETURNING true $$;
CREATE TABLE public.registered (jobname text, runs_per_hour int, defined_in text);
CREATE FUNCTION public.job_registry_register(p_jobname text, p_owner text, p_purpose text, p_max_runtime_ms integer, p_max_runs_per_hour integer,
  p_max_failure_rate numeric, p_failure_window interval, p_max_daily_db_share numeric, p_budget_basis text, p_actor text, p_failure_is_signal boolean DEFAULT false,
  p_min_runs_for_rate integer DEFAULT 3, p_defined_in text DEFAULT NULL) RETURNS void LANGUAGE sql AS
$$ INSERT INTO public.registered VALUES (p_jobname, p_max_runs_per_hour, p_defined_in) $$;
CREATE TABLE public.done_checks (key text PRIMARY KEY, expectation text NOT NULL, count_sql text NOT NULL, said_done_in text NOT NULL, stall_days int NOT NULL DEFAULT 3);
CREATE TABLE public.job_assay_readings (jobname text PRIMARY KEY, reading jsonb, assayed_at timestamptz, elapsed_ms int, attempted_at timestamptz, attempt_error text,
  refresh_every interval NOT NULL, fresh_for interval NOT NULL, CHECK (fresh_for > refresh_every AND refresh_every > interval '0'), CHECK ((assayed_at IS NULL) = (elapsed_ms IS NULL)));

-- tonight + n
CREATE FUNCTION pg_temp.d(n int) RETURNS date LANGUAGE sql AS $$ SELECT (now() AT TIME ZONE 'America/St_Barthelemy')::date + n $$;
-- one published rate: villa, agency, season, amount a week, first and last night. A new villa has 4 bedrooms, and a rate is for 4 unless it says so
CREATE FUNCTION pg_temp.rate(villa text, host text, label text, amount numeric, a date, z date, rooms int DEFAULT 4, cur text DEFAULT 'USD', stay int DEFAULT NULL,
  read timestamptz DEFAULT '2026-12-08 20:00+00', per text DEFAULT 'week') RETURNS void LANGUAGE sql AS $$
  INSERT INTO island.host VALUES (host, 'Agency ' || host, md5(host)::uuid) ON CONFLICT DO NOTHING;
  INSERT INTO island.villa VALUES (md5(villa)::uuid, villa, villa, 'lurin', 4) ON CONFLICT DO NOTHING;
  INSERT INTO public.properties VALUES (md5(villa || host)::uuid, host, 'https://example.com/' || host || '/' || villa) ON CONFLICT DO NOTHING;
  INSERT INTO island.listing_villa SELECT md5(villa || host)::uuid, md5(villa)::uuid WHERE NOT EXISTS (SELECT 1 FROM island.listing_villa WHERE property_id = md5(villa || host)::uuid);
  INSERT INTO island.rate_period VALUES (md5(villa || host)::uuid, 'listing_rate_json', read,
    1 + (SELECT count(*) FROM island.rate_period p WHERE p.property_id = md5(villa || host)::uuid AND p.fetched_at = read), label, a, z, amount, cur, per, rooms, stay);
$$;

INSERT INTO island.host VALUES ('elan', 'Agency elan');
-- low: the lowest of two agencies, neighbours of one price joined, the shortest stay with its price; cut to 120 nights
SELECT pg_temp.rate('low', 'aa', 'High season', 14000, pg_temp.d(-10), pg_temp.d(200)), pg_temp.rate('low', 'bb', 'A', 10500, pg_temp.d(10), pg_temp.d(19), stay => 5),
       pg_temp.rate('low', 'bb', 'B', 10500, pg_temp.d(20), pg_temp.d(30), stay => 5);
SELECT pg_temp.rate('gap', 'aa', 'A', 7000, pg_temp.d(5), pg_temp.d(10), stay => 1), pg_temp.rate('gap', 'aa', 'B', 7000, pg_temp.d(15), pg_temp.d(20));
-- change: the lowest price changes hands during a week. alike: two agencies ask the same. shortest: one of them sells no less than a week
SELECT pg_temp.rate('change', 'aa', 'Winter', 21000, pg_temp.d(0), pg_temp.d(9)), pg_temp.rate('change', 'bb', 'Peak', 24500, pg_temp.d(0), pg_temp.d(4)), pg_temp.rate('change', 'bb', 'High', 10500, pg_temp.d(5), pg_temp.d(30)),
       pg_temp.rate('alike', 'aa', 'Winter', 14000, pg_temp.d(0), pg_temp.d(20)), pg_temp.rate('alike', 'bb', 'High', 14000, pg_temp.d(0), pg_temp.d(20)),
       pg_temp.rate('shortest', 'aa', 'Winter', 14000, pg_temp.d(0), pg_temp.d(20), stay => 7), pg_temp.rate('shortest', 'bb', 'High', 14000, pg_temp.d(0), pg_temp.d(20), stay => 1);
-- rooms: only a price for the whole villa counts; the season's name may say the rooms
SELECT pg_temp.rate('part', 'aa', 'High season', 7000, pg_temp.d(0), pg_temp.d(90), rooms => 2), pg_temp.rate('part', 'aa', 'calendar', 900, pg_temp.d(0), pg_temp.d(90), rooms => NULL, per => 'night'),
       pg_temp.rate('part', 'aa', 'High season 4BR', 7000, NULL, NULL, rooms => NULL), pg_temp.rate('part', 'bb', '3 & 4 BR', 7000, pg_temp.d(0), pg_temp.d(90), rooms => NULL);
SELECT pg_temp.rate('named', 'aa', 'Winter | 4 Bedrooms', 7000, pg_temp.d(0), pg_temp.d(9), rooms => NULL);
SELECT pg_temp.rate('years', 'aa', 'Noel-Nouvel-An 26/27 / 4 chambres', 14000, pg_temp.d(0), pg_temp.d(9), rooms => NULL), pg_temp.rate('years', 'aa', 'Low Season 2026-27 / 2-4 chambres', 7000, pg_temp.d(0), pg_temp.d(9), rooms => NULL);
INSERT INTO island.villa VALUES (md5('roomless')::uuid, 'roomless', 'roomless', 'lurin', NULL);
SELECT pg_temp.rate('roomless', 'aa', 'Winter', 7000, pg_temp.d(0), pg_temp.d(9));
SELECT pg_temp.rate('money', 'aa', 'A', 7000, pg_temp.d(0), pg_temp.d(9), cur => 'EUR'), pg_temp.rate('money', 'bb', 'A', 8400, pg_temp.d(5), pg_temp.d(9)),
       pg_temp.rate('euro', 'aa', 'A', 7000, pg_temp.d(0), pg_temp.d(9), cur => 'EUR');
-- the newest read counts, a superseded listing or villa does not
SELECT pg_temp.rate('reread', 'aa', 'A', 7000, pg_temp.d(0), pg_temp.d(9)), pg_temp.rate('reread', 'aa', 'A', 14000, pg_temp.d(0), pg_temp.d(9), read => '2026-12-20 20:00+00'),
       pg_temp.rate('moved', 'aa', 'A', 7000, pg_temp.d(0), pg_temp.d(9)), pg_temp.rate('merged', 'aa', 'A', 7000, pg_temp.d(0), pg_temp.d(9));
UPDATE island.listing_villa SET superseded_by = gen_random_uuid() WHERE villa_id = md5('moved')::uuid;
UPDATE island.villa SET superseded_by = gen_random_uuid() WHERE villa_key = 'merged';
-- corrections: an agency whose feed names no currency; one whose euros were dollars until it was read again; one whose dates were wrong
SELECT pg_temp.rate('dollars', 'hamaka', 'Winter', 7000, pg_temp.d(0), pg_temp.d(9), cur => 'EUR', read => '2027-02-20 20:00+00'),
       pg_temp.rate('once', 'gg', 'Winter', 7000, pg_temp.d(0), pg_temp.d(9), cur => 'EUR'), pg_temp.rate('euros', 'gg', 'Winter', 7000, pg_temp.d(0), pg_temp.d(9), cur => 'EUR', read => '2026-12-20 20:00+00'),
       pg_temp.rate('dated', 'cc', 'High Season 4BR', 7000, pg_temp.d(-400), pg_temp.d(-300)), pg_temp.rate('backwards', 'aa', 'A', 7000, pg_temp.d(90), pg_temp.d(9)),
       pg_temp.rate('newdate', 'cc', 'High Season 4BR', 7000, pg_temp.d(1), pg_temp.d(5), read => '2026-12-20 20:00+00');
-- typing: a night's price in the field for a week, a digit too many, a price of 1; the other agencies tell
SELECT pg_temp.rate('typo', 'aa', 'Winter', 21000, pg_temp.d(0), pg_temp.d(90)), pg_temp.rate('typo', 'bb', 'Winter', 21700, pg_temp.d(0), pg_temp.d(90)), pg_temp.rate('typo', 'dd', 'Winter', 3000, pg_temp.d(0), pg_temp.d(90)),
       pg_temp.rate('digit', 'aa', 'Winter', 21000, pg_temp.d(0), pg_temp.d(90)), pg_temp.rate('digit', 'bb', 'Winter', 21000, pg_temp.d(0), pg_temp.d(90)), pg_temp.rate('digit', 'dd', 'Winter', 210000, pg_temp.d(0), pg_temp.d(90)),
       pg_temp.rate('one', 'aa', 'Winter', 7, pg_temp.d(0), pg_temp.d(90)), pg_temp.rate('one', 'aa', 'Winter 2BR', 7000, pg_temp.d(0), pg_temp.d(90), rooms => 2);
-- pair: two agencies only, eight times apart. The villas of that size say which one is wrong
SELECT pg_temp.rate('pair', 'aa', 'Winter', 28000, pg_temp.d(0), pg_temp.d(90)), pg_temp.rate('pair', 'dd', 'Winter', 3500, pg_temp.d(0), pg_temp.d(90));
-- vouched: against a calendar's one price for all year, and against its size, this one looks far too dear; a third agency asks the same, without dates
SELECT pg_temp.rate('vouched', 'aa', 'New season', 63000, pg_temp.d(0), pg_temp.d(20)), pg_temp.rate('vouched', 'bb', 'calendar', 1000, pg_temp.d(0), pg_temp.d(300), rooms => NULL, per => 'night'),
       pg_temp.rate('vouched', 'ee', 'New season 4BR', 64400, NULL, NULL);
-- early: its cheap season starts a week before the others', at a price they ask too
SELECT pg_temp.rate('early', 'aa', 'January', 7000, pg_temp.d(20), pg_temp.d(29)), pg_temp.rate('early', 'aa', 'Low', 7000, pg_temp.d(30), pg_temp.d(90)), pg_temp.rate('early', 'bb', 'High', 28000, pg_temp.d(0), pg_temp.d(27)), pg_temp.rate('early', 'bb', 'Low', 7000, pg_temp.d(28), pg_temp.d(90)),
       pg_temp.rate('early', 'aa', 'High', 28000, pg_temp.d(0), pg_temp.d(19));
-- size: nine-room villas with one agency each, one of them at a tenth and one at eleven times the rest; a second agency vouches for the last
INSERT INTO island.villa SELECT md5(k)::uuid, k, k, 'lurin', 9 FROM unnest('{big1,big2,big3,big4,big5,tenth,eleven,cheap}'::text[]) k;
SELECT pg_temp.rate('big' || n, 'aa', 'Winter', 70000, pg_temp.d(0), pg_temp.d(100), rooms => 9) FROM generate_series(1, 5) n;
SELECT pg_temp.rate('tenth', 'aa', 'Winter', 7000, pg_temp.d(0), pg_temp.d(100), rooms => 9), pg_temp.rate('eleven', 'aa', 'Winter', 770000, pg_temp.d(0), pg_temp.d(100), rooms => 9),
       pg_temp.rate('cheap', 'aa', 'Winter', 7000, pg_temp.d(0), pg_temp.d(100), rooms => 9), pg_temp.rate('cheap', 'bb', 'Winter', 8400, pg_temp.d(0), pg_temp.d(100), rooms => 9);
-- a shorter season inside a longer one is the price of its nights. "next": seasons follow a day later. "same": they share the day of change
SELECT pg_temp.rate(k.host || 'day', k.host, 'Year', 7000, pg_temp.d(0), pg_temp.d(100)), pg_temp.rate(k.host || 'day', k.host, 'Peak', 35000, pg_temp.d(0), pg_temp.d(10)),
       pg_temp.rate(k.host || 'day', k.host, 'High', 21000, pg_temp.d(k.start), pg_temp.d(30)), pg_temp.rate(k.host || 'day', k.host, 'High', 21000, pg_temp.d(k.start), pg_temp.d(30))
  FROM (VALUES ('next', 11), ('same', 10)) k(host, start);
-- New Year: nine of ten listings of "ny" price it apart, so its winter price is not what the tenth costs then. "ff" names it once in three
CREATE TEMP TABLE y AS SELECT extract(year FROM pg_temp.d(0))::int AS y;
SELECT pg_temp.rate('ny' || n, 'ny', 'Winter', 14000, make_date(y, 11, 15), make_date(y + 1, 4, 14)),
       CASE WHEN n < 10 THEN pg_temp.rate('ny' || n, 'ny', 'Festive', 70000, make_date(y, 12, 20), make_date(y + 1, 1, 3)) END FROM y, generate_series(1, 10) n;
SELECT pg_temp.rate('ff' || n, 'ff', 'Winter', 14000, make_date(y, 11, 15), make_date(y + 1, 4, 14)),
       CASE WHEN n = 1 THEN pg_temp.rate('ff' || n, 'ff', 'New Year', 70000, make_date(y, 12, 27), make_date(y + 1, 1, 5)) END FROM y, generate_series(1, 3) n;
SELECT pg_temp.rate('undated', 'ff', 'Winter', 14000, make_date(y, 11, 15), make_date(y + 1, 4, 14)), pg_temp.rate('undated', 'ff', 'New Year', 70000, NULL, NULL) FROM y;
INSERT INTO island.booking_event_rate SELECT gen_random_uuid(), property_id, source, fetched_at, ordinal FROM island.rate_period WHERE property_id IN (md5('dollarshamaka')::uuid, md5('eurosgg')::uuid);

\ir ../migrations/20261211000100_island_unit_rates_agency_by_host.sql
GRANT SELECT ON public.v_unit_rates TO anon, authenticated;
CREATE TABLE public.before_columns AS
  SELECT attname, atttypid, atttypmod, attnum FROM pg_attribute WHERE attrelid = 'public.v_unit_rates'::regclass AND attnum > 0;
CREATE TABLE public.before_rows AS SELECT * FROM public.v_unit_rates;
SELECT coalesce(sum(hashtextextended(r::text, 0)), 0) AS stored FROM island.rate_period r \gset

\ir ../migrations/20261230124500_island_villa_price_by_night.sql
\ir ../migrations/20261230140500_island_rate_rooms_year_pair.sql
\ir ../migrations/20261230163500_island_villa_price_by_agency.sql

-- the rooms a rate is for, as the app's RateRow.roomCount reads them, but for a pair of years
DO $$
DECLARE r record;
BEGIN
  FOR r IN SELECT x.label, x.want, island.rate_rooms(x.label, NULL) AS got FROM (VALUES ('Winter 5 br', 5), ('Hiver 3 ch.', 3), ('High | 4 Bedrooms', 4), ('High | 1 Bedroom (s)', 1), ('2 chambres', 2),
             ('Festive 10BR', 10), ('Winter 2027', NULL), ('1 & 2 BR', NULL), ('2-3 br', NULL), ('1 to 3 bedrooms', NULL), ('2 à 3 chambres', NULL), ('2BR / 3BR', NULL), ('4 breakfasts', NULL),
             ('Noel-Nouvel-An 26/27 / 3 chambres', 3), ('Low Season 2026-27 / 2 chambres', 2), ('Low Season 2027/28 / 1-2 chambres', NULL), ('26/27 / 2 à 3 chambres', NULL), ('27 / 3 chambres', NULL), ('', NULL), (NULL, NULL)) x(label, want)
  LOOP ASSERT r.got IS NOT DISTINCT FROM r.want, format('%s gives %s rooms', r.label, r.got); END LOOP;
  ASSERT (island.rate_rooms('Winter 5 br', 4), island.rate_rooms('Winter 5 br', 0)) = (4, 5), 'its own column first, unless it says 0';
END $$;

-- two invented agencies whose correction ends with the read it was made for
INSERT INTO island.rate_correction (host, season, read_before, currency, start_on, end_on, why, source_url, seen_on)
  VALUES ('gg', '', '2026-12-09 00:00+00', 'USD', NULL, NULL, 'invented', 'https://example.com/gg', '2026-12-09'),
         ('cc', 'high season', '2026-12-09 00:00+00', NULL, pg_temp.d(10), pg_temp.d(60), 'invented', 'https://example.com/cc', '2026-12-09');
SELECT public.island_fold_villa_prices();

SET ROLE anon;
-- the list: '0-9 2000 5' = tonight to tonight + 9 at 2000 for 5 nights or more
CREATE FUNCTION pg_temp.list(villa text) RETURNS text LANGUAGE sql AS $$
  SELECT v.currency || ': ' || string_agg(concat_ws(' ', ((s ->> 'from')::date - pg_temp.d(0)) || '-' || ((s ->> 'to')::date - pg_temp.d(0)), s ->> 'night', s ->> 'min'), ', ' ORDER BY n)
    FROM public.v_island_villa_price v, jsonb_array_elements(v.seasons) WITH ORDINALITY x(s, n) WHERE v.unit_id = villa GROUP BY v.currency $$;
-- the agencies a stay is priced from, each with its own prices: 'Agency aa 0-9 3000; Agency bb 0-4 3500, 5-30 1500'
CREATE FUNCTION pg_temp.asked(villa text) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(o.o ->> 'agency' || ' ' || (SELECT string_agg(concat_ws(' ', ((s ->> 'from')::date - pg_temp.d(0)) || '-' || ((s ->> 'to')::date - pg_temp.d(0)), s ->> 'night', s ->> 'min'), ', ' ORDER BY m)
                                                  FROM jsonb_array_elements(o.o -> 'seasons') WITH ORDINALITY x(s, m)), '; ' ORDER BY o.n)
    FROM public.v_island_villa_price v, jsonb_array_elements(v.agencies) WITH ORDINALITY o(o, n) WHERE v.unit_id = villa $$;
-- the page: what each agency's rows still say, first night, last night, price
CREATE FUNCTION pg_temp.page(villa text, of_host text DEFAULT NULL) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(concat_ws(' ', r.host, coalesce((r.season_start - pg_temp.d(0)) || '-' || (r.season_end - pg_temp.d(0)), 'undated'), r.rate_per_night), ', ' ORDER BY r.host, r.season_start, r.season_end)
    FROM public.v_unit_rates r WHERE r.unit_id = villa AND (of_host IS NULL OR r.host = of_host) $$;
DO $$
DECLARE r record; y int := extract(year FROM pg_temp.d(0));
BEGIN
  FOR r IN SELECT x.villa, x.want, pg_temp.list(x.villa) AS got FROM (VALUES
      ('low', 'USD: 0-9 2000, 10-30 1500 5, 31-119 2000'),
      ('gap', 'USD: 5-10 1000, 15-20 1000'),
      ('change', 'USD: 0-4 3000, 5-30 1500'), ('alike', 'USD: 0-20 2000'), ('shortest', 'USD: 0-20 2000'),
      ('part', NULL), ('roomless', NULL), ('moved', NULL), ('merged', NULL), ('backwards', NULL),
      ('named', 'USD: 0-9 1000'), ('years', 'USD: 0-9 2000'),
      ('money', 'USD: 5-9 1200'), ('euro', 'EUR: 0-9 1000'),
      ('reread', 'USD: 0-9 2000'),
      ('dollars', 'USD: 0-9 1000'), ('once', 'USD: 0-9 1000'), ('euros', 'EUR: 0-9 1000'), ('dated', 'USD: 10-60 1000'), ('newdate', 'USD: 1-5 1000'),
      ('typo', 'USD: 0-90 3000'), ('digit', 'USD: 0-90 3000'), ('one', NULL), ('pair', 'USD: 0-90 4000'),
      ('vouched', 'USD: 0-20 9000'), ('early', 'USD: 0-19 4000, 20-90 1000'),
      ('big1', 'USD: 0-100 10000'), ('tenth', NULL), ('eleven', NULL), ('cheap', 'USD: 0-100 1000'),
      ('nextday', 'USD: 0-10 5000, 11-30 3000, 31-100 1000'), ('sameday', 'USD: 0-9 5000, 10-29 3000, 30-100 1000')) x(villa, want)
  LOOP ASSERT r.got IS NOT DISTINCT FROM r.want, format('%s costs %s, not %s', r.villa, r.want, r.got); END LOOP;
  FOR r IN SELECT x.villa, x.want, pg_temp.asked(x.villa) AS got FROM (VALUES
      ('low', 'Agency aa 0-119 2000; Agency bb 10-30 1500 5'),
      ('change', 'Agency aa 0-9 3000; Agency bb 0-4 3500, 5-30 1500'),
      ('alike', 'Agency aa 0-20 2000'), ('shortest', 'Agency bb 0-20 2000'), ('gap', 'Agency aa 5-10 1000, 15-20 1000'), ('euro', 'Agency aa 0-9 1000'), ('money', 'Agency bb 5-9 1200')) x(villa, want)
  LOOP ASSERT r.got IS NOT DISTINCT FROM r.want, format('%s is asked by %s, not %s', r.villa, r.want, r.got); END LOOP;
  ASSERT (SELECT bool_and(read_on = CASE unit_id WHEN 'reread' THEN '2026-12-20' WHEN 'low' THEN '2026-12-08' END::date) FROM public.v_island_villa_price WHERE unit_id IN ('reread', 'low')), 'when it was read';

  ASSERT (SELECT array_agg(coalesce(bedrooms, 0) ORDER BY rate_per_night, bedrooms) FROM public.v_unit_rates WHERE unit_id IN ('years', 'part') AND season_start IS NOT NULL) = '{0,2,0,0,4}', 'the page is told the rooms';
  ASSERT pg_temp.page('typo') = 'aa 0-90 3000, bb 0-90 3100', 'the page leaves the same rate out: ' || pg_temp.page('typo');
  ASSERT pg_temp.page('nextday') = 'next 0-10 5000, next 11-30 3000, next 31-100 1000', 'a season gives its nights to the shorter ones, and a rate said twice is there once: ' || pg_temp.page('nextday');
  ASSERT pg_temp.page('sameday') = 'same 0-10 5000, same 10-30 3000, same 30-100 1000', 'where seasons share the day of change, the last night stays with both: ' || pg_temp.page('sameday');
  ASSERT pg_temp.page('vouched', 'ee') = 'ee undated 9200' AND pg_temp.page('backwards') = 'aa undated 1000', 'undated rates stay on the page: ' || pg_temp.page('backwards');

  -- New Year, on any day of the year: which winter rows still cover 31 December, and where the winter goes on
  ASSERT NOT EXISTS (SELECT 1 FROM public.v_unit_rates WHERE host = 'ny' AND season_label = 'Winter' AND make_date(y, 12, 31) BETWEEN season_start AND season_end), 'the winter price of an agency that prices New Year apart';
  ASSERT (SELECT count(*) FROM public.v_unit_rates WHERE host = 'ny' AND season_label = 'Winter' AND (season_start, season_end) = (make_date(y + 1, 1, 4), make_date(y + 1, 4, 14))) = 10, 'from 4 January it counts again';
  ASSERT (SELECT array_agg(unit_id ORDER BY unit_id) FROM public.v_unit_rates WHERE host = 'ff' AND season_label = 'Winter' AND make_date(y, 12, 31) BETWEEN season_start AND season_end) = '{ff2,ff3}',
    'an agency that rarely names New Year means its winter price, unless this listing names it';
END $$;
RESET ROLE;

-- the reasons, with what each was held against; the rates themselves stand untouched
CREATE FUNCTION pg_temp.why(villa text) RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(concat_ws(' ', r.host, o.why, o.nights::text, o.asks_usd, o.others_usd, o.others), ', ' ORDER BY r.host, o.why)
    FROM island.rate_left_out o JOIN island.v_rate_latest r USING (property_id, source, fetched_at, ordinal) WHERE r.unit_id = villa $$;
DO $$
DECLARE r record;
BEGIN
  FOR r IN SELECT x.villa, x.want, pg_temp.why(x.villa) AS got FROM (VALUES ('typo', 'dd far below the others {(,)} 429 3000 2'), ('digit', 'dd far above the others {(,)} 30000 3000 2'),
      ('one', 'aa no price {(,)} 1 100'), ('pair', 'dd far below the others {(,)} 500 4000 1'), ('vouched', NULL), ('early', NULL), ('cheap', NULL), ('low', NULL),
      ('tenth', 'aa far below its size {(,)} 1000 10000 8'), ('eleven', 'aa far above its size {(,)} 110000 10000 8'),
      ('nextday', format('next own shorter season {[%s,%s)}, next said twice {(,)}', pg_temp.d(0), pg_temp.d(31)))) x(villa, want)
  LOOP ASSERT r.got IS NOT DISTINCT FROM r.want, format('%s: %s, not %s', r.villa, r.want, r.got); END LOOP;
END $$;
SELECT (:stored = sum(hashtextextended(r::text, 0))) AS untouched FROM island.rate_period r \gset
\if :untouched
\else
  \echo 'a landed rate was changed' \\ SELECT 1/0;
\endif

-- a second run writes nothing; a cut goes when its reason does, and the cut of a rate that was read again stays as a record
DO $$
DECLARE r jsonb; n int;
BEGIN
  r := public.island_fold_villa_prices();
  ASSERT r @> '{"status": "passed", "changed": 0, "removed": 0, "cuts_changed": 0, "cuts_dropped": 0, "differ": 0, "stays_differ": 0}' AND (r ->> 'compared')::int > 50 AND (r ->> 'stays_compared')::int > 50 AND (r ->> 'tonight')::int > 10, 'a second run: ' || r::text;
  ASSERT (SELECT reading = r AND attempt_error IS NULL AND elapsed_ms >= 0 FROM public.job_assay_readings WHERE jobname = 'island-fold-villa-prices'), 'the check is kept for v_job_health';
  PERFORM pg_temp.rate('digit', h, 'Winter', 210000, pg_temp.d(0), pg_temp.d(90), read => '2026-12-20 20:00+00') FROM unnest('{aa,bb}'::text[]) h;
  PERFORM pg_temp.rate('typo', 'dd', 'Winter', 21000, pg_temp.d(0), pg_temp.d(90), read => '2026-12-20 20:00+00');
  r := public.island_fold_villa_prices();
  ASSERT (r ->> 'changed', r ->> 'cuts_dropped') = ('1', '1') AND pg_temp.why('digit') IS NULL AND pg_temp.list('digit') = 'USD: 0-90 30000', 'the others ask as much now: ' || r::text;
  ASSERT pg_temp.why('typo') IS NULL AND pg_temp.page('typo', 'dd') = 'dd 0-90 3000'
     AND (SELECT count(*) FROM island.rate_left_out WHERE property_id = md5('typodd')::uuid AND why = 'far below the others') = 1, 'the new read counts, the old cut is on record';

  -- a villa merged into another leaves the list at once, not with the next run
  UPDATE island.villa SET superseded_by = gen_random_uuid() WHERE villa_key = 'named';
  ASSERT pg_temp.list('named') IS NULL AND public.island_fold_villa_prices() ->> 'removed' = '1', 'a merged villa';
  -- a half-loaded read does not empty the list
  n := (SELECT count(*) FROM island.villa_price);
  UPDATE island.listing_villa SET superseded_by = gen_random_uuid() WHERE villa_id IN (SELECT villa_id FROM island.villa_price ORDER BY villa_id LIMIT n / 5);
  BEGIN
    PERFORM public.island_fold_villa_prices();
    RAISE EXCEPTION 'it accepted the loss';
  EXCEPTION WHEN raise_exception THEN
    ASSERT SQLERRM LIKE '%nothing was changed%', SQLERRM;
  END;
  ASSERT (SELECT count(*) FROM island.villa_price) = n, 'the kept prices stand';
  r := public.island_fold_villa_prices('{"accept_fewer": true}');
  ASSERT (r ->> 'removed')::int = n / 5 AND r ->> 'status' = 'passed', 'told to, it follows: ' || r::text;
END $$;

-- what guests can and cannot do, and the columns the installed app reads
DO $$ BEGIN
  ASSERT NOT EXISTS ((TABLE public.before_columns) EXCEPT (SELECT attname, atttypid, atttypmod, attnum FROM pg_attribute WHERE attrelid = 'public.v_unit_rates'::regclass))
     AND (SELECT count(*) FROM pg_attribute WHERE attrelid = 'public.v_unit_rates'::regclass AND attnum > 0) = 15, 'a column installed apps read has moved';
  ASSERT (SELECT string_agg(attname || ' ' || format_type(atttypid, atttypmod), ', ' ORDER BY attnum) FROM pg_attribute WHERE attrelid = 'public.v_island_villa_price'::regclass AND attnum > 0)
       = 'unit_id text, currency text, seasons jsonb, read_on date, agencies jsonb', 'the list''s columns';
  ASSERT NOT EXISTS (SELECT FROM unnest('{anon,authenticated}'::text[]) r, unnest('{v_unit_rates,v_island_villa_price}'::text[]) v WHERE NOT has_table_privilege(r, 'public.' || v, 'SELECT'))
     AND NOT EXISTS (SELECT FROM unnest('{anon,authenticated}'::text[]) r WHERE has_table_privilege(r, 'public.v_island_villa_price', 'INSERT, UPDATE, DELETE, TRUNCATE')
                        OR has_function_privilege(r, 'public.island_fold_villa_prices(jsonb)', 'EXECUTE')), 'guests read both views and run nothing';
  ASSERT NOT EXISTS (SELECT FROM unnest('{anon,authenticated,service_role}'::text[]) r, unnest('{rate_correction,rate_left_out,villa_price,v_rate_latest}'::text[]) t
                      WHERE has_table_privilege(r, 'island.' || t, 'INSERT, UPDATE, DELETE, TRUNCATE') OR has_table_privilege(r, 'island.' || t, 'SELECT') <> (r = 'service_role')), 'the kept tables';
  ASSERT (SELECT count(*) FROM pg_class WHERE relnamespace = 'island'::regnamespace AND relname IN ('rate_correction', 'rate_left_out', 'villa_price') AND relrowsecurity) = 3, 'row security';
  ASSERT NOT EXISTS (SELECT FROM pg_class WHERE relname IN ('v_unit_rates', 'v_island_villa_price', 'v_rate_latest') AND reloptions::text ~ 'security_invoker'), 'a security_invoker view would come back empty for guests';
  ASSERT (SELECT count(*) = 1 FROM cron.job j JOIN public.registered g USING (jobname) WHERE j.command LIKE '%island_fold_villa_prices()' AND j.schedule = '38 4 * * *' AND g.defined_in LIKE 'supabase/migrations/%'), 'one job, registered';
END $$;
DO $$ BEGIN
  INSERT INTO island.rate_correction (host, season, read_before, currency, why, source_url, seen_on) VALUES ('aa', 'winter', now(), 'USD', 'no dates', 'https://example.com', '2026-12-30'); RAISE EXCEPTION 'a season without dates got in';
EXCEPTION WHEN check_violation THEN NULL; END $$;
DO $$
DECLARE c record; l bigint; o bigint;
BEGIN
  FOR c IN SELECT key, count_sql, CASE key WHEN 'sbh-stay-values-on-corrected-rates' THEN 1 ELSE 0 END AS want FROM public.done_checks LOOP
    EXECUTE 'SELECT x.left_n::bigint, x.of_n::bigint FROM (' || c.count_sql || ') x' INTO l, o;
    ASSERT o > 0 AND (l = c.want OR (c.key = 'sbh-villa-prices-read-again' AND current_date > '2027-01-20')), format('%s counts %s of %s', c.key, l, o);
  END LOOP;
  ASSERT (SELECT count(*) FROM public.done_checks) = 2, 'both checks';
END $$;

-- nothing to compare is not a pass
UPDATE island.listing_villa SET superseded_by = gen_random_uuid();
DO $$
DECLARE r jsonb := public.island_fold_villa_prices('{"accept_fewer": true}');
BEGIN
  ASSERT r ->> 'status' = 'failed' AND (r ->> 'compared')::int = 0 AND NOT EXISTS (SELECT 1 FROM public.v_island_villa_price), 'an empty list does not pass its check: ' || r::text;
END $$;

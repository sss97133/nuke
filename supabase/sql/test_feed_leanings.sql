-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_feed_leanings -f this-file.sql
-- Contract for 20270101001500_feed_leanings.sql and for 20270101002500_feed_leanings_out.sql, which took it back out the same
-- day (its header says why; the functions are not live). A person's pauses become one leaning per decade, measured against their
-- own usual look and pulled toward neutral; several pauses on a car are one look, a pause counts at most a minute, a group
-- needs five cars; a moment sees only what came before it; a person gets their own rows, a visitor none.
-- guardrail-allow(center-key-fk): feed_signals.vehicle_id: synthetic fixture table in a disposable test database
\set ON_ERROR_STOP on
SET client_min_messages = notice;
SET timezone = 'UTC';
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
END $$;
DO $$ BEGIN
  IF to_regrole('anon') IS NULL THEN CREATE ROLE anon; END IF;
  IF to_regrole('authenticated') IS NULL THEN CREATE ROLE authenticated; END IF;
  IF to_regrole('service_role') IS NULL THEN CREATE ROLE service_role BYPASSRLS; END IF;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
CREATE SCHEMA IF NOT EXISTS auth;
CREATE OR REPLACE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS
$$ SELECT nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;

-- the live shapes this reads (2026-12-31), cut to the columns it touches
CREATE TABLE public.vehicles(id uuid PRIMARY KEY, year integer);
CREATE TABLE public.feed_signals(id uuid NOT NULL DEFAULT gen_random_uuid(), user_id uuid NOT NULL, at timestamptz NOT NULL, kind text NOT NULL,
  vehicle_id uuid REFERENCES public.vehicles(id), dwell_ms integer, PRIMARY KEY (user_id, id));

CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF condition IS NOT TRUE THEN RAISE EXCEPTION 'not ok: %', label; END IF; RAISE NOTICE 'ok: %', label; END $$;
CREATE FUNCTION pg_temp.i(n int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT ('00000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
-- cars n .. n+k-1 of one year, each looked at once by a person for ms
CREATE FUNCTION pg_temp.looks(person int, n int, k int, car_year int, ms int, moment timestamptz DEFAULT '2026-12-30 12:00Z') RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.vehicles SELECT pg_temp.i(g), car_year FROM generate_series(n, n + k - 1) g ON CONFLICT DO NOTHING;
  INSERT INTO public.feed_signals(user_id, at, kind, vehicle_id, dwell_ms) SELECT pg_temp.i(person), moment, 'dwell', pg_temp.i(g), ms FROM generate_series(n, n + k - 1) g $$;

\ir ../migrations/20270101001500_feed_leanings.sql

-- person 1: twelve cars of the 1970s at four seconds (the last of them in two pauses), twelve from 2010 on at one second
SELECT pg_temp.looks(1, 100, 11, 1977, 4000), pg_temp.looks(1, 111, 1, 1970, 1500), pg_temp.looks(1, 111, 1, 1970, 2500), pg_temp.looks(1, 200, 12, 2019, 1000);
-- what must not count: a look at a car without a year, a swipe, an empty pause, a pause on no car
SELECT pg_temp.looks(1, 300, 9, NULL, 50000), pg_temp.looks(1, 200, 12, 2019, 0);
INSERT INTO public.feed_signals(user_id, at, kind, vehicle_id, dwell_ms) VALUES
  (pg_temp.i(1), '2026-12-30 12:00Z', 'page', pg_temp.i(100), 59000), (pg_temp.i(1), '2026-12-30 12:00Z', 'dwell', NULL, 59000);
-- person 2: one decade only, one of its five cars left open for ten minutes; four cars of another decade
SELECT pg_temp.looks(2, 400, 4, 1988, 1000), pg_temp.looks(2, 404, 1, 1985, 600000);
-- person 3: one car of the 1960s left open for ten minutes, four more at one second; too few of the 1950s
SELECT pg_temp.looks(3, 500, 1, 1965, 600000), pg_temp.looks(3, 501, 4, 1966, 1000), pg_temp.looks(3, 510, 5, 1999, 1000), pg_temp.looks(3, 520, 4, 1955, 9000);

CREATE TEMP TABLE one AS SELECT * FROM public.feed_leanings(pg_temp.i(1), '2026-12-31 00:00Z');
SELECT pg_temp.ok('two decades, the longer look first', (SELECT array_agg(value ORDER BY lean DESC) FROM one) = '{1970,2010}' AND (SELECT count(*) FROM one) = 2);
SELECT pg_temp.ok('several pauses on a car are one look at one car', (SELECT (cars, typical_ms) = (12, 4000) FROM one WHERE value = '1970'));
SELECT pg_temp.ok('an empty pause is no look', (SELECT (cars, typical_ms) = (12, 1000) FROM one WHERE value = '2010'));
SELECT pg_temp.ok('the leaning is the look over their usual one, pulled toward neutral', (SELECT array_agg(lean ORDER BY value) FROM one) = '{1.516,0.660}');
SELECT pg_temp.ok('every row says which property it is', (SELECT bool_and(dimension = 'decade') FROM one));

SELECT pg_temp.ok('one decade alone is neutral', (SELECT (value, cars, typical_ms, lean) = ('1980', 5, 1000, 1.000) FROM public.feed_leanings(pg_temp.i(2), '2026-12-31 00:00Z')));
CREATE TEMP TABLE three AS SELECT * FROM public.feed_leanings(pg_temp.i(3), '2026-12-31 00:00Z');
SELECT pg_temp.ok('a decade with four cars is left out', (SELECT array_agg(value ORDER BY value) FROM three) = '{1960,1990}');
-- usual look: (ln 60000 + 13 cars: 4 and 5 at ln 1000, 4 at ln 9000) / 14, so one open car is worth one minute and not ten
SELECT pg_temp.ok('a pause counts at most a minute', (SELECT lean FROM three WHERE value = '1960')
  = round(exp((ln(60000::numeric) + 4 * ln(1000::numeric) - 5 * (ln(60000::numeric) + 9 * ln(1000::numeric) + 4 * ln(9000::numeric)) / 14) / 13), 3));

-- a moment sees what came before it, and half a year of it
SELECT pg_temp.looks(4, 100, 5, 1977, 3000, '2026-12-01'), pg_temp.looks(4, 200, 5, 2019, 3000, '2026-12-20'), pg_temp.looks(4, 400, 4, 1988, 3000, '2026-05-01'), pg_temp.looks(4, 404, 1, 1985, 3000, '2026-05-01');
SELECT pg_temp.ok('a later look is not in an earlier moment', (SELECT array_agg(value) FROM public.feed_leanings(pg_temp.i(4), '2026-12-10')) = '{1970}');
SELECT pg_temp.ok('a look of more than 180 days ago is out', (SELECT array_agg(value ORDER BY value) FROM public.feed_leanings(pg_temp.i(4), '2026-12-31')) = '{1970,2010}');
SELECT pg_temp.ok('and was in at its time', (SELECT array_agg(value) FROM public.feed_leanings(pg_temp.i(4), '2026-06-01')) = '{1980}');

-- who may ask
UPDATE public.feed_signals SET at = now() - interval '1 hour';
SELECT set_config('request.jwt.claim.sub', pg_temp.i(1)::text, false);
SET ROLE authenticated;
SELECT count(*) = 2 AS mine, bool_and(lean IN (1.516, 0.660)) AS right_values FROM public.my_feed_leanings() \gset
\if :mine
\else
\echo a person does not get their own rows
\quit 3
\endif
\if :right_values
\else
\echo a person gets other rows than their own
\quit 3
\endif
SELECT set_config('request.jwt.claim.sub', '', false);
SELECT count(*) = 0 AS none FROM public.my_feed_leanings() \gset
\if :none
\else
\echo rows without a session
\quit 3
\endif
DO $$ BEGIN PERFORM * FROM public.feed_leanings('00000000-0000-4000-8000-000000000001'); RAISE EXCEPTION 'a person can ask about another';
EXCEPTION WHEN insufficient_privilege THEN RAISE NOTICE 'ok: a person cannot ask about another'; END $$;
SET ROLE anon;
DO $$ BEGIN PERFORM * FROM public.feed_leanings('00000000-0000-4000-8000-000000000001'); RAISE EXCEPTION 'a visitor can ask about a person';
EXCEPTION WHEN insufficient_privilege THEN RAISE NOTICE 'ok: a visitor cannot ask about a person'; END $$;
DO $$ BEGIN PERFORM * FROM public.my_feed_leanings(); RAISE EXCEPTION 'a visitor can call the signed-in reader';
EXCEPTION WHEN insufficient_privilege THEN RAISE NOTICE 'ok: a visitor cannot call the signed-in reader'; END $$;
SET ROLE service_role;
SELECT count(*) = 2 AS server FROM public.feed_leanings('00000000-0000-4000-8000-000000000001') \gset
RESET ROLE;
\if :server
\else
\echo the server cannot ask
\quit 3
\endif

-- 20270101002500 takes both away again and leaves the signals; the first migration brings them back, its own undo takes them too
SELECT count(*) AS kept FROM public.feed_signals \gset
\ir ../migrations/20270101002500_feed_leanings_out.sql
SELECT pg_temp.ok('both functions are out and no signal is', to_regprocedure('public.my_feed_leanings()') IS NULL
  AND to_regprocedure('public.feed_leanings(uuid,timestamptz)') IS NULL AND (SELECT count(*) FROM public.feed_signals) = :kept);
\ir ../migrations/20270101001500_feed_leanings.sql
SELECT pg_temp.ok('they can come back', (SELECT count(*) = 2 FROM public.feed_leanings(pg_temp.i(1))));
\ir ../rollbacks/20270101001500_feed_leanings_down.sql
SELECT pg_temp.ok('the undo takes both functions and no signal', to_regprocedure('public.my_feed_leanings()') IS NULL
  AND to_regprocedure('public.feed_leanings(uuid,timestamptz)') IS NULL AND (SELECT count(*) FROM public.feed_signals) = :kept);
\echo PASS feed_leanings

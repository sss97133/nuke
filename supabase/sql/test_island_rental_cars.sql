-- Contract: the St Barth rental cars a guest sees, by week (20261230150500). Run in a fresh database, as a superuser.
-- Dates count from today on the island, so the contract holds on any day.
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
CREATE SCHEMA island;
GRANT USAGE ON SCHEMA island TO service_role;
-- as on Supabase: these roles get everything on a new view, and a view they could write through is refused
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated, service_role;
\ir ../migrations/20261014214500_view_write_guard.sql

-- the columns public.v_car_week reads, and the view as 20261210203000 leaves it
CREATE TABLE island.witness_rank (witness_class text PRIMARY KEY, rank int NOT NULL);
INSERT INTO island.witness_rank VALUES ('public_calendar', 1), ('inquiry', 2);
CREATE TABLE island.unit (id uuid PRIMARY KEY, kind text, org_id uuid, name text, attrs jsonb NOT NULL DEFAULT '{}');
CREATE TABLE island.unit_observation (id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, unit_id uuid REFERENCES island.unit, observed_at timestamptz,
  span daterange, state text, price numeric(12,2), currency text, witness_class text REFERENCES island.witness_rank, detail jsonb NOT NULL DEFAULT '{}');
CREATE VIEW public.v_car_week AS
SELECT u.id AS unit_id, u.org_id, u.attrs ->> 'renter' AS renter, u.attrs ->> 'group_code' AS group_code, u.attrs ->> 'category' AS category, u.name,
       lower(c.span) AS pickup, upper(c.span) AS dropoff, c.state, c.price, c.currency,
       coalesce((c.detail ->> 'station_stop_sale')::boolean, false) AS station_stop_sale,
       coalesce((c.detail ->> 'structural_closure')::boolean, false) AS structural_closure, c.witness_class, c.observed_at
  FROM island.unit u
  JOIN (SELECT DISTINCT ON (o.unit_id, o.span) o.* FROM island.unit_observation o JOIN island.witness_rank w USING (witness_class)
         ORDER BY o.unit_id, o.span, w.rank DESC, o.observed_at DESC) c ON c.unit_id = u.id
 WHERE u.kind = 'car';
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON public.v_car_week FROM anon, authenticated;
CREATE TABLE public.done_checks (key text PRIMARY KEY, expectation text NOT NULL, count_sql text NOT NULL, said_done_in text NOT NULL, stall_days int NOT NULL DEFAULT 3);

CREATE FUNCTION pg_temp.u(n int) RETURNS uuid LANGUAGE sql AS $$ SELECT ('00000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
CREATE FUNCTION pg_temp.week(n int) RETURNS daterange LANGUAGE sql AS
$$ SELECT daterange((now() AT TIME ZONE 'America/St_Barthelemy')::date + 7 * n - 3, (now() AT TIME ZONE 'America/St_Barthelemy')::date + 7 * n + 4) $$;
INSERT INTO island.unit (id, kind, org_id, name, attrs)
SELECT pg_temp.u(n), kind, pg_temp.u(100), 'raw ' || n, jsonb_build_object('renter', renter, 'sample_model', model, 'group_code', 'G' || n)
  FROM (VALUES (1, 'car', 'turbe', 'Suzuki Jimny 5p 4x4'), (2, 'car', 'turbe', 'Suzuki APV 8p - MANUAL'), (3, 'car', 'toploc', 'RENAULT Zoé (ELECTRIC)'),
               (4, 'car', 'turbe', 'KATE / Beach Car Elect'), (5, 'car', 'toploc', 'MINI Cabriolet'), (6, 'car', 'toploc', 'KIA Picanto'),
               (7, 'table_shift', 'turbe', 'A table'), (8, 'car', 'nobody', 'KIA Rio'), (9, 'car', 'turbe', 'E-Classic E-Story 4x4 Mehari Style')) v(n, kind, renter, model);
-- every unit read today for the running week and the next two; unit 6 was last read four days ago
INSERT INTO island.unit_observation (unit_id, observed_at, span, state, price, currency, witness_class)
SELECT pg_temp.u(n), CASE WHEN n = 6 THEN now() - interval '4 days' ELSE now() - interval '1 hour' END, pg_temp.week(w), 'free', 100 * n + w, 'EUR', 'public_calendar'
  FROM generate_series(1, 9) n, generate_series(0, 2) w;
-- a week that is over, an older answer to a week, and each way of not being free
INSERT INTO island.unit_observation (unit_id, observed_at, span, state, price, currency, witness_class, detail) VALUES
  (pg_temp.u(1), now() - interval '1 hour', pg_temp.week(-1), 'free', 1, 'EUR', 'public_calendar', '{}'),
  (pg_temp.u(1), now() - interval '1 day', pg_temp.week(1), 'taken', NULL, NULL, 'public_calendar', '{}'),
  (pg_temp.u(3), now(), pg_temp.week(0), 'blocked', NULL, NULL, 'public_calendar', '{"station_stop_sale": true}'),
  (pg_temp.u(3), now(), pg_temp.week(1), 'request_only', 598, 'EUR', 'public_calendar', '{}'),
  (pg_temp.u(3), now(), pg_temp.week(2), 'taken', NULL, NULL, 'public_calendar', '{}');

\ir ../migrations/20261230150500_island_rental_cars.sql

BEGIN;
DO $$
DECLARE left_n int; of_n int; q text;
BEGIN
  ASSERT (SELECT array_agg(attname::text ORDER BY attnum) FROM pg_attribute WHERE attrelid = 'public.v_island_car'::regclass AND attnum > 0)
         = '{unit_id,org_id,renter,name,or_similar,electric,manual,currency,weeks,read_at,booking_url}', 'columns';
  -- cars only, of the agencies in the rule rows, and only those read in the last three days
  ASSERT (SELECT array_agg(right(unit_id::text, 1)::int ORDER BY unit_id) FROM public.v_island_car) = '{1,2,3,4,5,9}', 'which cars';
  -- the model in words
  ASSERT (SELECT array_agg(name ORDER BY unit_id) FROM public.v_island_car)
         = ARRAY['Suzuki Jimny 5-door 4x4', 'Suzuki APV 8 seats', 'Renault Zoé', 'KATE / Beach Car', 'MINI Cabriolet', 'E-Classic E-Story 4x4 Mehari Style'], 'names';
  ASSERT (SELECT array_agg(right(unit_id::text, 1)::int ORDER BY unit_id) FROM public.v_island_car WHERE electric) = '{3,4}', 'electric';
  ASSERT (SELECT array_agg(right(unit_id::text, 1)::int ORDER BY unit_id) FROM public.v_island_car WHERE manual) = '{2}', 'manual';
  ASSERT (SELECT array_agg(DISTINCT renter || or_similar::text ORDER BY renter || or_similar::text) FROM public.v_island_car) = '{Top Locfalse,Turbétrue}', 'agencies';
  -- the running week first, none that is over, the newest answer to each
  ASSERT (SELECT jsonb_array_length(weeks) = 3 AND (weeks -> 0 ->> 'from')::date = lower(pg_temp.week(0)) AND (weeks -> 0 ->> 'to')::date = upper(pg_temp.week(0))
             AND weeks -> 1 ->> 'state' = 'free' AND (weeks -> 1 ->> 'price')::numeric = 101 FROM public.v_island_car WHERE unit_id = pg_temp.u(1)), 'weeks';
  ASSERT (SELECT weeks #>> '{0,state}' = 'closed' AND weeks #>> '{1,state}' = 'ask' AND weeks #>> '{2,state}' = 'taken' AND weeks #>> '{2,price}' IS NULL
            FROM public.v_island_car WHERE unit_id = pg_temp.u(3)), 'states';

  -- the standing check counts an agency nobody read for two days
  SELECT count_sql INTO STRICT q FROM public.done_checks WHERE key = 'sbh-rental-cars-read-daily';
  EXECUTE q INTO left_n, of_n;
  ASSERT left_n = 0 AND of_n = 2, 'read agencies counted as unread';
  UPDATE island.unit_observation SET observed_at = observed_at - interval '50 hours' WHERE unit_id IN (pg_temp.u(3), pg_temp.u(5));
  EXECUTE q INTO left_n, of_n;
  ASSERT left_n = 1 AND of_n = 2, 'an unread agency not counted';

  ASSERT NOT EXISTS (SELECT FROM unnest('{anon,authenticated,service_role}'::text[]) r
                      WHERE has_table_privilege(r, 'public.v_island_car', 'INSERT, UPDATE, DELETE, TRUNCATE')), 'the view can be written';
  ASSERT NOT has_table_privilege('anon', 'island.car_renter', 'SELECT') AND NOT has_table_privilege('authenticated', 'island.car_renter', 'SELECT'), 'the rule table is open';
END $$;
SET LOCAL ROLE anon;
DO $$ BEGIN ASSERT (SELECT count(*) FROM public.v_island_car) = 6, 'a guest reads no car'; END $$;
ROLLBACK;

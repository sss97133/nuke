-- St Barth rental cars for the guest app: which are free, week by week, and what a week costs.
--
-- WHY. island.unit_observation holds the week calendars of two agencies, read daily: 22 cars, pickup Saturdays about ten weeks
-- ahead, 5,006 readings with the restaurants'. public.v_car_week opens them one row per car and week, under the agency's own
-- group code ("Turbe DA"), so the app has never shown them.
--
-- WHAT.
--   island.car_renter     rule rows: the agencies whose weeks are read, by the code in island.unit.attrs, their name in plain
--                         letters, whether they rent a group (the model is then an example), and the page that takes a booking.
--   public.v_island_car   one row per car: its model in words, its agency, and its weeks from the running one on.
-- A week read more than three days ago is left out: when the daily read stops, the list empties and never shows an old answer.
-- v_car_week, the units and the readings stay as they are.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

CREATE TABLE island.car_renter (
  code        text PRIMARY KEY CHECK (code = lower(btrim(code)) AND code <> ''),
  name        text NOT NULL CHECK (btrim(name) <> ''),
  by_group    boolean NOT NULL,
  booking_url text NOT NULL CHECK (booking_url LIKE 'https://%'),
  seen_on     date NOT NULL
);
COMMENT ON TABLE island.car_renter IS
  'Rule rows: the St Barth car agencies whose weeks are read into island.unit_observation. code = attrs.renter of their units. Read through public.v_island_car.';
COMMENT ON COLUMN island.car_renter.by_group IS 'True when the agency rents a group and names one model as an example, so the car may be a similar one.';
COMMENT ON COLUMN island.car_renter.booking_url IS 'The agency''s own page where a guest books.';
COMMENT ON COLUMN island.car_renter.seen_on IS 'The day that page was opened.';

INSERT INTO island.car_renter (code, name, by_group, booking_url, seen_on) VALUES
  ('turbe',  'Turbé',   true,  'https://www.pbsauto.com/turbe-car-rental', '2026-12-30'),
  ('toploc', 'Top Loc', false, 'https://www.toplocstbarth.com/EN/',        '2026-12-30');

ALTER TABLE island.car_renter ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON island.car_renter FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON island.car_renter TO service_role;

CREATE VIEW public.v_island_car WITH (security_invoker = true) AS
WITH read AS (
  SELECT w.unit_id, max(w.currency) AS currency, max(w.observed_at) AS read_at,
         jsonb_agg(jsonb_build_object('from', w.pickup, 'to', w.dropoff,
           'state', CASE w.state WHEN 'free' THEN 'free' WHEN 'request_only' THEN 'ask' WHEN 'blocked' THEN 'closed' ELSE 'taken' END,
           'price', w.price) ORDER BY w.pickup) AS weeks
    FROM public.v_car_week w
   WHERE w.dropoff > (now() AT TIME ZONE 'America/St_Barthelemy')::date
     AND w.observed_at > now() - interval '3 days'
   GROUP BY w.unit_id
), car AS (
  SELECT u.id, u.org_id, u.attrs ->> 'renter' AS code, coalesce(u.attrs ->> 'sample_model', u.attrs ->> 'group_code') AS published
    FROM island.unit u
   WHERE u.kind = 'car'
), spelled AS (
  -- 3p and 5p are doors (portes), 6p to 9p are seats (places)
  SELECT c.*, regexp_replace(regexp_replace(
           btrim(regexp_replace(c.published, '\s*(\(electric\)|-\s*manual|\melect)\s*$', '', 'i')),
           '\m([35])p\M', '\1-door'), '\m([6-9])p\M', '\1 seats') AS words
    FROM car c
)
SELECT s.id AS unit_id, s.org_id, k.name AS renter,
       CASE WHEN split_part(s.words, ' ', 1) ~ '^[A-Z]{5,}$'
            THEN initcap(split_part(s.words, ' ', 1)) || substr(s.words, length(split_part(s.words, ' ', 1)) + 1)
            ELSE s.words END AS name,
       k.by_group AS or_similar,
       s.published ~* '\melect' AS electric,
       s.published ~* '\mmanual\M' AS manual,
       r.currency, r.weeks, r.read_at, k.booking_url
  FROM spelled s
  JOIN island.car_renter k ON k.code = s.code
  JOIN read r ON r.unit_id = s.id;
COMMENT ON VIEW public.v_island_car IS
  'Concierge app: the rental cars of St Barth agencies that publish their weeks. weeks = [{from, to, state, price}] from the running week on; state is free, ask (on request), taken, or closed (the agency has stopped selling that week online, so call); price is for the whole week. or_similar = the agency rents a group and names this model as an example. A car not read for three days is not listed.';

REVOKE ALL ON public.v_island_car FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON public.v_island_car TO anon, authenticated, service_role;
-- writes revoked first, then it runs as its owner to read the island schema (20261210203000 pattern)
ALTER VIEW public.v_island_car RESET (security_invoker);

INSERT INTO public.done_checks (key, expectation, count_sql, said_done_in, stall_days) VALUES
  ('sbh-rental-cars-read-daily',
   'Every St Barth car agency whose weeks the app lists was read within the last two days.',
   $q$SELECT count(*) FILTER (WHERE NOT EXISTS (SELECT 1 FROM public.v_island_car c WHERE c.renter = k.name AND c.read_at > now() - interval '2 days')) AS left_n, count(*) AS of_n
        FROM island.car_renter k$q$,
   'supabase/migrations/20261230150500_island_rental_cars.sql', 0);

COMMIT;

-- Contract: v_island_villa_nights says for every villa and night what v_unit_nights says (20261230021500). Fresh database.
-- Fixture: the villa calendars of the 60-hour rule.
\set ON_ERROR_STOP on
\ir test_island_villa_reading_age.sql
\ir ../migrations/20261230021500_island_villa_nights.sql

BEGIN;
CREATE FUNCTION pg_temp.listing(villa text, name text, hours int, status text, from_day int, to_day int) RETURNS void LANGUAGE sql AS $$
  INSERT INTO island.villa VALUES (md5(villa)::uuid, villa, 'Villa ' || villa, 'saint-jean', 3, 17.9, -62.83, NULL)
    ON CONFLICT (id) DO NOTHING;
  INSERT INTO island.listing_villa VALUES (md5(villa || name)::uuid, md5(villa)::uuid, NULL);
  INSERT INTO island.calendar_read SELECT md5(villa || name)::uuid, now() - make_interval(hours => hours), status, d + from_day, d + to_day
    FROM (SELECT (now() AT TIME ZONE 'America/St_Barthelemy')::date d) x;
$$;
CREATE FUNCTION pg_temp.held(villa text, name text, from_day int, to_day int, kind text) RETURNS void LANGUAGE sql AS $$
  INSERT INTO island.calendar_span SELECT r.property_id, r.fetched_at, x.d + from_day, x.d + to_day, kind
    FROM (SELECT (now() AT TIME ZONE 'America/St_Barthelemy')::date d) x, island.calendar_read r WHERE r.property_id = md5(villa || name)::uuid;
$$;
DO $$
DECLARE d date := (now() AT TIME ZONE 'America/St_Barthelemy')::date;
BEGIN
  PERFORM pg_temp.listing('a', '1', 1, 'spans', -30, 365), pg_temp.held('a', '1', -3, 2, 'booked'), pg_temp.held('a', '1', 5, 6, 'seasonal_closure');
  PERFORM pg_temp.listing('b', '1', 61, 'spans', -30, 365);                                     -- not read in time
  PERFORM pg_temp.listing('c', '1', 400, 'spans', -30, 365), pg_temp.held('c', '1', 1, 3, 'booked'),
          pg_temp.listing('c', '2', 1, 'open', -30, 10);                                        -- the old one still blocks; the new one covers ten nights
  PERFORM pg_temp.listing('d', '1', 1, 'refused', -30, 365);                                    -- a page that would not answer is no reading
  PERFORM pg_temp.listing('e', '1', 1, 'spans', -30, 365), pg_temp.held('e', '1', 58, 90, 'option'), pg_temp.held('e', '1', 58, 59, 'blocked');
  PERFORM pg_temp.listing('g', '1', 1, 'spans', NULL, NULL), pg_temp.held('g', '1', 4, NULL, 'busy');  -- no stated horizon, a span of one night
  PERFORM pg_temp.listing('h', '1', 1, 'spans', -30, 5), pg_temp.held('h', '1', 3, 9, 'booked'),
          pg_temp.listing('h', '2', 1, 'spans', -30, 365);                                      -- a booking counts only as far as its own calendar goes
  INSERT INTO island.villa VALUES (md5('off map')::uuid, 'off map', 'Off the map', 'saint-jean', 3, NULL, NULL, NULL);

  ASSERT (SELECT count(*) = 7 AND bool_and(length(nights) = 60 AND nights_from = d) FROM public.v_island_villa_nights), 'a row per villa on the map, sixty letters each';
  ASSERT (SELECT nights FROM public.v_island_villa_nights WHERE unit_id = 'a') = 'ttfffc' || repeat('f', 54), 'taken, free, closed, free';
  ASSERT (SELECT nights = repeat('u', 60) AND read_at = now() - interval '61 hours' FROM public.v_island_villa_nights WHERE unit_id = 'b'), 'an old reading says nothing, and says when it was';
  ASSERT (SELECT nights FROM public.v_island_villa_nights WHERE unit_id = 'c') = 'ftt' || repeat('f', 7) || repeat('u', 50), 'one agency''s booking holds for all of them';
  ASSERT (SELECT nights = repeat('u', 60) AND read_at IS NULL FROM public.v_island_villa_nights WHERE unit_id = 'd'), 'never read';
  ASSERT (SELECT right(nights, 3) FROM public.v_island_villa_nights WHERE unit_id = 'e') = 'ftt', 'the last night counts; taken comes before closed';
  ASSERT (SELECT left(nights, 6) FROM public.v_island_villa_nights WHERE unit_id = 'g') = 'fffftf', 'a calendar without a stated end';
  ASSERT (SELECT nights FROM public.v_island_villa_nights WHERE unit_id = 'h') = 'fffttf' || repeat('f', 54), 'a booking past the end of its own calendar';

  -- the slow view is the reference, villa by villa and night by night
  ASSERT (SELECT count(*) = 7 * 60 AND bool_and(left(o.state, 1) = substr(n.nights, o.night - n.nights_from + 1, 1))
            FROM public.v_island_villa_nights n JOIN public.v_unit_nights o USING (unit_id)), 'the two views disagree';

  ASSERT NOT EXISTS (SELECT FROM pg_class WHERE oid = 'public.v_island_villa_nights'::regclass AND reloptions IS NOT NULL), 'the view does not run as its owner';
  ASSERT NOT EXISTS (SELECT FROM unnest('{anon,authenticated,service_role}'::text[]) r
                      WHERE has_table_privilege(r, 'public.v_island_villa_nights', 'INSERT, UPDATE, DELETE, TRUNCATE')
                         OR NOT has_table_privilege(r, 'public.v_island_villa_nights', 'SELECT')), 'grants';
END $$;
SET LOCAL ROLE anon;
DO $$ BEGIN ASSERT (SELECT count(*) FROM public.v_island_villa_nights) = 7, 'anon reads it'; END $$;
ROLLBACK;

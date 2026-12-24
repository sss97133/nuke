-- Contract: a yacht's days and seasons at St Barth (20261224235100). Run in a fresh database.
\set ON_ERROR_STOP on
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
CREATE TABLE island.document (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), path text, sha1 text, byte_size bigint);  -- 20261209013000
-- columns public.v_island_changes reads
CREATE TABLE island.booking_event (landed_at timestamptz);
CREATE TABLE island.calendar_read (fetched_at timestamptz);
CREATE TABLE island.unit_observation (observed_at timestamptz);
CREATE TABLE island.fact (computed_at timestamptz);
CREATE TABLE public.concierge_pulse (created_at timestamptz);
CREATE VIEW public.v_island_changes AS
SELECT NULL::timestamptz AS booking_event_landed_at, NULL::timestamptz AS calendar_read_fetched_at,
       NULL::timestamptz AS unit_observation_observed_at, NULL::timestamptz AS pulse_created_at, NULL::timestamptz AS fact_computed_at;
\ir ../migrations/20261224180000_island_vessels.sql
\ir ../migrations/20261224200000_island_vessel_profiles.sql
\ir ../migrations/20261224235100_island_vessel_year.sql

BEGIN;
CREATE TEMP TABLE doc AS SELECT gen_random_uuid() AS id;
DO $$
DECLARE
  d uuid;
  today date := (now() AT TIME ZONE 'America/St_Barthelemy')::date;
  r record;
  j jsonb;
BEGIN
  INSERT INTO island.document (id, path, sha1, byte_size) SELECT id, 'fixture.json', repeat('a', 40), 1 FROM doc RETURNING id INTO d;
  -- NEWBOAT 45 m built 2024; OLDBOAT 60 m built 2010; two hulls called TWIN; DARK never heard here
  PERFORM public.island_land_vessels(jsonb_agg(jsonb_build_object('mmsi', m, 'imo', i, 'name', nm, 'ais_type', 37, 'length_m', l,
    'beam_m', 10, 'heard_at', now(), 'document_id', d)))
  FROM (VALUES (1, 9074729, 'NEWBOAT', 45), (2, 9509566, 'OLD BOAT', 60), (3, 9899650, 'TWIN', 40), (4, 9823144, 'TWIN', 80),
               (5, 1011953, 'DARK', 50)) t(m, i, nm, l);
  PERFORM public.island_land_vessel_positions(jsonb_agg(jsonb_build_object('mmsi', m, 'seen', now() - interval '1 hour',
    'lat', 17.9, 'lon', -62.86, 'method', 'poll', 'document_id', d))) FROM generate_series(1, 4) m;
  PERFORM public.island_land_vessel_profiles(jsonb_agg(jsonb_build_object('vessel_key', k, 'source_name', 's', 'source_url', 'https://x.test/' || k,
    'read_date', today, 'source_length_m', l, 'source_beam_m', 10, 'built', b, 'photo_credit', 'P', 'pin_url', 'https://x.test/p.png', 'document_id', d)))
  FROM (VALUES ('imo:9074729', 45, 2024), ('imo:9509566', 60, 2010)) t(k, l, b);

  -- days: one fix here makes the day; nothing takes it back; silence stays silence
  PERFORM public.island_land_vessel_days(jsonb_build_array(
    jsonb_build_object('mmsi', 2, 'day', today, 'state', 'elsewhere', 'document_id', d),
    jsonb_build_object('mmsi', 2, 'day', today, 'state', 'here', 'document_id', d),
    jsonb_build_object('mmsi', 2, 'day', today - 2, 'state', 'elsewhere', 'document_id', d),
    jsonb_build_object('mmsi', 1, 'day', today, 'state', 'here', 'document_id', d),
    jsonb_build_object('mmsi', 3, 'day', today, 'state', 'here', 'document_id', d)));
  j := public.island_land_vessel_days(jsonb_build_array(jsonb_build_object('mmsi', 2, 'day', today, 'state', 'elsewhere', 'document_id', d)));
  ASSERT (j->>'days_written')::int = 0, 'a later file took back a day here';
  SELECT * INTO r FROM public.v_island_vessel WHERE name = 'OLD BOAT';
  ASSERT length(r.year_marks) = 365 AND right(r.year_marks, 3) = 'e.h' AND r.year_ends = today, 'marks: ' || right(r.year_marks, 5);
  ASSERT r.pin_url = 'https://x.test/p.png', 'pin';

  -- seasons: only a proven hull that existed attaches
  PERFORM public.island_land_vessel_seasons(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('vessel_key', k, 'season_from', f, 'season_to', t, 'at_least', a,
    'printed_name', nm, 'source_length_m', l, 'source_here_on', h, 'source_name', 's', 'source_url', 'https://x.test/' || u, 'source_date', today, 'document_id', d))))
  FROM (VALUES
    ('imo:9509566', 1991, 1995, 4, 'Old Boat', NULL::int, today - 1, 'range'),   -- before it was built: held
    ('imo:9509566', 2011, 2015, 4, 'Old Boat', NULL, today - 1, 'range'),        -- attached
    ('imo:9509566', 2013, 2013, 1, 'Old Boat', 61, NULL, 'one'),                 -- attached, inside the range
    ('imo:9509566', 2017, 2017, 1, 'Old Boat', 61, NULL, 'one'),                 -- attached, outside it
    ('imo:9509566', 2018, 2018, 1, 'Old Boat', 77, NULL, 'one'),                 -- another hull: held
    ('imo:9509566', 2019, 2019, 1, 'Old Boat', NULL, NULL, 'one'),               -- a name alone: held
    ('imo:9074729', 2011, 2015, 4, 'Newboat', NULL, today, 'range'),             -- too new: held
    ('imo:9899650', 2011, 2015, 4, 'Twin', NULL, today, 'range'),                -- two hulls of that name: held
    ('imo:1011953', 2011, 2015, 4, 'Dark', NULL, today, 'range')) v(k, f, t, a, nm, l, h, u);  -- not heard here: held
  ASSERT (SELECT count(*) FROM island.vessel_season WHERE status = 'attached') = 3, 'attached rows';
  -- 4 from the range + 2017, plus this winter when today is in one
  SELECT seasons_at_least INTO r FROM public.v_island_vessel WHERE name = 'OLD BOAT';
  ASSERT r.seasons_at_least = 5 + (extract(month FROM today) NOT BETWEEN 5 AND 10)::int, 'fold: ' || r.seasons_at_least;

  BEGIN
    PERFORM public.island_land_vessel_days(jsonb_build_array(jsonb_build_object('mmsi', 99, 'day', today, 'state', 'here', 'document_id', d)));
    RAISE EXCEPTION 'unknown MMSI landed';
  EXCEPTION WHEN foreign_key_violation THEN NULL;
  END;
END
$$;
SET LOCAL ROLE anon;
SELECT count(*) AS anon_reads FROM public.v_island_vessel;
DO $$
BEGIN
  PERFORM 1 FROM island.vessel_season;
  RAISE EXCEPTION 'anon reads island.vessel_season';
EXCEPTION WHEN insufficient_privilege THEN NULL;
END
$$;
ROLLBACK;
\echo ok

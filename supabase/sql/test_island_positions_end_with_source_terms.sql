-- Contract: a position is shown only while its network lets it be passed on (20261230044500). Run in a fresh database.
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
\ir ../migrations/20261225105100_island_vessel_models.sql
\ir ../migrations/20261225113000_island_model_published_length.sql
\ir ../migrations/20261225121500_island_hull_length_repeat_reads.sql

\ir ../migrations/20261230044500_island_positions_end_with_source_terms.sql

BEGIN;
CREATE TEMP TABLE doc AS SELECT gen_random_uuid() AS id;
CREATE FUNCTION pg_temp.shown() RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(format('%s %s,%s,%s', name, coalesce(lat::text, '-'), coalesce(lon::text, '-'), coalesce(heading::text, '-')), ' | ' ORDER BY name)
  FROM public.v_island_vessel $$;
CREATE FUNCTION pg_temp.today() RETURNS date LANGUAGE sql AS $$ SELECT (now() AT TIME ZONE 'America/St_Barthelemy')::date $$;
DO $$
DECLARE d uuid; before jsonb; j jsonb;
BEGIN
  INSERT INTO island.document (id, path, sha1, byte_size) SELECT id, 'fixture.json', repeat('a', 40), 1 FROM doc RETURNING id INTO d;
  ASSERT (SELECT share_ends_on = '2027-01-01' AND terms_url LIKE 'https://openwaters.io/%' FROM island.vessel_source WHERE code = 'aishub'), 'the rule row';
  PERFORM public.island_land_vessels(jsonb_agg(jsonb_build_object('mmsi', m, 'imo', i, 'name', nm, 'ais_type', 37, 'length_m', 50,
    'beam_m', 10, 'heard_at', now(), 'document_id', d)))
  FROM (VALUES (1, 9074729, 'BY HUB'), (2, 9509566, 'BY STATION'), (3, 9899650, 'NO SOURCE')) t(m, i, nm);
  PERFORM public.island_land_vessel_positions(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('mmsi', m, 'seen', now() - interval '3 hours',
    'lat', 17.9, 'lon', -62.86, 'heading', 94.5, 'method', 'poll', 'document_id', d, 'source', s, 'credit', 'Credit of ' || s))))
  FROM (VALUES (1, 'aishub'), (2, 'station'), (3, NULL)) t(m, s);
  PERFORM public.island_land_vessel_models(jsonb_build_array(jsonb_build_object('vessel_key', 'imo:9074729', 'model_url', 'https://x.test/a.usdz',
    'model_bytes', 9, 'pin_url', 'https://x.test/p.png', 'plan_url', 'https://x.test/t.png', 'plan_length_m', 50, 'plan_beam_m', 10,
    'grade', 'good', 'photos_used', 5, 'document_id', d)));

  -- the day before the end, and with no end at all
  UPDATE island.vessel_source SET share_ends_on = pg_temp.today() + 1 WHERE code = 'aishub';
  ASSERT pg_temp.shown() = 'BY HUB 17.90000,-62.86000,94.5 | BY STATION 17.90000,-62.86000,94.5 | NO SOURCE 17.90000,-62.86000,94.5', 'before: ' || pg_temp.shown();
  SELECT to_jsonb(v) - ARRAY['lat', 'lon', 'heading'] INTO before FROM public.v_island_vessel v WHERE name = 'BY HUB';

  -- from the day itself: the position goes, everything else about her stays
  UPDATE island.vessel_source SET share_ends_on = pg_temp.today() WHERE code = 'aishub';
  ASSERT pg_temp.shown() = 'BY HUB -,-,- | BY STATION 17.90000,-62.86000,94.5 | NO SOURCE 17.90000,-62.86000,94.5', 'on the day: ' || pg_temp.shown();
  ASSERT (SELECT to_jsonb(v) - ARRAY['lat', 'lon', 'heading'] = before AND model_url IS NOT NULL AND presence = 'heard_here'
          FROM public.v_island_vessel v WHERE name = 'BY HUB'), 'her row is otherwise the same';
  ASSERT (SELECT count(*) = 1 FROM island.vessel_position p JOIN island.vessel_source s ON s.code = p.source WHERE s.code = 'aishub' AND p.lat = 17.9),
    'what was kept is still kept';

  -- landing more from that network changes neither the rule nor what is shown; another network's later fix shows
  PERFORM public.island_land_vessel_positions(jsonb_build_array(jsonb_build_object('mmsi', 1, 'seen', now() - interval '2 hours', 'lat', 17.91,
    'lon', -62.87, 'method', 'poll', 'document_id', d, 'source', 'aishub', 'credit', 'Another credit')));
  ASSERT pg_temp.shown() LIKE 'BY HUB -,-,- |%' AND (SELECT share_ends_on = pg_temp.today() FROM island.vessel_source WHERE code = 'aishub'), 'landing again';
  PERFORM public.island_land_vessel_positions(jsonb_build_array(jsonb_build_object('mmsi', 1, 'seen', now() - interval '1 hour', 'lat', 17.92,
    'lon', -62.88, 'method', 'poll', 'document_id', d, 'source', 'station', 'credit', 'Credit of station')));
  ASSERT pg_temp.shown() LIKE 'BY HUB 17.92000,-62.88000,- |%', 'heard by the station: ' || pg_temp.shown();

  BEGIN
    UPDATE island.vessel_source SET share_ends_on = '2027-01-01', terms_url = NULL WHERE code = 'station';
    RAISE EXCEPTION 'an end without a notice was kept';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
END
$$;
-- a phone reads the view and none of the tables behind it
SET LOCAL ROLE anon;
DO $$ BEGIN ASSERT (SELECT count(*) = 3 FROM public.v_island_vessel), 'a phone reads the view'; END $$;
RESET ROLE;
DO $$ BEGIN ASSERT NOT has_table_privilege('anon', 'island.vessel_source', 'SELECT') AND NOT has_table_privilege('anon', 'island.vessel_position', 'SELECT'),
  'a phone reads no table behind it'; END $$;
ROLLBACK;

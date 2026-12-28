-- Contract: a yacht's 3D model and heading (20261225105100, 20261225113000, 20261225121500). Run in a fresh database.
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

BEGIN;
CREATE TEMP TABLE doc AS SELECT gen_random_uuid() AS id;
DO $$
DECLARE d uuid; r record; j jsonb;
BEGIN
  INSERT INTO island.document (id, path, sha1, byte_size) SELECT id, 'fixture.json', repeat('a', 40), 1 FROM doc RETURNING id INTO d;
  PERFORM public.island_land_vessels(jsonb_agg(jsonb_build_object('mmsi', m, 'imo', i, 'name', nm, 'ais_type', 37, 'length_m', 50,
    'beam_m', 10, 'heard_at', now(), 'document_id', d)))
  FROM (VALUES (1, 9074729, 'FITS'), (2, 9509566, 'TOO LONG'), (3, 9899650, 'POOR'), (4, 9823144, 'ONE PHOTO'), (5, 1011953, 'NONE')) t(m, i, nm);
  PERFORM public.island_land_vessel_positions(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('mmsi', m, 'seen', now() - interval '1 hour',
    'lat', 17.9, 'lon', -62.86, 'method', 'poll', 'document_id', d, 'heading', CASE m WHEN 1 THEN 94.5 END)))) FROM generate_series(1, 5) m;

  j := public.island_land_vessel_models(jsonb_agg(jsonb_build_object('vessel_key', k, 'model_url', 'https://x.test/a.usdz', 'model_bytes', 9,
    'pin_url', 'https://x.test/p.png', 'plan_url', 'https://x.test/t.png', 'plan_length_m', l, 'plan_beam_m', 10, 'grade', g, 'photos_used', n,
    'document_id', d)))
  FROM (VALUES ('imo:9074729', 52.3, 'fair', 2), ('imo:9509566', 60, 'good', 5), ('imo:9899650', 50, 'poor', 5),
               ('imo:9823144', 50, 'fair', 1)) v(k, l, g, n);
  ASSERT j = '{"models_written": 4, "models_held": 1}', 'landed: ' || j;
  ASSERT (SELECT array_agg(name ORDER BY name) FROM public.v_island_vessel WHERE model_url IS NOT NULL) = '{FITS}', 'shown models';
  ASSERT (SELECT count(*) FROM public.v_island_vessel) = 5, 'a yacht without a model still shows, once';
  SELECT * INTO r FROM public.v_island_vessel WHERE name = 'FITS';
  ASSERT r.heading = 94.5 AND r.model_plan_length_m = 52.3 AND r.model_pin_url = 'https://x.test/p.png', 'columns';
  ASSERT (SELECT heading IS NULL FROM public.v_island_vessel WHERE name = 'NONE'), 'silence is null';

  -- a repeat read fills a missing heading and never changes one that is there
  j := public.island_land_vessel_positions((SELECT jsonb_agg(jsonb_build_object('mmsi', m, 'seen', now() - interval '1 hour', 'lat', 17.9,
    'lon', -62.86, 'method', 'poll', 'document_id', d, 'heading', 10)) FROM generate_series(1, 2) m));
  ASSERT j = '{"positions_inserted": 0, "headings_filled": 1, "positions_seen": 2}', 'fill: ' || j;
  ASSERT (SELECT array_agg(heading ORDER BY name) FROM public.v_island_vessel WHERE name IN ('FITS', 'TOO LONG')) = '{94.5,10}', 'filled once';

  -- a better model replaces it, and the same one again writes nothing
  FOR i IN 1..2 LOOP
    j := public.island_land_vessel_models(jsonb_build_array(jsonb_build_object('vessel_key', 'imo:9074729', 'model_url', 'https://x.test/b.usdz',
      'model_bytes', 9, 'pin_url', 'https://x.test/p.png', 'plan_url', 'https://x.test/t.png', 'plan_length_m', 50, 'plan_beam_m', 10,
      'grade', 'good', 'photos_used', 6, 'document_id', d)));
    ASSERT (j->>'models_written')::int = 2 - i, 'pass ' || i || ': ' || j;
  END LOOP;

  -- the published length decides when there is one: right model, wrong broadcast length
  INSERT INTO island.vessel_profile (vessel_id, source_name, source_url, read_date, source_length_m, status, document_id)
  SELECT id, 'fixture', 'https://x.test', current_date, 60, 'attached', d FROM island.vessel WHERE vessel_key = 'imo:9509566';
  j := public.island_land_vessel_models(jsonb_build_array(jsonb_build_object('vessel_key', 'imo:9509566', 'model_url', 'https://x.test/a.usdz',
    'model_bytes', 9, 'pin_url', 'https://x.test/p.png', 'plan_url', 'https://x.test/t.png', 'plan_length_m', 60, 'plan_beam_m', 10,
    'grade', 'good', 'photos_used', 5, 'document_id', d)));
  ASSERT j = '{"models_written": 1, "models_held": 0}', 'published length: ' || j;
  ASSERT (SELECT model_url IS NOT NULL FROM public.v_island_vessel WHERE name = 'TOO LONG'), 'shown once it fits';

  -- a bowsprit makes the picture longer than the hull; the hull is what is checked, and it cannot be far from the picture
  j := public.island_land_vessel_models(jsonb_build_array(jsonb_build_object('vessel_key', 'imo:9509566', 'model_url', 'https://x.test/a.usdz',
    'model_bytes', 9, 'pin_url', 'https://x.test/p.png', 'plan_url', 'https://x.test/t.png', 'plan_length_m', 66, 'plan_beam_m', 10,
    'hull_length_m', 60, 'grade', 'good', 'photos_used', 5, 'document_id', d)));
  ASSERT j = '{"models_written": 1, "models_held": 0}', 'hull length: ' || j;
  BEGIN
    PERFORM public.island_land_vessel_models(jsonb_build_array(jsonb_build_object('vessel_key', 'imo:9509566', 'model_url', 'https://x.test/a.usdz',
      'model_bytes', 9, 'pin_url', 'https://x.test/p.png', 'plan_url', 'https://x.test/t.png', 'plan_length_m', 90, 'plan_beam_m', 10,
      'hull_length_m', 60, 'grade', 'good', 'photos_used', 5, 'document_id', d)));
    RAISE EXCEPTION 'a 60 m hull landed in a 90 m picture';
  EXCEPTION WHEN check_violation THEN NULL;
  END;

  -- a read with nothing newer is a repeat, alone or in one batch; an empty box stays ok; the day still counts
  j := public.island_land_vessel_reads((SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('box', b, 'fetched_at', f, 'bbox', '[17,-63,18,-62]'::jsonb,
    'status', 'ok', 'vessels', n, 'newest_seen', s, 'document_id', d))) FROM (VALUES
      ('bay', '2026-12-24 21:40+00', 5, '2026-12-24 21:28+00'), ('bay', '2026-12-24 22:40+00', 5, '2026-12-24 21:28+00'),
      ('south', '2026-12-24 21:40+00', 0, NULL), ('south', '2026-12-24 22:40+00', 0, NULL)) v(b, f, n, s)));
  ASSERT j = '{"reads_inserted": 4, "reads_repeat": 1, "reads_seen": 4}', 'reads: ' || j;
  j := public.island_land_vessel_reads(jsonb_build_array(jsonb_build_object('box', 'bay', 'fetched_at', '2026-12-24 23:40+00', 'bbox',
    '[17,-63,18,-62]'::jsonb, 'status', 'ok', 'vessels', 5, 'newest_seen', '2026-12-24 21:28+00', 'document_id', d)));
  ASSERT (j->>'reads_repeat')::int = 1, 'later repeat: ' || j;
  j := public.island_land_vessel_reads(jsonb_build_array(jsonb_build_object('box', 'bay', 'fetched_at', '2026-12-25 00:40+00', 'bbox',
    '[17,-63,18,-62]'::jsonb, 'status', 'ok', 'vessels', 5, 'newest_seen', '2026-12-25 00:30+00', 'document_id', d)));
  ASSERT (j->>'reads_repeat')::int = 0, 'news: ' || j;
  ASSERT (SELECT count(*) FROM public.v_island_vessel_day) = 1, 'the local day is still read';
  -- a complete read after a capped one is ok, or its day would be lost
  PERFORM public.island_land_vessel_reads(jsonb_build_array(jsonb_build_object('box', 'bay', 'fetched_at', f, 'bbox',
    '[17,-63,18,-62]'::jsonb, 'status', s, 'vessels', 5, 'newest_seen', '2026-12-26 12:00+00', 'document_id', d)))
  FROM (VALUES ('2026-12-26 12:10+00', 'capped'), ('2026-12-26 13:10+00', 'ok')) v(f, s);
  ASSERT (SELECT count(*) FROM public.v_island_vessel_day) = 2, 'complete after capped';

  BEGIN
    PERFORM public.island_land_vessel_models(jsonb_build_array(jsonb_build_object('vessel_key', 'imo:1', 'document_id', d)));
    RAISE EXCEPTION 'unknown vessel landed';
  EXCEPTION WHEN foreign_key_violation THEN NULL;
  END;
END
$$;
SET LOCAL ROLE anon;
SELECT count(*) AS anon_reads FROM public.v_island_vessel;
DO $$
BEGIN
  BEGIN
    PERFORM 1 FROM island.vessel_model;
    RAISE EXCEPTION 'anon reads island.vessel_model';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    PERFORM public.island_land_vessel_models('[]');
    RAISE EXCEPTION 'anon runs the writer';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END
$$;
ROLLBACK;
\echo ok

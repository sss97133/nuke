-- Contract: a villa no calendar has been read for in 60 hours is unknown (20261225100300). Run in a fresh database.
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
-- as on Supabase: these roles get everything on a new view, and a view they could write through is refused
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated, service_role;
\ir ../migrations/20261014214500_view_write_guard.sql
-- columns the two views, and the ones created beside them, read
CREATE TABLE island.villa (id uuid PRIMARY KEY, villa_key text, canonical_name text, area text, bedrooms int2, lat numeric, lon numeric, legacy_property_id uuid);
CREATE TABLE island.listing_villa (property_id uuid, villa_id uuid, superseded_by uuid);
CREATE TABLE island.calendar_read (property_id uuid, fetched_at timestamptz, status text, horizon_start date, horizon_end date);
CREATE TABLE island.calendar_span (property_id uuid, fetched_at timestamptz, start_on date, end_exclusive date, kind text);
CREATE TABLE island.rate_period (property_id uuid, source text, amount numeric, currency text, per text, label text, start_on date, end_on date, bedrooms int, min_nights int, fetched_at timestamptz);
CREATE TABLE island.host (code text, name text);
CREATE TABLE island.unit (id uuid, kind text, org_id uuid);
CREATE TABLE island.unit_observation (unit_id uuid, observed_at timestamptz, span daterange, state text, fill numeric, witness_class text);
CREATE TABLE island.witness_rank (witness_class text, rank int2);
CREATE TABLE public.properties (id uuid, source_url text, listing_host text);
CREATE TABLE public.organizations (id uuid, name text, city text, latitude numeric, longitude numeric, metadata jsonb);
CREATE TABLE public.concierge_supply_stbarth (org_id uuid, name text, city text, concierge_category text);
CREATE TABLE public.concierge_pulse (id uuid, org_id uuid, headline text, note text, starts_at timestamptz, ends_at timestamptz, source text, fits text[], created_at timestamptz, withdrawn_at timestamptz);
CREATE VIEW public.v_villa AS SELECT NULL::text AS villa_key, NULL::text AS lead_image, NULL::int AS sleeps WHERE false;

\ir ../migrations/20261210233000_island_app_views_definer_reads.sql
\ir ../migrations/20261211015000_island_pulse_withdrawn_filter.sql
CREATE FUNCTION public.view_text(v regclass) RETURNS text LANGUAGE sql AS $$ SELECT regexp_replace(pg_get_viewdef(v), '\s+', ' ', 'g') $$;
CREATE TABLE public.before_view AS
  SELECT v, public.view_text(v) AS def FROM unnest('{public.v_island_pin, public.v_unit_nights}'::regclass[]) v;
\ir ../migrations/20261225100300_island_villa_reading_age.sql

BEGIN;
-- one villa per letter; a calendar read some hours ago, with tonight blocked or not
CREATE FUNCTION pg_temp.villa(k text) RETURNS uuid LANGUAGE sql AS $$
  INSERT INTO island.villa VALUES (md5(k)::uuid, k, 'Villa ' || k, 'saint-jean', 3, 17.9, -62.83, NULL) RETURNING id $$;
CREATE FUNCTION pg_temp.calendar(villa text, name text, hours int, tonight text, covers int DEFAULT 365) RETURNS void LANGUAGE plpgsql AS $$
DECLARE d date := (now() AT TIME ZONE 'America/St_Barthelemy')::date;
BEGIN
  INSERT INTO island.listing_villa VALUES (md5(villa || name)::uuid, md5(villa)::uuid, NULL);
  INSERT INTO island.calendar_read VALUES (md5(villa || name)::uuid, now() - make_interval(hours => hours), 'spans', d - 30, d + covers);
  IF tonight IS NOT NULL THEN
    INSERT INTO island.calendar_span VALUES (md5(villa || name)::uuid, now() - make_interval(hours => hours), d, d + 1, tonight);
  END IF;
END $$;
DO $$
DECLARE d date := (now() AT TIME ZONE 'America/St_Barthelemy')::date; k text;
BEGIN
  -- both views change together, or the map and the villa page disagree on tonight
  ASSERT (SELECT count(DISTINCT xmin::text) = 1 FROM pg_rewrite WHERE ev_class IN ('public.v_island_pin'::regclass, 'public.v_unit_nights'::regclass)), 'the migration is not one transaction';

  -- the previous definition plus one branch, and nothing else
  ASSERT (SELECT count(*) = 2 FROM public.before_view WHERE def =
    regexp_replace(public.view_text(v), 'WHEN \((st\.as_of|max\(rd\.fetched_at\)) < \(now\(\) - ''60:00:00''::interval\)\) THEN ''unknown''::text ', '')
    AND def <> public.view_text(v)), 'more than the age rule changed';

  FOREACH k IN ARRAY '{a,b,c,d,e,f,g,h,i}'::text[] LOOP PERFORM pg_temp.villa(k); END LOOP;
  PERFORM pg_temp.calendar('a', '1', 1, NULL),       pg_temp.calendar('b', '1', 1, 'booked'), pg_temp.calendar('c', '1', 1, 'seasonal_closure'),
          pg_temp.calendar('d', '1', 55, NULL),      -- one missed day
          pg_temp.calendar('e', '1', 61, NULL),      pg_temp.calendar('f', '1', 400, 'booked'),
          pg_temp.calendar('g', '1', 400, 'booked'), pg_temp.calendar('g', '2', 1, NULL),     -- one of two read in time: stays taken
          pg_temp.calendar('i', '1', 400, NULL),     pg_temp.calendar('i', '2', 1, NULL, 5);  -- the one read in time covers five nights
  ASSERT (SELECT string_agg(unit_id || ' ' || tonight_state, ', ' ORDER BY unit_id) FROM public.v_island_pin)
       = 'a free, b taken, c closed, d free, e unknown, f unknown, g taken, h unknown, i free', 'the map';
  ASSERT NOT EXISTS (SELECT FROM public.v_island_pin p JOIN public.v_unit_nights n ON n.unit_id = p.unit_id AND n.night = d
                      WHERE (n.state, n.as_of) IS DISTINCT FROM (p.tonight_state, p.as_of)), 'the map and the villa page disagree on tonight';
  ASSERT (SELECT string_agg(DISTINCT state, ', ') FROM public.v_unit_nights WHERE unit_id = 'e') = 'unknown', 'a later night still free';
  ASSERT (SELECT array_agg(state ORDER BY night) FROM public.v_unit_nights WHERE unit_id = 'i' AND night IN (d + 4, d + 5)) = '{free,unknown}', 'a night only the old calendar covers';
  -- when the calendar was last read is still there to say
  ASSERT (SELECT as_of FROM public.v_island_pin WHERE unit_id = 'f') = now() - interval '400 hours'
     AND (SELECT as_of FROM public.v_island_pin WHERE unit_id = 'h') IS NULL, 'the date of the reading';

  ASSERT NOT EXISTS (SELECT FROM pg_class WHERE oid IN ('public.v_island_pin'::regclass, 'public.v_unit_nights'::regclass) AND reloptions IS NOT NULL), 'a view no longer runs as its owner';
  ASSERT NOT EXISTS (SELECT FROM unnest('{anon,authenticated}'::text[]) r, unnest('{public.v_island_pin,public.v_unit_nights}'::text[]) v
                      WHERE has_table_privilege(r, v, 'INSERT, UPDATE, DELETE, TRUNCATE') OR NOT has_table_privilege(r, v, 'SELECT')), 'the grants changed';
END $$;
SET LOCAL ROLE anon;
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM public.v_island_pin) = 9 AND (SELECT count(*) FROM public.v_unit_nights) = 9 * 60, 'anon reads the views';
END $$;
ROLLBACK;

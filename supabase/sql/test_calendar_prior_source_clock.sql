-- Execute the effective calendar reader, including later full replacements,
-- against synthetic source/admission clocks. AuctionCalendar.test.tsx checks
-- that every full reader replacement migration is included in this contract.
-- The shared db-contracts runner discovers this file and gives it a fresh PG17 database.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() <> 'dm_refinement_calendar_prior_source_clock'
    OR current_setting('server_version_num')::int / 10000 <> 17
    OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable calendar_prior_source_clock PG17 database';
  END IF;
END $$;
DO $$ DECLARE r text; BEGIN
  FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN
      EXECUTE format('CREATE ROLE %I', r);
    END IF;
  END LOOP;
END $$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
CREATE TABLE public.vehicles (
  id uuid PRIMARY KEY, is_public boolean, deleted_at timestamptz,
  year integer, make text, model text, primary_image_url text, vin text,
  listing_kind text, provenance_metadata jsonb
);
CREATE TABLE public.vehicle_events (
  id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles,
  source_platform text, source_url text, metadata jsonb DEFAULT '{}'::jsonb,
  event_status text, ended_at timestamptz, sold_at timestamptz,
  created_at timestamptz, updated_at timestamptz,
  current_price numeric, final_price numeric, extraction_method text,
  reader_visible boolean DEFAULT true
);
CREATE INDEX ON public.vehicle_events(vehicle_id);
CREATE TABLE public.observation_sources(id uuid PRIMARY KEY, slug text);
CREATE TABLE public.source_census(
  source_id uuid, census_at timestamptz, census_method text, by_category jsonb, raw_response jsonb
);
ALTER TABLE public.vehicles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vehicle_events ENABLE ROW LEVEL SECURITY;
CREATE POLICY public_vehicles ON public.vehicles FOR SELECT TO anon
  USING (is_public IS TRUE AND deleted_at IS NULL);
CREATE POLICY public_events ON public.vehicle_events FOR SELECT TO anon
  USING (reader_visible AND EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = vehicle_id));
GRANT SELECT ON public.vehicles, public.vehicle_events TO anon;

INSERT INTO public.vehicles(id, is_public, deleted_at, year, make, model) VALUES
  (md5('dated')::uuid, true, NULL, 1970, 'Synthetic', 'Dated'),
  (md5('undated')::uuid, true, NULL, 1971, 'Synthetic', 'Undated'),
  (md5('private')::uuid, false, NULL, 1972, 'Synthetic', 'Private'),
  (md5('deleted')::uuid, true, now(), 1973, 'Synthetic', 'Deleted');
INSERT INTO public.vehicles(id, is_public, year, make, model, listing_kind)
VALUES (md5('road-art')::uuid, true, 1974, 'Synthetic', 'Road art', 'non_vehicle_item');
INSERT INTO public.observation_sources VALUES (md5('gooding-source')::uuid, 'gooding');
INSERT INTO public.source_census VALUES
  (md5('gooding-source')::uuid, now() - interval '1 hour', 'house_roster_facet',
   '{"synthetic-sale":10,"unlanded-sale":20,"unplaced-sale":5}'::jsonb,
   jsonb_build_object('sales', jsonb_build_object('unlanded-sale', jsonb_build_object(
     'name', 'Unlanded sale', 'starts_on', (current_date + 20)::text, 'ends_on', (current_date + 21)::text))));
INSERT INTO public.vehicle_events(id, vehicle_id, source_platform, source_url, event_status,
  ended_at, created_at, updated_at, metadata)
SELECT md5('next-' || model)::uuid, id, 'gooding', 'https://example.test/next-' || model,
  'pending', date_trunc('day', now()) + interval '10 days', now() - interval '2 days', now() - interval '1 hour',
  '{"sale_key":"synthetic-sale","auction_name":"Synthetic sale","lot_number":"1"}'::jsonb
FROM public.vehicles;
INSERT INTO public.vehicle_events(id, vehicle_id, source_platform, source_url, event_status,
  ended_at, sold_at, created_at, updated_at, final_price, extraction_method, reader_visible) VALUES
  -- Reproduces the failed public case without production identifiers: an old orphan
  -- row supplies an amount/status and an admission clock, but no source occurrence date.
  (md5('unknown-clock')::uuid, md5('dated')::uuid, 'gooding', 'https://example.test/unknown-clock', 'sold',
   NULL, NULL, now() - interval '1 day', now(), 25000, 'orphan-backfill-v1', true),
  (md5('ended-clock')::uuid, md5('dated')::uuid, 'gooding', 'https://example.test/ended-clock', 'sold',
   now() - interval '2 days', now() - interval '3 days', now() - interval '1 hour', now(), 15000, 'source', true),
  (md5('sold-clock')::uuid, md5('dated')::uuid, 'gooding', 'https://example.test/sold-clock', 'sold',
   NULL, now() - interval '4 days', now() - interval '1 hour', now(), 10000, 'source', true),
  -- Source time still controls prior eligibility when it exists; admission is not
  -- allowed to pull a future occurrence into the earlier-record list.
  (md5('future-event')::uuid, md5('dated')::uuid, 'gooding', 'https://example.test/future-event', 'sold',
   now() + interval '2 days', NULL, now() - interval '9 days', now(), 9000, 'source', true),
  (md5('future-admission')::uuid, md5('dated')::uuid, 'gooding', 'https://example.test/future-admission', 'sold',
   NULL, NULL, now() + interval '1 day', now(), 8000, 'source', true),
  (md5('all-clocks-missing')::uuid, md5('dated')::uuid, 'gooding', 'https://example.test/all-clocks-missing', 'sold',
   NULL, NULL, NULL, now(), 7000, 'source', true),
  (md5('private-prior')::uuid, md5('dated')::uuid, 'gooding', 'https://example.test/private-prior', 'sold',
   now() - interval '1 hour', NULL, now() - interval '1 hour', now(), 6000, 'source', false),
  -- An otherwise eligible vehicle with only an undated historical presentation
  -- must still be counted as having an earlier retained record.
  (md5('only-undated')::uuid, md5('undated')::uuid, 'gooding', 'https://example.test/only-undated', 'active',
   NULL, NULL, now() - interval '1 day', now(), NULL, 'source', true);

-- Keep the actual lineage in order: the approved first correction was later
-- overwritten by the roster expansion. Only testing the old correction missed it.
\ir ../migrations/20261015050000_auction_calendar_read.sql
\ir ../migrations/20261015070000_auction_calendar_read_updated_at.sql
\ir ../migrations/20261015111500_calendar_prior_source_clock.sql
\ir ../migrations/20261015130000_auction_calendar_read_listed.sql
CREATE TEMP TABLE reader_permissions AS
  SELECT oid, proowner, proacl, prosecdef, proconfig, provolatile
  FROM pg_proc WHERE oid IN ('public.auction_calendar_read(integer,text,text,integer,integer)'::regprocedure,
                            'public.house_roster_census()'::regprocedure);
SET ROLE anon;
CREATE TEMP TABLE prior_before AS
  SELECT public.auction_calendar_read(200, 'gooding', 'synthetic-sale') AS j;
RESET ROLE;
DO $$ DECLARE prior jsonb; BEGIN
  SELECT p INTO prior FROM prior_before b,
    LATERAL jsonb_array_elements(b.j#>'{roster,rows}') r,
    LATERAL jsonb_array_elements(r->'prior') p
  WHERE p->>'url' = 'https://example.test/unknown-clock';
  IF prior->>'on' IS DISTINCT FROM (now() - interval '1 day')::date::text THEN
    RAISE EXCEPTION 'Baseline must reproduce admission-as-occurrence defect: %', prior;
  END IF;
END $$;

\ir ../migrations/20261015170000_calendar_source_clock_after_roster.sql
-- Applying it twice must be harmless, including function permissions.
\ir ../migrations/20261015170000_calendar_source_clock_after_roster.sql
SET ROLE anon;
CREATE TEMP TABLE prior_after AS
  SELECT public.auction_calendar_read(200, 'gooding', 'synthetic-sale') AS j;
RESET ROLE;
DO $$
DECLARE before_j jsonb; after_j jsonb; r jsonb; p jsonb; dated_priors jsonb;
BEGIN
  SELECT j INTO before_j FROM prior_before;
  SELECT j INTO after_j FROM prior_after;
  IF after_j#>>'{population,lots}' <> '2' OR after_j#>>'{population,seen_before}' <> '2' THEN
    RAISE EXCEPTION 'Preserve public eligibility and undated earlier-record counts: %', after_j->'population';
  END IF;
  IF after_j#>>'{population,listed}' <> '35' OR after_j#>>'{population,sales}' <> '3'
    OR (SELECT s->>'lots_listed' FROM jsonb_array_elements(after_j->'sales') s
        WHERE s->>'sale_key' = 'synthetic-sale') IS DISTINCT FROM '10'
    OR (SELECT s->>'lots' FROM jsonb_array_elements(after_j->'sales') s
        WHERE s->>'sale_key' = 'unlanded-sale') IS DISTINCT FROM '0'
    OR after_j#>>'{unplaced,0,sale_key}' IS DISTINCT FROM 'unplaced-sale' THEN
    RAISE EXCEPTION 'Roster/census expansion must survive the source-date correction: %', after_j;
  END IF;
  FOR r IN SELECT * FROM jsonb_array_elements(after_j#>'{roster,rows}') LOOP
    IF r->>'vehicle_id' = md5('dated')::uuid::text THEN dated_priors := r->'prior'; END IF;
    FOR p IN SELECT * FROM jsonb_array_elements(r->'prior') LOOP
      CASE p->>'url'
        WHEN 'https://example.test/unknown-clock', 'https://example.test/only-undated' THEN
          IF p->'on' IS DISTINCT FROM 'null'::jsonb THEN
            RAISE EXCEPTION 'Unknown source occurrence must stay null: %', p;
          END IF;
        WHEN 'https://example.test/ended-clock' THEN
          IF p->>'on' IS DISTINCT FROM (now() - interval '2 days')::date::text THEN
            RAISE EXCEPTION 'Preserve existing ended_at priority: %', p;
          END IF;
        WHEN 'https://example.test/sold-clock' THEN
          IF p->>'on' IS DISTINCT FROM (now() - interval '4 days')::date::text THEN
            RAISE EXCEPTION 'Use known sold_at when ended_at is absent: %', p;
          END IF;
        ELSE RAISE EXCEPTION 'Future, inaccessible or wholly undated prior leaked: %', p;
      END CASE;
    END LOOP;
  END LOOP;
  IF jsonb_array_length(dated_priors) <> 3
    OR dated_priors#>>'{0,url}' <> 'https://example.test/unknown-clock'
    OR dated_priors#>>'{1,url}' <> 'https://example.test/ended-clock'
    OR dated_priors#>>'{2,url}' <> 'https://example.test/sold-clock' THEN
    RAISE EXCEPTION 'Prior eligibility and existing admission/source ordering changed: %', dated_priors;
  END IF;
  -- Only the displayed prior.on values and the request clock may change. This
  -- preserves the bounded roster, counts, amounts, status and knowledge clocks.
  IF (SELECT jsonb_agg(q.value - 'prior' ORDER BY q.value->>'event_id') FROM jsonb_array_elements(before_j#>'{roster,rows}') q)
     IS DISTINCT FROM
     (SELECT jsonb_agg(q.value - 'prior' ORDER BY q.value->>'event_id') FROM jsonb_array_elements(after_j#>'{roster,rows}') q)
    OR (before_j - 'as_of' - 'roster') IS DISTINCT FROM (after_j - 'as_of' - 'roster')
    OR (SELECT jsonb_agg(prior_row.value - 'on' ORDER BY prior_row.value->>'url') FROM jsonb_array_elements(before_j#>'{roster,rows}') q,
         LATERAL jsonb_array_elements(q.value->'prior') prior_row)
       IS DISTINCT FROM
       (SELECT jsonb_agg(prior_row.value - 'on' ORDER BY prior_row.value->>'url') FROM jsonb_array_elements(after_j#>'{roster,rows}') q,
         LATERAL jsonb_array_elements(q.value->'prior') prior_row) THEN
    RAISE EXCEPTION 'Patch changed output beyond prior source dates';
  END IF;
  IF EXISTS (SELECT 1 FROM reader_permissions b CROSS JOIN pg_proc a
    WHERE a.oid = b.oid
      AND (a.proowner, a.proacl, a.prosecdef, a.proconfig, a.provolatile)
          IS DISTINCT FROM (b.proowner, b.proacl, b.prosecdef, b.proconfig, b.provolatile)) THEN
    RAISE EXCEPTION 'Reader permissions, owner or execution properties changed';
  END IF;
  RAISE NOTICE 'PASS: unknown/known clocks, prior retention/order, future/privacy exclusions, exact output boundary and permissions';
END $$;

-- 20261016160000: the reader takes its lots from a read model (mv_auction_calendar_lots). For anon, every call's output
-- is unchanged (sales, population, unplaced, roster rows with their live prior records, paging) except the added
-- population.lots_built_at; the reader keeps its owner, grants and execution properties; the read model holds public
-- vehicle lots only and anon may read but not write it; its refresh job is scheduled once.
CREATE SCHEMA IF NOT EXISTS cron;
CREATE TABLE cron.job (jobid bigserial PRIMARY KEY, jobname text UNIQUE, schedule text, command text);
CREATE FUNCTION cron.schedule(name text, schedule text, command text) RETURNS bigint LANGUAGE sql AS
  $$ INSERT INTO cron.job (jobname, schedule, command) VALUES ($1, $2, $3) RETURNING jobid $$;
SET ROLE anon;
CREATE TEMP TABLE model_before AS
  SELECT public.auction_calendar_read(200) AS base, public.auction_calendar_read(200, 'gooding', 'synthetic-sale') AS roster,
         public.auction_calendar_read(400, 'gooding', 'synthetic-sale', 1, 1) AS page2;
RESET ROLE;
\ir ../migrations/20261016160000_auction_calendar_lots_read_model.sql
\ir ../migrations/20261016160000_auction_calendar_lots_read_model.sql
SET ROLE anon;
CREATE TEMP TABLE model_after AS
  SELECT public.auction_calendar_read(200) AS base, public.auction_calendar_read(200, 'gooding', 'synthetic-sale') AS roster,
         public.auction_calendar_read(400, 'gooding', 'synthetic-sale', 1, 1) AS page2;
RESET ROLE;
DO $$
DECLARE vb record; va record;
  strip CONSTANT text := 'lots_built_at';
BEGIN
  SELECT * INTO vb FROM model_before; SELECT * INTO va FROM model_after;
  IF (vb.base - 'as_of') IS DISTINCT FROM jsonb_set(va.base - 'as_of', '{population}', (va.base->'population') - strip)
     OR (vb.roster - 'as_of') IS DISTINCT FROM jsonb_set(va.roster - 'as_of', '{population}', (va.roster->'population') - strip)
     OR (vb.page2 - 'as_of') IS DISTINCT FROM jsonb_set(va.page2 - 'as_of', '{population}', (va.page2->'population') - strip) THEN
    RAISE EXCEPTION 'Read model changed the reader''s output: before % after %', vb.roster, va.roster;
  END IF;
  IF jsonb_array_length(va.roster#>'{roster,rows}') <> 2 OR jsonb_array_length(va.roster#>'{roster,rows,0,prior}') = 0
     OR va.base#>>'{population,lots_built_at}' IS NULL THEN
    RAISE EXCEPTION 'Roster rows, their prior records and the build time must be present: %', va.roster;
  END IF;
  IF EXISTS (SELECT 1 FROM reader_permissions b CROSS JOIN pg_proc a
    WHERE a.oid = b.oid
      AND (a.proowner, a.proacl, a.prosecdef, a.proconfig, a.provolatile)
          IS DISTINCT FROM (b.proowner, b.proacl, b.prosecdef, b.proconfig, b.provolatile)) THEN
    RAISE EXCEPTION 'Reader permissions, owner or execution properties changed';
  END IF;
  IF (SELECT count(*) FROM public.mv_auction_calendar_lots) <> 2
     OR EXISTS (SELECT 1 FROM public.mv_auction_calendar_lots
                WHERE vehicle_id IN (md5('private')::uuid, md5('deleted')::uuid, md5('road-art')::uuid)) THEN
    RAISE EXCEPTION 'The read model must hold public vehicle lots only';
  END IF;
  IF NOT has_table_privilege('anon', 'public.mv_auction_calendar_lots', 'SELECT')
     OR has_table_privilege('anon', 'public.mv_auction_calendar_lots', 'INSERT') THEN
    RAISE EXCEPTION 'anon reads the read model and cannot write it';
  END IF;
  IF (SELECT count(*) FROM cron.job WHERE jobname = 'refresh-auction-calendar' AND schedule = '7,37 * * * *'
        AND command LIKE '%statement_timeout = ''5min''%' AND command LIKE '%REFRESH MATERIALIZED VIEW CONCURRENTLY public.mv_auction_calendar_lots') <> 1 THEN
    RAISE EXCEPTION 'The read model''s refresh job must be scheduled once';
  END IF;
  RAISE NOTICE 'PASS: read model keeps anon output (base, roster, paging), live priors, permissions, public-only lots, one refresh job';
END $$;
REFRESH MATERIALIZED VIEW CONCURRENTLY public.mv_auction_calendar_lots;

-- 20261016170000: each sale carries the census meta's prior_sale (the series' previous sale, from the house's index), or
-- null; nothing else in the output changes.
UPDATE public.source_census SET raw_response = jsonb_set(jsonb_set(raw_response, '{sales,synthetic-sale}',
  '{"prior_sale": {"sale_key": "synthetic-2025", "lots": 12, "vehicle_lots": 10, "sold": 7, "median_price": 30000}}'::jsonb),
  '{sales,unlanded-sale,prior_sale}', '{"sale_key": "unlanded-2025", "lots": 25, "vehicle_lots": 20, "sold": 15}'::jsonb);
SET ROLE anon;
CREATE TEMP TABLE prior_sale_before AS
  SELECT public.auction_calendar_read(200) AS base, public.auction_calendar_read(200, 'gooding', 'synthetic-sale') AS roster;
RESET ROLE;
\ir ../migrations/20261016170000_auction_calendar_prior_sale.sql
\ir ../migrations/20261016170000_auction_calendar_prior_sale.sql
SET ROLE anon;
CREATE TEMP TABLE prior_sale_after AS
  SELECT public.auction_calendar_read(200) AS base, public.auction_calendar_read(200, 'gooding', 'synthetic-sale') AS roster;
RESET ROLE;
DO $$
DECLARE vb record; va record;
BEGIN
  SELECT * INTO vb FROM prior_sale_before; SELECT * INTO va FROM prior_sale_after;
  IF (SELECT s->'prior_sale' FROM jsonb_array_elements(va.base->'sales') s WHERE s->>'sale_key' = 'synthetic-sale')
       IS DISTINCT FROM '{"sale_key": "synthetic-2025", "lots": 12, "vehicle_lots": 10, "sold": 7, "median_price": 30000}'::jsonb
     OR (SELECT s#>>'{prior_sale,sale_key}' FROM jsonb_array_elements(va.base->'sales') s WHERE s->>'sale_key' = 'unlanded-sale')
       IS DISTINCT FROM 'unlanded-2025' THEN
    RAISE EXCEPTION 'Each sale must carry its census prior_sale: %', va.base->'sales';
  END IF;
  IF (vb.base - 'as_of' - 'sales') IS DISTINCT FROM (va.base - 'as_of' - 'sales')
     OR (vb.roster - 'as_of' - 'sales') IS DISTINCT FROM (va.roster - 'as_of' - 'sales')
     OR (SELECT jsonb_agg(s ORDER BY s->>'sale_key') FROM jsonb_array_elements(vb.base->'sales') s)
        IS DISTINCT FROM (SELECT jsonb_agg(s - 'prior_sale' ORDER BY s->>'sale_key') FROM jsonb_array_elements(va.base->'sales') s) THEN
    RAISE EXCEPTION 'prior_sale must be the only change';
  END IF;
  IF EXISTS (SELECT 1 FROM reader_permissions b CROSS JOIN pg_proc a
    WHERE a.oid = b.oid
      AND (a.proowner, a.proacl, a.prosecdef, a.proconfig, a.provolatile)
          IS DISTINCT FROM (b.proowner, b.proacl, b.prosecdef, b.proconfig, b.provolatile)) THEN
    RAISE EXCEPTION 'Reader permissions, owner or execution properties changed';
  END IF;
  RAISE NOTICE 'PASS: each sale carries its census prior_sale; nothing else changed; permissions kept';
END $$;

-- 20261016275000: a house's lots and its listed count join on one key whatever the writer's spelling. Broad Arrow's
-- events carry broad_arrow and its census the slug broad-arrow (production, 2026-10-15 18:37Z): one sale, with its lots
-- and its listed count, and its roster opens under either spelling. Other sales are unchanged.
-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in this disposable dm_refinement_* PG17 database, never production.
\ir ../migrations/20261016150000_market_venue_label.sql
INSERT INTO public.observation_sources VALUES (md5('ba-source')::uuid, 'broad-arrow');
INSERT INTO public.source_census VALUES
  (md5('ba-source')::uuid, now() - interval '1 hour', 'house_roster_facet', '{"ba-sale": 3}'::jsonb,
   jsonb_build_object('sales', jsonb_build_object('ba-sale', jsonb_build_object(
     'name', 'Arrow sale', 'starts_on', (current_date + 15)::text, 'ends_on', (current_date + 15)::text))));
INSERT INTO public.vehicles(id, is_public, deleted_at, year, make, model)
SELECT md5('ba-' || n)::uuid, true, NULL, 1990 + n, 'Synthetic', 'Arrow ' || n FROM generate_series(1, 3) n;
INSERT INTO public.vehicle_events(id, vehicle_id, source_platform, source_url, event_status, ended_at, created_at, updated_at, metadata)
SELECT md5('ba-event-' || n)::uuid, md5('ba-' || n)::uuid, 'broad_arrow', 'https://example.test/ba-' || n, 'upcoming',
       date_trunc('day', now()) + interval '15 days', now() - interval '1 day', now() - interval '1 hour',
       jsonb_build_object('sale_key', 'ba-sale', 'auction_name', 'Arrow sale', 'lot_number', n::text)
FROM generate_series(1, 3) n;
REFRESH MATERIALIZED VIEW public.mv_auction_calendar_lots;
SET ROLE anon;
CREATE TEMP TABLE house_key_before AS SELECT public.auction_calendar_read(200) AS base;
RESET ROLE;
\ir ../migrations/20261016275000_auction_calendar_house_key.sql
\ir ../migrations/20261016275000_auction_calendar_house_key.sql
SET ROLE anon;
CREATE TEMP TABLE house_key_after AS
  SELECT public.auction_calendar_read(200) AS base,
         public.auction_calendar_read(200, 'broad-arrow', 'ba-sale') AS by_slug,
         public.auction_calendar_read(200, 'broad_arrow', 'ba-sale') AS by_platform;
RESET ROLE;
DO $$
DECLARE vb jsonb; va record;
BEGIN
  SELECT base INTO vb FROM house_key_before; SELECT * INTO va FROM house_key_after;
  IF (SELECT count(*) FROM jsonb_array_elements(vb->'sales') s WHERE s->>'sale_key' = 'ba-sale') <> 2 THEN
    RAISE EXCEPTION 'Baseline must reproduce the split sale: %', vb->'sales';
  END IF;
  IF (SELECT count(*) FROM jsonb_array_elements(va.base->'sales') s WHERE s->>'sale_key' = 'ba-sale') <> 1
     OR (SELECT s->>'lots' FROM jsonb_array_elements(va.base->'sales') s WHERE s->>'sale_key' = 'ba-sale') <> '3'
     OR (SELECT s->>'lots_listed' FROM jsonb_array_elements(va.base->'sales') s WHERE s->>'sale_key' = 'ba-sale') <> '3'
     OR (SELECT jsonb_array_length(s->'run_days') FROM jsonb_array_elements(va.base->'sales') s WHERE s->>'sale_key' = 'ba-sale') <> 1 THEN
    RAISE EXCEPTION 'One Broad Arrow sale with its lots, listed count and run day: %', va.base->'sales';
  END IF;
  IF va.by_slug#>>'{roster,lots}' <> '3' OR jsonb_array_length(va.by_slug#>'{roster,rows}') <> 3
     OR va.by_platform#>>'{roster,lots}' <> '3' OR jsonb_array_length(va.by_platform#>'{roster,rows}') <> 3 THEN
    RAISE EXCEPTION 'The roster opens under either spelling: % %', va.by_slug->'roster', va.by_platform->'roster';
  END IF;
  IF (SELECT jsonb_agg(s ORDER BY s->>'sale_key') FROM jsonb_array_elements(vb->'sales') s WHERE s->>'sale_key' <> 'ba-sale')
     IS DISTINCT FROM (SELECT jsonb_agg(s ORDER BY s->>'sale_key') FROM jsonb_array_elements(va.base->'sales') s WHERE s->>'sale_key' <> 'ba-sale')
     OR va.base#>>'{population,houses}' <> '2' THEN
    RAISE EXCEPTION 'Other sales unchanged and Broad Arrow counted as one house: %', va.base->'population';
  END IF;
  IF EXISTS (SELECT 1 FROM reader_permissions b CROSS JOIN pg_proc a
    WHERE a.oid = b.oid
      AND (a.proowner, a.proacl, a.prosecdef, a.proconfig, a.provolatile)
          IS DISTINCT FROM (b.proowner, b.proacl, b.prosecdef, b.proconfig, b.provolatile)) THEN
    RAISE EXCEPTION 'Reader permissions, owner or execution properties changed';
  END IF;
  RAISE NOTICE 'PASS: one house key joins lots and listed counts across spellings; roster opens under either; others unchanged';
END $$;

-- Synthetic rows only, in the disposable database required at the top of this file.
ALTER TABLE public.observation_sources ADD COLUMN species text DEFAULT 'block_house';
ALTER TABLE public.source_census ADD COLUMN id uuid DEFAULT gen_random_uuid();
ALTER TABLE public.source_census
  ADD COLUMN universe_total integer, ADD COLUMN universe_active integer, ADD COLUMN universe_historical integer,
  ADD COLUMN census_confidence numeric, ADD COLUMN census_url text, ADD COLUMN by_year jsonb, ADD COLUMN by_make jsonb,
  ADD COLUMN next_census_at timestamptz;
CREATE TABLE public.organizations(id uuid PRIMARY KEY,business_name text,is_public boolean,is_active boolean);
ALTER TABLE public.organizations ENABLE ROW LEVEL SECURITY;
CREATE POLICY public_organizations ON public.organizations FOR SELECT TO anon USING(is_public AND is_active);
GRANT SELECT ON public.organizations TO anon;
CREATE TABLE public.listing_feeds(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),source_slug text,display_name text,
  feed_url text UNIQUE,feed_type text,search_criteria jsonb,enabled boolean,poll_interval_minutes integer,
  last_polled_at timestamptz,last_error text);
CREATE TABLE public.vehicle_observations(id uuid PRIMARY KEY,vehicle_id uuid,source_id uuid,source_url text,
  kind text,is_superseded boolean DEFAULT false,structured_data jsonb,observed_at timestamptz,ingested_at timestamptz DEFAULT now());
ALTER TABLE public.vehicle_observations ADD COLUMN source_vehicle_event_id uuid;
CREATE INDEX idx_vehicle_observations_source_vehicle_event ON public.vehicle_observations(source_vehicle_event_id);
ALTER TABLE public.vehicle_events ADD COLUMN source_listing_id text;
CREATE TABLE public.superseded_rows(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),source_table text,row_id uuid,
  row_data jsonb,asserted_by text,source jsonb,reason text,superseded_at timestamptz DEFAULT now(),restored_at timestamptz);
CREATE TABLE public.bat_bids(id uuid PRIMARY KEY,bat_listing_id uuid);
CREATE TABLE public.hammer_predictions(id uuid PRIMARY KEY,external_listing_id uuid);
CREATE TABLE public.auction_events(id uuid PRIMARY KEY,vehicle_id uuid,source_url text);
CREATE TABLE public.listing_page_snapshots(id uuid PRIMARY KEY,listing_url text,http_status integer);
\ir ../migrations/20261016250000_supersede_vehicle_event_episode_conceptcarz_floor2.sql
\ir ../migrations/20261025141000_supersede_repoint.sql
INSERT INTO public.organizations VALUES ('07fbc081-986c-43bc-ab9d-df24c24e513b','McCormick''s Auto Auctions',true,true);
INSERT INTO public.observation_sources VALUES ('006f01c3-e5fb-44f5-ab40-e55b0654de1c','mccormicks','block_house');
\ir ../migrations/20261110170440_mccormick_live_inventory.sql
\ir ../migrations/20261110170440_mccormick_live_inventory.sql
INSERT INTO public.source_census(source_id,census_at,census_method,by_category,raw_response)
SELECT '006f01c3-e5fb-44f5-ab40-e55b0654de1c',now(),'house_roster_facet','{"mccormicks-91":4,"mccormicks-92":null,"mccormicks-90":1}',
  jsonb_build_object('method','mccormick_live_v1','organization_id','07fbc081-986c-43bc-ab9d-df24c24e513b',
    'private_extra','must not escape','sales',jsonb_build_object(
      'mccormicks-91',jsonb_build_object('sale_key','mccormicks-91','name','Synthetic current sale',
        'starts_on',current_date+10,'ends_on',current_date+12,'location','Synthetic venue',
        'source_url','https://www.classic-carauction.com/Auction-91','lots_listed',4),
      'mccormicks-92',jsonb_build_object('sale_key','mccormicks-92','name','Synthetic future sale',
        'starts_on',current_date+90,'ends_on',current_date+92,'location','Synthetic venue',
        'source_url','https://www.classic-carauction.com/news_stories.cfm?newsid=1','lots_listed',NULL),
      'mccormicks-90',jsonb_build_object('sale_key','mccormicks-90','name','Ended sale',
        'starts_on',current_date-4,'ends_on',current_date-2,'source_url','https://www.classic-carauction.com/Auction-90','lots_listed',1)),
    'inventory',(SELECT jsonb_agg(jsonb_build_object('native_id',n::text,'source_url','https://www.classic-carauction.com/auction-cars?auctionid='||n,
      'inventory_kind','auction','sale_key','mccormicks-91','title','1970 Synthetic Dated','year',1970,'make','Synthetic','model','Dated',
      'source_status','scheduled','lot_number',n::text)) FROM generate_series(1,4) n));
INSERT INTO public.vehicle_observations(id,vehicle_id,source_id,source_url,kind,structured_data,observed_at)
SELECT md5('mcc-native-'||n)::uuid,md5(CASE n WHEN 1 THEN 'dated' WHEN 2 THEN 'private' WHEN 3 THEN 'deleted' ELSE 'road-art' END)::uuid,
  '006f01c3-e5fb-44f5-ab40-e55b0654de1c',CASE WHEN n=1 THEN 'https://www.classic-carauction.com/auction-cars'
    ELSE 'https://www.classic-carauction.com/auction-cars?auctionid='||n END,
  'listing',jsonb_build_object('source_id',n::text,'title','1970 Synthetic Dated')
    ||CASE WHEN n=1 THEN '{"evidence_scope":"catalog_row","parser":"mccormick_catalog_v1"}'::jsonb ELSE '{}'::jsonb END,
  now() FROM generate_series(1,4) n;
SET ROLE anon;
CREATE TEMP TABLE mccormick_public AS SELECT public.organization_source_inventory_read('07fbc081-986c-43bc-ab9d-df24c24e513b') body;
CREATE TEMP TABLE mccormick_calendar AS SELECT public.auction_calendar_read(200) body;
RESET ROLE;
DO $$ DECLARE r jsonb; c jsonb; BEGIN
  SELECT body INTO r FROM mccormick_public; SELECT body INTO c FROM mccormick_calendar;
  IF jsonb_array_length(r->'sales')<>2 OR jsonb_array_length(r->'inventory')<>4 THEN RAISE EXCEPTION 'Schedule/current catalog missing: %',r; END IF;
  IF (SELECT count(*) FROM jsonb_array_elements(r->'inventory') a WHERE a->>'vehicle_id' IS NOT NULL)<>1
    OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r->'inventory') a WHERE a->>'native_id'='1' AND a->>'vehicle_id'=md5('dated')::uuid::text)
    THEN RAISE EXCEPTION 'Private/deleted/nonvehicle parent exposed or public link lost: %',r; END IF;
  IF r::text LIKE '%must not escape%' OR has_table_privilege('anon','public.source_census','SELECT')
    OR has_table_privilege('anon','public.vehicle_observations','SELECT') THEN RAISE EXCEPTION 'Protected source data escaped'; END IF;
  IF (SELECT a->'lots_listed' FROM jsonb_array_elements(c->'sales') a WHERE a->>'sale_key'='mccormicks-92') IS DISTINCT FROM 'null'::jsonb
    OR EXISTS (SELECT 1 FROM jsonb_array_elements(c->'sales') a WHERE a->>'sale_key'='mccormicks-90')
    OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(c->'sales') a WHERE a->>'sale_key'='mccormicks-91' AND a->>'location'='Synthetic venue'
      AND a->>'source_url'='https://www.classic-carauction.com/Auction-91') THEN RAISE EXCEPTION 'Calendar future/ended/source semantics wrong: %',c; END IF;
END $$;
-- A newer unbound witness must remove the old public parent link; no reassignment.
INSERT INTO public.vehicle_observations(id,source_id,source_url,kind,structured_data,observed_at)
VALUES (md5('mcc-unbound')::uuid,'006f01c3-e5fb-44f5-ab40-e55b0654de1c','https://www.classic-carauction.com/auction-cars?auctionid=1',
  'listing','{"source_id":"1","title":"1970 Synthetic Dated"}',now()+interval '1 second');
UPDATE public.listing_feeds SET last_error='private diagnostic must not escape',last_polled_at=now();
SET ROLE anon;
DO $$ DECLARE r jsonb; BEGIN
  r:=public.organization_source_inventory_read('07fbc081-986c-43bc-ab9d-df24c24e513b');
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(r->'inventory') a WHERE a->>'vehicle_id' IS NOT NULL)
    OR (r->>'refresh_failed')::boolean IS NOT TRUE OR r::text LIKE '%private diagnostic%'
    OR jsonb_array_length(r->'inventory')<>4 THEN RAISE EXCEPTION 'Unbound/failure preservation failed: %',r; END IF;
END $$;
RESET ROLE;
UPDATE public.organizations SET is_public=false;
SET ROLE anon;
DO $$ BEGIN IF public.organization_source_inventory_read('07fbc081-986c-43bc-ab9d-df24c24e513b') IS NOT NULL THEN
  RAISE EXCEPTION 'Private organization exposed'; END IF; END $$;
RESET ROLE;

-- The complete native roster is admitted by the existing census writer, not
-- by the poller issuing raw measurement inserts. Anonymous callers cannot use it.
GRANT SELECT ON public.observation_sources,public.source_census TO service_role;
GRANT INSERT ON public.source_census TO service_role;
DO $$ BEGIN
  IF has_function_privilege('anon','public.record_census(text,integer,integer,text,numeric,text,jsonb,jsonb,jsonb,jsonb,timestamptz)','EXECUTE')
    THEN RAISE EXCEPTION 'Anonymous census writes allowed'; END IF;
END $$;
SET ROLE service_role;
SELECT public.record_census('mccormicks',1,1,'house_roster_facet',1,
  'https://www.classic-carauction.com/Home','{}','{}',
  '{"method":"mccormick_live_v1","inventory":[{"native_id":"synthetic"}]}',
  '{"mccormicks-91":1,"mccormicks-92":null}',now());
RESET ROLE;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.source_census WHERE universe_total=1 AND universe_active=1
    AND by_category='{"mccormicks-91":1,"mccormicks-92":null}'::jsonb
    AND next_census_at=census_at+interval '15 minutes') THEN
    RAISE EXCEPTION 'Native census writer dropped coverage, unknown count or revisit clock';
  END IF;
END $$;

-- A changed future run day uses the actual supersession owner and keeps its
-- before-image. Missing census/capture/binding proof still refuses future dates.
UPDATE public.organizations SET is_public=true;
UPDATE public.vehicle_observations SET is_superseded=true WHERE id=md5('mcc-unbound')::uuid;
INSERT INTO public.listing_page_snapshots VALUES
  (md5('mcc-catalog')::uuid,'https://www.classic-carauction.com/auction-cars',200);
INSERT INTO public.vehicle_events(id,vehicle_id,source_platform,source_listing_id,source_url,event_status,ended_at,metadata)
VALUES(md5('mcc-reschedule')::uuid,md5('dated')::uuid,'mccormicks','mccormicks-91:1',
  'https://www.classic-carauction.com/auction-cars?auctionid=1','upcoming',
  (current_date+10)::timestamp AT TIME ZONE 'UTC'+interval '12 hours',
  '{"native_id":"1","sale_key":"mccormicks-91","projection_method":"mccormick_live_v1"}');
SET statement_timeout='8s';
DO $$ DECLARE payload jsonb; cid uuid; result jsonb; proof jsonb; old_clock timestamptz; new_clock timestamptz; BEGIN
  SELECT raw_response INTO payload FROM public.source_census WHERE jsonb_array_length(raw_response->'inventory')=4 LIMIT 1;
  payload:=jsonb_set(payload,'{inventory,0,run_on}',to_jsonb((current_date+11)::text));
  payload:=payload||jsonb_build_object('captures',jsonb_build_array(jsonb_build_object(
    'snapshot_id',md5('mcc-catalog')::uuid,'url','https://www.classic-carauction.com/auction-cars')));
  cid:=public.record_census('mccormicks',4,4,'house_roster_facet',1,'https://www.classic-carauction.com/Home',
    '{}','{}',payload,'{"mccormicks-91":4,"mccormicks-92":null}',now());
  old_clock:=(current_date+10)::timestamp AT TIME ZONE 'UTC'+interval '12 hours';
  new_clock:=(current_date+11)::timestamp AT TIME ZONE 'UTC'+interval '12 hours';
  proof:=jsonb_build_object('type','mccormick_scheduled_catalog_day','ref','https://www.classic-carauction.com/auction-cars?auctionid=1',
    'snapshot_id',md5('mcc-catalog')::uuid,'census_id',cid,'basis','scheduled_run_day');
  BEGIN
    PERFORM public.supersede_vehicle_event_episode(md5('mcc-reschedule')::uuid,
      jsonb_build_object('ended_at',jsonb_build_object('expected',old_clock,'value',new_clock,'precision','day')),
      proof-'census_id','A publisher moved the scheduled lot to a different day.');
    RAISE EXCEPTION 'missing census proof accepted';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT LIKE '%must be a finite instant, not in the future%' THEN RAISE; END IF;
  END;
  BEGIN
    PERFORM public.supersede_vehicle_event_episode(md5('mcc-reschedule')::uuid,
      jsonb_build_object('ended_at',jsonb_build_object('expected',old_clock,'value',new_clock)),
      proof,'A scheduled correction without day precision must not be accepted.');
    RAISE EXCEPTION 'missing day precision accepted';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM NOT LIKE '%must be a finite instant, not in the future%' THEN RAISE; END IF;
  END;
  result:=public.supersede_vehicle_event_episode(md5('mcc-reschedule')::uuid,
    jsonb_build_object('ended_at',jsonb_build_object('expected',old_clock,'value',new_clock,'precision','day')),
    proof,'The complete publisher catalog and schedule agree on the changed run day.');
  IF result->>'status'<>'superseded' OR NOT EXISTS (SELECT 1 FROM public.vehicle_events
      WHERE id=(result->>'replacement_event_id')::uuid AND ended_at=new_clock)
    OR NOT EXISTS (SELECT 1 FROM public.superseded_rows WHERE row_id=md5('mcc-reschedule')::uuid
      AND (row_data->>'ended_at')::timestamptz=old_clock) THEN
    RAISE EXCEPTION 'Changed run day not corrected with retained before-image: %',result;
  END IF;
END $$;

-- Exercise the price and status correction against this same episode writer.
\ir fixtures/cab_cancelled_episode.sql
\ir fixtures/cab_cancelled_price_repair.sql

-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_comps_sales_first -f this-file.sql
-- ALLOW_RAW_TESTIMONY_WRITE: every row below is generated in an empty throwaway database; the first block refuses any other.
-- Proves 20261220210500_comps_sales_before_cars.sql: the typed get_comps_scored_ungated gives the same rows in the same
-- order as the definition it replaces (20261217150000, applied here from its own file and kept under another name), over
-- generated cars that meet every exclusion the reader applies. Sale dates are distinct, so the order is fixed.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%'
    OR current_setting('server_version_num')::int / 10000 <> 17
    OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable PG17 database';
  END IF;
END $$;
SET TimeZone = 'UTC';
DO $$ DECLARE r text; BEGIN
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated', 'service_role'] LOOP
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I NOLOGIN', r); END IF;
  END LOOP;
END $$;

CREATE TYPE public.price_basis_t AS ENUM ('hammer', 'gross_incl_premium', 'net_to_owner', 'unknown');
CREATE TYPE public.lot_class_t AS ENUM ('car', 'motorcycle', 'boat');
CREATE TYPE public.sale_outcome_t AS ENUM ('sold', 'bid_to', 'no_sale', 'withdrawn', 'unknown');
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, make text, model text, year integer, vin text, color text, mileage integer,
  transmission text, drivetrain text, body_style text, is_public boolean DEFAULT true, deleted_at timestamptz, trim text,
  primary_image_url text, engine_type text, location text, listing_kind text);
CREATE TABLE public.auction_events (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES public.vehicles(id), source text, source_url text,
  auction_end_date timestamptz, outcome text, raw_data jsonb, currency_code text, hammer_price numeric, gross_price numeric,
  net_to_owner numeric, duplicate_of uuid);
CREATE VIEW public.auction_events_canonical AS SELECT * FROM public.auction_events WHERE duplicate_of IS NULL;
CREATE TABLE public.vehicle_events (id uuid PRIMARY KEY, vehicle_id uuid REFERENCES public.vehicles(id), source_platform text, source_url text, event_status text,
  ended_at timestamptz, sold_at timestamptz, hammer_price numeric, gross_price numeric, net_to_owner numeric,
  price_verification text, source_suspect text[], sale_outcome public.sale_outcome_t);
CREATE TABLE public.vehicle_lot_class (vehicle_id uuid REFERENCES public.vehicles(id), lot_class public.lot_class_t, retired_at timestamptz);
CREATE TABLE public.record_quarantine (tbl text, row_id uuid, released_at timestamptz);
CREATE TABLE public.low_trust (event_id uuid PRIMARY KEY);
CREATE INDEX ON public.vehicles (lower(make), year);
CREATE INDEX ON public.auction_events (vehicle_id);
CREATE INDEX ON public.vehicle_events (vehicle_id);
CREATE INDEX ON public.vehicle_lot_class (vehicle_id);
CREATE UNIQUE INDEX ON public.record_quarantine (tbl, row_id) WHERE released_at IS NULL;

-- Short stand-ins for the helpers the reader calls, the same for both versions.
CREATE FUNCTION public.lot_class_of(p uuid) RETURNS public.lot_class_t LANGUAGE sql STABLE AS
$$ select coalesce((select lc.lot_class from public.vehicle_lot_class lc where lc.vehicle_id = p and lc.retired_at is null), 'car'::public.lot_class_t) $$;
CREATE FUNCTION public.model_spelling_key(p text) RETURNS text LANGUAGE sql IMMUTABLE AS
$$ select regexp_replace(lower(btrim(coalesce(p, ''))), '[^a-z0-9]+', '', 'g') $$;
CREATE FUNCTION public.auction_event_typed_not_sold(p_vehicle_id uuid, p_url text) RETURNS boolean LANGUAGE sql STABLE AS
$$ select p_url is not null and exists (select 1 from public.vehicle_events ve where ve.vehicle_id = p_vehicle_id
   and rtrim(ve.source_url,'/') = rtrim(p_url,'/') and ve.sale_outcome is not null and ve.sale_outcome not in ('sold','unknown')) $$;
CREATE FUNCTION public.vehicle_event_comp_excluded(p_event_id uuid, p_suspect text[]) RETURNS boolean LANGUAGE sql STABLE AS
$$ select coalesce('source_platform' = any(p_suspect), false) $$;
CREATE FUNCTION public.vehicle_event_low_trust(p_event_id uuid) RETURNS boolean LANGUAGE sql STABLE AS
$$ select exists (select 1 from public.low_trust t where t.event_id = p_event_id) $$;
CREATE FUNCTION public.event_resolved_platform(p_event_id uuid, p_suspect text[]) RETURNS text LANGUAGE sql STABLE AS
$$ select case when 'price' = any(p_suspect) then 'resolved' end $$;
CREATE FUNCTION public.fx_usd_rate(p_currency text, p_on date) RETURNS TABLE(rate numeric, rate_date date, source text, source_url text)
  LANGUAGE sql STABLE AS $$ select case upper(p_currency) when 'USD' then 1 else 1.25 end::numeric, p_on, 'test'::text, null::text where upper(p_currency) in ('USD', 'GBP') $$;
CREATE FUNCTION public.classify_transmission(t text) RETURNS text LANGUAGE sql IMMUTABLE AS $$ select lower(t) $$;
CREATE FUNCTION public.classify_drivetrain(t text) RETURNS text LANGUAGE sql IMMUTABLE AS $$ select upper(t) $$;
CREATE FUNCTION public.extract_cylinder_count(t text) RETURNS integer LANGUAGE sql IMMUTABLE AS $$ select substring(t from '\d+')::int $$;
CREATE FUNCTION public.extract_engine_config(t text) RETURNS text LANGUAGE sql IMMUTABLE AS $$ select left(t, 1) $$;

-- Two empty overloads so the earlier migration's own guard passes; it then writes both real definitions.
CREATE FUNCTION public.get_comps_scored_ungated(p_make text, p_model text DEFAULT NULL::text, p_year integer DEFAULT NULL::integer, p_year_range integer DEFAULT 5, p_engine_type text DEFAULT NULL::text, p_transmission text DEFAULT NULL::text, p_drivetrain text DEFAULT NULL::text, p_mileage integer DEFAULT NULL::integer, p_trim text DEFAULT NULL::text, p_body_style text DEFAULT NULL::text, p_min_price numeric DEFAULT NULL::numeric, p_max_price numeric DEFAULT NULL::numeric, p_exclude_vehicle_id uuid DEFAULT NULL::uuid, p_limit integer DEFAULT 20)
 RETURNS TABLE(vehicle_id uuid, yr integer, mk text, mdl text, tr text, vi text, sale_price numeric, miles integer, clr text, image_url text, loc text, listing_url text, platform text, sold_date timestamp with time zone, source_type text, similarity_score numeric, score_breakdown jsonb, sale_price_native numeric, currency_code text, fx_rate numeric, fx_rate_date date, fx_source text)
 LANGUAGE plpgsql STABLE AS $$ BEGIN RETURN; END $$;
CREATE FUNCTION public.get_comps_scored_ungated(p_basis public.price_basis_t, p_make text, p_model text DEFAULT NULL::text, p_year integer DEFAULT NULL::integer, p_year_range integer DEFAULT 5, p_engine_type text DEFAULT NULL::text, p_transmission text DEFAULT NULL::text, p_drivetrain text DEFAULT NULL::text, p_mileage integer DEFAULT NULL::integer, p_trim text DEFAULT NULL::text, p_body_style text DEFAULT NULL::text, p_min_price numeric DEFAULT NULL::numeric, p_max_price numeric DEFAULT NULL::numeric, p_exclude_vehicle_id uuid DEFAULT NULL::uuid, p_limit integer DEFAULT 20)
 RETURNS TABLE(vehicle_id uuid, yr integer, mk text, mdl text, tr text, vi text, sale_price numeric, miles integer, clr text, image_url text, loc text, listing_url text, platform text, sold_date timestamp with time zone, source_type text, similarity_score numeric, score_breakdown jsonb, sale_price_native numeric, currency_code text, fx_rate numeric, fx_rate_date date, fx_source text, price_basis text)
 LANGUAGE plpgsql STABLE AS $$ BEGIN /* record_quarantine */ RETURN; END $$;
\ir ../migrations/20261217150000_comps_bounded_public_candidates.sql

DO $$ DECLARE d text; BEGIN
  SELECT pg_get_functiondef(p.oid) INTO d FROM pg_proc p
   WHERE p.proname = 'get_comps_scored_ungated' AND pg_get_function_identity_arguments(p.oid) LIKE 'p_basis%';
  EXECUTE replace(d, 'FUNCTION public.get_comps_scored_ungated(', 'FUNCTION public.comps_before(');
END $$;
\ir ../migrations/20261220210500_comps_sales_before_cars.sql
\ir ../migrations/20261220210500_comps_sales_before_cars.sql
SET statement_timeout = 0;

DO $$ BEGIN
  IF (SELECT count(DISTINCT md5(prosrc)) FROM pg_proc WHERE proname = 'comps_before'
        OR (proname = 'get_comps_scored_ungated' AND pg_get_function_identity_arguments(oid) LIKE 'p_basis%')) <> 2 THEN
    RAISE EXCEPTION 'the two versions under comparison are the same body';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_proc a JOIN pg_proc b ON b.proname = 'comps_before'
              WHERE a.proname = 'get_comps_scored_ungated' AND pg_get_function_identity_arguments(a.oid) LIKE 'p_basis%'
                AND (a.prosecdef, a.provolatile, a.proconfig) IS DISTINCT FROM (b.prosecdef, b.provolatile, b.proconfig)) THEN
    RAISE EXCEPTION 'security, volatility or settings changed';
  END IF;
END $$;

-- 6,000 cars, 9,000 auction rows, 9,000 vehicle_events rows.
SELECT setseed(0.42);
INSERT INTO public.vehicles
SELECT md5('v' || g)::uuid, (ARRAY['Ford', 'FORD', 'Chevrolet'])[1 + g % 3],
  (ARRAY['Mustang', 'Mustang Fastback', 'mustang', 'C-10', 'C10', 'Bronco', 'Nova SS'])[1 + (random() * 6)::int],
  1964 + (random() * 10)::int, 'VIN' || g, 'red', (random() * 100000)::int, (ARRAY['manual', 'automatic', NULL])[1 + g % 3],
  (ARRAY['rwd', '4wd', NULL])[1 + g % 3], (ARRAY['coupe', 'convertible', NULL])[1 + g % 3], random() > 0.1,
  CASE WHEN random() < 0.05 THEN now() END, (ARRAY['GT', 'Base', NULL])[1 + g % 3], 'img' || g, (ARRAY['V8', 'I6', NULL])[1 + g % 3],
  'here', CASE WHEN random() < 0.05 THEN 'non_vehicle_item' END
FROM generate_series(1, 6000) g;
INSERT INTO public.auction_events (vehicle_id, source, source_url, auction_end_date, outcome, raw_data, currency_code, hammer_price, gross_price, net_to_owner, duplicate_of)
SELECT md5('v' || (1 + (random() * 2999)::int))::uuid, 'bat', 'https://x.test/lot/' || g, timestamptz '2020-01-01' + g * interval '1 minute',
  (ARRAY['sold', 'sold', 'sold', 'reserve_not_met'])[1 + g % 4], CASE WHEN random() < 0.1 THEN '{"duplicate_of": "x"}'::jsonb END,
  (ARRAY['USD', 'GBP', 'XXX', NULL])[1 + (random() * 3)::int], CASE WHEN random() < 0.9 THEN 1000 + g END,
  CASE WHEN random() < 0.8 THEN 1100 + g END, CASE WHEN random() < 0.5 THEN 900 + g END, CASE WHEN random() < 0.1 THEN gen_random_uuid() END
FROM generate_series(1, 9000) g;
INSERT INTO public.vehicle_events
SELECT md5('e' || g)::uuid, md5('v' || (1 + (random() * 5999)::int))::uuid, 'mecum', 'https://y.test/' || g,
  (ARRAY['sold', 'sold', 'sold', 'active'])[1 + g % 4], timestamptz '2021-01-01' + g * interval '1 minute',
  CASE WHEN random() < 0.5 THEN timestamptz '2022-01-01' + g * interval '1 minute' END,
  CASE WHEN random() < 0.9 THEN 2000 + g END, CASE WHEN random() < 0.8 THEN 2100 + g END, CASE WHEN random() < 0.5 THEN 1900 + g END,
  (ARRAY['verified', 'unverified', 'contradicted', NULL, NULL, NULL])[1 + (random() * 5)::int],
  CASE WHEN random() < 0.1 THEN ARRAY['source_platform'] WHEN random() < 0.1 THEN ARRAY['price'] END,
  (ARRAY['sold', 'bid_to', NULL, NULL, 'unknown'])[1 + (random() * 4)::int]::public.sale_outcome_t
FROM generate_series(1, 9000) g;
-- some auction rows whose own listing is typed not sold
UPDATE public.vehicle_events ve SET source_url = a.source_url || '/', sale_outcome = 'no_sale'
  FROM (SELECT DISTINCT ON (vehicle_id) vehicle_id, source_url FROM public.auction_events ORDER BY vehicle_id, source_url) a
 WHERE a.vehicle_id = ve.vehicle_id AND get_byte(uuid_send(ve.id), 0) < 40;
INSERT INTO public.low_trust SELECT id FROM public.vehicle_events WHERE random() < 0.1;
INSERT INTO public.record_quarantine SELECT 'vehicle_events', id, CASE WHEN random() < 0.3 THEN now() END FROM public.vehicle_events WHERE random() < 0.15;
INSERT INTO public.record_quarantine SELECT 'vehicles', id, NULL FROM public.vehicles WHERE random() < 0.02;
INSERT INTO public.vehicle_lot_class SELECT id, 'motorcycle', CASE WHEN random() < 0.3 THEN now() END FROM public.vehicles WHERE random() < 0.05;
ANALYZE;

CREATE TEMP TABLE calls AS
SELECT row_number() OVER () AS n, b.basis::public.price_basis_t AS basis, c.*, l.lim, x.excl
FROM (VALUES ('hammer'), ('gross_incl_premium'), ('net_to_owner')) b(basis),
  (VALUES ('ford', 'Mustang', 1967, 2), ('Ford', 'C10', 1970, 5), ('Chevrolet', 'c-10', 1969, 1), ('Chevrolet', 'Nova', 1968, 3),
          ('FORD', NULL, 1966, 2), ('Ford', 'Bronco', NULL, 5), ('Ford', 'Mustang Fastback GT', 1968, 4), ('Nobody', 'None', 1970, 2)) c(mk, md, yr, rng),
  (VALUES (20), (60), (200)) l(lim),
  (VALUES (NULL::uuid), (md5('v3')::uuid), ((SELECT vehicle_id FROM public.vehicle_lot_class WHERE retired_at IS NULL ORDER BY 1 LIMIT 1))) x(excl);

-- p_few: one limit and no subject car, enough to see an exclusion lifted.
CREATE FUNCTION pg_temp.compare(p_few boolean) RETURNS TABLE(n_calls bigint, differ bigint, n_auctions bigint, n_events bigint, digest text) LANGUAGE sql AS $$
  WITH r AS MATERIALIZED (
    SELECT c.n,
      ARRAY(SELECT o::text FROM public.comps_before(c.basis, c.mk, c.md, c.yr, c.rng, 'V8', 'manual', 'rwd', 50000, 'GT', 'coupe', NULL, NULL, c.excl, c.lim) o) AS was,
      ARRAY(SELECT o::text FROM public.get_comps_scored_ungated(c.basis, c.mk, c.md, c.yr, c.rng, 'V8', 'manual', 'rwd', 50000, 'GT', 'coupe', NULL, NULL, c.excl, c.lim) o) AS now_
    FROM calls c WHERE NOT p_few OR (c.lim = 200 AND c.excl IS NULL))
  SELECT count(*), count(*) FILTER (WHERE was IS DISTINCT FROM now_),
    sum((SELECT count(*) FROM unnest(now_) e WHERE e LIKE '%,auction_event,%')),
    sum((SELECT count(*) FROM unnest(now_) e WHERE e LIKE '%,vehicle_event,%')),
    md5(string_agg(n || array_to_string(now_, '|'), '#' ORDER BY n))
  FROM r $$;

CREATE TEMP TABLE base AS SELECT * FROM pg_temp.compare(false);
SELECT n_calls, differ, n_auctions, n_events FROM base;
DO $$ DECLARE b record; BEGIN
  SELECT * INTO b FROM base;
  IF b.differ <> 0 THEN RAISE EXCEPTION '% of % calls differ between the two versions', b.differ, b.n_calls; END IF;
  IF b.n_calls < 200 OR b.n_auctions < 500 OR b.n_events < 500 THEN RAISE EXCEPTION 'too few rows to mean anything: %', b; END IF;
END $$;

-- Each exclusion must be met by these rows: lifting it changes the answer, and both versions still agree.
CREATE FUNCTION pg_temp.lifted(p_what text, p_sql text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE r record; v_before text;
BEGIN
  SELECT digest INTO v_before FROM pg_temp.compare(true);
  BEGIN
    EXECUTE p_sql;
    SELECT * INTO r FROM pg_temp.compare(true);
    IF r.differ <> 0 THEN RAISE EXCEPTION '%: % calls differ', p_what, r.differ; END IF;
    IF r.digest = v_before THEN RAISE EXCEPTION '%: no generated row met this exclusion', p_what; END IF;
    RAISE EXCEPTION USING ERRCODE = 'ZZ001';
  EXCEPTION WHEN SQLSTATE 'ZZ001' THEN NULL;  -- undo the change
  END;
  RETURN p_what || ': answer changes, versions agree';
END $$;
SELECT pg_temp.lifted(w, s) FROM (VALUES
  ('event quarantine', $q$UPDATE public.record_quarantine SET released_at = now() WHERE tbl = 'vehicle_events'$q$),
  ('vehicle quarantine', $q$UPDATE public.record_quarantine SET released_at = now() WHERE tbl = 'vehicles'$q$),
  ('low trust', $q$TRUNCATE public.low_trust$q$),
  ('suspect platform', $q$UPDATE public.vehicle_events SET source_suspect = NULL WHERE 'source_platform' = ANY (source_suspect)$q$),
  ('unverified price', $q$UPDATE public.vehicle_events SET price_verification = NULL$q$),
  ('event not sold', $q$UPDATE public.vehicle_events SET sale_outcome = NULL WHERE sale_outcome = 'bid_to'$q$),
  ('auction typed not sold', $q$UPDATE public.vehicle_events SET sale_outcome = 'sold', event_status = 'active' WHERE sale_outcome = 'no_sale'$q$),
  ('auction marked duplicate', $q$UPDATE public.auction_events SET raw_data = NULL$q$),
  ('auction merged away', $q$UPDATE public.auction_events SET duplicate_of = NULL$q$),
  ('a sold auction hides the event sale', $q$UPDATE public.auction_events SET outcome = 'reserve_not_met'$q$),
  ('private car', $q$UPDATE public.vehicles SET is_public = true$q$),
  ('deleted car', $q$UPDATE public.vehicles SET deleted_at = NULL$q$),
  ('lot class', $q$UPDATE public.vehicle_lot_class SET retired_at = now()$q$)
) t(w, s);
\echo 'ok: comps sales before cars'

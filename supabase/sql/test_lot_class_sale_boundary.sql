-- Contract for 20261222003000_lot_class_sale_boundary.
-- scripts/ci/run-db-contracts.sh test_lot_class_sale_boundary.sql
-- EMPTY DISPOSABLE PG17 ONLY; synthetic rows. Claims:
--   1. a donor car sold as a plain car before its first witnessed rebuild sale gets class_from = that sale's day, with the
--      witness cited (page_title from the saved page, or listing_url from the slug); its old row is retired and the
--      successor keeps the class, basis and cited phrase;
--   2. a car whose every dated sale is on or after its first witnessed sale, a car with no witnessed sale, and a car whose
--      only earlier sale has no date are left as they were (class_from null, original row active);
--   3. a second run and a second apply add nothing; a car of another class is never touched;
--   4. class_from cannot be set without its witness; the writer is closed to anon and authenticated;
--   5. both get_comps_scored_ungated overloads carry the boundary predicate on every sale path.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() !~ '^dm_refinement_' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty disposable dm_refinement_ database';
  END IF;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
CREATE FUNCTION pg_temp.uid(i int) RETURNS uuid LANGUAGE sql IMMUTABLE AS $$ SELECT lpad(i::text,32,'0')::uuid $$;
CREATE FUNCTION pg_temp.ok(what text, good boolean) RETURNS void LANGUAGE plpgsql AS $$
BEGIN IF good IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %', what; END IF; RAISE NOTICE 'ok: %', what; END $$;

-- As live after 20261221194000.
CREATE TYPE public.price_basis_t AS ENUM ('hammer','gross_incl_premium','net_to_owner');
CREATE TYPE public.lot_class_t AS ENUM ('car','motorcycle','minibike','kart','atv','boat','trailer','tractor','memorabilia',
  'wheels','engine','part','builder_rebuild');
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, make text);
CREATE TABLE public.vehicle_lot_class (
  vehicle_id uuid NOT NULL REFERENCES public.vehicles(id), run_id text NOT NULL, lot_class public.lot_class_t NOT NULL,
  basis text NOT NULL CHECK (basis IN ('typed_category','title','description','listing_url')), cited_phrase text NOT NULL,
  source_event_id uuid, source_field text, source_url text, set_at timestamptz NOT NULL DEFAULT now(), retired_at timestamptz,
  PRIMARY KEY (vehicle_id, run_id));
CREATE UNIQUE INDEX ON public.vehicle_lot_class (vehicle_id) WHERE retired_at IS NULL;
CREATE TABLE public.lot_class_builder_rule (builder text PRIMARY KEY, make text NOT NULL, candidate_word text NOT NULL,
  title_pattern text NOT NULL, description_pattern text NOT NULL, url_pattern text, evidence text NOT NULL);
INSERT INTO public.lot_class_builder_rule VALUES ('Singer', 'porsche', 'singer',
  '\m(reimagined( by)? singer|singer reimagined|by singer|singer dls|singer vehicle design)\M',
  '(modified by singer vehicle design|by singer vehicle design|reimagined by singer|singer reimagined)',
  '(by-singer|singer-dls|porsche-singer|singer-vehicle-design)', 'test');
CREATE TABLE public.auction_events (vehicle_id uuid REFERENCES public.vehicles(id), source_url text, outcome text, auction_end_date timestamptz);
CREATE TABLE public.vehicle_events (vehicle_id uuid REFERENCES public.vehicles(id), source_url text, event_status text, sold_at timestamptz, ended_at timestamptz);
CREATE TABLE public.listing_page_snapshots (listing_url text, html text, fetched_at timestamptz);

INSERT INTO public.vehicles VALUES (pg_temp.uid(1),'Porsche'), (pg_temp.uid(2),'Porsche'), (pg_temp.uid(3),'Porsche'),
  (pg_temp.uid(4),'Porsche'), (pg_temp.uid(5),'Porsche'), (pg_temp.uid(6),'Porsche');
INSERT INTO public.vehicle_lot_class (vehicle_id, run_id, lot_class, basis, cited_phrase, source_field) VALUES
  (pg_temp.uid(1), 'lot_class_builder_v1_20261221', 'builder_rebuild', 'title', 'by Singer', 'title'),
  (pg_temp.uid(2), 'lot_class_builder_v1_20261221', 'builder_rebuild', 'title', 'by Singer', 'title'),
  (pg_temp.uid(3), 'lot_class_builder_v1_20261221', 'builder_rebuild', 'title', 'by Singer', 'title'),
  (pg_temp.uid(4), 'lot_class_builder_v1_20261221', 'builder_rebuild', 'title', 'by Singer', 'title'),
  (pg_temp.uid(5), 'lot_class_builder_url_v1_20261221', 'builder_rebuild', 'listing_url', 'by-singer', 'listing_url'),
  (pg_temp.uid(6), 'earlier_run', 'motorcycle', 'title', 'motorcycle', 'title');
-- 1: the donor. 2019 as a plain car (no page), 2025 witnessed by its saved page title, 2026 by its slug.
INSERT INTO public.auction_events VALUES
  (pg_temp.uid(1), 'https://bringatrailer.com/listing/1991-porsche-911-carrera-4-11', 'sold', '2019-08-26 20:37Z'),
  (pg_temp.uid(1), 'https://bringatrailer.com/listing/1991-porsche-911-targa-singer', 'sold', '2025-08-11 20:00Z');
INSERT INTO public.vehicle_events VALUES
  (pg_temp.uid(1), 'https://bringatrailer.com/listing/1991-porsche-911-targa-singer/', 'sold', '2025-08-11 00:00Z', NULL),
  (pg_temp.uid(1), 'https://www.broadarrowauctions.com/vehicles/x/1991-porsche-911-targa-reimagined-by-singer', 'sold', '2026-03-06Z', NULL);
INSERT INTO public.listing_page_snapshots VALUES
  ('https://bringatrailer.com/listing/1991-porsche-911-targa-singer/', '<meta property="og:title" content="1991 Porsche 911 Carrera 4 Targa by Singer">', '2026-04-09Z'),
  ('https://bringatrailer.com/listing/1991-porsche-911-targa-singer/', NULL, '2026-04-10Z');
-- 2: one witnessed sale, nothing earlier. 3: no witnessed sale. 4: an undated earlier sale beside a witnessed one.
INSERT INTO public.auction_events VALUES
  (pg_temp.uid(2), 'https://bringatrailer.com/listing/1990-porsche-911-carrera-2-coupe-singer', 'sold', '2023-02-02Z'),
  (pg_temp.uid(2), 'https://www.mecum.com/lots/1/1990-porsche-911-by-singer', 'sold', '2023-02-02Z'),
  (pg_temp.uid(3), 'https://bringatrailer.com/listing/1991-porsche-911-carrera-2-coupe-49', 'sold', '2026-02-25Z'),
  (pg_temp.uid(3), 'https://bringatrailer.com/listing/1991-porsche-911-carrera-2-coupe-12', 'sold', '2020-01-01Z'),
  (pg_temp.uid(4), 'https://mecum.com/lots/1109017/1990-porsche-911-carrera-2-coupe-by-singer', 'sold', '2024-01-13Z');
INSERT INTO public.vehicle_events VALUES
  (pg_temp.uid(4), 'https://bringatrailer.com/listing/1990-porsche-911-reimagined-by-singer/', 'sold', NULL, NULL),
  (pg_temp.uid(5), 'https://www.mecum.com/lots/2/1990-porsche-911-by-singer', 'sold', '2026-05-15Z', NULL),
  (pg_temp.uid(6), 'https://example.com/a', 'sold', '2001-01-01Z', NULL),
  (pg_temp.uid(6), 'https://example.com/1999-porsche-by-singer', 'sold', '2002-01-01Z', NULL);

\ir ../migrations/20261222003000_lot_class_sale_boundary.sql

CREATE FUNCTION pg_temp.active(i int) RETURNS public.vehicle_lot_class LANGUAGE sql AS $$
  SELECT * FROM public.vehicle_lot_class WHERE vehicle_id = pg_temp.uid(i) AND retired_at IS NULL $$;

SELECT pg_temp.ok('the donor gets class_from = its first witnessed sale day, cited from the saved page title',
  (pg_temp.active(1)).class_from = '2025-08-11Z'::timestamptz
  AND (pg_temp.active(1)).class_from_basis = 'page_title'
  AND (pg_temp.active(1)).class_from_source_url = 'https://bringatrailer.com/listing/1991-porsche-911-targa-singer/'
  AND (pg_temp.active(1)).run_id = 'lot_class_boundary_v1_20261222');
SELECT pg_temp.ok('its successor keeps the class, basis and phrase; the old row is retired, not deleted',
  (pg_temp.active(1)).lot_class = 'builder_rebuild' AND (pg_temp.active(1)).basis = 'title'
  AND (pg_temp.active(1)).cited_phrase = 'by Singer'
  AND (SELECT retired_at IS NOT NULL FROM public.vehicle_lot_class
       WHERE vehicle_id = pg_temp.uid(1) AND run_id = 'lot_class_builder_v1_20261221'));
SELECT pg_temp.ok('no earlier dated sale, no witnessed sale, or only an undated earlier sale: left as it was',
  (pg_temp.active(2)).class_from IS NULL AND (pg_temp.active(2)).run_id = 'lot_class_builder_v1_20261221'
  AND (pg_temp.active(3)).class_from IS NULL AND (pg_temp.active(3)).run_id = 'lot_class_builder_v1_20261221'
  AND (pg_temp.active(4)).class_from IS NULL AND (pg_temp.active(5)).class_from IS NULL);
SELECT pg_temp.ok('a car of another class is never touched', (pg_temp.active(6)).class_from IS NULL
  AND (pg_temp.active(6)).run_id = 'earlier_run');
SELECT pg_temp.ok('a second run adds nothing', public.stage_lot_class_boundary('another_run') = 0);
\ir ../migrations/20261222003000_lot_class_sale_boundary.sql
SELECT pg_temp.ok('applying it twice changes nothing',
  (SELECT count(*) FROM public.vehicle_lot_class) = 7
  AND (SELECT count(*) FROM public.vehicle_lot_class WHERE retired_at IS NULL) = 6);
DO $$ BEGIN
  BEGIN
    UPDATE public.vehicle_lot_class SET class_from = now() WHERE vehicle_id = pg_temp.uid(2);
    RAISE EXCEPTION 'class_from without a witness was accepted';
  EXCEPTION WHEN check_violation THEN RAISE NOTICE 'ok: class_from without its witness is refused';
  END;
END $$;
SELECT pg_temp.ok('the writer is closed to visitors',
  NOT has_function_privilege('anon', 'public.stage_lot_class_boundary(text)', 'EXECUTE')
  AND NOT has_function_privilege('authenticated', 'public.stage_lot_class_boundary(text)', 'EXECUTE')
  AND has_function_privilege('service_role', 'public.stage_lot_class_boundary(text)', 'EXECUTE'));
SELECT pg_temp.ok('both comps overloads hold the boundary on every sale path',
  (SELECT count(*) FROM pg_proc WHERE proname = 'get_comps_scored_ungated'
     AND (length(prosrc) - length(replace(prosrc, 'lb.class_from >', ''))) / length('lb.class_from >') = 2) = 2);

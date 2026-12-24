-- Contract for 20261221173000_lot_class_builder_rebuild and 20261221190500_lot_class_builder_listing_url.
-- scripts/ci/run-db-contracts.sh test_lot_class_builder_rebuild.sql
-- EMPTY DISPOSABLE PG17 ONLY; synthetic rows. Claims:
--   1. a Porsche whose title or model names the builder gets builder_rebuild, basis title, the phrase cited;
--   2. one that names the builder only in its description gets basis description;
--   3. a passing mention ("Before Singer's creations", "in the style of", Norbert Singer), another make, and a car with an active lot
--      class from another run get nothing;
--   4. a second run, and applying the migration twice, add nothing;
--   5. the rule table and the writer are closed to anon and authenticated;
--   6. after 20261221190500, a builder named only in the listing URL slug gets basis listing_url; a plain URL gets nothing;
--   7. after 20261221194000 (literal-plan writer), the same rows and citations.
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

CREATE TABLE public.vehicles (id uuid PRIMARY KEY, year integer, make text, model text, title text, listing_title text,
  bat_listing_title text, description text, listing_url text,
  search_vector tsvector GENERATED ALWAYS AS (to_tsvector('english'::regconfig,
    coalesce(make,'')||' '||coalesce(model,'')||' '||coalesce(listing_title,'')||' '||coalesce(description,''))) STORED);
-- As in 20261028120000_lot_class_gate.sql.
CREATE TYPE public.lot_class_t AS ENUM ('car','motorcycle','minibike','kart','atv','boat','trailer','tractor','memorabilia','wheels','engine','part');
CREATE TABLE public.vehicle_lot_class (
  vehicle_id uuid NOT NULL REFERENCES public.vehicles(id), run_id text NOT NULL, lot_class public.lot_class_t NOT NULL,
  basis text NOT NULL CHECK (basis IN ('typed_category','title')), cited_phrase text NOT NULL, source_event_id uuid,
  source_field text, source_url text, set_at timestamptz NOT NULL DEFAULT now(), retired_at timestamptz,
  PRIMARY KEY (vehicle_id, run_id));
CREATE UNIQUE INDEX ON public.vehicle_lot_class (vehicle_id) WHERE retired_at IS NULL;

INSERT INTO public.vehicles (id, year, make, model, listing_title, description, listing_url) VALUES
  (pg_temp.uid(1), 1990, 'Porsche', '911 Carrera 2 Coupe By Singer', '1990 Porsche 911 Carrera 2 Coupe By Singer', 'A coupe.', 'https://x/1'),
  (pg_temp.uid(2), 1989, 'PORSCHE', '911', '1989 PORSCHE 911 Carrera',
     'This 1989 Porsche 911 Carrera is one of 75 examples modified by Singer Vehicle Design in collaboration with Williams.', 'https://x/2'),
  (pg_temp.uid(3), 1990, 'Porsche', 'Reimagined Singer', '1990 Porsche Reimagined Singer', NULL, 'https://x/3'),
  (pg_temp.uid(10), 1983, 'Porsche', '911', '1983 Porsche 911 SC Gemballa', 'Before Singer''s amazing creations, there was Gemballa.', 'https://x/10'),
  (pg_temp.uid(11), 1971, 'Porsche', '911E', 'Modified 1971 Porsche 911E', 'Modified in the style of a Singer build.', 'https://x/11'),
  (pg_temp.uid(12), 1967, 'Volkswagen', 'Beetle', '1967 Volkswagen Beetle by Singer', NULL, 'https://x/12'),
  (pg_temp.uid(13), 1991, 'Porsche', '911 by Singer', '1991 Porsche 911 by Singer', NULL, 'https://x/13'),
  (pg_temp.uid(4), 1990, 'Porsche', '911', '1990 Porsche 911', '1990 Porsche 911 Carrera Coupe "Classic Study" by Singer. The Munich Commission.', 'https://x/4'),
  (pg_temp.uid(14), 1980, 'Porsche', '924 GTP', '1980 Porsche 924 GTP', 'Porsche engineer Norbert Singer developed the 924 GTP; designed by Norbert Singer.', 'https://x/14'),
  (pg_temp.uid(5), 1990, 'Porsche', '911', NULL, NULL, 'https://www.mecum.com/lots/1168738/1990-porsche-911-by-singer/'),
  (pg_temp.uid(15), 1990, 'Porsche', '911', NULL, NULL, 'https://www.mecum.com/lots/1/1990-porsche-911-carrera-2/');
INSERT INTO public.vehicle_lot_class (vehicle_id, run_id, lot_class, basis, cited_phrase)
  VALUES (pg_temp.uid(13), 'earlier_run', 'memorabilia', 'title', 'scale model');

\ir ../migrations/20261221173000_lot_class_builder_rebuild.sql

CREATE FUNCTION pg_temp.cls(i int) RETURNS text LANGUAGE sql AS $$
  SELECT lot_class || '/' || basis || '/' || lower(cited_phrase) FROM public.vehicle_lot_class
  WHERE vehicle_id = pg_temp.uid(i) AND retired_at IS NULL AND run_id = 'lot_class_builder_v1_20261221' $$;

SELECT pg_temp.ok('a title naming the builder: builder_rebuild, basis title, phrase cited', pg_temp.cls(1) = 'builder_rebuild/title/by singer');
SELECT pg_temp.ok('the builder only in the description: basis description', pg_temp.cls(2) = 'builder_rebuild/description/modified by singer vehicle design');
SELECT pg_temp.ok('"Reimagined Singer" without "by" is a title match', pg_temp.cls(3) = 'builder_rebuild/title/reimagined singer');
SELECT pg_temp.ok('"Classic Study" by Singer in the description is a match', pg_temp.cls(4) = 'builder_rebuild/description/study" by singer');
SELECT pg_temp.ok('a passing mention, Norbert Singer, another make and a car already classed get nothing',
  pg_temp.cls(14) IS NULL AND pg_temp.cls(10) IS NULL AND pg_temp.cls(11) IS NULL AND pg_temp.cls(12) IS NULL AND pg_temp.cls(13) IS NULL
  AND (SELECT lot_class::text FROM public.vehicle_lot_class WHERE vehicle_id = pg_temp.uid(13) AND retired_at IS NULL) = 'memorabilia');
SELECT pg_temp.ok('a second run adds nothing', public.stage_builder_lot_class('lot_class_builder_v1_20261221') = 0
  AND public.stage_builder_lot_class('another_run') = 0);
\ir ../migrations/20261221173000_lot_class_builder_rebuild.sql
SELECT pg_temp.ok('applying it twice changes nothing',
  (SELECT count(*) FROM public.vehicle_lot_class) = 5 AND (SELECT count(*) FROM public.lot_class_builder_rule) = 1);
SELECT pg_temp.ok('rules and writer are closed to visitors',
  NOT has_table_privilege('anon', 'public.lot_class_builder_rule', 'SELECT')
  AND NOT has_table_privilege('authenticated', 'public.lot_class_builder_rule', 'SELECT')
  AND NOT has_function_privilege('anon', 'public.stage_builder_lot_class(text)', 'EXECUTE')
  AND NOT has_function_privilege('authenticated', 'public.stage_builder_lot_class(text)', 'EXECUTE')
  AND has_function_privilege('service_role', 'public.stage_builder_lot_class(text)', 'EXECUTE'));

SELECT pg_temp.ok('before the URL rule, a builder named only in the URL is not classed', NOT EXISTS (SELECT 1 FROM public.vehicle_lot_class WHERE vehicle_id = pg_temp.uid(5)));
\ir ../migrations/20261221190500_lot_class_builder_listing_url.sql
SELECT pg_temp.ok('a builder named only in the listing URL: basis listing_url, slug cited',
  (SELECT lot_class || '/' || basis || '/' || cited_phrase || '/' || source_field FROM public.vehicle_lot_class
    WHERE vehicle_id = pg_temp.uid(5) AND retired_at IS NULL AND run_id = 'lot_class_builder_url_v1_20261221') = 'builder_rebuild/listing_url/by-singer/vehicles.listing_url');
SELECT pg_temp.ok('a plain URL and the passing mentions still get nothing, earlier rows kept',
  NOT EXISTS (SELECT 1 FROM public.vehicle_lot_class WHERE vehicle_id IN (pg_temp.uid(15), pg_temp.uid(10), pg_temp.uid(11), pg_temp.uid(12), pg_temp.uid(14)))
  AND (SELECT count(*) FROM public.vehicle_lot_class) = 6);
\ir ../migrations/20261221190500_lot_class_builder_listing_url.sql
SELECT pg_temp.ok('applying the URL migration twice changes nothing', (SELECT count(*) FROM public.vehicle_lot_class) = 6
  AND NOT has_function_privilege('anon', 'public.stage_builder_lot_class(text)', 'EXECUTE'));

-- 7. 20261221194000: the writer runs each rule's reads with literal patterns; same rows and citations.
INSERT INTO public.vehicles (id, year, make, model, listing_title, description, listing_url) VALUES
  (pg_temp.uid(6), 1992, 'Porsche', '911', NULL, NULL, 'https://www.mecum.com/lots/2/1992-porsche-911-targa-by-singer/'),
  (pg_temp.uid(7), 1991, 'Porsche', '911', '1991 Porsche 911 Reimagined by Singer', NULL, 'https://x/7'),
  (pg_temp.uid(8), 1990, 'Porsche', '911', '1990 Porsche 911 by Singer', NULL, 'https://x/8/1990-porsche-911-by-singer'),
  (pg_temp.uid(16), 1989, 'Porsche', '911', '1989 Porsche 911 Carrera', 'Porsche engineer Norbert Singer.', 'https://x/16/1989-porsche-911-carrera');
\ir ../migrations/20261221194000_lot_class_builder_writer_literal_plans.sql
CREATE FUNCTION pg_temp.cls2(i int) RETURNS text LANGUAGE sql AS $$
  SELECT basis || '/' || lower(cited_phrase) || '/' || source_field FROM public.vehicle_lot_class
  WHERE vehicle_id = pg_temp.uid(i) AND retired_at IS NULL AND run_id = 'lot_class_builder_url_v1_20261221' $$;
SELECT pg_temp.ok('literal-plan writer: URL-only lot gets listing_url', pg_temp.cls2(6) = 'listing_url/by-singer/vehicles.listing_url');
SELECT pg_temp.ok('literal-plan writer: title match still cites the title', pg_temp.cls2(7) = 'title/reimagined by singer/vehicles.listing_title');
SELECT pg_temp.ok('literal-plan writer: title and URL both match, title wins, one row', pg_temp.cls2(8) = 'title/by singer/vehicles.listing_title'
  AND (SELECT count(*) FROM public.vehicle_lot_class WHERE vehicle_id = pg_temp.uid(8)) = 1);
SELECT pg_temp.ok('literal-plan writer: passing mention and plain URL still nothing; earlier rows kept',
  NOT EXISTS (SELECT 1 FROM public.vehicle_lot_class WHERE vehicle_id IN (pg_temp.uid(16), pg_temp.uid(15), pg_temp.uid(14), pg_temp.uid(10)))
  AND (SELECT count(*) FROM public.vehicle_lot_class) = 9);
\ir ../migrations/20261221194000_lot_class_builder_writer_literal_plans.sql
SELECT pg_temp.ok('literal-plan writer: a second apply adds nothing, writer still closed to visitors',
  (SELECT count(*) FROM public.vehicle_lot_class) = 9
  AND NOT has_function_privilege('anon', 'public.stage_builder_lot_class(text)', 'EXECUTE')
  AND NOT has_function_privilege('authenticated', 'public.stage_builder_lot_class(text)', 'EXECUTE'));

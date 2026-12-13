-- Contract for 20261213174300_model_groups_all_records in a fresh database: a group counts every vehicle record (sold,
-- for sale, live, never sold), the worklist is names, the coverage gap is a stored number, a group answers to its
-- typed names in search_autocomplete with that count, and the page reader returns the same number as anon.
-- ALLOW_RAW_TESTIMONY_WRITE: the fixture rows below go to a disposable offline database, never to production.
\set ON_ERROR_STOP on
DO $r$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role; END IF;
END $r$;
CREATE SCHEMA IF NOT EXISTS cron;
CREATE TABLE cron.job (jobname text PRIMARY KEY, schedule text, command text);
CREATE FUNCTION cron.schedule(text, text, text) RETURNS bigint LANGUAGE sql AS
  $$ INSERT INTO cron.job VALUES ($1, $2, $3) ON CONFLICT (jobname) DO UPDATE SET schedule = $2, command = $3; SELECT 1::bigint $$;
CREATE TABLE public.platform_config (config_key text PRIMARY KEY, config_value jsonb);
INSERT INTO public.platform_config VALUES ('auction_close_yield', '{"jobs": []}');
CREATE FUNCTION public.auction_close_yield(text) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT false $$;
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, make text, model text, year int, is_public boolean DEFAULT true,
  is_for_sale boolean, auction_end_date timestamptz, deleted_at timestamptz,
  merged_into_vehicle_id uuid REFERENCES public.vehicles (id),
  canonical_vehicle_type text, search_vector tsvector);
CREATE INDEX idx_vehicles_lower_make_model_id ON public.vehicles (lower(make), lower(model), id);
CREATE TABLE public.vehicle_decode_rules (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), rule_key text NOT NULL, make text, model text,
  code text, year_min int, year_max int, qualifiers jsonb NOT NULL DEFAULT '{}', value jsonb NOT NULL DEFAULT '{}',
  citation_url text NOT NULL CHECK (citation_url ~ '^https?://'), citation_title text, citation_locator text, cited_on date,
  citation_class text, superseded_at timestamptz, created_at timestamptz DEFAULT now());
-- production's current-row key: one live row per rule_key, make, model, code, years and citation
CREATE UNIQUE INDEX vehicle_decode_rules_current_unique ON public.vehicle_decode_rules (rule_key, COALESCE(make, ''), COALESCE(model, ''),
  COALESCE(code, ''), COALESCE(year_min, 0), COALESCE(year_max, 0), COALESCE(citation_url, '')) WHERE superseded_at IS NULL;
CREATE TABLE public.vehicle_nomenclature (id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  vehicle_id uuid NOT NULL UNIQUE REFERENCES public.vehicles (id), series text, body_designation text,
  decode_scope text, conflicts jsonb, make text);
CREATE TABLE public.mv_family_outcomes (vehicle_id uuid NOT NULL REFERENCES public.vehicles (id), brand text, family_id uuid, family text,
  model text, year int, outcome text, sold_amount numeric);
CREATE UNIQUE INDEX mv_family_outcomes_vehicle ON public.mv_family_outcomes (vehicle_id);
CREATE INDEX mv_family_outcomes_brand_family ON public.mv_family_outcomes (brand, family_id);
CREATE TABLE public.mv_model_family_names (make_l text, model_l text, vehicles bigint, make text, family_id uuid, family text);
CREATE UNIQUE INDEX mv_model_family_names_key ON public.mv_model_family_names (make_l, model_l);
CREATE INDEX mv_model_family_names_canonical_make_model_idx ON public.mv_model_family_names (lower(make), model_l);
CREATE TABLE public.search_suggest (category text NOT NULL, key text COLLATE "C" NOT NULL, label text NOT NULL, value text NOT NULL,
  count bigint NOT NULL, PRIMARY KEY (category, key, value));
-- the installed refresh, reduced to the statement this migration patches
CREATE TABLE public.search_suggest_src (category text, key text COLLATE "C", label text, value text, count bigint);
CREATE FUNCTION public.search_suggest_refresh() RETURNS integer LANGUAGE plpgsql SET search_path TO 'public' AS $f$
BEGIN
  CREATE TEMP TABLE search_suggest_next ON COMMIT DROP AS SELECT * FROM search_suggest_src;
  DELETE FROM search_suggest s
   WHERE NOT EXISTS (SELECT 1 FROM search_suggest_next n
                      WHERE n.category = s.category AND n.key = s.key AND n.value = s.value);
  INSERT INTO search_suggest AS s (category, key, label, value, count)
  SELECT n.category, n.key, n.label, n.value, n.count FROM search_suggest_next n
  ON CONFLICT (category, key, value) DO UPDATE SET label = EXCLUDED.label, count = EXCLUDED.count;
  RETURN 1;
END $f$;
INSERT INTO public.search_suggest_src VALUES ('make', 'gmc', 'GMC', 'GMC', 19027), ('model', 'c10', 'Chevrolet C10', E'Chevrolet\tC10', 2391);
INSERT INTO public.search_suggest SELECT * FROM public.search_suggest_src;

-- n, make as stored, family, model, year, sold_amount (NULL = no auction outcome), for sale, live, public, deleted
CREATE TEMP TABLE fx (n int, make text, family text, model text, year int, sold numeric, fs boolean, live boolean, pub boolean, del boolean);
INSERT INTO fx VALUES
  ( 1, 'Chevrolet', 'C10',       'C10 Pickup',                   1972, 30000, false, false, true,  false),
  ( 2, 'Chevrolet', 'C10',       'C10 Pickup',                   1985, NULL,  true,  false, true,  false),   -- a listing, never auctioned
  ( 3, 'chevrolet', 'C10',       'c10 pickup',                   1979, NULL,  true,  true,  true,  false),   -- live auction, other spelling of the make
  ( 4, 'Chevrolet', 'C10',       'C10 Pickup',                   1968, NULL,  false, false, false, false),   -- private record
  ( 5, 'Chevrolet', 'C10',       'C10 Pickup',                   1970, 20000, false, false, true,  true),    -- deleted: not a record
  ( 6, 'Chevrolet', 'K5 Blazer', 'K5 Blazer Cheyenne',           1974, 40000, false, false, true,  false),
  ( 7, 'GMC',       'Jimmy',     'Jimmy High Sierra',            1976, NULL,  true,  false, true,  false),
  ( 8, 'GMC',       'Pickup',    'K1500 High Sierra',            1978, 15000, false, false, true,  false),
  ( 9, 'Chevrolet', NULL,        'Custom Deluxe K20 4x4',        1977, NULL,  true,  false, true,  false),   -- no family: the pattern lists the name
  (10, 'Chevrolet', 'Pickup',    'S-10 Pickup',                  1989, 4000,  false, false, true,  false),   -- excluded by the rule
  (11, 'Chevrolet', 'Pickup',    'Pickup',                       NULL, NULL,  true,  false, true,  false),   -- no year
  (12, 'Chevrolet', 'Blazer',    'Blazer',                       1992, 5000,  false, false, true,  false),   -- named family, no rule places it
  (13, 'Chevrolet', 'Corvette',  'Corvette Stingray',            1975, 20000, false, false, true,  false),   -- never walked
  (14, 'Chevrolet', 'Bel Air',   'Custom Hot Rod',               1966, NULL,  true,  false, true,  false),   -- only the decode places it
  (15, 'Chevrolet', 'Silverado', 'Silverado 1500 LT',            2004, 9000,  false, false, true,  false),
  (16, 'GMC',       'Sierra',    'Sierra 2500 SLE',              1995, NULL,  true,  false, true,  false),
  (17, 'Chevrolet', 'Silverado', 'Silverado 1500 LT',            2016, 25000, false, false, true,  false),   -- after 2006: same platform, K2XX
  (18, 'Chevrolet', 'Pickup',    'Pickup',                       1938, NULL,  false, false, true,  false);   -- before the platform's years
INSERT INTO public.vehicles (id, make, model, year, is_public, is_for_sale, auction_end_date, deleted_at)
SELECT ('00000000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid, make, model, year, pub, fs,
       CASE WHEN live THEN now() + interval '2 days' END, CASE WHEN del THEN now() END FROM fx;
INSERT INTO public.mv_family_outcomes (vehicle_id, brand, family_id, family, model, year, outcome, sold_amount)
SELECT ('00000000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid, initcap(make),
       CASE WHEN family IS NOT NULL THEN md5(initcap(make) || '/' || family)::uuid END, family, model, year, 'sold', sold
  FROM fx WHERE sold IS NOT NULL AND make <> 'GMC'
UNION ALL
SELECT ('00000000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid, 'GMC', md5('GMC/' || family)::uuid, family, model, year, 'sold', sold
  FROM fx WHERE sold IS NOT NULL AND make = 'GMC';
INSERT INTO public.mv_model_family_names (make_l, model_l, vehicles, make, family_id, family)
SELECT lower(make), lower(model), count(*), CASE WHEN lower(make) = 'gmc' THEN 'GMC' ELSE 'Chevrolet' END,
       CASE WHEN max(family) IS NOT NULL THEN md5(max(family))::uuid END, max(family)
  FROM fx GROUP BY 1, 2;
INSERT INTO public.vehicle_nomenclature (vehicle_id, series, body_designation, decode_scope, conflicts, make)
VALUES ('00000000-0000-0000-0000-000000000014', 'C10', 'pickup', 'in', NULL, 'Chevrolet');

\ir ../migrations/20261213163700_model_groups_gm_ck.sql
\ir ../migrations/20261213174300_model_groups_all_records.sql
-- applying it twice changes nothing
\ir ../migrations/20261213174300_model_groups_all_records.sql

CREATE FUNCTION pg_temp.edge(p_n int, p_axis text) RETURNS text LANGUAGE sql STABLE AS $$
  SELECT g.group_key FROM public.model_group_members m JOIN public.model_groups g ON g.id = m.group_id
   WHERE m.vehicle_id = ('00000000-0000-0000-0000-' || lpad(p_n::text, 12, '0'))::uuid AND m.axis = p_axis $$;

DO $t$
DECLARE r jsonb; calls int := 0; k record; p jsonb;
BEGIN
  IF (SELECT count(*) FROM public.vehicle_decode_rules d, jsonb_array_elements_text(d.value -> 'aliases') WHERE d.rule_key = 'model_group_alias') <> 102 THEN
    RAISE EXCEPTION 'aliases inserted once: %', (SELECT count(*) FROM public.vehicle_decode_rules WHERE rule_key = 'model_group_alias'); END IF;
  IF pg_get_functiondef('public.search_suggest_refresh()'::regprocedure) NOT LIKE '%s.category IN (''make'', ''model'') AND NOT EXISTS%' THEN
    RAISE EXCEPTION 'refresh not patched'; END IF;

  -- first call lists names, not families: both spellings of the make, the pattern-only name, never Corvette
  r := public.model_group_resolve(3, 20000, 24);
  IF r ? 'batches' OR (r ->> 'units_listed')::int <> (SELECT count(*) FROM public.model_group_cursor) THEN RAISE EXCEPTION 'listing: %', r; END IF;
  IF EXISTS (SELECT 1 FROM public.model_group_cursor WHERE model_l LIKE 'corvette%' OR model_l = 'custom hot rod') THEN RAISE EXCEPTION 'reach'; END IF;
  IF (SELECT count(*) FROM public.model_group_cursor WHERE model_l = 'c10 pickup') <> 1
     OR (SELECT expect FROM public.model_group_cursor WHERE model_l = 'c10 pickup') <> 5
     OR NOT EXISTS (SELECT 1 FROM public.model_group_cursor WHERE model_l = 'custom deluxe k20 4x4' AND family IS NULL)
     OR (SELECT count(*) FROM public.model_group_cursor WHERE kind = 'nomenclature') <> 2 THEN
    RAISE EXCEPTION 'units: %', (SELECT jsonb_agg(jsonb_build_array(kind, brand, make_l, model_l, expect) ORDER BY unit_no) FROM public.model_group_cursor); END IF;

  -- bounded calls: a name with 5 vehicles and a batch of 3 is read in pieces by id
  r := public.model_group_resolve(3, 1, 24);
  IF (r ->> 'batches')::int <> 1 OR (r ->> 'pass_done')::boolean THEN RAISE EXCEPTION 'budget: %', r; END IF;
  LOOP
    r := public.model_group_resolve(3, 1, 24); calls := calls + 1;
    EXIT WHEN (r ->> 'pass_done')::boolean;
    IF calls > 200 THEN RAISE EXCEPTION 'the pass never ends: %', r; END IF;
  END LOOP;
  IF calls < 4 THEN RAISE EXCEPTION 'several bounded calls expected, took %', calls; END IF;

  -- edges for records that were never auctioned, in either spelling of the make
  IF pg_temp.edge(2, 'generation') IS DISTINCT FROM 'gm_ck_gen3' OR pg_temp.edge(3, 'series') IS DISTINCT FROM 'gm_ck_series_c10' OR pg_temp.edge(4, 'platform') IS DISTINCT FROM 'gm_ck'
     OR pg_temp.edge(7, 'body') IS DISTINCT FROM 'gm_ck_body_blazer' OR pg_temp.edge(9, 'series') IS DISTINCT FROM 'gm_ck_series_k20' OR pg_temp.edge(16, 'generation') IS DISTINCT FROM 'gm_ck_gmt400'
     OR pg_temp.edge(14, 'series') IS DISTINCT FROM 'gm_ck_series_c10' OR pg_temp.edge(17, 'generation') IS DISTINCT FROM 'gm_ck_k2xx'
     OR pg_temp.edge(17, 'body') IS DISTINCT FROM 'gm_ck_body_pickup' OR pg_temp.edge(15, 'generation') IS DISTINCT FROM 'gm_ck_gmt800' THEN RAISE EXCEPTION 'edges'; END IF;
  IF pg_temp.edge(5, 'platform') IS NOT NULL OR pg_temp.edge(10, 'platform') IS NOT NULL OR pg_temp.edge(11, 'platform') IS NOT NULL
     OR pg_temp.edge(12, 'platform') IS NOT NULL OR pg_temp.edge(13, 'platform') IS NOT NULL OR pg_temp.edge(18, 'platform') IS NOT NULL THEN RAISE EXCEPTION 'no edge expected'; END IF;

  -- the platform row: 12 records (1-4, 6-9, 14-17), 11 public, 5 sold, 6 for sale
  p := public.model_group_page('gm_ck');
  IF (p ->> 'records')::int <> 12 OR (p ->> 'public_records')::int <> 11 OR (p ->> 'sold')::int <> 5 OR (p ->> 'usd')::int <> 119000
     OR (p ->> 'for_sale')::int <> 6 OR p ? 'live_auction' OR p ->> 'as_of' IS NULL OR p ->> 'year_to' IS NOT NULL THEN RAISE EXCEPTION 'platform page: %', p - 'groups' - 'families'; END IF;
  -- member families across both makes, summing to the records
  IF (SELECT sum((f ->> 'records')::int) FROM jsonb_array_elements(p -> 'families') f) <> 12
     OR NOT (p -> 'families') @> '[{"make": "Chevrolet", "family": "C10", "records": 4, "sold": 1}]'
     OR NOT (p -> 'families') @> '[{"make": "GMC", "family": "Jimmy", "records": 1}]' THEN RAISE EXCEPTION 'families: %', p -> 'families'; END IF;
  -- coverage: Chevrolet read 12 records under its names (1-4, 6, 9-12, 15, 17, 18; the deleted one is expected but is
  -- not a record; 13 and 14 are not under a walked name): 8 on the platform by name, 1 excluded, 1 no year, 1 out of
  -- the platform's years, 1 unresolved; 1 more by decode only
  SELECT * INTO k FROM public.model_group_coverage WHERE brand = 'Chevrolet';
  IF k.expected <> 13 OR k.records_read <> 12 OR k.on_platform <> 8 OR k.excluded <> 1 OR k.no_year <> 1 OR k.out_of_years <> 1
     OR k.unresolved <> 1 OR k.by_decode_only <> 1 THEN
    RAISE EXCEPTION 'coverage: %', k; END IF;
  SELECT * INTO k FROM public.model_group_coverage WHERE brand = 'GMC';
  IF k.records_read <> 3 OR k.on_platform <> 3 OR k.unresolved <> 0 THEN RAISE EXCEPTION 'coverage gmc: %', k; END IF;
  -- a generation page carries its own count
  IF (public.model_group_page('gm_ck_gen3') ->> 'records')::int <> 6 THEN RAISE EXCEPTION 'gen3: %', public.model_group_page('gm_ck_gen3') - 'groups'; END IF;
  -- every published count is its number of edges
  IF EXISTS (SELECT 1 FROM public.model_group_market mk
              WHERE mk.records <> (SELECT count(*) FROM public.model_group_members m WHERE m.group_id = mk.group_id)) THEN
    RAISE EXCEPTION 'market counts differ from the edges'; END IF;

  -- the make/model refresh leaves group rows alone
  PERFORM public.search_suggest_refresh();
  IF (SELECT count(*) FROM public.search_suggest WHERE category = 'group') = 0 THEN RAISE EXCEPTION 'group rows deleted by the refresh'; END IF;

  -- the pass is done: the next call idles
  r := public.model_group_resolve(300, 3000, 24);
  IF r ->> 'skipped' IS NULL THEN RAISE EXCEPTION 'must idle after a pass: %', r; END IF;
END
$t$;

-- the three phrases, as anon: the group row first, with the all-records count; the page shows the same number
SET ROLE anon;
DO $a$
DECLARE k record;
BEGIN
  SELECT * INTO k FROM public.search_autocomplete('gm trucks', 6) LIMIT 1;
  IF k.category <> 'group' OR k.value <> 'gm_ck' OR k.count <> 12 THEN RAISE EXCEPTION 'gm trucks: %', k; END IF;
  SELECT * INTO k FROM public.search_autocomplete('Squarebody', 6) LIMIT 1;
  IF k.category <> 'group' OR k.value <> 'gm_ck_gen3' OR k.count <> 6 THEN RAISE EXCEPTION 'squarebody: %', k; END IF;
  SELECT * INTO k FROM public.search_autocomplete('c10', 6) LIMIT 1;
  IF k.category <> 'group' OR k.value <> 'gm_ck_series_c10' OR k.count <> 5 THEN RAISE EXCEPTION 'c10: %', k; END IF;
  -- the family row is still there beside it
  IF NOT EXISTS (SELECT 1 FROM public.search_autocomplete('c10', 6) WHERE category = 'model') THEN RAISE EXCEPTION 'c10 family row'; END IF;
  -- "c/k" and "ck" are the same key; a make still answers as a make
  IF (SELECT value FROM public.search_autocomplete('C/K', 6) LIMIT 1) <> 'gm_ck' OR (SELECT value FROM public.search_autocomplete('ck trucks', 6) LIMIT 1) <> 'gm_ck' THEN
    RAISE EXCEPTION 'c/k'; END IF;
  IF (SELECT category FROM public.search_autocomplete('gmc', 6) LIMIT 1) NOT IN ('group', 'make')
     OR NOT EXISTS (SELECT 1 FROM public.search_autocomplete('gmc', 6) WHERE category = 'make' AND value = 'GMC') THEN RAISE EXCEPTION 'gmc'; END IF;
  IF (public.model_group_page('gm_ck') ->> 'records')::int <> 12 THEN RAISE EXCEPTION 'anon page'; END IF;
  -- one or two letters do not put truck groups above the makes
  IF EXISTS (SELECT 1 FROM public.search_autocomplete('c', 6) WHERE category = 'group')
     OR EXISTS (SELECT 1 FROM public.search_autocomplete('gm', 6) WHERE category = 'group') THEN RAISE EXCEPTION 'short prefix'; END IF;
  IF public.model_group_page('nope') IS NOT NULL THEN RAISE EXCEPTION 'unknown group'; END IF;
END
$a$;
RESET ROLE;
SELECT 'model_groups_all_records contract ok' AS result;

-- Contract for 20261225002500_record_popup_and_retained_match_readers and its undo. Run by scripts/ci/run-db-contracts.sh.
--
-- The starting state is the last migrated definition of the two changed functions, taken from the undo file, and no
-- public_eligible_sales_by_model_year. Checked: a changed function stops the file and nothing is written; the file leaves
-- exactly the recorded definitions, the same grants on the replaced functions, and production's grants on the created
-- one; a second run, which is production's case, writes no catalog row; the undo restores the start; the created
-- function returns only public, sold, priced and dated cars.
-- Not run here: the bodies of the two changed functions. They are created with check_function_bodies off, so this proves
-- neither that their SQL runs nor that old and new answer the same.
\set ON_ERROR_STOP on
SELECT current_database() LIKE 'dm_refinement_%' AS disposable \gset
\if :disposable
\else
  \echo 'refusing: not a disposable database'
  \quit 3
\endif
SET client_min_messages = warning;
SET check_function_bodies = off;

DO $roles$
DECLARE r text;
BEGIN
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated', 'service_role'] LOOP
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I NOLOGIN', r); END IF;
  END LOOP;
END $roles$;
CREATE TABLE public.vehicles (id uuid PRIMARY KEY, make text, model text, year integer, primary_image_url text, mileage integer,
  sale_date date, bat_sale_date date, auction_end_date text, is_public boolean, deleted_at timestamptz, listing_kind text,
  sale_status text, auction_outcome text, created_at timestamptz, sale_price_usd numeric, sale_price numeric,
  winning_bid numeric, bat_sold_price numeric, sold_price numeric);

\set undo_text `cat supabase/sql/revert_20261225002500_record_popup_and_retained_match_readers.sql`
CREATE TABLE public.t_main AS
  SELECT m[1] AS fn, m[2] AS def FROM regexp_matches(:'undo_text',
    'swap_definition\(''([^'']+?)'', [^$]*?\$main\$\n(.*?)\n\$main\$\);', 'g') m;
DO $start$
DECLARE r record;
BEGIN
  IF (SELECT count(*) FROM public.t_main) <> 2 THEN RAISE EXCEPTION 'expected 2 earlier definitions'; END IF;
  FOR r IN SELECT fn, def FROM public.t_main LOOP
    EXECUTE r.def;
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', r.fn);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO anon, authenticated, service_role', r.fn);
  END LOOP;
END $start$;
CREATE VIEW public.t_now AS
  SELECT p.oid::regprocedure::text AS fn, md5(pg_get_functiondef(p.oid)) AS def, p.xmin::text AS written_by, p.proacl::text AS acl
    FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace
     AND p.proname IN ('popup_vehicle_intel', 'retained_listing_property_result_matches', 'public_eligible_sales_by_model_year');
CREATE TABLE public.t_start AS SELECT * FROM public.t_now;

-- 1. A function on neither definition stops the file. The last one in the file is the changed one, so the earlier
--    writes must be rolled back too.
ALTER FUNCTION public.retained_listing_property_result_matches(uuid,uuid,uuid) SET work_mem = '5MB';
\set ON_ERROR_STOP off
\ir ../migrations/20261225002500_record_popup_and_retained_match_readers.sql
\set ON_ERROR_STOP on
ROLLBACK;
DO $check$ BEGIN
  IF (SELECT count(*) FROM public.t_now) <> 2
     OR (SELECT count(*) FROM public.t_now n JOIN public.t_start s USING (fn, def)) <> 1 THEN
    RAISE EXCEPTION 'the file wrote over a changed function, or left something behind';
  END IF;
END $check$;
ALTER FUNCTION public.retained_listing_property_result_matches(uuid,uuid,uuid) RESET work_mem;

-- 1b. The matcher is also accepted without its plan_cache_mode setting.
BEGIN;
ALTER FUNCTION public.retained_listing_property_result_matches(uuid,uuid,uuid) RESET plan_cache_mode;
CREATE TABLE public.t_plain AS SELECT def FROM public.t_now WHERE fn LIKE 'retained%';
COMMIT;
\ir ../migrations/20261225002500_record_popup_and_retained_match_readers.sql
DO $check$ BEGIN
  IF (SELECT def FROM public.t_plain) = 'fbce2c170df7a790c36b93b06d3f5e29' OR (SELECT count(*) FROM public.t_now WHERE def IN ('23afb78361ef3348efb4bbeeef33fa9e', '115edf6755abb0e864e54ad0b559eebd', 'b6d71ddbdf8fc0dd8e04ccf60b26e918')) <> 3 THEN
    RAISE EXCEPTION 'the matcher without plan_cache_mode did not reach the recorded definition';
  END IF;
END $check$;
\ir revert_20261225002500_record_popup_and_retained_match_readers.sql
DROP FUNCTION public.public_eligible_sales_by_model_year(text,integer,text[],uuid);

-- 2. From the migrated definitions it reaches production's md5s and grants.
\ir ../migrations/20261225002500_record_popup_and_retained_match_readers.sql
DO $check$ BEGIN
  IF (SELECT count(*) FROM public.t_now WHERE def IN ('23afb78361ef3348efb4bbeeef33fa9e', '115edf6755abb0e864e54ad0b559eebd', 'b6d71ddbdf8fc0dd8e04ccf60b26e918')) <> 3 THEN
    RAISE EXCEPTION 'a definition is not the recorded one';
  END IF;
  IF EXISTS (SELECT FROM public.t_now n JOIN public.t_start s USING (fn) WHERE n.acl IS DISTINCT FROM s.acl) THEN
    RAISE EXCEPTION 'the grants of a replaced function changed';
  END IF;
  IF EXISTS (SELECT FROM pg_proc p, aclexplode(p.proacl) a
              WHERE p.oid = 'public.public_eligible_sales_by_model_year(text,integer,text[],uuid)'::regprocedure AND a.grantee = 0)
     OR NOT (has_function_privilege('anon', 'public.public_eligible_sales_by_model_year(text,integer,text[],uuid)', 'EXECUTE')
         AND has_function_privilege('authenticated', 'public.public_eligible_sales_by_model_year(text,integer,text[],uuid)', 'EXECUTE')
         AND has_function_privilege('service_role', 'public.public_eligible_sales_by_model_year(text,integer,text[],uuid)', 'EXECUTE')) THEN
    RAISE EXCEPTION 'the created function does not have production''s grants';
  END IF;
END $check$;

-- 3. On the recorded definitions (production) it writes nothing.
CREATE TABLE public.t_recorded AS SELECT * FROM public.t_now;
\ir ../migrations/20261225002500_record_popup_and_retained_match_readers.sql
DO $check$ BEGIN
  IF EXISTS (SELECT * FROM public.t_now EXCEPT SELECT * FROM public.t_recorded) THEN
    RAISE EXCEPTION 'a second run wrote to pg_proc';
  END IF;
END $check$;

-- 4. The created function returns the one car that is public, not deleted, a vehicle, sold, dated and priced, and not the
--    car being looked at.
INSERT INTO public.vehicles (id, make, model, year, is_public, deleted_at, listing_kind, sale_status, created_at, sale_date, sale_price)
SELECT ('00000000-0000-0000-0000-0000000000' || k)::uuid, 'Ford', m, y, pub, del, kind, st, '2026-10-01', d::date, amt
  FROM (VALUES
    ('01', 'Mustang', 1966, true,  NULL::timestamptz, NULL::text,         'sold',   '2026-10-02', 30000),
    ('02', 'Mustang', 1966, false, NULL,              NULL,               'sold',   '2026-10-02', 30000),
    ('03', 'Mustang', 1966, true,  now(),             NULL,               'sold',   '2026-10-02', 30000),
    ('04', 'Mustang', 1966, true,  NULL,              'non_vehicle_item', 'sold',   '2026-10-02', 30000),
    ('05', 'Mustang', 1966, true,  NULL,              NULL,               'unsold', '2026-10-02', 30000),
    ('06', 'Mustang', 1966, true,  NULL,              NULL,               'sold',   NULL,         30000),
    ('07', 'Mustang', 1966, true,  NULL,              NULL,               'sold',   '2026-10-02', NULL),
    ('08', 'Mustang', 1967, true,  NULL,              NULL,               'sold',   '2026-10-02', 30000),
    ('09', 'Falcon',  1966, true,  NULL,              NULL,               'sold',   '2026-10-02', 30000),
    ('10', 'Mustang', 1966, true,  NULL,              NULL,               'sold',   '2026-10-02', 30000)
  ) t(k, m, y, pub, del, kind, st, d, amt);
DO $check$ BEGIN
  IF (SELECT array_agg(right(id::text, 2) || ' ' || sold_on_key)
        FROM public.public_eligible_sales_by_model_year('FORD', 1966, ARRAY['mustang'], '00000000-0000-0000-0000-000000000010'))
     IS DISTINCT FROM ARRAY['01 2026-10-02'] THEN
    RAISE EXCEPTION 'public_eligible_sales_by_model_year returned the wrong cars';
  END IF;
END $check$;

-- 5. The undo restores the two migrated definitions and leaves the created function.
\ir revert_20261225002500_record_popup_and_retained_match_readers.sql
DO $check$ BEGIN
  IF (SELECT count(*) FROM public.t_now n JOIN public.t_start s USING (fn, def)) <> 2
     OR to_regprocedure('public.public_eligible_sales_by_model_year(text,integer,text[],uuid)') IS NULL THEN
    RAISE EXCEPTION 'the undo did not restore the migrated definitions';
  END IF;
END $check$;
\echo 'record_popup_and_retained_match_readers: passed'

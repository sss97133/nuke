-- Contract for 20261224025900 and 20261224235820: a database at main's bodies passes 20261224030000 and 20261224235830 for the five
-- functions and ends at production's bodies; production's bodies are left alone; unknown bodies are refused; the undos restore main's.
-- Bodies only: no reader is called here. What they answer is covered by their own contracts.
\set ON_ERROR_STOP on
\set tag `echo '$live$'`
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.vehicles') IS NOT NULL THEN
    RAISE EXCEPTION 'Needs an empty contract database';
  END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated; END IF;
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role; END IF;
END $$;
SET check_function_bodies = off;  -- main's facet body is LANGUAGE sql over tables this database does not have
SET statement_timeout = '60s';
CREATE SCHEMA IF NOT EXISTS extensions;
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF; RAISE NOTICE 'PASS %', label;
END $$;
-- md5 of pg_get_functiondef, first 8, in one fixed order: class, price, face, fold, facets.
CREATE FUNCTION pg_temp.defs() RETURNS text LANGUAGE sql SET search_path = public, extensions AS $$
  SELECT string_agg(coalesce(left(md5(pg_get_functiondef(to_regprocedure(f))), 8), 'none'), ' ' ORDER BY n)
  FROM unnest(ARRAY['public.nuke_build_class(uuid)', 'public.get_class_stratified_price(uuid)', 'public.vehicle_card_face_live(uuid[])',
    'public.vehicle_card_face_fold_compute(uuid[])', 'public.vehicle_facet_items(uuid,text)']) WITH ORDINALITY x(f, n) $$;
-- Row version, body, settings, owner and grants: a skipped run must not even rewrite a function.
CREATE FUNCTION pg_temp.rows() RETURNS text LANGUAGE sql AS $$
  SELECT string_agg(concat_ws('|', proname, xmin, ctid, md5(prosrc), proconfig, prosecdef, proowner, proacl), E'\n' ORDER BY proname)
  FROM pg_proc WHERE pronamespace = 'public'::regnamespace $$;

-- The error a whole file stops with, or 'ran'. Run as one statement, so the first error is the one returned and nothing stays.
CREATE FUNCTION pg_temp.refusal(p_file text) RETURNS text LANGUAGE plpgsql AS $$ BEGIN
  EXECUTE regexp_replace(p_file, '^(BEGIN|COMMIT);$', '', 'gn');
  RETURN 'ran';
EXCEPTION WHEN raise_exception THEN RETURN SQLERRM;
END $$;
\set step_a `cat supabase/migrations/20261224025900_card_readers_main_level.sql`
\set step_b `cat supabase/migrations/20261224235820_card_fold_and_facets_main_level.sql`
\set undo_a `cat supabase/sql/revert_20261224025900_card_readers_main_level.sql`

-- Production's facet body is the text 20261224235830 holds; the undo turns it into main's, checked against the replay's md5.
\set facets `sed -n "/^SELECT pg_temp.swap_definition('public.vehicle_facet_items(uuid,text)'/,/^[$]live[$]);/p" supabase/migrations/20261224235830_record_more_live_app_readers.sql`
SELECT split_part(:'facets', :'tag', 2) \gexec
\ir helpers/card_readers_main_bodies_20261224.sql

-- 20261224030000's own function block, without search_vehicles_in_band, which main already brings to the body it pins.
\set readers `cat supabase/migrations/20261224030000_vehicle_description_reads_by_id.sql`
SELECT regexp_replace(substring(:'readers' FROM 'DO \$functions\$.*END \$functions\$'),
  ',\s*\(''public\.search_vehicles_in_band.*?\$a\$\]\)(?=\s*\) x\()', '') AS by_id \gset

-- 1. Without the step 20261224030000 stops on main's bodies.
\set ON_ERROR_STOP off
:by_id;
\set ON_ERROR_STOP on
SELECT pg_temp.ok('20261224030000 refuses main''s bodies', :'LAST_ERROR_MESSAGE' LIKE '%nuke_build_class(uuid) is not the body this was written from%'
  AND pg_temp.defs() = '9a724250 1d496b31 1b7b0fce none 9beed39d');
SELECT pg_temp.rows() AS main_rows \gset

-- 2. The step, then 20261224030000's block. The fold is for the service role only.
\ir ../migrations/20261224025900_card_readers_main_level.sql
SELECT pg_temp.ok('level gives the bodies 20261224030000 pins', pg_temp.defs() = 'ec6a78bd e27ca0b9 e13b993d ccacbdc9 9beed39d');
SELECT pg_temp.ok('the fold runs for the service role only', has_function_privilege('service_role', f, 'EXECUTE')
  AND NOT has_function_privilege('anon', f, 'EXECUTE') AND NOT has_function_privilege('authenticated', f, 'EXECUTE'))
FROM (SELECT 'public.vehicle_card_face_fold_compute(uuid[])'::regprocedure AS f) x;
SELECT pg_temp.rows() AS leveled \gset
\ir ../migrations/20261224025900_card_readers_main_level.sql
SELECT pg_temp.ok('a second run changes nothing', pg_temp.rows() = :'leveled');
\ir revert_20261224025900_card_readers_main_level.sql
SELECT pg_temp.ok('undo gives main''s bodies back', pg_temp.defs() = '9a724250 1d496b31 1b7b0fce none 9beed39d');
\ir ../migrations/20261224025900_card_readers_main_level.sql
:by_id;
SELECT pg_temp.ok('20261224030000 then gives production''s first three', pg_temp.defs() = '8616967e fb3fdf98 07921800 8303b8e0 9beed39d');

-- 3. Fold and facets from main's bodies, then 20261224235830's facet statement is a skip.
SELECT replace(:'facets', 'pg_temp.swap_definition', 'pg_temp.swap_for_test') AS facet_step \gset
CREATE FUNCTION pg_temp.swap_for_test(p_fn text, p_from text, p_to text, p_definition text) RETURNS text LANGUAGE plpgsql
SET search_path = public, extensions AS $$
DECLARE v_now text := md5(pg_get_functiondef(to_regprocedure(p_fn))); BEGIN
  IF v_now = p_to THEN RETURN 'skipped'; END IF;
  RETURN CASE WHEN v_now = p_from THEN 'would write' ELSE 'refused' END;
END $$;
\set fold_only `sed "/^SELECT pg_temp.level('public.vehicle_card_face_fold_compute/,/);\$/d" supabase/sql/revert_20261224235820_card_fold_and_facets_main_level.sql`
:fold_only
SELECT pg_temp.ok('main''s facet body is b1ca78b5', pg_temp.defs() = '8616967e fb3fdf98 07921800 8303b8e0 b1ca78b5');
:facet_step
\gset facet_
SELECT pg_temp.ok('20261224235830 refuses main''s facet body', :'facet_swap_for_test' = 'refused');
\ir ../migrations/20261224235820_card_fold_and_facets_main_level.sql
SELECT pg_temp.ok('all five end at production''s bodies', pg_temp.defs() = '8616967e fb3fdf98 07921800 73c6ef91 9beed39d');
:facet_step
\gset facet_
SELECT pg_temp.ok('20261224235830 then skips the facets', :'facet_swap_for_test' = 'skipped');

-- 4. Production's bodies: both steps write nothing, and the first undo refuses them.
SELECT pg_temp.rows() AS live \gset
\ir ../migrations/20261224025900_card_readers_main_level.sql
\ir ../migrations/20261224235820_card_fold_and_facets_main_level.sql
SELECT pg_temp.ok('no-op on production''s bodies', pg_temp.rows() = :'live');
SELECT pg_temp.ok('the first undo refuses production''s bodies',
  pg_temp.refusal(:'undo_a') LIKE '%not a body this file knows (md5 73c6ef91%' AND pg_temp.rows() = :'live');
\ir revert_20261224235820_card_fold_and_facets_main_level.sql
SELECT pg_temp.ok('the second undo gives the bodies before it', pg_temp.defs() = '8616967e fb3fdf98 07921800 8303b8e0 b1ca78b5');
\ir ../migrations/20261224235820_card_fold_and_facets_main_level.sql

-- 5. Any other body is refused and kept.
ALTER FUNCTION public.nuke_build_class(uuid) SET work_mem = '8MB';
ALTER FUNCTION public.vehicle_facet_items(uuid, text) SET work_mem = '8MB';
SELECT pg_temp.rows() AS other \gset
SELECT pg_temp.ok('an unknown body is refused and kept',
  pg_temp.refusal(:'step_a') LIKE 'public.nuke_build_class(uuid) is not a body this file knows%'
  AND pg_temp.refusal(:'step_b') LIKE 'public.vehicle_facet_items(uuid,text) is not a body this file knows%' AND pg_temp.rows() = :'other');
ALTER FUNCTION public.nuke_build_class(uuid) RESET work_mem;
ALTER FUNCTION public.vehicle_facet_items(uuid, text) RESET work_mem;
ALTER FUNCTION public.vehicle_card_face_fold_compute(uuid[]) SET work_mem = '8MB';
SELECT pg_temp.rows() AS other \gset
SELECT pg_temp.ok('an unknown fold body is refused and kept',
  pg_temp.refusal(:'step_a') LIKE 'vehicle_card_face_fold_compute(uuid[]) is not a body this file knows%' AND pg_temp.rows() = :'other');

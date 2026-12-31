-- Fresh PG17, run from root with scripts/ci/run-db-contracts.sh test_classified_ask_finds_short_page.sql
-- classified_ask_finds: main's files replayed to production's body, then the 'position' sort on a short page.
\set ON_ERROR_STOP on
\ir test_classified_live_reads.sql

-- 1. Main's own steps for this function, in order. Two files change other functions too: only the part for this
--    function is run from them. Every step checks the md5 it starts from and the md5 it leaves.
CREATE FUNCTION pg_temp.finds_md5() RETURNS text LANGUAGE sql AS
  $$SELECT string_agg(md5(prosrc), ',') FROM pg_proc WHERE proname = 'classified_ask_finds'$$;
\ir ../migrations/20261213143307_classified_private_seller_scope.sql
\set part `echo 'DO $step$ DECLARE target regprocedure; src text; replacement text; BEGIN'; sed -n '/^  target := .public.classified_ask_finds(/,/^  END IF;/p' supabase/migrations/20261213172200_classified_project_terms.sql; echo 'END $step$;'`
:part
\ir ../migrations/20261213181627_classified_frame_disclosures.sql
\set part `echo 'DO $step$ DECLARE target regprocedure; src text; replacement text; BEGIN'; sed -n '/^  target := .public.classified_ask_finds(/,/^  END IF;/p' supabase/migrations/20261215222300_classified_parts_only.sql; echo 'END $step$;'`
:part
\ir ../migrations/20261215233600_classified_project_read.sql
\ir ../migrations/20261216014600_classified_project_leads.sql
\ir ../migrations/20261216030400_classified_transmission_evidence.sql
\ir ../migrations/20261216054800_classified_display_names.sql
\ir ../migrations/20261216075000_classified_missing_drivetrain.sql
\ir ../migrations/20261216082700_classified_frame_disclosures.sql
SELECT pg_temp.ok('main ends at the body the fast paths were added to',
  pg_temp.finds_md5() = 'e742f3be9f7bc8537a4b35372fac1087');

-- 20261224010000 for this function: its text reader, and its own loop with this function's entry only.
-- These rows carry no text or listing link, which the reader and the page now ask for.
ALTER TABLE public.vehicle_observations ADD content_text text, ADD kind text, ADD is_superseded boolean DEFAULT false,
  ADD source_url text;
\set reader `f=supabase/migrations/20261224010000_observation_text_reads_by_id.sql; echo 'CREATE SCHEMA viewer_text; GRANT USAGE ON SCHEMA viewer_text TO anon, authenticated, service_role;'; sed -n '/^CREATE OR REPLACE FUNCTION viewer_text.observation_text(/,/^\$function\$;/p' $f`
:reader
\set by_id `f=supabase/migrations/20261224010000_observation_text_reads_by_id.sql; sed -n '/^DO \$functions\$/,/^  FOR r IN SELECT/p' $f; sed -n "/^    ('public.classified_ask_finds(/,/\]),\$/p" $f | sed '$s/,$//'; sed -n '/^    ) x(fn, was, becomes/,/^END \$functions\$;/p' $f`
\set ON_ERROR_STOP off
:by_id
SELECT :'SQLSTATE' <> '00000' AS refused \gset
\set ON_ERROR_STOP on
SELECT pg_temp.ok('without the fast paths recorded, 20261224010000 refuses this function',
  :'refused' AND pg_temp.finds_md5() = 'e742f3be9f7bc8537a4b35372fac1087');
\ir ../migrations/20261223235900_classified_ask_finds_fast_paths.sql
\ir ../migrations/20261223235900_classified_ask_finds_fast_paths.sql
SELECT pg_temp.ok('fast paths recorded', pg_temp.finds_md5() = 'f2c0b7d17556fecb926574048b4f5f75');
\ir revert_20261223235900_classified_ask_finds_fast_paths.sql
SELECT pg_temp.ok('and undone', pg_temp.finds_md5() = 'e742f3be9f7bc8537a4b35372fac1087');
\ir ../migrations/20261223235900_classified_ask_finds_fast_paths.sql
:by_id
SELECT pg_temp.ok('20261224010000 now applies to this function', pg_temp.finds_md5() = 'd01f4539c8443ab6271eef436672a81d');
\ir ../migrations/20261225002000_classified_ask_finds_short_page.sql
SELECT pg_temp.ok('main reaches the fixed body', pg_temp.finds_md5() = 'b23b9ccc0dc4862a34a5f86cfd777549');

-- 2. Production's body, through the undo. The first file writes nothing there.
\ir revert_20261225002000_classified_ask_finds_short_page.sql
\ir ../migrations/20261223235900_classified_ask_finds_fast_paths.sql
SELECT pg_temp.ok('the undo is production''s body and the first file leaves it alone',
  pg_temp.finds_md5() = 'cdc0f102dfb1b457e85097bcdb41d3fd');

-- Three copies to compare with: production's body; the fixed body with no 'position' fast path, which is the full
-- query for every call; and the fixed body that raises when it reaches the full query.
CREATE FUNCTION pg_temp.copy_finds(p_name text, p_was text, p_now text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE v_def text;
BEGIN
  SELECT pg_get_functiondef(oid) INTO STRICT v_def FROM pg_proc WHERE proname = 'classified_ask_finds';
  IF array_length(string_to_array(v_def, p_was), 1) <> 2 THEN RAISE EXCEPTION 'nothing to change for %', p_name; END IF;
  v_def := replace(v_def, p_was, p_now);
  EXECUTE replace(v_def, 'FUNCTION public.classified_ask_finds(', format('FUNCTION public.%I(', p_name));
END $$;
SELECT pg_temp.copy_finds('finds_before', '  IF v_pos_fallback THEN', '  IF v_pos_fallback THEN');
\ir ../migrations/20261225002000_classified_ask_finds_short_page.sql
\ir ../migrations/20261225002000_classified_ask_finds_short_page.sql
SELECT pg_temp.ok('production reaches the same fixed body', pg_temp.finds_md5() = 'b23b9ccc0dc4862a34a5f86cfd777549');
SELECT pg_temp.copy_finds('finds_full', 'AND v_offset <= 500 THEN', 'AND false THEN');
SELECT pg_temp.copy_finds('finds_fast_only', '  IF v_pos_fallback THEN',
  '  IF v_pos_fallback THEN RAISE EXCEPTION ''full query'' USING ERRCODE = ''P0F01'';');

-- 3. Boards by region. zz: five ads with a price position and one parts-only ad whose position would put it first.
--    yy: the same and an ad with no position. xx: no parts-only ad. ww: 70 parts-only ads and three others.
CREATE TEMP TABLE put AS
  SELECT i, 'zz' AS region, (i-200)/100.0 AS share, i=201 AS parts FROM generate_series(201,206) i UNION ALL
  SELECT i, 'yy', CASE WHEN i<217 THEN (i-210)/100.0 END, i=211 FROM generate_series(211,217) i UNION ALL
  SELECT i, 'xx', (i-220)/100.0, false FROM generate_series(221,225) i UNION ALL
  SELECT i, 'ww', (i-230)/100.0, i<=300 FROM generate_series(231,303) i;
UPDATE public.classified_asks_live a SET region_code=p.region, position_share=p.share, taste=61, current_price=100+p.i,
  tier='under_5k', source_platform='facebook_marketplace',
  card=a.card || CASE WHEN p.parts THEN '{"marketplace_parts_only":true}'::jsonb ELSE '{}'::jsonb END
FROM put p WHERE a.vehicle_id=md5(p.i::text)::uuid;
SELECT public.classified_ask_board_population_refresh();

-- One answer: matching, then the ads in the order returned. As anon, like the app.
CREATE FUNCTION pg_temp.page(p_fn text, p_region text, p_limit int, p_offset int, p_sort text DEFAULT 'position') RETURNS text
LANGUAGE plpgsql AS $$
DECLARE b jsonb;
BEGIN
  EXECUTE format('SELECT public.%I(false,false,p_hours=>720,p_regions=>ARRAY[upper($1)],p_limit=>$2,p_offset=>$3,p_sort=>$4)', p_fn)
    INTO b USING p_region, p_limit, p_offset, p_sort;
  RETURN (b->>'matching') || ':' || coalesce((SELECT string_agg(p.i::text, ' ' ORDER BY r.n)
    FROM jsonb_array_elements(b->'rows') WITH ORDINALITY r(v, n) JOIN put p ON md5(p.i::text)::uuid::text = r.v->>'vehicle_id'), '');
EXCEPTION WHEN SQLSTATE 'P0F01' THEN RETURN 'full query';
END $$;
GRANT SELECT ON put TO anon;
SET ROLE anon;
SELECT pg_temp.ok('production leaves the parts-only ad out of a short page',
  pg_temp.page('finds_before','zz',60,0) = '6:202 203 204 205 206');
SELECT pg_temp.ok('a short page returns it, last',
  pg_temp.page('classified_ask_finds','zz',60,0) = '6:202 203 204 205 206 201');
SELECT pg_temp.ok('a full page does not hold it, and the next page does',
  pg_temp.page('classified_ask_finds','zz',5,0) = '6:202 203 204 205 206'
  AND pg_temp.page('classified_ask_finds','zz',5,5) = '6:201');
SELECT pg_temp.ok('an offset past the end is empty with the same count',
  pg_temp.page('classified_ask_finds','zz',60,60) = '6:' AND pg_temp.page('classified_ask_finds','xx',60,60) = '5:');
SELECT pg_temp.ok('no parts-only ad: the fast path answers, short page, full page and past the end',
  pg_temp.page('finds_fast_only','xx',60,0) = '5:221 222 223 224 225'
  AND pg_temp.page('finds_fast_only','xx',3,0) = '5:221 222 223' AND pg_temp.page('finds_fast_only','xx',60,60) = '5:');
SELECT pg_temp.ok('a full page with a parts-only ad among the rows checked: the fast path answers',
  pg_temp.page('finds_fast_only','zz',5,0) = '6:202 203 204 205 206');
SELECT pg_temp.ok('only a page that did not fill reaches the full query', pg_temp.page('finds_fast_only','zz',6,0) = 'full query'
  AND pg_temp.page('finds_fast_only','zz',5,5) = 'full query');
SELECT pg_temp.ok('every ''position'' page equals the full query''s',
  count(*) = 96 AND bool_and(pg_temp.page('classified_ask_finds',r,l,o) = pg_temp.page('finds_full',r,l,o)))
FROM unnest(ARRAY['zz','yy','xx','ww']) r, unnest(ARRAY[1,3,5,6,7,60]) l, unnest(ARRAY[0,1,5,70]) o;

-- 4. Every other sort, whole answer against production's body: no filter, region, band,
--    case, tier, source, low ask and private seller.
CREATE FUNCTION pg_temp.whole(p_fn text, p_args text, p_sort text) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE b jsonb;
BEGIN
  EXECUTE format('SELECT public.%I(%s, p_hours=>720, p_sort=>%L)', p_fn, p_args, p_sort) INTO b;
  RETURN b;
END $$;
BEGIN;
SELECT pg_temp.ok('other sorts equal production''s body',
  count(*) = 45 AND bool_and(a = b) AND count(*) FILTER (WHERE jsonb_array_length(a->'rows') > 0) >= 30)
FROM (SELECT pg_temp.whole('classified_ask_finds', f, s) a, pg_temp.whole('finds_before', f, s) b
  FROM unnest(ARRAY['newest','nearest','band','price','merit']) s,
    unnest(ARRAY['false,false', 'false,false,p_regions=>ARRAY[''ZZ'',''YY'']', 'false,false,p_min_taste=>60,p_limit=>10',
      'false,false,p_cabinet=>4::smallint,p_offset=>60', 'false,false,p_tier=>''under_5k''',
      'false,false,p_sources=>ARRAY[''facebook_marketplace'']', 'true,false', 'false,true', 'true,true']) f0(f0),
    LATERAL (SELECT f0 || ',p_lat=>36.1,p_lng=>-115.1') x(f)) q;
SELECT pg_temp.ok('and so does the whole board by position', pg_temp.whole('classified_ask_finds', 'false,false', 'position')
  = pg_temp.whole('finds_before', 'false,false', 'position'));
COMMIT;
RESET ROLE;

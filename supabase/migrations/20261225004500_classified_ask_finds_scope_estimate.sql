-- classified_ask_finds: the deals board's three project sorts stop reading the whole table to find their rows.
--
-- FAULT. 'discovery', 'projects' and 'project_leads' pick their ads in one step ("scope") that asked for
-- current_price >= 100 AND current_price < 'Infinity'. The table has row security and numeric comparisons are not
-- leakproof, so for anon the planner may not use the price statistics: it takes each bound for half the table and the
-- two together for 1 row (as the admin role: 87,246). The step holds 22,613. For "1 row" it walks
-- idx_classified_asks_live_platform_region_price, an index with no file in this repo, and visits the table for about
-- 70,000 of its rows: 70,723 blocks for a 160-ad page. Blocks not in memory are read from disk.
-- pg_stat_statements, 2026-12-23 09:33Z to 12-24 21:38Z: 116 calls from the site, mean 9.5 s, 14,855 blocks read each.
--
-- FIX. The same rows, asked for without the range: 'Infinity' and 'NaN' are named beside the placeholder prices.
-- (NaN sorts above Infinity, so the old range excluded both; NULL and -Infinity fail ">= 100" either way.)
--
-- MEASURED, production, read-only, 2026-12-24 21:38Z to 22:04Z (EXPLAIN ANALYZE of the statement, values in place, as anon):
--   blocks touched   discovery 73,575 to 3,495   projects 80,174 to 12,457   project_leads 84,715 to 17,105
--   cold             discovery, 22:03Z, new first: 0.48 s and 451 blocks read, then the old one 8.4 s and 18,730. The 'newest'
--                    page it is built from, unchanged here, took 3.3 s and 2,266 blocks just before: about 11.6 to 3.8 s in all
--   warm             discovery 329 to 147 ms; projects and project_leads about the same as before
--   answers          old and new in one snapshot are identical: 27, 66 and 83 rows
--   the price test   agrees on all 77,332 rows, and on NaN, Infinity, -Infinity, NULL and the edges of the range
-- Undo: supabase/sql/revert_20261225004500_classified_ask_finds_scope_estimate.sql
-- Contract: supabase/sql/test_classified_ask_finds_scope_estimate.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '10s';

DO $scope_estimate$
DECLARE
  v_fn constant regprocedure := 'public.classified_ask_finds(boolean,boolean,text,uuid,text,text,integer,integer,integer,double precision,double precision,integer,integer,text,text,integer,integer,text[],text[],timestamptz,uuid,timestamptz,smallint)';
  v_was constant text := $was$        AND f.current_price >= 100 AND f.current_price < 'Infinity'::numeric AND f.current_price NOT IN (123,1234,12345,123456)
$was$;
  v_now constant text := $now$        -- 'Infinity' and 'NaN' are named, not bounded with "<". Under row security the planner cannot use the price
        -- statistics, takes a lower and an upper bound together for one row, and reads the whole table by price.
        AND f.current_price >= 100 AND f.current_price NOT IN (123,1234,12345,123456,'Infinity','NaN')
$now$;
  v_md5 text;
  v_def text;
BEGIN
  SELECT md5(prosrc), pg_get_functiondef(oid) INTO v_md5, v_def FROM pg_proc WHERE oid = v_fn;
  IF v_md5 NOT IN (
       'b23b9ccc0dc4862a34a5f86cfd777549',  -- after 20261225002000
       'b50774f7063fe9b1e4cc58a1348afe8b'   -- after this file
     ) THEN
    RAISE EXCEPTION 'classified_ask_finds is not a body this file knows (md5 %)', v_md5;
  END IF;
  IF v_md5 = 'b23b9ccc0dc4862a34a5f86cfd777549' THEN
    IF array_length(string_to_array(v_def, v_was), 1) <> 2 THEN
      RAISE EXCEPTION 'classified_ask_finds: the passage to change is not there once';
    END IF;
    EXECUTE replace(v_def, v_was, v_now);
    SELECT md5(prosrc) INTO v_md5 FROM pg_proc WHERE oid = v_fn;
    IF v_md5 <> 'b50774f7063fe9b1e4cc58a1348afe8b' THEN
      RAISE EXCEPTION 'classified_ask_finds did not become the reviewed body (md5 %)', v_md5;
    END IF;
  END IF;
END
$scope_estimate$;

COMMIT;

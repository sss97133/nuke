-- Empty disposable PG17 only: psql -X -v ON_ERROR_STOP=1 -d dm_refinement_short_serial_index -f this-file.sql
-- Contract for 20261225013000_short_serial_approved_index.sql. Runs the short-serial contract first, unchanged. Synthetic rows only.
--   * the function is untouched, and its page is the same pairs in the same order with and without the index;
--   * the page, planned as the function plans it, reads the new index;
--   * the undo removes the index, and a changed function body stops the migration.
\ir test_short_serial_pairs.sql

-- 300 pairs of this lane, some of which the page must refuse, among 6,000 of another lane.
INSERT INTO vehicles (id, year, make, model) SELECT pg_temp.v(n), 1968, 'Chevrolet', 'Camaro' FROM generate_series(100000, 112599) n;
INSERT INTO merge_proposals (id, vehicle_a_id, vehicle_b_id, detection_source, status, ai_decision, ai_verified, match_tier, ai_confidence, preferred_primary)
  SELECT md5('pair' || n)::uuid, pg_temp.v(100000 + 2 * n), pg_temp.v(100001 + 2 * n), CASE WHEN n < 300 THEN 'short_serial_v1' ELSE 'another_lane' END,
         CASE WHEN n % 10 = 1 THEN 'pending' ELSE 'approved' END, CASE WHEN n % 10 = 2 THEN 'SKIP' ELSE 'MERGE' END, n % 10 <> 3, 1, 0.95,
         CASE WHEN n % 2 = 0 THEN 'A' ELSE 'B' END
    FROM generate_series(0, 6299) n;
UPDATE vehicles SET status = 'merged' WHERE id IN (SELECT pg_temp.v(100000 + 2 * n + CASE WHEN n % 2 = 0 THEN 1 ELSE 0 END) FROM generate_series(4, 299, 10) n);
ANALYZE merge_proposals;
ANALYZE vehicles;

-- The function's own SELECT, taken from its body so the two cannot drift apart.
CREATE FUNCTION pg_temp.page_sql() RETURNS text LANGUAGE sql AS $$
  SELECT replace(replace(substring(prosrc FROM 'FOR q IN\s+(SELECT .*SKIP LOCKED)'), 'p_after', '$1'), 'p_max', '$2')
    FROM pg_proc WHERE oid = 'public.fold_short_serial_pairs(boolean,integer,uuid)'::regprocedure $$;
SELECT pg_temp.ok('the page was found in the body', pg_temp.page_sql() LIKE '%short_serial_v1%LIMIT $2%SKIP LOCKED');
CREATE FUNCTION pg_temp.page(p_after uuid, p_max int) RETURNS text LANGUAGE plpgsql AS $$
DECLARE r record; out text := ''; BEGIN
  FOR r IN EXECUTE pg_temp.page_sql() USING p_after, p_max LOOP out := out || to_jsonb(r)::text || E'\n'; END LOOP;
  RETURN out; END $$;
CREATE FUNCTION pg_temp.page_plan() RETURNS text LANGUAGE plpgsql SET plan_cache_mode = force_generic_plan AS $$
DECLARE l text; out text := ''; BEGIN
  EXECUTE 'PREPARE ss_page(uuid, int) AS ' || pg_temp.page_sql();
  FOR l IN EXECUTE 'EXPLAIN (COSTS OFF) EXECUTE ss_page(NULL, 40)' LOOP out := out || l || E'\n'; END LOOP;
  DEALLOCATE ss_page; RETURN out; END $$;

CREATE TEMP TABLE ss_ask (n serial, p_after uuid, p_max int);
INSERT INTO ss_ask (p_after, p_max) VALUES (NULL, 1), (NULL, 10), (NULL, 40), (NULL, 50), (NULL, 1000), ('ffffffff-ffff-ffff-ffff-ffffffffffff', 40);
INSERT INTO ss_ask (p_after, p_max) SELECT md5('pair' || n)::uuid, 40 FROM generate_series(0, 299, 25) n;
CREATE TEMP TABLE ss_page_before AS SELECT n, pg_temp.page(p_after, p_max) AS rows FROM ss_ask;
CREATE TEMP TABLE ss_dry_before AS SELECT fold_short_serial_pairs(false, 50) AS r;
CREATE TEMP TABLE ss_fn_before AS SELECT to_jsonb(p) AS f FROM pg_proc p WHERE oid = 'public.fold_short_serial_pairs(boolean,integer,uuid)'::regprocedure;
SELECT pg_temp.ok('the full page is the 180 pairs above and the one the short-serial contract leaves approved (815, its witness gone)',
  (SELECT array_length(string_to_array(rows, E'\n'), 1) - 1 = 181 AND rows LIKE '%' || pg_temp.v(815) || '%' FROM ss_page_before WHERE n = 5));
SELECT pg_temp.ok('before, the page does not have this index', pg_temp.page_plan() NOT LIKE '%short_serial_approved%');

\ir ../migrations/20261225013000_short_serial_approved_index.sql
SELECT pg_temp.ok('the page reads the new index', pg_temp.page_plan() LIKE '%Index Scan using idx_merge_proposals_short_serial_approved%');
SELECT pg_temp.ok('and needs no sort', pg_temp.page_plan() NOT LIKE '%Sort%');
SELECT pg_temp.ok(format('page %s is the same pairs in the same order', a.n), pg_temp.page(a.p_after, a.p_max) = b.rows) FROM ss_ask a JOIN ss_page_before b USING (n) ORDER BY a.n;
SELECT pg_temp.ok('a dry run answers the same', fold_short_serial_pairs(false, 50) = r) FROM ss_dry_before;
SELECT pg_temp.ok('the function is untouched', to_jsonb(p) = f) FROM ss_fn_before, pg_proc p WHERE p.oid = 'public.fold_short_serial_pairs(boolean,integer,uuid)'::regprocedure;
\ir ../migrations/20261225013000_short_serial_approved_index.sql
SELECT pg_temp.ok('a second run keeps it', to_regclass('public.idx_merge_proposals_short_serial_approved') IS NOT NULL);

\ir revert_20261225013000_short_serial_approved_index.sql
SELECT pg_temp.ok('the undo removes it', to_regclass('public.idx_merge_proposals_short_serial_approved') IS NULL);

DO $$ BEGIN EXECUTE replace(pg_get_functiondef('public.fold_short_serial_pairs(boolean,integer,uuid)'::regprocedure), 'ORDER BY m.id', 'ORDER BY  m.id'); END $$;
SELECT pg_temp.ok('the body was changed for the next check', md5(prosrc) <> '25ba61d3be04571355d922cbaf7808ed')
  FROM pg_proc WHERE oid = 'public.fold_short_serial_pairs(boolean,integer,uuid)'::regprocedure;
\set ON_ERROR_STOP off
\ir ../migrations/20261225013000_short_serial_approved_index.sql
ROLLBACK;
\set ON_ERROR_STOP on
SELECT pg_temp.ok('a body it does not know stops it', to_regclass('public.idx_merge_proposals_short_serial_approved') IS NULL);

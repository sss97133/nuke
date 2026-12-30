-- Contract for 20261230113000_done_checks_counted_days. Fixture: the tables and helpers of test_done_checks.sql, by way of test_done_check_evidence.sql,
-- which this file runs first. Run from the repo root in an empty database named dm_refinement_<name>.
-- ALLOW_RAW_TESTIMONY_WRITE: synthetic fixture rows in an empty disposable PG17 database only (stub tables, not production).
-- Covers: a count below zero, without a population or above it is a failed count and stops nothing; a failed day is never a counted one, for an old
-- zero, a falling row, a count that was repaired and a first count that came late; finished work that comes undone waits, then rings, and never
-- reads as moving; a rewritten count is counted again the same day, keeps the old readings, is compared only with itself, and neither ends its alarm
-- nor starts the clock anew; the alarm of a row that was taken out ends; the three counts it rewrites, on rows that must count and rows that must
-- not; it runs twice; its undo brings back the state before it and it applies again after that. Synthetic rows only.
\ir test_done_check_evidence.sql
\set ON_ERROR_STOP on
DELETE FROM public.job_health_failures; DELETE FROM public.done_check_runs; DELETE FROM public.done_checks;
\ir ../migrations/20261230091500_done_checks.sql
\ir ../migrations/20261230103000_done_check_evidence.sql
CREATE TEMP TABLE before AS SELECT key, expectation, count_sql, stall_days, said_done_in FROM public.done_checks;
CREATE TEMP TABLE view_before AS SELECT pg_get_viewdef('public.v_done_checks'::regclass) AS def, obj_description('public.v_done_checks'::regclass) AS note,
  (SELECT p.prosrc FROM pg_proc p WHERE p.oid = 'public.done_checks_record()'::regprocedure) AS src, relacl, reloptions FROM pg_class WHERE oid = 'public.v_done_checks'::regclass;
INSERT INTO public.done_check_runs (key, run_day, left_n, of_n, ms) SELECT key, public.t_day(0), 100, 1000, 1 FROM public.done_checks;
\ir ../migrations/20261230113000_done_checks_counted_days.sql
\ir ../migrations/20261230113000_done_checks_counted_days.sql
SELECT public.t_ok((SELECT count(*) = 4 AND bool_and(u.sql_md5 = md5(b.count_sql) AND u.left_n = 100) FROM public.done_check_runs u JOIN before b USING (key)), 'a reading keeps the query that gave it');
SELECT public.t_ok((SELECT string_agg(key, ' ' ORDER BY key) = 'approved-duplicates-merged cars-at-auction-with-an-estimate sale-days-inside-their-event'
  FROM public.done_checks c JOIN before b USING (key) WHERE c.count_sql <> b.count_sql), 'three counts are rewritten');
SELECT public.t_ok((SELECT count(*) = 4 AND bool_and(c.expectation <> b.expectation AND c.stall_days = b.stall_days AND c.said_done_in = b.said_done_in)
  FROM public.done_checks c JOIN before b USING (key)), 'four expectations are');
SELECT public.t_ok(public.t_state('chassis-numbers-without-padding') = 'stuck' AND public.t_state('approved-duplicates-merged') = 'new', 'a rewritten count awaits its first reading');
SELECT public.t_ok((SELECT c.relacl = v.relacl AND c.reloptions = v.reloptions FROM pg_class c, view_before v WHERE c.oid = 'public.v_done_checks'::regclass), 'same grants and invoker mode');

-- The three counts it rewrites, over rows that must count and rows that must not.
DROP TABLE IF EXISTS public.auction_events CASCADE;   -- the fixture's own stand-in, which the alarm functions no longer read
CREATE TABLE public.vehicles (id integer PRIMARY KEY, is_public boolean DEFAULT true, year integer DEFAULT 1970, deleted_at timestamptz, merged_into_vehicle_id integer REFERENCES public.vehicles (id), vin text);
CREATE TABLE public.merge_proposals (vehicle_a_id integer, vehicle_b_id integer, status text DEFAULT 'approved', executed_at timestamptz, reviewed_at timestamptz, created_at timestamptz DEFAULT now() - interval '9 days');
CREATE TABLE public.auction_events (vehicle_id integer REFERENCES public.vehicles (id), source text DEFAULT 'house', source_url text, auction_end_date timestamptz, created_at timestamptz DEFAULT '2026-02-13', duplicate_of integer);
CREATE TABLE public.sale_event_url_rules (source_slug text, enabled boolean, url_pattern text);
CREATE TABLE public.sale_events (source_slug text, sale_event_key text, starts_on date, ends_on date);
CREATE TABLE public.nuke_estimates_v2 (vehicle_id integer REFERENCES public.vehicles (id), run_id text);
CREATE TABLE public.pricing_config (key text, value text);
CREATE FUNCTION public.t_count(p_key text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE r text; BEGIN EXECUTE 'SELECT coalesce(x.left_n::text, ''none'') || '' of '' || x.of_n FROM (' || (SELECT count_sql FROM public.done_checks WHERE key = p_key) || ') x' INTO r; RETURN r; END $$;
SELECT public.t_ok(public.t_count('sale-days-inside-their-event') = 'none of 0' AND public.t_count('cars-at-auction-with-an-estimate') = 'none of 0', 'a source that stopped is not finished work');
SELECT public.t_ok(public.t_count('approved-duplicates-merged') = '0 of 0' AND public.t_count('chassis-numbers-without-padding') = '0 of 0', 'nothing waiting is finished work');
INSERT INTO public.vehicles (id, deleted_at, merged_into_vehicle_id, is_public, year) VALUES (1, NULL, NULL, true, 1970), (2, NULL, NULL, true, 1970), (3, now(), 1, true, 1970), (4, now(), NULL, true, 1970),
  (5, now(), NULL, true, 1970), (6, NULL, NULL, false, 1970), (7, NULL, NULL, true, NULL), (8, NULL, NULL, true, 1970);
INSERT INTO public.merge_proposals (vehicle_a_id, vehicle_b_id, reviewed_at) VALUES
  (1, 2, now() - interval '3 days'), (1, 2, NULL), (1, 4, now() - interval '3 days'),                                               -- left: both live; never reviewed but old; one deleted instead of merged
  (1, 8, now() - interval '3 hours'), (1, 3, now() - interval '3 days'), (4, 5, now() - interval '3 days'), (1, 99, now() - interval '3 days');  -- not: of today; merged; both gone; one never there
SELECT public.t_ok(public.t_count('approved-duplicates-merged') = '3 of 7', 'pairs: ' || public.t_count('approved-duplicates-merged'));
INSERT INTO public.sale_event_url_rules VALUES ('house', true, 'house\.com/([a-z0-9-]+)/docket/');
INSERT INTO public.sale_events VALUES ('house', 'spring-2026', '2026-03-20', '2026-03-22');
INSERT INTO public.auction_events (vehicle_id, source_url, auction_end_date, duplicate_of) VALUES (1, 'https://house.com/spring-2026/docket/1', '2026-03-21', NULL),
  (1, 'https://house.com/spring-2026/docket/2', '2026-06-01', NULL), (1, 'https://house.com/autumn-2026/docket/3', NULL, NULL), (1, 'https://house.com/spring-2026/docket/4', NULL, 7);
SELECT public.t_ok(public.t_count('sale-days-inside-their-event') = '2 of 3', 'sale days: ' || public.t_count('sale-days-inside-their-event'));
UPDATE public.sale_event_url_rules SET enabled = false;
SELECT public.t_ok(public.t_count('sale-days-inside-their-event') = 'none of 0', 'a calendar that is switched off is not finished work');
DELETE FROM public.auction_events;
INSERT INTO public.pricing_config VALUES ('scoring_v2_run', 'now');
INSERT INTO public.nuke_estimates_v2 VALUES (1, 'now'), (2, 'an older run');
INSERT INTO public.auction_events (vehicle_id, auction_end_date) VALUES (1, '2026-12-26'), (2, '2026-12-26'), (8, now() + interval '3 days'), (8, now() + interval '4 days'),
  (6, now() + interval '3 days'), (7, now() + interval '3 days'), (4, now() + interval '3 days'), (2, '2026-12-20');
SELECT public.t_ok(public.t_count('cars-at-auction-with-an-estimate') = '2 of 3', 'a car that was auctioned without an estimate stays in the count: ' || public.t_count('cars-at-auction-with-an-estimate'));

-- Day by day. NULL is a day whose count failed; the last one given is yesterday.
DELETE FROM public.job_health_failures; DELETE FROM public.done_check_runs; DELETE FROM public.done_checks;
CREATE OR REPLACE FUNCTION public.t_row(p_key text, p_sql text, p_stall integer, p_before bigint[]) RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.done_checks (key, expectation, count_sql, said_done_in, stall_days, added_at)
  VALUES (p_key, 'A synthetic expectation, ' || p_key, p_sql, '#1000', p_stall, now() - interval '30 days');
  INSERT INTO public.done_check_runs (key, run_day, sql_md5, left_n, of_n, error, ms, measured_at)
  SELECT p_key, public.t_day((cardinality(p_before) - i)::int + 1), md5(p_sql), n, CASE WHEN n IS NOT NULL THEN 1000 END, CASE WHEN n IS NULL THEN 'broken' END, 1,
         now() - make_interval(days => (cardinality(p_before) - i)::int + 1)
    FROM unnest(p_before) WITH ORDINALITY u(n, i) $$;
CREATE FUNCTION public.t_next_day() RETURNS void LANGUAGE sql AS $$ UPDATE public.done_check_runs SET run_day = run_day - 1, measured_at = measured_at - interval '1 day' $$;
CREATE FUNCTION public.t_states() RETURNS text LANGUAGE sql STABLE AS $$
  SELECT string_agg(key || '=' || state || CASE WHEN public.t_rings(key) THEN '!' ELSE '' END, ' ' ORDER BY key) FROM public.v_done_checks $$;
CREATE FUNCTION public.t_asserts() RETURNS bigint LANGUAGE plpgsql AS $$ BEGIN ASSERT false, 'no'; RETURN 0; END $$;
SELECT public.t_row(k, q, s, b) FROM (VALUES
  ('a-below-zero', 'SELECT 1 - 2 AS left_n, 1 AS of_n', 3, '{}'::bigint[]), ('a-more-than-all', 'SELECT 9 AS left_n, 5 AS of_n', 3, '{}'),
  ('a-no-population', 'SELECT 0 AS left_n, NULL::int AS of_n', 3, '{}'), ('a-stops-hard', 'SELECT public.t_asserts() AS left_n, 1 AS of_n', 3, '{}'),
  ('b-all-back', 'SELECT 900 AS left_n, 1000 AS of_n', 0, ARRAY[5, 0]::bigint[]),
  ('c-old-zero', 'SELECT 0 AS left_n, 1 AS of_n FROM public.nowhere', 3, ARRAY[0, NULL, NULL]), ('c-falling', 'SELECT 0 AS left_n, 1 AS of_n FROM public.nowhere', 0, ARRAY[10, 9, 8]),
  ('c-repaired', 'SELECT 5 AS left_n, 1000 AS of_n', 3, ARRAY[10, NULL, NULL, NULL]), ('c-late-first', 'SELECT 40 AS left_n, 1000 AS of_n', 3, ARRAY[NULL, NULL, NULL]::bigint[]),
  ('c-gap-then-same', 'SELECT 10 AS left_n, 1000 AS of_n', 3, ARRAY[10, NULL, NULL, NULL]), ('c-zero-then-broken', 'SELECT 0 AS left_n, 1 AS of_n FROM public.nowhere', 3, ARRAY[0]::bigint[]),
  ('c-rewritten-wrong', 'SELECT 0 AS left_n, 1 AS of_n FROM public.nowhere', 3, ARRAY[9, 9]::bigint[]),
  ('d-undone', 'SELECT 772 AS left_n, 1000 AS of_n', 3, ARRAY[5, 0, 0]), ('d-undone-twice', 'SELECT 780 AS left_n, 1000 AS of_n', 3, ARRAY[0, 0, 772]),
  ('d-undone-long', 'SELECT 790 AS left_n, 1000 AS of_n', 3, ARRAY[0, 0, 772, 780])) v (k, q, s, b);
UPDATE public.done_check_runs SET sql_md5 = md5('the query before') WHERE key = 'c-rewritten-wrong';
SELECT public.t_ok((public.done_checks_record()->>'counted_now')::int = 15, 'every row is counted, whatever its neighbour returns');
SELECT public.t_ok(public.t_states() = 'a-below-zero=not_counted! a-more-than-all=not_counted! a-no-population=not_counted! a-stops-hard=not_counted! b-all-back=stuck! c-falling=moving c-gap-then-same=stuck! '
  || 'c-late-first=waiting c-old-zero=not_counted! c-repaired=moving c-rewritten-wrong=not_counted! c-zero-then-broken=unverified d-undone=waiting d-undone-long=stuck! d-undone-twice=waiting', 'states: ' || public.t_states());
SELECT public.t_ok((SELECT string_agg(error, '; ' ORDER BY key) = 'the count is below zero; more are left than there are; the count does not say of how many; P0004 no'
  FROM public.done_check_runs WHERE key LIKE 'a-%' AND left_n IS NULL AND of_n IS NULL), 'and says why');

SELECT public.t_ok((SELECT v.left_n = 0 AND v.of_n = 1000 AND v.error ~ '^42' AND v.counted_at = u.measured_at FROM public.v_done_checks v JOIN public.done_check_runs u ON u.key = v.key AND u.left_n = 0
  WHERE v.key = 'c-zero-then-broken'), 'yesterday''s zero keeps its own time');
SELECT public.t_ok((SELECT left_n IS NULL AND of_n IS NULL AND counted_at IS NULL FROM public.v_done_checks WHERE key = 'c-rewritten-wrong'), 'a number of the query before is not shown as the present one');
SELECT public.t_ok((SELECT first_failed_at::date = (now() - interval '3 days')::date FROM public.job_health_failures WHERE check_key = 'item:c-old-zero'), 'an old zero rings from the day it was counted');

-- A count is rewritten: the alarm stays, the clock runs on, the old readings stay, and it is compared only with itself.
DELETE FROM public.job_health_failures; DELETE FROM public.done_check_runs; DELETE FROM public.done_checks;
SELECT public.t_row('a-rewritten-count', 'SELECT 937 AS left_n, 1000 AS of_n', 3, ARRAY[937, 937, 937, 937]::bigint[]);
SELECT public.t_row('taken-out', 'SELECT 7 AS left_n, 1000 AS of_n', 0, '{}');
SELECT public.done_checks_record();
SELECT public.t_ok(public.t_states() = 'a-rewritten-count=stuck! taken-out=stuck!', 'both ring');
CREATE TEMP TABLE since AS SELECT first_failed_at FROM public.job_health_failures WHERE check_key = 'item:a-rewritten-count';
CREATE TABLE public.t_fewer (n integer); INSERT INTO public.t_fewer VALUES (500);
UPDATE public.done_checks SET count_sql = 'SELECT n AS left_n, 1000 AS of_n FROM public.t_fewer' WHERE key = 'a-rewritten-count';
SELECT public.t_ok(public.t_state('a-rewritten-count') = 'new' AND public.t_rings('a-rewritten-count'), 'until it is counted again, nothing is said and nothing ends');
SELECT public.t_ok((public.done_checks_record()->>'counted_now')::int = 1, 'it is counted again the same day');
SELECT public.t_ok(public.t_state('a-rewritten-count') = 'stuck' AND public.t_rings('a-rewritten-count') AND (SELECT f.first_failed_at = s.first_failed_at FROM public.job_health_failures f, since s
  WHERE f.check_key = 'item:a-rewritten-count' AND f.cleared_at IS NULL), 'a narrower count is not progress');
SELECT public.t_ok((SELECT left_n = 500 AND first_left_n = 500 AND days_stalled = 4 FROM public.v_done_checks WHERE key = 'a-rewritten-count')
  AND (SELECT count(*) = 2 AND sum(left_n) = 1437 FROM public.done_check_runs WHERE key = 'a-rewritten-count' AND run_day = public.t_day(0)), 'both readings of the day are kept');
SELECT public.t_ok((public.done_checks_record()->>'counted_now')::int = 0, 'and only once');
-- The row that was taken out: its alarm ends at the next run.
DELETE FROM public.done_check_runs WHERE key = 'taken-out'; DELETE FROM public.done_checks WHERE key = 'taken-out';
SELECT public.t_ok(public.t_rings('taken-out'), 'still open');
SELECT public.done_checks_record();
SELECT public.t_ok(NOT public.t_rings('taken-out') AND public.t_rings('a-rewritten-count'), 'a row that is gone rings no more, the other does');
SELECT public.t_next_day();
SELECT public.done_checks_record();
SELECT public.t_ok(public.t_state('a-rewritten-count') = 'stuck', 'the same number the next day is no progress');
SELECT public.t_next_day();
UPDATE public.t_fewer SET n = 499;
SELECT public.done_checks_record();
SELECT public.t_ok(public.t_state('a-rewritten-count') = 'moving' AND NOT public.t_rings('a-rewritten-count'), 'one fewer by the same query is');
-- Rewritten and then not counted for two days: it is overdue like any other.
UPDATE public.done_checks SET count_sql = 'SELECT n + 0 AS left_n, 1000 AS of_n FROM public.t_fewer' WHERE key = 'a-rewritten-count';
SELECT public.t_next_day(); SELECT public.t_next_day();
SELECT public.t_ok(public.t_state('a-rewritten-count') = 'not_counted', 'a rewritten count that never came is not counted');

-- The undo brings back what was there, the readings of the old queries included, and the change applies again.
DELETE FROM public.job_health_failures; DELETE FROM public.done_check_runs; DELETE FROM public.done_checks;
INSERT INTO public.done_checks (key, expectation, count_sql, said_done_in, stall_days) SELECT key, expectation, count_sql, said_done_in, stall_days FROM before;
INSERT INTO public.done_check_runs (key, run_day, sql_md5, left_n, of_n, ms) SELECT key, public.t_day(0), md5(count_sql), 100, 1000, 1 FROM public.done_checks;
\ir ../migrations/20261230113000_done_checks_counted_days.sql
INSERT INTO public.done_check_runs (key, run_day, sql_md5, left_n, of_n, ms) SELECT key, public.t_day(0), md5(count_sql), 50, 1000, 1 FROM public.done_checks WHERE key = 'approved-duplicates-merged';
\ir ../rollbacks/20261230113000_done_checks_counted_days_down.sql
SELECT public.t_ok((SELECT pg_get_viewdef('public.v_done_checks'::regclass) = v.def AND obj_description('public.v_done_checks'::regclass) = v.note
    AND (SELECT p.prosrc FROM pg_proc p WHERE p.oid = 'public.done_checks_record()'::regprocedure) = v.src FROM view_before v), 'the undo brings back the view and the recorder');
SELECT public.t_ok((SELECT c.relacl = v.relacl AND c.reloptions = v.reloptions FROM pg_class c, view_before v WHERE c.oid = 'public.v_done_checks'::regclass), 'with their grants');
SELECT public.t_ok(NOT EXISTS (SELECT key, expectation, count_sql FROM public.done_checks EXCEPT SELECT key, expectation, count_sql FROM before)
  AND (SELECT count(*) = 4 AND bool_and(left_n = 100) FROM public.done_check_runs), 'the four rows and their readings');
\ir ../migrations/20261230113000_done_checks_counted_days.sql
SELECT public.t_ok(public.t_state('approved-duplicates-merged') = 'new' AND public.t_state('chassis-numbers-without-padding') = 'stuck', 'and it applies again');
SELECT 'done checks counted days contract passed' AS result;

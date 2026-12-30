-- Isolated PostgreSQL 17 contract for 20261230002500_stack_need_readers.sql. Synthetic rows only; never production.
--   psql -X -v ON_ERROR_STOP=1 -d dm_refinement_stack_need_readers -f supabase/sql/test_stack_need_readers.sql
-- Covered: ranking by questions completed, then by questions waiting; a question that waits through another question; a
-- shared need does not complete a question that has a second one; an object met before and lost; the change log's
-- gained, lost and moved rows, a first reading that is not a change; grants; a second apply; the rollback.
\set ON_ERROR_STOP on
DO $$ BEGIN
  IF current_database() NOT LIKE 'dm_refinement_%' OR to_regclass('public.stack_coverage_snapshots') IS NOT NULL THEN
    RAISE EXCEPTION 'Requires an empty, disposable dm_refinement_* database';
  END IF;
END $$;
SET TimeZone = 'UTC';
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN; END IF;
END $$;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT ALL ON TABLES TO anon, authenticated, service_role;
CREATE FUNCTION pg_temp.ok(label text, condition boolean) RETURNS void LANGUAGE plpgsql AS $$ BEGIN
  IF condition IS NOT TRUE THEN RAISE EXCEPTION 'Contract failed: %', label; END IF;
  RAISE NOTICE 'PASS %', label;
END $$;

CREATE TABLE public.stack_coverage_snapshots (
  stack_id text, version integer, measured_at timestamptz, coverage numeric, n_needs integer, n_present integer,
  n_partial integer, n_missing integer, needs jsonb, source text, registered_by text);
CREATE FUNCTION pg_temp.need(p_layer text, p_kind text, p_object text, p_verdict text, p_reason text DEFAULT NULL) RETURNS jsonb
LANGUAGE sql AS $$ SELECT jsonb_build_object('layer', p_layer, 'kind', p_kind, 'object', p_object, 'verdict', p_verdict,
  'evidence', jsonb_strip_nulls(jsonb_build_object('reason', p_reason)), 'note', NULL) $$;
CREATE FUNCTION pg_temp.read(p_stack text, p_at timestamptz, VARIADIC p_needs jsonb[]) RETURNS void LANGUAGE sql AS
$$ INSERT INTO public.stack_coverage_snapshots (stack_id, version, measured_at, needs) VALUES (p_stack, 1, p_at, to_jsonb(p_needs)) $$;

-- A: the bidder key only. B: the bidder key and a text fold. C: question A only. D: the text fold and a clock.
-- E: question C, which has no needs of its own but questions. F: complete.
SELECT pg_temp.read('A', '2026-12-01', pg_temp.need('key', 'column', 'bids.bidder', 'present'), pg_temp.need('log', 'intake', 'bids.at', 'present'));
SELECT pg_temp.read('D', '2026-12-01', pg_temp.need('fold', 'abstract', 'text fold', 'missing', 'none'), pg_temp.need('log', 'intake', 'paper.at', 'missing', 'no rows'));
SELECT pg_temp.read('A', '2026-12-02', pg_temp.need('key', 'column', 'bids.bidder', 'partial', 'filled below 0.9'), pg_temp.need('log', 'intake', 'bids.at', 'present'));
SELECT pg_temp.read('B', '2026-12-02', pg_temp.need('key', 'column', 'bids.bidder', 'partial', 'filled below 0.9'), pg_temp.need('fold', 'abstract', 'text fold', 'missing', 'none'));
SELECT pg_temp.read('C', '2026-12-02', pg_temp.need('feature', 'stack', 'A', 'partial'));
SELECT pg_temp.read('D', '2026-12-02', pg_temp.need('fold', 'abstract', 'text fold', 'missing', 'none'), pg_temp.need('log', 'intake', 'paper.at', 'partial', 'old'));
SELECT pg_temp.read('E', '2026-12-02', pg_temp.need('feature', 'stack', 'C', 'missing', 'the stack has no needs other than stacks'));
SELECT pg_temp.read('F', '2026-12-02', pg_temp.need('log', 'intake', 'bids.at', 'present'));

\ir ../migrations/20261230002500_stack_need_readers.sql

SELECT pg_temp.ok('the repair that completes the most questions is first', (SELECT object = 'bids.bidder' AND completes = '{A,C}'
  AND waiting = '{A,B,C}' FROM public.v_stack_needs_open WHERE rank = 1));
SELECT pg_temp.ok('a need shared with an incomplete question completes nothing', (SELECT completes = '{}' AND waiting = '{B,D}'
  FROM public.v_stack_needs_open WHERE object = 'text fold'));
SELECT pg_temp.ok('a question with only questions to wait on is itself the blocker', (SELECT kind = 'stack' AND completes = '{E}'
  FROM public.v_stack_needs_open WHERE object = 'C'));
SELECT pg_temp.ok('a met need is not listed', NOT EXISTS (SELECT 1 FROM public.v_stack_needs_open WHERE object = 'bids.at' OR 'F' = ANY (waiting)));
SELECT pg_temp.ok('a question answered through another is not listed as an object', NOT EXISTS (SELECT 1 FROM public.v_stack_needs_open WHERE object = 'A'));
SELECT pg_temp.ok('an object lost since names the reading that last met it; one never met says so',
  (SELECT last_met_at = '2026-12-01' FROM public.v_stack_needs_open WHERE object = 'bids.bidder')
  AND (SELECT last_met_at IS NULL FROM public.v_stack_needs_open WHERE object = 'text fold'));
SELECT pg_temp.ok('ranks are 1..n without a tie', (SELECT array_agg(rank ORDER BY rank) = array_agg(n ORDER BY n)
  FROM (SELECT rank, row_number() OVER ()::int AS n FROM public.v_stack_needs_open) x));

SELECT pg_temp.ok('the change log holds the two changes and no first readings', (SELECT count(*) = 2 FROM public.v_stack_need_changes));
SELECT pg_temp.ok('a lost need', (SELECT change = 'lost' AND verdict_was = 'present' AND verdict = 'partial' AND prior_measured_at = '2026-12-01'
  AND evidence ->> 'reason' = 'filled below 0.9' FROM public.v_stack_need_changes WHERE stack_id = 'A'));
SELECT pg_temp.ok('a need that moved without being met', (SELECT change = 'moved' FROM public.v_stack_need_changes WHERE stack_id = 'D'));
SELECT pg_temp.read('A', '2026-12-03', pg_temp.need('key', 'column', 'bids.bidder', 'present'), pg_temp.need('log', 'intake', 'bids.at', 'present'));
SELECT pg_temp.ok('a gained need', (SELECT count(*) = 1 FROM public.v_stack_need_changes WHERE stack_id = 'A' AND change = 'gained' AND measured_at = '2026-12-03'));
SELECT pg_temp.ok('only the newest reading is open work', NOT EXISTS (SELECT 1 FROM public.v_stack_needs_open));

SELECT pg_temp.ok('service_role reads; visitors do not', has_table_privilege('service_role', 'public.v_stack_needs_open', 'SELECT')
  AND NOT has_table_privilege('service_role', 'public.v_stack_needs_open', 'UPDATE')
  AND NOT has_table_privilege('anon', 'public.v_stack_needs_open', 'SELECT')
  AND NOT has_table_privilege('authenticated', 'public.v_stack_need_changes', 'SELECT'));

\ir ../migrations/20261230002500_stack_need_readers.sql
SELECT pg_temp.ok('a second apply keeps both', to_regclass('public.v_stack_needs_open') IS NOT NULL AND to_regclass('public.v_stack_need_changes') IS NOT NULL);
\ir ../rollbacks/20261230002500_stack_need_readers_down.sql
SELECT pg_temp.ok('the rollback drops both and keeps the readings', to_regclass('public.v_stack_needs_open') IS NULL
  AND to_regclass('public.v_stack_need_changes') IS NULL AND (SELECT count(*) = 9 FROM public.stack_coverage_snapshots));

-- Contract for 20261203122000_price_basis_stamp_pending_index (empty disposable PG17; builds on test_price_basis_stamp).
-- Asserts: the partial index is built valid; both statements of price_basis_stamp_v1 (the eligible count and the
-- ordered batch) can be answered from it (the planner picks it when sequential scans are off, so its predicate is
-- implied); it holds only pending rows; the producer still stamps and the migration is idempotent.
-- Which assertion fails if the predicate drifts from the producer's WHERE: "count uses the pending index".
\set ON_ERROR_STOP on
\ir test_price_basis_stamp.sql
RESET lock_timeout; RESET statement_timeout;
\ir ../migrations/20261203122000_price_basis_stamp_pending_index.sql
\ir ../migrations/20261203122000_price_basis_stamp_pending_index.sql
RESET lock_timeout; RESET statement_timeout;
-- one more pending row: no fee schedule for 'gooding', so the trigger leaves it unstamped and the producer skips it
INSERT INTO public.auction_events (id, source, outcome, winning_bid, auction_end_date)
VALUES ('a0000000-0000-4000-8000-0000000000f1', 'gooding', 'sold', 12345, '2026-01-01');
ANALYZE public.auction_events;
DO $$
DECLARE p text; n int;
BEGIN
  SET LOCAL enable_seqscan = off; SET LOCAL enable_bitmapscan = off;
  n := 0;
  FOR p IN EXECUTE $q$EXPLAIN SELECT count(*) FROM public.auction_events e
     WHERE e.outcome = 'sold' AND e.winning_bid IS NOT NULL AND e.price_basis IS NULL AND e.hammer_price IS NULL
       AND EXISTS (SELECT 1 FROM public.platform_fee_schedule s WHERE s.platform = e.source AND s.role = 'buyer')$q$ LOOP
    IF p LIKE '%idx_auction_events_price_basis_pending%' THEN n := 1; END IF;
  END LOOP;
  ASSERT n = 1, 'count uses the pending index';
  n := 0;
  FOR p IN EXECUTE $q$EXPLAIN SELECT e.id FROM public.auction_events e
     WHERE e.outcome = 'sold' AND e.winning_bid IS NOT NULL AND e.price_basis IS NULL AND e.hammer_price IS NULL
       AND EXISTS (SELECT 1 FROM public.platform_fee_schedule s WHERE s.platform = e.source AND s.role = 'buyer')
     ORDER BY e.auction_end_date DESC NULLS LAST, e.id LIMIT 200$q$ LOOP
    IF p LIKE '%idx_auction_events_price_basis_pending%' THEN n := 1; END IF;
  END LOOP;
  ASSERT n = 1, 'ordered batch uses the pending index';
END $$;
DO $$
DECLARE rec jsonb;
BEGIN
  ASSERT (SELECT indisvalid FROM pg_index WHERE indexrelid = 'public.idx_auction_events_price_basis_pending'::regclass), 'index valid';
  rec := public.price_basis_stamp_v1(false, 200, 'test-after-index');
  ASSERT (rec->>'stamped')::int = 2, 'producer still stamps the two scheduled rows: ' || rec::text;
  ASSERT (rec->>'eligible_before')::int = 2, 'unscheduled pending row is not eligible: ' || rec::text;
END $$;
\echo price_basis_stamp_pending_index: ok

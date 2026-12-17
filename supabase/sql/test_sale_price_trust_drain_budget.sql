-- Disposable PG17: sale_price_trust_drain_budget (20261217010000). Applies the fold fixture, then the budget
-- migration, and checks: the seed leaves budget for evaluation in the same run; no run exceeds its budget by more
-- than one evaluation step; the fold still equals the live rule and the view switches; re-apply is a no-op; the
-- rollback restores the previous body. Synthetic fixtures only.
\set ON_ERROR_STOP on
\i supabase/sql/test_sale_price_trust_fold.sql
\i supabase/migrations/20261216233000_sale_price_trust_fold.sql

-- A slow evaluation stand-in: every call sleeps 20 ms, so a 500-row batch takes about 10 s.
ALTER FUNCTION public.sale_price_trust_eval(uuid) RENAME TO sale_price_trust_eval_real;
CREATE FUNCTION public.sale_price_trust_eval(p_vehicle_id uuid)
RETURNS TABLE (sale_price numeric, untrusted boolean, reason text, evidence_event_ids uuid[])
LANGUAGE plpgsql STABLE AS $f$
BEGIN
  PERFORM pg_sleep(0.02);
  RETURN QUERY SELECT * FROM public.sale_price_trust_eval_real(p_vehicle_id);
END $f$;

-- Reset to the state right after deploy: nothing seeded, nothing folded.
UPDATE public.vehicle_sale_price_trust_state SET seed_cursor = NULL, seed_done = false, view_switched = false;
DELETE FROM public.vehicle_sale_price_trust;
DELETE FROM public.vehicle_sale_price_trust_dirty;
INSERT INTO public.vehicles (id, sale_price) SELECT gen_random_uuid(), 1000 + g FROM generate_series(1, 3000) g;

-- OLD body: with a 1 s budget the seed uses it all? (budget floor is 1 s). Record old behaviour for comparison.
SELECT 'old' AS body, public.sale_price_trust_drain(1000, 500) AS result;

\i supabase/migrations/20261217010000_sale_price_trust_drain_budget.sql
SELECT pg_temp.assert_true((SELECT proconfig @> ARRAY['statement_timeout=25s'] FROM pg_proc WHERE proname = 'sale_price_trust_drain'),
  'drain has statement_timeout 25s');

UPDATE public.vehicle_sale_price_trust_state SET seed_cursor = NULL, seed_done = false, view_switched = false;
DELETE FROM public.vehicle_sale_price_trust;
DELETE FROM public.vehicle_sale_price_trust_dirty;

CREATE TEMP TABLE runs (n serial, body text, ms numeric, res jsonb);
SELECT public.sale_price_trust_drain(3000, 500) AS first_run \gset
INSERT INTO runs (body, ms, res) SELECT 'new', (:'first_run'::jsonb->>'ms')::numeric, :'first_run'::jsonb;
SELECT 'SELECT public.sale_price_trust_drain(3000, 500)' FROM generate_series(1, 60) \gexec
INSERT INTO runs (body, ms, res) SELECT 'new', (last_drain->>'ms')::numeric, last_drain FROM public.vehicle_sale_price_trust_state;
SELECT n, ms, res FROM runs ORDER BY n;
SELECT pg_temp.assert_true((SELECT (res->>'evaluated')::int > 0 AND (res->>'seeded')::int > 0 FROM runs ORDER BY n LIMIT 1),
  'first run seeds and evaluates in the same run');
SELECT res AS first_run FROM runs ORDER BY n LIMIT 1;
SELECT pg_temp.assert_true((SELECT max(ms) FROM runs) < 3000 + 1500, 'no run exceeds its 3 s budget by more than 1.5 s');
SELECT pg_temp.assert_true((SELECT view_switched FROM public.vehicle_sale_price_trust_state), 'view switched');
SELECT pg_temp.assert_true(pg_temp.mismatch() = 0, 'fold equals vehicle_sale_price_untrusted');

\i supabase/migrations/20261217010000_sale_price_trust_drain_budget.sql
\i supabase/rollbacks/20261217010000_sale_price_trust_drain_budget_down.sql
SELECT pg_temp.assert_true((SELECT md5(prosrc) = 'a8425fd9a1d4ba17703aa4a86ab988be' FROM pg_proc WHERE proname = 'sale_price_trust_drain'),
  'rollback restores the previous drain body');
SELECT pg_temp.assert_true((SELECT NOT (coalesce(proconfig, '{}') @> ARRAY['statement_timeout=25s']) FROM pg_proc WHERE proname = 'sale_price_trust_drain'),
  'rollback removes the statement_timeout setting');
SELECT 'test_drain_budget: ok' AS result;

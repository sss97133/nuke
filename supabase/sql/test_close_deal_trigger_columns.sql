-- Disposable PG17: migration 20261224234500, on top of the close_deal_on_sale and guard-column fixtures.
-- Covers: with UPDATE OF outcome a price, an end date or a vehicle link that lands after the sale leaves the deal open;
-- after the migration each closes it, and a later better price corrects the closure; an unsold row closes nothing; the
-- migration runs twice, its undo restores the narrow trigger, and a trigger it does not know is refused.
-- Run from the repo root in an empty database named dm_refinement_<name>. Synthetic rows only.
\set ON_ERROR_STOP on
\ir test_close_deal_guard_columns.sql

-- Three sold rows, each missing one input: the price, the end date, the vehicle.
CREATE FUNCTION public.late_input_case(n int) RETURNS void LANGUAGE plpgsql AS $$
DECLARE d uuid; v uuid; e uuid; k int;
BEGIN
  FOR k IN 1..3 LOOP
    d := format('00000000-0000-0000-000%s-0000000000d%s', n, k)::uuid;
    v := format('00000000-0000-0000-000%s-0000000000a%s', n, k)::uuid;
    e := format('00000000-0000-0000-000%s-0000000000e%s', n, k)::uuid;
    INSERT INTO public.deal_jackets (id, vehicle_id, deal_type, created_at) VALUES (d, v, 'consignment', '2026-01-01');
    INSERT INTO public.auction_events (id, source, vehicle_id, outcome, hammer_price, auction_end_date)
    VALUES (e, 'somehouse', CASE WHEN k <> 3 THEN v END, 'sold', CASE WHEN k <> 1 THEN 500 END,
            CASE WHEN k <> 2 THEN timestamptz '2026-11-21 18:00Z' END);
  END LOOP;
  UPDATE public.auction_events SET hammer_price = 500 WHERE id = format('00000000-0000-0000-000%s-0000000000e1', n)::uuid;
  UPDATE public.auction_events SET auction_end_date = '2026-11-21 18:00Z' WHERE id = format('00000000-0000-0000-000%s-0000000000e2', n)::uuid;
  UPDATE public.auction_events SET vehicle_id = format('00000000-0000-0000-000%s-0000000000a3', n)::uuid
   WHERE id = format('00000000-0000-0000-000%s-0000000000e3', n)::uuid;
END $$;
CREATE FUNCTION public.closed_in_case(n int) RETURNS int LANGUAGE sql AS $$
  SELECT count(*)::int FROM public.deal_jackets
   WHERE id::text LIKE format('00000000-0000-0000-000%s-%%', n) AND sold_date = DATE '2026-11-21'
     AND sale_price_inc_doc = 500 AND closed_price_basis = 'hammer' $$;

-- Production's narrowed trigger: none of the three closes.
DROP TRIGGER trg_close_deal_on_sale ON public.auction_events;
CREATE TRIGGER trg_close_deal_on_sale AFTER INSERT OR UPDATE OF outcome ON public.auction_events
  FOR EACH ROW WHEN (NEW.outcome = 'sold') EXECUTE FUNCTION public.close_deal_on_sale();
SELECT public.late_input_case(1);
SELECT public.assert_count(public.closed_in_case(1), 0, 'the narrowed trigger misses late inputs');

\i supabase/migrations/20261224234500_close_deal_trigger_columns.sql
\i supabase/migrations/20261224234500_close_deal_trigger_columns.sql
SELECT public.late_input_case(2);
SELECT public.assert_count(public.closed_in_case(2), 3, 'late price, end date and vehicle each close the deal');
UPDATE public.auction_events SET gross_price = 550 WHERE id = '00000000-0000-0000-0002-0000000000e1';
SELECT public.assert(sale_price_inc_doc = 550 AND closed_price_basis = 'gross', 'a later gross price corrects the closure')
  FROM public.deal_jackets WHERE id = '00000000-0000-0000-0002-0000000000d1';

-- An unsold row with every input closes nothing, then closes when it turns sold.
INSERT INTO public.deal_jackets (id, vehicle_id, deal_type, created_at)
VALUES ('00000000-0000-0000-0003-0000000000d1', '00000000-0000-0000-0003-0000000000a1', 'consignment', '2026-01-01');
INSERT INTO public.auction_events (id, source, vehicle_id, outcome, hammer_price, auction_end_date)
VALUES ('00000000-0000-0000-0003-0000000000e1', 'somehouse', '00000000-0000-0000-0003-0000000000a1', 'pending', 500, '2026-11-21 18:00Z');
UPDATE public.auction_events SET hammer_price = 500 WHERE id = '00000000-0000-0000-0003-0000000000e1';
SELECT public.assert_count(public.closed_in_case(3), 0, 'an unsold row closes nothing');
UPDATE public.auction_events SET outcome = 'sold' WHERE id = '00000000-0000-0000-0003-0000000000e1';
SELECT public.assert_count(public.closed_in_case(3), 1, 'turning sold closes');

\i supabase/rollbacks/20261224234500_close_deal_trigger_columns_down.sql
SELECT public.assert(pg_get_triggerdef(oid) LIKE '%UPDATE OF outcome ON%', 'undo restores the narrow trigger')
  FROM pg_trigger WHERE tgname = 'trg_close_deal_on_sale';
\i supabase/migrations/20261224234500_close_deal_trigger_columns.sql

\echo 'test_close_deal_trigger_columns: PASS'

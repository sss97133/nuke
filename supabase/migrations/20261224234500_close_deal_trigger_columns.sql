-- trg_close_deal_on_sale was narrowed on production outside a migration, from every INSERT or UPDATE on
-- auction_events to INSERT OR UPDATE OF outcome. close_deal_on_sale() also reads gross_price, hammer_price,
-- winning_bid, high_bid, auction_end_date, vehicle_id and source, and closes or corrects a consignment deal when one
-- of them arrives after the row is already sold. Writers that set those without naming outcome no longer reach it:
-- price_basis_stamp_row_v1 (called by trg_price_basis_stamp_v1 after this trigger), correct_auction_event_dates,
-- correct_auction_event_link, the end-date fills and the vehicle merges.
-- This fires on every UPDATE again and keeps the added WHEN: the function returns at once for a row that is not sold,
-- so the WHEN changes no result. No column list, because one has to follow the function body by hand.
-- Read 2026-12-24: 5 consignment deals, 0 open, 0 closed by an event, so there is nothing to replay.
-- Changes one trigger on auction_events; no rows.
-- Undo: supabase/rollbacks/20261224234500_close_deal_trigger_columns_down.sql
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '9s';

DO $guard$
BEGIN
  IF coalesce((SELECT pg_get_triggerdef(oid) FROM pg_trigger
       WHERE tgrelid = 'public.auction_events'::regclass AND tgname = 'trg_close_deal_on_sale' AND tgenabled = 'O'), '')
    <> ALL (ARRAY[
      'CREATE TRIGGER trg_close_deal_on_sale AFTER INSERT OR UPDATE OF outcome ON public.auction_events FOR EACH ROW WHEN ((new.outcome = ''sold''::text)) EXECUTE FUNCTION close_deal_on_sale()',
      'CREATE TRIGGER trg_close_deal_on_sale AFTER INSERT OR UPDATE ON public.auction_events FOR EACH ROW EXECUTE FUNCTION close_deal_on_sale()',
      'CREATE TRIGGER trg_close_deal_on_sale AFTER INSERT OR UPDATE ON public.auction_events FOR EACH ROW WHEN ((new.outcome = ''sold''::text)) EXECUTE FUNCTION close_deal_on_sale()']) THEN
    RAISE EXCEPTION 'trg_close_deal_on_sale changed since review';
  END IF;
END
$guard$;

CREATE OR REPLACE TRIGGER trg_close_deal_on_sale
  AFTER INSERT OR UPDATE ON public.auction_events
  FOR EACH ROW WHEN (NEW.outcome = 'sold')
  EXECUTE FUNCTION public.close_deal_on_sale();

COMMIT;

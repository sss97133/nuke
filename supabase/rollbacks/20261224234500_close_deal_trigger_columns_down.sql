-- Put back the production trigger that 20261224234500 replaced (UPDATE OF outcome only).
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '9s';

DO $guard$
BEGIN
  IF coalesce((SELECT pg_get_triggerdef(oid) FROM pg_trigger
       WHERE tgrelid = 'public.auction_events'::regclass AND tgname = 'trg_close_deal_on_sale' AND tgenabled = 'O'), '')
    <> ALL (ARRAY[
      'CREATE TRIGGER trg_close_deal_on_sale AFTER INSERT OR UPDATE ON public.auction_events FOR EACH ROW WHEN ((new.outcome = ''sold''::text)) EXECUTE FUNCTION close_deal_on_sale()',
      'CREATE TRIGGER trg_close_deal_on_sale AFTER INSERT OR UPDATE OF outcome ON public.auction_events FOR EACH ROW WHEN ((new.outcome = ''sold''::text)) EXECUTE FUNCTION close_deal_on_sale()']) THEN
    RAISE EXCEPTION 'trg_close_deal_on_sale changed since review';
  END IF;
END
$guard$;

CREATE OR REPLACE TRIGGER trg_close_deal_on_sale
  AFTER INSERT OR UPDATE OF outcome ON public.auction_events
  FOR EACH ROW WHEN (NEW.outcome = 'sold')
  EXECUTE FUNCTION public.close_deal_on_sale();

COMMIT;

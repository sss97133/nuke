-- Undo of 20261230235910: the guard as 20261026002000 wrote it (labels, does not convert).
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '30s';
CREATE OR REPLACE FUNCTION public.vehicles_sale_currency_guard() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  ev_cur text;
  n_cur int;
BEGIN
  IF NEW.sale_price IS NULL OR NEW.sale_price <= 0 THEN RETURN NEW; END IF;
  IF TG_OP = 'UPDATE'
     AND NEW.sale_price IS NOT DISTINCT FROM OLD.sale_price
     AND NEW.sale_price_currency IS NOT DISTINCT FROM OLD.sale_price_currency THEN
    RETURN NEW;
  END IF;
  SELECT min(upper(e.currency_code)), count(DISTINCT upper(coalesce(e.currency_code, '?')))
    INTO ev_cur, n_cur
    FROM public.vehicle_events e
   WHERE e.vehicle_id = NEW.id
     AND (e.final_price = NEW.sale_price OR e.hammer_price = NEW.sale_price);
  IF n_cur IS DISTINCT FROM 1 OR ev_cur IS NULL OR ev_cur = '?' THEN RETURN NEW; END IF;
  IF NEW.sale_price_currency IS NULL THEN
    IF ev_cur <> 'USD' THEN
      NEW.sale_price_currency := ev_cur;
      NEW.sale_price_fx_source := coalesce(NEW.sale_price_fx_source,
        'currency_guard: sale_price matches vehicle_events price labelled ' || ev_cur);
    END IF;
  ELSIF upper(NEW.sale_price_currency) <> ev_cur THEN
    RAISE EXCEPTION 'vehicles.sale_price % labelled % but matches vehicle_events price in % (vehicle %)',
      NEW.sale_price, NEW.sale_price_currency, ev_cur, NEW.id
      USING ERRCODE = 'check_violation',
            HINT = 'Write the native amount with its currency, or the USD amount to sale_price_usd.';
  END IF;
  RETURN NEW;
END $$;

ALTER FUNCTION public.vehicles_sale_currency_guard() SECURITY INVOKER RESET ALL;
GRANT EXECUTE ON FUNCTION public.vehicles_sale_currency_guard() TO PUBLIC;
COMMENT ON FUNCTION public.vehicles_sale_currency_guard() IS NULL;
CREATE OR REPLACE TRIGGER trg_vehicles_sale_currency_guard
  BEFORE INSERT OR UPDATE OF sale_price, sale_price_currency
  ON public.vehicles FOR EACH ROW EXECUTE FUNCTION public.vehicles_sale_currency_guard();
COMMIT;

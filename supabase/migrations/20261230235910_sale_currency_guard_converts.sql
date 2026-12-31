-- vehicles_sale_currency_guard: when it labels a car's sale with its event's currency, it also converts it.
--
-- The guard copies a non-USD label from the car's own event onto a sale_price written without one. It never filled the
-- dollars, so vehicles_sale_price_usd_required then refused the whole row: the sale was lost, or lost and only logged,
-- depending on the writer. Writers that send sale_price without a currency are most of them (edge functions, SQL and
-- scripts); all of them pass through this trigger, so the conversion belongs here, once.
--
-- Now, on a write of sale_price, sale_price_currency or sale_date:
--   * a non-USD sale without its own consistent conversion gets sale_price_usd, rate, rate date, source and provider from
--     vehicle_sale_price_fx_usd_preferred, the function correct_vehicle_sale_provenance_batch uses. A conversion the
--     writer supplies stands. A missing sale_date is the matching event's day (as fx_settle_house_sales fills it).
--   * no rate within 7 days, or no day: the row lands without the amount instead of being refused. An earlier sale on the
--     row stays whole (amount, currency, conversion, day). The amount itself is on the event, and the gap is named in
--     sale_price_fx_source and in the log.
--   * a new amount written over a non-USD one by a writer that states no currency no longer inherits the old label
--     blindly: the matching event decides; with none, the same sale day keeps the label and another day drops it.
-- Unchanged: a stated currency that contradicts the event is refused; mixed or unlabelled events are left alone; stored
-- rows are not touched, and a write that changes none of the three columns passes.
-- SECURITY DEFINER with a fixed path, as vehicles_guard_sale_fields: the event and the rate decide whoever writes.
-- Contract: supabase/sql/test_sale_currency_guard_converts.sql
-- Undo: supabase/rollbacks/20261230235910_sale_currency_guard_converts_down.sql
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.vehicles_sale_currency_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE
  ev_cur text;
  ev_day date;
  n_cur int;
  moved boolean := TG_OP = 'INSERT';  -- the amount or its currency was written
  inherited boolean := false;         -- the label on the row belongs to the amount being replaced
  fx record;
BEGIN
  IF NEW.sale_price IS NULL OR NEW.sale_price <= 0 THEN RETURN NEW; END IF;
  IF TG_OP = 'UPDATE' THEN
    moved := (NEW.sale_price, NEW.sale_price_currency) IS DISTINCT FROM (OLD.sale_price, OLD.sale_price_currency);
    inherited := NEW.sale_price IS DISTINCT FROM OLD.sale_price AND NEW.sale_price_currency IS NOT NULL
             AND NEW.sale_price_currency IS NOT DISTINCT FROM OLD.sale_price_currency;
    IF NOT moved AND NEW.sale_date IS NOT DISTINCT FROM OLD.sale_date THEN RETURN NEW; END IF;
  END IF;

  IF moved THEN
    SELECT min(upper(e.currency_code)), count(DISTINCT upper(coalesce(e.currency_code, '?'))),
           max((coalesce(e.sold_at, e.ended_at) AT TIME ZONE 'UTC')::date)
      INTO ev_cur, n_cur, ev_day
      FROM public.vehicle_events e
     WHERE e.vehicle_id = NEW.id
       AND (e.final_price = NEW.sale_price OR e.hammer_price = NEW.sale_price);
    IF n_cur = 1 AND ev_cur IS NOT NULL THEN
      IF NEW.sale_price_currency IS NULL OR inherited THEN
        IF ev_cur <> coalesce(upper(NEW.sale_price_currency), 'USD') THEN
          NEW.sale_price_currency := nullif(ev_cur, 'USD');
        END IF;
      ELSIF upper(NEW.sale_price_currency) <> ev_cur THEN
        RAISE EXCEPTION 'vehicles.sale_price % labelled % but matches vehicle_events price in % (vehicle %)',
          NEW.sale_price, NEW.sale_price_currency, ev_cur, NEW.id
          USING ERRCODE = 'check_violation',
                HINT = 'Write the native amount with its currency, or the USD amount to sale_price_usd.';
      END IF;
    ELSIF inherited AND NEW.sale_date IS DISTINCT FROM OLD.sale_date THEN
      NEW.sale_price_currency := NULL;
    END IF;
  END IF;

  IF coalesce(upper(NEW.sale_price_currency), 'USD') = 'USD' THEN
    IF TG_OP = 'UPDATE' AND coalesce(upper(OLD.sale_price_currency), 'USD') <> 'USD' THEN
      NEW.sale_price_usd := NULL; NEW.sale_price_fx_rate := NULL; NEW.sale_price_fx_date := NULL;
      NEW.sale_price_fx_source := NULL; NEW.sale_price_fx_provider := NULL;
    END IF;
    RETURN NEW;
  END IF;

  NEW.sale_date := coalesce(NEW.sale_date, ev_day);
  -- The writer's own conversion, when it is one (the terms of vehicles_sale_price_fx_consistent).
  IF NEW.sale_price_fx_source IS NOT NULL AND NEW.sale_price_usd = round(NEW.sale_price * NEW.sale_price_fx_rate, 2)
     AND NEW.sale_price_fx_date BETWEEN NEW.sale_date - 7 AND NEW.sale_date THEN
    RETURN NEW;
  END IF;
  BEGIN
    SELECT * INTO STRICT fx
      FROM public.vehicle_sale_price_fx_usd_preferred(NEW.sale_price, NEW.sale_price_currency, NEW.sale_date);
    NEW.sale_price_usd := fx.amount_usd; NEW.sale_price_fx_rate := fx.fx_rate; NEW.sale_price_fx_date := fx.fx_date;
    NEW.sale_price_fx_source := fx.fx_source; NEW.sale_price_fx_provider := fx.fx_provider;
  EXCEPTION WHEN raise_exception THEN  -- the function's own "no rate" and "no date"
    RAISE WARNING 'vehicles_sale_currency_guard: % % of vehicle % is not on the car row: %',
      NEW.sale_price_currency, NEW.sale_price, NEW.id, SQLERRM;
    IF TG_OP = 'UPDATE' AND OLD.sale_price IS NOT NULL THEN
      NEW.sale_price := OLD.sale_price; NEW.sale_price_currency := OLD.sale_price_currency; NEW.sale_date := OLD.sale_date;
      NEW.sale_price_usd := OLD.sale_price_usd; NEW.sale_price_fx_rate := OLD.sale_price_fx_rate;
      NEW.sale_price_fx_date := OLD.sale_price_fx_date; NEW.sale_price_fx_source := OLD.sale_price_fx_source;
      NEW.sale_price_fx_provider := OLD.sale_price_fx_provider;
    ELSE
      NEW.sale_price_fx_source := 'currency_guard: ' || NEW.sale_price_currency || ' ' || NEW.sale_price || ' not written, no dollar rate for its day';
      NEW.sale_price := NULL; NEW.sale_price_currency := NULL; NEW.sale_price_usd := NULL;
      NEW.sale_price_fx_rate := NULL; NEW.sale_price_fx_date := NULL; NEW.sale_price_fx_provider := NULL;
    END IF;
  END;
  RETURN NEW;
END $$;

REVOKE ALL ON FUNCTION public.vehicles_sale_currency_guard() FROM PUBLIC, anon, authenticated;
COMMENT ON FUNCTION public.vehicles_sale_currency_guard() IS
  'Trigger on vehicles: labels a sale_price with its own event''s non-USD currency and converts it to dollars, for every writer. No rate: the row lands without the amount, which stays on the event.';

-- sale_date joins the list: moving the day of a non-USD sale alone left a rate of the wrong day, which
-- vehicles_sale_price_fx_consistent refuses.
CREATE OR REPLACE TRIGGER trg_vehicles_sale_currency_guard
  BEFORE INSERT OR UPDATE OF sale_price, sale_price_currency, sale_date
  ON public.vehicles FOR EACH ROW EXECUTE FUNCTION public.vehicles_sale_currency_guard();
COMMIT;

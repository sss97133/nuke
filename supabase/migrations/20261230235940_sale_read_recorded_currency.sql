-- vehicle_sale_read: a sale whose currency the vehicle row records is in dollars, whether or not the family fold has it.
--
-- The reader called an amount USD only when mv_family_sales carried the same amount. That fold holds only cars placed in
-- a family and is refreshed on a schedule, so a sale recorded in EUR with a cited rate was answered "currency unknown"
-- beside a headline already in dollars. The amount comes from vehicle_price_facts: vehicles.sale_price_usd, else
-- sale_price. It is dollars when it equals sale_price_usd beside a recorded currency, or equals sale_price and the
-- recorded currency is USD. A row with no recorded currency is judged against the fold as before.
-- Contract: supabase/sql/test_sale_read_recorded_currency.sql.
-- Undo: supabase/rollbacks/20261230235940_sale_read_recorded_currency_down.sql
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '30s';
DO $patch$
DECLARE
  target constant regprocedure := 'public.vehicle_sale_read(uuid)'::regprocedure;
  body text := pg_get_functiondef(target);
  o text := $a$greatest(v_price, 1) THEN
    v_currency := 'USD';
  ELSE$a$;
  n text := $a$greatest(v_price, 1) THEN
    v_currency := 'USD';
  -- sale_recorded_currency_v1: the vehicle row records the sale's currency and this amount is its dollars.
  ELSIF EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = p_vehicle_id AND nullif(btrim(v.sale_price_currency), '') IS NOT NULL
                  AND (v.sale_price_usd = v_price
                       OR (v.sale_price_usd IS NULL AND upper(btrim(v.sale_price_currency)) = 'USD' AND v.sale_price = v_price))) THEN
    v_currency := 'USD';
  ELSE$a$;
BEGIN
  IF position('sale_recorded_currency_v1' IN body) > 0 THEN RETURN; END IF;
  IF cardinality(string_to_array(body, o)) <> 2 THEN
    RAISE EXCEPTION 'Unexpected % definition, review it before changing the sale currency', target;
  END IF;
  EXECUTE replace(body, o, n);
END
$patch$;
COMMIT;

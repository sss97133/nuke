-- Undo 20261230235940: vehicle_sale_read calls an amount USD only when the family fold carries it.
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '30s';
DO $undo$
DECLARE
  target constant regprocedure := 'public.vehicle_sale_read(uuid)'::regprocedure;
  body text := pg_get_functiondef(target);
  at_ integer := position(E'  -- sale_recorded_currency_v1:' IN body);
  to_ integer;
BEGIN
  IF at_ = 0 THEN RETURN; END IF;
  to_ := at_ + position(E'\n  ELSE\n' IN substr(body, at_));
  IF to_ <= at_ OR to_ - at_ > 700 THEN RAISE EXCEPTION 'Unexpected % definition, review it before undoing the sale currency', target; END IF;
  EXECUTE left(body, at_ - 1) || substr(body, to_);
END
$undo$;
COMMIT;

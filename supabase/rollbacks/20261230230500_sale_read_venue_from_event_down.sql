-- Undo 20261230230500: vehicle_sale_read names the venue and page of the vehicle row again.
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '30s';
DO $undo$
DECLARE
  target constant regprocedure := 'public.vehicle_sale_read(uuid)'::regprocedure;
  body text := pg_get_functiondef(target);
  at_ integer := position(E'  -- sale_venue_from_event_v1:' IN body);
  to_ integer := position(E'  -- the close instant is the sold event''s end timestamp.' IN body);
BEGIN
  IF at_ = 0 THEN RETURN; END IF;
  IF to_ <= at_ THEN RAISE EXCEPTION 'Unexpected % definition, review it before undoing the sale venue', target; END IF;
  body := left(body, at_ - 1) || substr(body, to_);
  body := replace(body, 'e.source_url, e.source_platform INTO ev', 'e.source_url INTO ev');
  body := replace(body, '''venue'', v_venue, ''event_id'', ev.id,', '''venue'', s.venue, ''event_id'', ev.id,');
  body := replace(body, E'  v_venue_slug  text;\n  v_venue       text;', '  v_venue_slug  text;');
  body := replace(body, E'  v_venue := s.venue;\n  IF v_price IS NULL', '  IF v_price IS NULL');
  EXECUTE body;
END
$undo$;
COMMIT;

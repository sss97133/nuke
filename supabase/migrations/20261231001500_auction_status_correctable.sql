-- auction_status becomes a field a cited correction can change.
--
-- 999 settled cars still carry auction_status 'active' past their close (2026-12-30 17:07Z; 20261230235400 stops new ones).
-- correct_vehicle_sale_provenance_batch is the sanctioned writer for a car's sale fields and refused this one, so there was no
-- path that keeps the original value and its source. It now takes auction_status like any other field: value, expected, source,
-- and an entry in provenance_metadata. A cited value wins over the automatic end of 20261230235400. No row is changed here.
SET lock_timeout = '5s';
SET statement_timeout = '30s';

DO $patch$
DECLARE
  body text := pg_get_functiondef('public.correct_vehicle_sale_provenance_batch(jsonb,text,text)'::regprocedure);
  edit record;
BEGIN
  IF strpos(body, 'v_veh.auction_status') > 0 THEN RETURN; END IF;
  FOR edit IN SELECT * FROM (VALUES
    ($a$'normalized_series','sale_price_currency'];$a$, $b$'normalized_series','sale_price_currency','auction_status'];$b$),
    ($a$        WHEN 'auction_outcome'    THEN v_veh.auction_outcome
$a$, $b$        WHEN 'auction_outcome'    THEN v_veh.auction_outcome
        WHEN 'auction_status'     THEN v_veh.auction_status
$b$),
    ($a$      auction_status     = CASE WHEN auction_status = 'active'$a$,
     $b$      auction_status     = CASE WHEN v_set ? 'auction_status' THEN v_set ->> 'auction_status'
                                WHEN auction_status = 'active'$b$)) e(was, is_now)
  LOOP
    IF length(body) - length(replace(body, edit.was, '')) <> length(edit.was) THEN
      RAISE EXCEPTION 'correct_vehicle_sale_provenance_batch is not the body this migration was built on: %', left(edit.was, 60);
    END IF;
    body := replace(body, edit.was, edit.is_now);
  END LOOP;
  EXECUTE body;
END $patch$;

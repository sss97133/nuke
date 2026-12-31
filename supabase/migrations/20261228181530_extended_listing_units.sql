-- An auction can outlive its scheduled close. When the latest frame is a
-- comment or a clock update, use the admitted listing's own currency even
-- after the scheduled lot leaves the inventory snapshot. Disagreement
-- still withholds the unit. No change to eligibility, dates or amounts.
-- Fingerprints cover production and the original SQL form in the contract.
-- Reverse with supabase/rollbacks/20261228181530_extended_listing_units_down.sql.
BEGIN;
SET LOCAL lock_timeout='2s';
DO $patch$
DECLARE
  target constant regprocedure := 'public.market_pulse_live()'::regprocedure;
  fingerprint text := (SELECT md5(prosrc) FROM pg_proc WHERE oid=target);
  expected text := CASE fingerprint
    WHEN '801143b6cfd0379226f0650119ace6f3' THEN '2c46a163a3574738e6cb5667303f681f'
    WHEN '5ee3bea436d8fa3453e9d8d85b08fefb' THEN '2dddba752098b9777f73c0a7d3d09ac8'
  END;
  body text := pg_get_functiondef(target);
  edit record;
BEGIN
  IF fingerprint IN ('2c46a163a3574738e6cb5667303f681f', '2dddba752098b9777f73c0a7d3d09ac8') THEN RETURN; END IF;
  IF expected IS NULL THEN RAISE EXCEPTION 'Unrecognized % (md5 %)', target, fingerprint; END IF;
  FOR edit IN SELECT * FROM (VALUES
    ($a$ AS receipt_unit,$a$,
     $b$ AS receipt_unit,
   -- This is the listing already proved by the native branch below. On a
   -- relist the canonical vehicle's other appearances cannot supply a unit.
   upper(btrim((CASE WHEN bound.id IS NOT NULL THEN bound.origin_metadata
                     ELSE v.origin_metadata END)->>'currency')) AS listing_unit,$b$),
    ($a$(n.receipt_unit)) k(unit)$a$,
     $b$(n.receipt_unit), (nullif(n.listing_unit,''))) k(unit)$b$)
  ) AS changes(previous, replacement) LOOP
    IF cardinality(string_to_array(body, edit.previous)) <> 2 THEN
      RAISE EXCEPTION 'Ambiguous or missing edit in %', target;
    END IF;
    body := replace(body, edit.previous, edit.replacement);
  END LOOP;
  EXECUTE body;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid=target) <> expected THEN
    RAISE EXCEPTION 'Unexpected result for %', target;
  END IF;
END
$patch$;
COMMIT;

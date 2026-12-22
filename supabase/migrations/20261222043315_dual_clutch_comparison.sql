-- Match the existing automatic comparison family for DCT, DSG and PDK.
-- Keep the reported value, witness and status. A speed count in a dual-clutch
-- name was falling through to the older manual gearbox heuristic.
BEGIN;
SET LOCAL statement_timeout = '6s';
SET LOCAL lock_timeout = '1s';

DO $guard$
BEGIN
  IF NOT EXISTS (
    SELECT FROM pg_proc WHERE oid='public.vehicle_facet_norm(text,text)'::regprocedure
      AND NOT prosecdef AND provolatile='i' AND proparallel='s'
      AND md5(prosrc) IN ('22db3e3ea0b2b69deaa0800a0e2403c8', '9c3be084de0d55aae403a8947585d206')
  ) THEN RAISE EXCEPTION 'Vehicle comparison keys changed since review'; END IF;
END
$guard$;

DO $apply$
DECLARE
  target regprocedure := 'public.vehicle_facet_norm(text,text)'::regprocedure;
  d text := pg_get_functiondef(target);
  anchor constant text := $anchor$      WHEN s ~ '(manual|stick|[0-9].?speed|$anchor$;
  addition constant text := $addition$      -- dual_clutch_comparison_v1. Only a complete gearbox designation.
      WHEN translate(s, '‐‑–', '---') ~ (
        '^(?:(?:graziano|tremec|getrag|zf) )?' ||
        '(?:(?:[4-9]|10|four|five|six|seven|eight|nine|ten)[ -]speed )?' ||
        '(?:(?:m[ -]?dct|dct|dsg|pdk)(?: dual[ -]clutch)?|(?:f1 )?dual[ -]clutch)' ||
        '(?: transmission| transaxle| gearbox)?$') THEN 'automatic'
$addition$;
BEGIN
  IF position('dual_clutch_comparison_v1' IN d) = 0 THEN
    EXECUTE replace(d, anchor, addition || anchor);
  END IF;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid=target) IS DISTINCT FROM '9c3be084de0d55aae403a8947585d206'
    OR public.vehicle_facet_norm('transmission_type','7-Speed M-DCT Dual-Clutch') IS DISTINCT FROM 'automatic'
    OR public.vehicle_facet_norm('transmission_type','6-Speed Manual') IS DISTINCT FROM 'manual'
  THEN RAISE EXCEPTION 'Unexpected gearbox comparison'; END IF;
END
$apply$;
COMMIT;

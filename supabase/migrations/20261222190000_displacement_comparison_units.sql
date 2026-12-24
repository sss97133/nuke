-- The displacement key misread how catalogues write an engine: "5,439cc V8" keyed 0.4 (the digits after the comma),
-- "4,566-cc" keyed 9.3 (566 read as cubic inches) and "2.7-Liter" keyed nothing. A thousands comma, a hyphen before
-- the unit, ccm/cm3 and a decimal comma are now read; a fraction ("4 1/2-Litre") keys nothing instead of its last digit;
-- a bare three-digit number beside a mileage or production count is no longer read as cubic inches.
-- Only the comparison key changes. The reported value, witness and status stay as they are. Function only: no table written.
BEGIN;
SET LOCAL statement_timeout = '6s';
SET LOCAL lock_timeout = '1s';

DO $guard$
BEGIN
  IF NOT EXISTS (
    SELECT FROM pg_proc WHERE oid='public.vehicle_facet_norm(text,text)'::regprocedure
      AND NOT prosecdef AND provolatile='i' AND proparallel='s'
      AND (md5(prosrc) = '9c3be084de0d55aae403a8947585d206' OR position('displacement_units_v1' IN prosrc) > 0)
  ) THEN RAISE EXCEPTION 'Vehicle comparison keys changed since review'; END IF;
END
$guard$;

DO $apply$
DECLARE
  target regprocedure := 'public.vehicle_facet_norm(text,text)'::regprocedure;
  d text := pg_get_functiondef(target);
  old_branch constant text := $old$      FROM (SELECT CASE
        WHEN s ~ '[0-9](\.[0-9]+)?\s*(l|liters?|litres?)\y'
          THEN substring(s FROM '([0-9]+(?:\.[0-9]+)?)\s*(?:l|liters?|litres?)\y')::numeric
        WHEN s ~ '[0-9]{3,4}\s*cc\y' THEN substring(s FROM '([0-9]{3,4})\s*cc\y')::numeric / 1000
        WHEN s ~ '(^|[^0-9.])[1-9][0-9]{2}($|[^0-9])'
          THEN substring(s FROM '(?:^|[^0-9.])([1-9][0-9]{2})(?:$|[^0-9])')::numeric * 0.016387064
        WHEN s ~ '^[0-9]{1,2}(\.[0-9]+)?$' THEN s::numeric
      END AS l) x
$old$;
  new_branch constant text := $new$      -- displacement_units_v1. u is s with thousands commas removed and a decimal comma as a point.
      FROM (SELECT CASE
        WHEN u ~ '(^|[^0-9])[1-9]/[1-9][\s-]*(l|liters?|litres?)\y' THEN NULL
        WHEN u ~ '([0-9]\s*|\.[0-9]+-)l\y|[0-9][\s-]*(liters?|litres?)\y'
          THEN substring(u FROM '([0-9]+(?:\.[0-9]+)?)[\s-]*(?:l|liters?|litres?)\y')::numeric
        WHEN u ~ '[0-9]{3,5}[\s-]*(cc|ccm|cm3)\y' THEN substring(u FROM '([0-9]{3,5})[\s-]*(?:cc|ccm|cm3)\y')::numeric / 1000
        WHEN u ~ '(^|[^0-9.])[1-9][0-9]{2}[\s-]*(ci|cid|cui|cubic)\y'
          THEN substring(u FROM '(?:^|[^0-9.])([1-9][0-9]{2})[\s-]*(?:ci|cid|cui|cubic)\y')::numeric * 0.016387064
        WHEN u ~ '\y(miles?|produced|built)\y' AND u !~ '\yv.?(6|8|10|12)\y|(^|[^0-9.])[1-9][0-9]{2}/[0-9]{3}\y' THEN NULL
        WHEN u ~ '(^|[^0-9.])[1-9][0-9]{2}($|[^0-9])'
          THEN substring(u FROM '(?:^|[^0-9.])([1-9][0-9]{2})(?:$|[^0-9])')::numeric * 0.016387064
        WHEN u ~ '^[0-9]{1,2}(\.[0-9]+)?$' THEN u::numeric
      END AS l
      FROM (SELECT regexp_replace(regexp_replace(s, '([0-9]),([0-9]{3})(?![0-9])', '\1\2', 'g'),
                                  '([0-9]),([0-9])(?![0-9])', '\1.\2', 'g') AS u) c) x
$new$;
BEGIN
  IF position('displacement_units_v1' IN d) = 0 THEN
    IF position(old_branch IN d) = 0 THEN RAISE EXCEPTION 'Displacement branch not found'; END IF;
    EXECUTE replace(d, old_branch, new_branch);
  END IF;
  IF public.vehicle_facet_norm('displacement','5,439cc DOHC Supercharged V8 Engine') IS DISTINCT FROM '5.4'
    OR public.vehicle_facet_norm('displacement','2.7-Liter Flat-Six') IS DISTINCT FROM '2.7'
    OR public.vehicle_facet_norm('displacement','429ci V8') IS DISTINCT FROM '7.0'
    OR public.vehicle_facet_norm('transmission_type','7-Speed M-DCT Dual-Clutch') IS DISTINCT FROM 'automatic'
  THEN RAISE EXCEPTION 'Unexpected displacement comparison'; END IF;
END
$apply$;
COMMIT;

-- Remove just the optional agreement. Preserve intervening unrelated RPC changes.
BEGIN;
SET LOCAL statement_timeout = '8s';
SET LOCAL lock_timeout = '1s';
DO $rollback$
DECLARE
  definition text := pg_get_functiondef('public.vehicle_profile_read(uuid)'::regprocedure);
  anchor constant text := $anchor$'price', (SELECT claim FROM price_claim),$anchor$;
  first_marker constant text := $marker$'price', /* cab_agreement_v1 */$marker$;
  last_marker constant text := '/* end_cab_agreement_v1 */,';
  i int := strpos(definition,first_marker);
  j int := strpos(definition,last_marker);
BEGIN
  IF i=0 AND j=0 AND strpos(definition,anchor)>0 THEN RETURN; END IF;
  IF i=0 OR j<=i THEN RAISE EXCEPTION 'missing agreement boundaries'; END IF;
  EXECUTE overlay(definition placing anchor from i for j+length(last_marker)-i);
END
$rollback$;
COMMIT;

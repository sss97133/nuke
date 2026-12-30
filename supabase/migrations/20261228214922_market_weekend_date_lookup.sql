-- A calendar date imported at midnight still needs its own source clock.
-- On PG17 an index probe per vehicle also fetched thousands of unrelated
-- timeline pages. Keep the vehicle membership test as a row filter with
-- IS TRUE so the bitmap can intersect event dates and closing event types.
-- In a WHERE clause both forms discard false and null. The exact vehicle,
-- listing, source and timestamp checks are unchanged, as is caller RLS.
-- Reverse with supabase/rollbacks/20261228214922_market_weekend_date_lookup_down.sql.
BEGIN;
SET LOCAL lock_timeout = '1s';
DO $patch$
DECLARE
  target constant regprocedure := 'public.market_weekend_read(date,text,text)'::regprocedure;
  fingerprint text := (SELECT md5(prosrc) FROM pg_proc WHERE oid=target);
  definition text := pg_get_functiondef(target);
  previous constant text := 'WHERE t.vehicle_id=ANY(ARRAY(SELECT vehicle_id FROM midnights))';
  replacement constant text := 'WHERE (t.vehicle_id=ANY(ARRAY(SELECT vehicle_id FROM midnights))) IS TRUE';
BEGIN
  IF fingerprint='127dc0a0ae491695c12a5a4ca0ed480b' THEN RETURN; END IF;
  IF fingerprint IS DISTINCT FROM '1d697c5cc37b7cbad987d8861422edd5'
      OR cardinality(string_to_array(definition,previous)) IS DISTINCT FROM 2 THEN
    RAISE EXCEPTION 'Unrecognized definition of % (%)',target,fingerprint;
  END IF;
  EXECUTE replace(definition,previous,replacement);
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid=target) IS DISTINCT FROM '127dc0a0ae491695c12a5a4ca0ed480b' THEN
    RAISE EXCEPTION 'Unexpected result for %',target;
  END IF;
END
$patch$;
COMMIT;

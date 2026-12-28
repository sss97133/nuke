-- Restore the preceding timeline lookup only on the matching function.
BEGIN;
SET LOCAL lock_timeout = '1s';
DO $patch$
DECLARE
  target constant regprocedure := 'public.market_weekend_read(date,text,text)'::regprocedure;
  fingerprint text := (SELECT md5(prosrc) FROM pg_proc WHERE oid=target);
  definition text := pg_get_functiondef(target);
  previous constant text := 'WHERE (t.vehicle_id=ANY(ARRAY(SELECT vehicle_id FROM midnights))) IS TRUE';
  replacement constant text := 'WHERE t.vehicle_id=ANY(ARRAY(SELECT vehicle_id FROM midnights))';
BEGIN
  IF fingerprint='1d697c5cc37b7cbad987d8861422edd5' THEN RETURN; END IF;
  IF fingerprint IS DISTINCT FROM '127dc0a0ae491695c12a5a4ca0ed480b'
      OR cardinality(string_to_array(definition,previous)) IS DISTINCT FROM 2 THEN
    RAISE EXCEPTION 'Unrecognized definition of % (%)',target,fingerprint;
  END IF;
  EXECUTE replace(definition,previous,replacement);
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid=target) IS DISTINCT FROM '1d697c5cc37b7cbad987d8861422edd5' THEN
    RAISE EXCEPTION 'Unexpected result for %',target;
  END IF;
END
$patch$;
COMMIT;

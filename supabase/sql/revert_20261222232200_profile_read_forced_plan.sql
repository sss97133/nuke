-- Undo of 20261222232200_profile_read_forced_plan.sql.
-- Each body goes back only if it is still the one that file set. Production never took that step, so nothing changes there.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '10s';

DO $undo$
DECLARE
  v_fn constant regprocedure := 'public.vehicle_profile_read(uuid)'::regprocedure;
  v_md5 text;
  v_def text;
  r record;
BEGIN
  SELECT md5(prosrc), pg_get_functiondef(oid) INTO v_md5, v_def FROM pg_proc WHERE oid = v_fn;
  IF v_md5 <> '902c767fe8eb3cb0934420db342931e6' THEN
    RAISE NOTICE 'vehicle_profile_read is not at the body this file set (md5 %), left as it is', v_md5;
    RETURN;
  END IF;
  FOR r IN SELECT * FROM (VALUES
    (1, $was$ LANGUAGE plpgsql$was$,
        $now$ LANGUAGE sql$now$),
    (2, $was$ SET "TimeZone" TO 'UTC'
 SET plan_cache_mode TO 'force_generic_plan'$was$,
        $now$ SET "TimeZone" TO 'UTC'$now$),
    (3, $was$AS $function$
BEGIN
  RETURN ($was$,
        $now$AS $function$$now$),
    (4, $was$ WHERE o.kind='specification'::public.observation_kind
   AND o.is_superseded=false
   AND o.property_id IS NOT NULL
   AND o.extraction_method='retained_listing_property_projection_v1'$was$,
        $now$ WHERE o.extraction_method='retained_listing_property_projection_v1'$now$),
    (5, $was$FROM v, strip s, timeline t
  );
END;$was$,
        $now$FROM v, strip s, timeline t;$now$)
  ) AS e(n, was, now) ORDER BY n LOOP
    IF (length(v_def) - length(replace(v_def, r.was, ''))) <> length(r.was) THEN
      RAISE EXCEPTION 'vehicle_profile_read: edit % does not match exactly once', r.n;
    END IF;
    v_def := replace(v_def, r.was, r.now);
  END LOOP;
  EXECUTE v_def;
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = v_fn) <> '114e1b0e480ad97e80bf5b1da50af7de' THEN
    RAISE EXCEPTION 'vehicle_profile_read did not go back to the recorded body';
  END IF;
END
$undo$;

COMMIT;

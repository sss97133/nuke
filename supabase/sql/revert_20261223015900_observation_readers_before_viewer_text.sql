-- Undo of 20261223015900_observation_readers_before_viewer_text.sql.
-- Each body goes back only if it is still the one that file set. Production never took that step, so nothing changes there.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '10s';

DO $undo$
DECLARE r record;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.get_effective_observations(uuid,numeric,text[])', '7fead8f055df1c10b6bee0c06ed38f55'),
    ('public.get_vehicle_observations(uuid,observation_kind[],numeric)', '3e93e5b5efae0c5e532905441b6e7df1')) x(fn, body)
  LOOP
    IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = to_regprocedure(r.fn)) = r.body THEN
      EXECUTE 'DROP FUNCTION ' || r.fn;
    ELSE
      RAISE NOTICE '% is not at the body this file set, left as it is', r.fn;
    END IF;
  END LOOP;
END
$undo$;

COMMIT;

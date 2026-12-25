-- Undo of 20261225091500_field_provenance_batch. Run before the undo of 20261225071500, whose function this one calls.
-- A page that calls it falls back to get_field_provenance.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';
DO $guard$
BEGIN
  IF (SELECT md5(prosrc) FROM pg_proc WHERE oid = to_regprocedure('public.get_field_provenance_batch(uuid,text[])')) <> 'b00c50c75e67f34f3ac77e60e681ef01' THEN
    RAISE EXCEPTION 'get_field_provenance_batch is not the definition this undo removes';
  END IF;
END $guard$;
DROP FUNCTION IF EXISTS public.get_field_provenance_batch(uuid, text[]);
NOTIFY pgrst, 'reload schema';
COMMIT;

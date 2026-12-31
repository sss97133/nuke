-- Undo of 20261230144500_photo_days_need_a_capture_time.sql: a photo without a capture time is on the day its file arrived again.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';
DO $patch$
DECLARE d text := pg_get_functiondef('public.photo_days(uuid,date)'::regprocedure);
  c_is constant text := E'     WHERE vi.user_id = p_user\n       AND coalesce(vi.taken_at, vi.created_at) >= (SELECT s.a FROM span s)';
  c_was constant text := E'     -- A photo that does not say when it was taken is on no day: when it arrived is not when. (An equality, so that this index still answers alone.)\n'
                      || E'     WHERE vi.user_id = p_user AND coalesce(vi.taken_at, vi.created_at) = vi.taken_at\n       AND coalesce(vi.taken_at, vi.created_at) >= (SELECT s.a FROM span s)';
BEGIN
  IF strpos(d, c_was) = 0 THEN RETURN; END IF;
  EXECUTE replace(d, c_was, c_is);
END $patch$;
COMMIT;

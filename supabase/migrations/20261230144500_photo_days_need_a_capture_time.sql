-- 20261230144500: a photo that does not say when it was taken is on no day of its person's calendar.
--
-- photo_days() put such a photo on the day its file arrived. The day itself never listed it (get_user_day_receipt asks for a capture time), so the calendar
-- counted photos the day it opens does not have, and drew days with nothing on them. Arrival is not capture: a photo sent weeks later is not that day's.
-- Measured 2026-12-30 on the one person with a whole calendar: 43 of 36,465 photos carry no capture time. A visitor saw 3 of 875 days counted too high.
--
-- One condition in photo_days(), which the calendar (profile_day_counts) and the day (get_user_day_receipt) both read. It is written on the two columns
-- idx_vehicle_images_capture_ledger holds, as an equality no other index can answer: that index is still read alone, and no photo is opened.
-- The stored calendar follows at the next run of person-public-days. No photo is changed; one that gets its capture time later is on that day from then on.
--
-- Rollback: supabase/rollbacks/20261230144500_photo_days_need_a_capture_time_down.sql. Contract: supabase/sql/test_photo_days_capture_time.sql.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';
DO $patch$
DECLARE d text := pg_get_functiondef('public.photo_days(uuid,date)'::regprocedure);
  c_was constant text := E'     WHERE vi.user_id = p_user\n       AND coalesce(vi.taken_at, vi.created_at) >= (SELECT s.a FROM span s)';
  c_is constant text := E'     -- A photo that does not say when it was taken is on no day: when it arrived is not when. (An equality, so that this index still answers alone.)\n'
                     || E'     WHERE vi.user_id = p_user AND coalesce(vi.taken_at, vi.created_at) = vi.taken_at\n       AND coalesce(vi.taken_at, vi.created_at) >= (SELECT s.a FROM span s)';
BEGIN
  IF strpos(d, c_is) > 0 THEN RETURN; END IF;
  IF length(d) - length(replace(d, c_was, '')) <> length(c_was) THEN
    RAISE EXCEPTION 'photo_days(uuid,date) is not the body this was built on (20261230113327)';
  END IF;
  EXECUTE replace(d, c_was, c_is);
END $patch$;
COMMIT;

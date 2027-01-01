-- A car saved or taken off with any button is an act of the person's own hand, so it is a row of orb_acts like the same act done on the orb.
-- Every client writes user_vehicle_preferences as the signed-in person; the orb's own writer (orb_run) writes it as the owner of the function and keeps
-- its row itself. That is what current_user tells apart, so an act is kept once.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

CREATE OR REPLACE FUNCTION public.orb_keep_saved_car() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE was boolean := TG_OP <> 'INSERT' AND coalesce(OLD.is_favorite, false); want boolean := TG_OP <> 'DELETE' AND coalesce(NEW.is_favorite, false);
BEGIN
  IF was IS DISTINCT FROM want THEN
    INSERT INTO orb_acts (id, user_id, ability, done_by, vehicle_id, args, state, result, settled_at)
    VALUES (gen_random_uuid(), CASE WHEN TG_OP = 'DELETE' THEN OLD.user_id ELSE NEW.user_id END, 'save_car', 'hand', CASE WHEN TG_OP = 'DELETE' THEN OLD.vehicle_id ELSE NEW.vehicle_id END,
            jsonb_build_object('on', want), 'done', jsonb_build_object('was', was, 'now', want), clock_timestamp());
  END IF;
  RETURN NULL;
END $$;
REVOKE ALL ON FUNCTION public.orb_keep_saved_car() FROM PUBLIC, anon, authenticated;
COMMENT ON FUNCTION public.orb_keep_saved_car() IS 'Keeps a car saved or taken off by the person''s own hand as a row of orb_acts. Saves made through the orb keep their own row.';

DROP TRIGGER IF EXISTS orb_keep_saved_car ON public.user_vehicle_preferences;
CREATE TRIGGER orb_keep_saved_car AFTER INSERT OR DELETE OR UPDATE OF is_favorite ON public.user_vehicle_preferences
  FOR EACH ROW WHEN (current_user = 'authenticated') EXECUTE FUNCTION public.orb_keep_saved_car();
COMMIT;

-- A person adds a photo to their own car. Run on an empty database: psql -v ON_ERROR_STOP=1 -f this.
-- ALLOW_RAW_TESTIMONY_WRITE: the rows below go into stand-in tables this file creates on an empty test database, never production.
-- The six trigger functions are the live bodies of 2027-01-01; what they call is a stand-in with the live permissions.
DO $$ BEGIN
  IF to_regrole('anon') IS NULL THEN CREATE ROLE anon; END IF;
  IF to_regrole('authenticated') IS NULL THEN CREATE ROLE authenticated; END IF;
  IF to_regrole('service_role') IS NULL THEN CREATE ROLE service_role BYPASSRLS; END IF;
END $$;
CREATE TABLE vehicles (id uuid PRIMARY KEY, user_id uuid, value_runs int DEFAULT 0, cover_runs int DEFAULT 0, ars_runs int DEFAULT 0, grade_runs int DEFAULT 0);
CREATE TABLE vehicle_images (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), vehicle_id uuid REFERENCES vehicles (id), user_id uuid);
CREATE TABLE vehicle_completion_recompute_queue (vehicle_id uuid PRIMARY KEY REFERENCES vehicles (id));
CREATE TABLE vehicle_listing_photo_summary_queue (vehicle_id uuid PRIMARY KEY REFERENCES vehicles (id), run_id text);
CREATE FUNCTION me() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT current_setting('test.me')::uuid $$;
CREATE FUNCTION is_validated_vehicle_actor(uuid, uuid) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT EXISTS (SELECT 1 FROM vehicles v WHERE v.id = $1 AND v.user_id = $2) $$;
CREATE FUNCTION compute_vehicle_value(p uuid) RETURNS void LANGUAGE sql SECURITY DEFINER AS $$ UPDATE vehicles SET value_runs = value_runs + 1 WHERE id = p $$;
CREATE FUNCTION recompute_vehicle_primary_image(p uuid) RETURNS void LANGUAGE sql SECURITY DEFINER AS $$ UPDATE vehicles SET cover_runs = cover_runs + 1 WHERE id = p $$;
CREATE FUNCTION recompute_ars_dimension(p uuid, d text) RETURNS void LANGUAGE sql AS $$ UPDATE vehicles SET ars_runs = ars_runs + 1 WHERE id = p $$;
CREATE FUNCTION persist_vehicle_grade(p uuid) RETURNS void LANGUAGE sql AS $$ UPDATE vehicles SET grade_runs = grade_runs + 1 WHERE id = p $$;
REVOKE ALL ON FUNCTION compute_vehicle_value(uuid), recompute_vehicle_primary_image(uuid), recompute_ars_dimension(uuid, text), persist_vehicle_grade(uuid) FROM PUBLIC;
CREATE OR REPLACE FUNCTION public.recompute_value_from_images()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
declare actor uuid;
begin
  actor := coalesce(NEW.user_id, OLD.user_id);
  if actor is null then
    return coalesce(NEW, OLD);
  end if;
  if public.is_validated_vehicle_actor(coalesce(NEW.vehicle_id, OLD.vehicle_id), actor) then
    perform public.compute_vehicle_value(coalesce(NEW.vehicle_id, OLD.vehicle_id));
  end if;
  return coalesce(NEW, OLD);
end $function$;
CREATE OR REPLACE FUNCTION public.sync_vehicle_primary_image_stmt()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
DECLARE v uuid;
BEGIN
  IF pg_trigger_depth() > 1 THEN RETURN NULL; END IF;   -- same self-recursion stop as the row trigger
  FOR v IN SELECT DISTINCT n.vehicle_id FROM new_rows n WHERE n.vehicle_id IS NOT NULL LOOP
    PERFORM recompute_vehicle_primary_image(v);
  END LOOP;
  RETURN NULL;
END;
$function$;
CREATE OR REPLACE FUNCTION public.enqueue_completion_from_rows()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
  IF current_setting('app.skip_completion_enqueue', true) = '1' THEN
    RETURN NULL;
  END IF;
  IF TG_OP = 'INSERT' THEN
    INSERT INTO public.vehicle_completion_recompute_queue (vehicle_id)
    SELECT DISTINCT vehicle_id FROM new_rows WHERE vehicle_id IS NOT NULL
    ON CONFLICT (vehicle_id) DO NOTHING;
  ELSIF TG_OP = 'DELETE' THEN
    INSERT INTO public.vehicle_completion_recompute_queue (vehicle_id)
    SELECT DISTINCT o.vehicle_id FROM old_rows o
    WHERE o.vehicle_id IS NOT NULL AND EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = o.vehicle_id)
    ON CONFLICT (vehicle_id) DO NOTHING;
  END IF;
  RETURN NULL;
END;
$function$;
CREATE OR REPLACE FUNCTION public.enqueue_listing_photo_summary_rows()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
begin
  if TG_OP in ('INSERT','UPDATE') then
    insert into vehicle_listing_photo_summary_queue (vehicle_id, run_id)
    select distinct vehicle_id, 'listing_photo_summary_trigger' from new_rows where vehicle_id is not null
    on conflict (vehicle_id) do nothing;
  end if;
  if TG_OP in ('DELETE','UPDATE') then
    insert into vehicle_listing_photo_summary_queue (vehicle_id, run_id)
    select distinct vehicle_id, 'listing_photo_summary_trigger' from old_rows where vehicle_id is not null
    on conflict (vehicle_id) do nothing;
  end if;
  return null;
end $function$;
CREATE OR REPLACE FUNCTION public.trigger_ars_on_image_stmt()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
DECLARE v uuid;
BEGIN
  FOR v IN SELECT DISTINCT n.vehicle_id FROM new_rows n WHERE n.vehicle_id IS NOT NULL LOOP
    BEGIN
      PERFORM recompute_ars_dimension(v, 'photos');
    EXCEPTION WHEN OTHERS THEN
      NULL;  -- as the row trigger: never block the insert
    END;
  END LOOP;
  RETURN NULL;
END;
$function$;
CREATE OR REPLACE FUNCTION public.trigger_regrade_vehicle_stmt()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
DECLARE v uuid;
BEGIN
  FOR v IN SELECT DISTINCT n.vehicle_id FROM new_rows n WHERE n.vehicle_id IS NOT NULL LOOP
    BEGIN
      PERFORM persist_vehicle_grade(v);
    EXCEPTION WHEN OTHERS THEN
      NULL;  -- as the row trigger: grading never blocks the insert
    END;
  END LOOP;
  RETURN NULL;
END;
$function$;
CREATE TRIGGER trg_recompute_value_on_images AFTER INSERT OR DELETE OR UPDATE OF vehicle_id ON vehicle_images FOR EACH ROW EXECUTE FUNCTION recompute_value_from_images();
CREATE TRIGGER trg_sync_vehicle_primary_image_insert_stmt AFTER INSERT ON vehicle_images REFERENCING NEW TABLE AS new_rows FOR EACH STATEMENT EXECUTE FUNCTION sync_vehicle_primary_image_stmt();
CREATE TRIGGER trg_completion_enqueue_images_ins AFTER INSERT ON vehicle_images REFERENCING NEW TABLE AS new_rows FOR EACH STATEMENT EXECUTE FUNCTION enqueue_completion_from_rows();
CREATE TRIGGER trg_listing_photo_summary_insert AFTER INSERT ON vehicle_images REFERENCING NEW TABLE AS new_rows FOR EACH STATEMENT EXECUTE FUNCTION enqueue_listing_photo_summary_rows();
CREATE TRIGGER trg_ars_on_image_insert AFTER INSERT ON vehicle_images REFERENCING NEW TABLE AS new_rows FOR EACH STATEMENT EXECUTE FUNCTION trigger_ars_on_image_stmt();
CREATE TRIGGER trg_regrade_on_image AFTER INSERT ON vehicle_images REFERENCING NEW TABLE AS new_rows FOR EACH STATEMENT EXECUTE FUNCTION trigger_regrade_vehicle_stmt();
ALTER TABLE vehicles ENABLE ROW LEVEL SECURITY; ALTER TABLE vehicle_images ENABLE ROW LEVEL SECURITY;
ALTER TABLE vehicle_completion_recompute_queue ENABLE ROW LEVEL SECURITY; ALTER TABLE vehicle_listing_photo_summary_queue ENABLE ROW LEVEL SECURITY;
CREATE POLICY own ON vehicles FOR ALL TO authenticated USING (user_id = me());
CREATE POLICY own ON vehicle_images FOR ALL TO authenticated USING (user_id = me())
  WITH CHECK (user_id = me() AND (vehicle_id IS NULL OR EXISTS (SELECT 1 FROM vehicles v WHERE v.id = vehicle_id AND v.user_id = me())));
GRANT SELECT, INSERT, UPDATE, DELETE ON vehicles, vehicle_images, vehicle_completion_recompute_queue, vehicle_listing_photo_summary_queue TO authenticated;
INSERT INTO vehicles (id, user_id) VALUES ('20000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001'), ('20000000-0000-4000-8000-000000000002', '10000000-0000-4000-8000-000000000002');
SET test.me = '10000000-0000-4000-8000-000000000001';

CREATE FUNCTION adds(p_car uuid) RETURNS text LANGUAGE plpgsql AS $$
BEGIN INSERT INTO vehicle_images (vehicle_id, user_id) VALUES (p_car, me()); RETURN 'added'; EXCEPTION WHEN insufficient_privilege THEN RETURN SQLERRM; END $$;
SET ROLE authenticated;
DO $$ DECLARE r text := adds('20000000-0000-4000-8000-000000000001'); BEGIN ASSERT r LIKE '%compute_vehicle_value%', 'the live refusal is not reproduced: ' || r; END $$;
RESET ROLE;

\ir ../migrations/20270101223200_a_person_may_add_a_photo_to_their_car.sql

SET ROLE authenticated;
DO $$ DECLARE r text := adds('20000000-0000-4000-8000-000000000001'); BEGIN ASSERT r = 'added', 'their own car: ' || r; END $$;
DO $$ DECLARE r text := adds('20000000-0000-4000-8000-000000000002'); BEGIN ASSERT r LIKE '%row-level security%', 'another person''s car: ' || r; END $$;
RESET ROLE;
DO $$ DECLARE v vehicles; BEGIN
  SELECT * INTO v FROM vehicles WHERE id = '20000000-0000-4000-8000-000000000001';
  ASSERT v.value_runs = 1 AND v.cover_runs = 1 AND v.ars_runs = 1 AND v.grade_runs = 1, 'every follow-up ran once: ' || v;
  ASSERT (SELECT count(*) FROM vehicle_completion_recompute_queue) = 1 AND (SELECT count(*) FROM vehicle_listing_photo_summary_queue) = 1, 'both queues hold the car';
  ASSERT (SELECT count(*) FROM vehicle_images) = 1, 'one photo';
  ASSERT NOT has_function_privilege('authenticated', 'recompute_value_from_images()', 'execute'), 'a person cannot call it';
END $$;

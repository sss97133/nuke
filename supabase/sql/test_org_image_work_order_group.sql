-- Disposable PG17 contract for 20261231101500_org_image_work_order_group. Synthetic rows only.
\set ON_ERROR_STOP on
DO $$ BEGIN IF current_database() !~ '^dm_refinement_' THEN RAISE EXCEPTION 'disposable database only'; END IF; END $$;
DO $$ DECLARE r text; BEGIN FOREACH r IN ARRAY ARRAY['anon','authenticated'] LOOP
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN EXECUTE format('CREATE ROLE %I', r); END IF; END LOOP; END $$;

CREATE TABLE public.organization_images (id uuid PRIMARY KEY, organization_id uuid, user_id uuid, taken_at timestamptz,
  latitude numeric, longitude numeric, is_sensitive boolean, sensitivity_type text);
CREATE TABLE public.contractor_work_contributions (id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  source_image_id uuid REFERENCES public.organization_images(id), metadata jsonb);
CREATE FUNCTION public.auto_process_org_image_to_contribution() RETURNS trigger LANGUAGE plpgsql AS
  $$ BEGIN INSERT INTO public.contractor_work_contributions (source_image_id, metadata) VALUES (NEW.id, '{"needs_review": true}'); RETURN NEW; END $$;
CREATE TRIGGER trg_auto_create_contractor_contribution AFTER INSERT ON public.organization_images FOR EACH ROW
  WHEN (new.is_sensitive = true AND new.sensitivity_type = 'work_order') EXECUTE FUNCTION public.auto_process_org_image_to_contribution();
-- The live trigger as it stood, cut to the line that failed.
CREATE FUNCTION public.bundle_org_images_into_work_orders() RETURNS trigger LANGUAGE plpgsql AS
  $$ BEGIN NEW.metadata = jsonb_build_object('work_order_group', NEW.id); RETURN NEW; END $$;
CREATE TRIGGER trg_bundle_work_order_images BEFORE INSERT ON public.organization_images FOR EACH ROW
  WHEN (new.is_sensitive = true AND new.sensitivity_type = 'work_order') EXECUTE FUNCTION public.bundle_org_images_into_work_orders();

CREATE FUNCTION pg_temp.img(n int, org int, usr int, at text, lat numeric, lon numeric, kind text DEFAULT 'work_order') RETURNS void LANGUAGE sql AS $$
  INSERT INTO public.organization_images VALUES (lpad(n::text, 32, '0')::uuid, lpad(org::text, 32, '0')::uuid, lpad(usr::text, 32, '0')::uuid,
    at::timestamptz, lat, lon, kind IS NOT NULL, kind) $$;
CREATE FUNCTION pg_temp.grp(n int) RETURNS int LANGUAGE plpgsql AS
  $$ BEGIN RETURN (SELECT ltrim(replace(work_order_group_id::text, '-', ''), '0')::int FROM public.organization_images WHERE id = lpad(n::text, 32, '0')::uuid); END $$;

DO $$ BEGIN
  PERFORM pg_temp.img(90, 1, 1, '2026-01-01 10:00Z', NULL, NULL);
  RAISE EXCEPTION 'before the repair the insert should fail';
EXCEPTION WHEN undefined_column THEN NULL; END $$;

\ir ../migrations/20261231101500_org_image_work_order_group.sql
\ir ../migrations/20261231101500_org_image_work_order_group.sql

DO $$ BEGIN
  PERFORM pg_temp.img(1, 1, 1, '2026-01-01 10:00Z', 36.1, -115.1);
  ASSERT pg_temp.grp(1) = 1, 'a lone photo stands for itself';
  ASSERT (SELECT NOT metadata ? 'bundled_images_count' FROM public.contractor_work_contributions), 'one photo is no bundle';
  PERFORM pg_temp.img(2, 1, 1, '2026-01-01 12:00Z', 36.1, -115.1);
  ASSERT pg_temp.grp(1) = 2 AND pg_temp.grp(2) = 2, 'same place, same day: one group (identical points do not break acos)';
  ASSERT (SELECT metadata @> '{"bundled_images_count": 2, "needs_review": true}' FROM public.contractor_work_contributions
          WHERE source_image_id = lpad('2', 32, '0')::uuid), 'the new contribution carries the count and keeps its fields';
  -- Must stay separate: another person, another organization, two days later, a kilometre away, a photo that is no work order.
  PERFORM pg_temp.img(3, 1, 2, '2026-01-01 12:00Z', 36.1, -115.1);
  PERFORM pg_temp.img(4, 2, 1, '2026-01-01 12:00Z', 36.1, -115.1);
  PERFORM pg_temp.img(5, 1, 1, '2026-01-03 12:01Z', 36.1, -115.1);
  PERFORM pg_temp.img(6, 1, 1, '2026-01-01 12:30Z', 36.11, -115.1);
  PERFORM pg_temp.img(7, 1, 1, '2026-01-01 12:30Z', 36.1, -115.1, NULL);
  ASSERT ARRAY[pg_temp.grp(1), pg_temp.grp(2), pg_temp.grp(3), pg_temp.grp(4), pg_temp.grp(5), pg_temp.grp(6)] = ARRAY[2,2,3,4,5,6], 'separate cases stay separate';
  ASSERT pg_temp.grp(7) IS NULL, 'an ordinary photo has no group';
  ASSERT (SELECT count(*) = 6 FROM public.contractor_work_contributions), 'one contribution for each work-order photo';
  ASSERT NOT has_function_privilege('authenticated', 'public.bundle_org_images_into_work_orders()', 'EXECUTE'), 'trigger function is not callable';
END $$;

\ir revert_20261231101500_org_image_work_order_group.sql
DO $$ BEGIN ASSERT NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_name = 'organization_images' AND column_name = 'work_order_group_id'), 'reverted'; END $$;
\echo org_image_work_order_group: ok

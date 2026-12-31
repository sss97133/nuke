-- Records two photo policies already live, and the six reader copies the hourly watch reports because of them.
--
-- 2026-12-22 a statement run directly on production rewrote auth.uid() as (SELECT auth.uid()) in two SELECT policies on
-- vehicle_images, so the planner evaluates it once per query. Who can read a photo did not change, but the policies'
-- text did, and private-row-exposure-watch has failed since on six private_row_policy_copies rows.
--
-- Change:
--   * the two policies get the wrapped form in the repository. Where they already have it, nothing is altered (no lock).
--   * the six copies record the live hash, only after this proves the text differs by that wrapping alone: the hash of
--     the policies with the wrapping undone must equal the recorded one. Any other difference stops the migration.
-- The six readers were re-read 2026-12-22: each tests the car, the photo and the caller in its own body.
-- Contract: supabase/sql/test_vehicle_images_wrapped_owner_policies.sql
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

DO $m$
DECLARE
  owned constant text := 'Users can view images for vehicles they own';
  loose constant text := 'users_can_view_own_unorganized_images';
  flt constant text := $f$p.cmd IN ('SELECT', 'ALL')$f$;
  unwrapped text; live text; n int; changed int;
BEGIN
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'vehicle_images' AND policyname = owned
              AND strpos(replace(qual, '( SELECT auth.uid() AS uid)', ''), 'auth.uid()') > 0) THEN
    ALTER POLICY "Users can view images for vehicles they own" ON public.vehicle_images USING (
      EXISTS (SELECT 1 FROM public.vehicles
               WHERE vehicles.id = vehicle_images.vehicle_id
                 AND (vehicles.user_id = (SELECT auth.uid()) OR vehicles.uploaded_by = (SELECT auth.uid())
                      OR vehicles.owner_id = (SELECT auth.uid()))));
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'vehicle_images' AND policyname = loose
              AND strpos(replace(qual, '( SELECT auth.uid() AS uid)', ''), 'auth.uid()') > 0) THEN
    ALTER POLICY users_can_view_own_unorganized_images ON public.vehicle_images USING (
      vehicle_id IS NULL AND (user_id = (SELECT auth.uid()) OR documented_by_user_id = (SELECT auth.uid())));
  END IF;

  -- private_row_policy_hash's own expression, with the wrapping undone in these two policies
  SELECT md5(string_agg(p.policyname || ':' || p.permissive || ':' || p.cmd || ':' || p.roles::text || ':' ||
               coalesce(CASE WHEN p.policyname IN (owned, loose)
                             THEN replace(p.qual, '( SELECT auth.uid() AS uid)', 'auth.uid()') ELSE p.qual END, ''),
               '|' ORDER BY p.policyname)),
         count(*) FILTER (WHERE p.policyname IN (owned, loose))
    INTO unwrapped, n
    FROM pg_catalog.pg_policies p
   WHERE p.schemaname = 'public' AND p.tablename = 'vehicle_images' AND p.cmd IN ('SELECT', 'ALL');
  IF n <> 2 THEN RAISE EXCEPTION 'expected both owner policies on vehicle_images, found %', n; END IF;
  SELECT h.policy_hash INTO live FROM public.private_row_policy_hash('vehicle_images', flt) h;

  IF EXISTS (SELECT 1 FROM public.private_row_policy_copies
              WHERE relation = 'vehicle_images' AND policy_filter = flt AND active AND recorded_hash NOT IN (unwrapped, live)) THEN
    RAISE EXCEPTION 'vehicle_images policies changed by more than the wrapping; re-read the readers against them';
  END IF;
  UPDATE public.private_row_policy_copies
     SET recorded_hash = live, recorded_at = now(),
         note = note || ' | 20261223050000: auth.uid() wrapped in a sub-select in two owner policies, same rows'
   WHERE relation = 'vehicle_images' AND policy_filter = flt AND active AND recorded_hash = unwrapped AND unwrapped <> live;
  GET DIAGNOSTICS changed = ROW_COUNT;
  RAISE NOTICE 'policy copies re-recorded: %', changed;
END
$m$;
COMMIT;

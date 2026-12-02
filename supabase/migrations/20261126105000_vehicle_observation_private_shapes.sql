-- vehicle_observations: a RESTRICTIVE read policy driven by rule rows, closing the direct read of deep photo readings.
--
-- WHY. vo_authenticated_read admits any row on a public car whose kind and data pass observation_is_public. The
-- image_deep_byok copies (kind condition) pass, so anon reads them straight from the table: prod 2026-11-25, read-only,
-- claims anon, 5 id slices: 234 of 257 copies on public cars readable, 230 with a place description, a floor of 10,487
-- fleet-wide; each carries the photo's reading (place, narrative, OCR text, plate inside labels) outside the image
-- rule rows of 20261125200000. vehicle_deep_reading_feed (20261126103500) serves the same rows filtered and stripped;
-- the pages move to it before this applies (lead 2026-11-25: pages first, then the policy).
--
-- WHAT.
--   * vehicle_observation_private_shapes: one row per structured_data shape whose rows only a tied viewer reads
--     directly. Keys: shape_key (text PK); structured_match (jsonb, matched with @>); reader (the definer function that
--     serves the rows to everyone else; a trigger refuses one that does not resolve, since a CHECK would not be
--     immutable); reason; active. Writes: service_role only. anon and
--     authenticated SELECT it (the policy's subquery runs as the caller; the rows name shapes, not data).
--     Seed row: image_deep_byok -> {"analysis_kind": "image_deep_byok"}, reader vehicle_deep_reading_feed.
--   * vo_private_shape_read, RESTRICTIVE, FOR SELECT TO anon, authenticated: a row whose structured_data contains an
--     active shape is readable only by a viewer tied to its vehicle (vehicle_viewer_tied: owner fields, access rows).
--     Every other row is untouched. The active shapes are read once per statement (an uncorrelated subquery), so the
--     per-row cost is one jsonb containment against a one-element array.
--   * Admins are tied: vehicle_viewer_tied -> vehicle_user_has_access admits an active admin_users row on every car, so
--     the fleet-wide admin dashboard (/admin/image-processing) keeps reading the copies.
--   * Owners and tied viewers keep their direct reads (ObservationPage, the analysis page under their session);
--     service_role bypasses RLS. An untied uploader reads their photo's copies through the feed.
--   * Also closed by it: the security_invoker views image_text_targets (OCR text) and image_component_targets read
--     the same copies as the caller, so anon reads none of their rows; their one consumer is
--     scripts/classify-image-subjects.mjs (service key). Definer readers (the feed) read as the owner, unaffected.
-- ORDER: after the feed (20261126103500) deploys and the analysis page reads it; the guard refuses without the feed.
-- CONTRACT: supabase/sql/test_vehicle_observation_private_shapes.sql. REVERT:
-- supabase/sql/revert_20261126105000_vehicle_observation_private_shapes.sql.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $guard$
BEGIN
  IF to_regprocedure('public.vehicle_deep_reading_feed(uuid, timestamp with time zone, integer, uuid)') IS NULL
     OR to_regprocedure('public.vehicle_viewer_tied(uuid)') IS NULL THEN
    RAISE EXCEPTION 'vehicle_deep_reading_feed (20261126103500) or vehicle_viewer_tied is not live; the pages need the feed first';
  END IF;
END
$guard$;

CREATE TABLE IF NOT EXISTS public.vehicle_observation_private_shapes (
  shape_key text PRIMARY KEY CHECK (shape_key ~ '^[a-z][a-z0-9_]*$'),
  structured_match jsonb NOT NULL CHECK (jsonb_typeof(structured_match) = 'object' AND structured_match <> '{}'::jsonb),
  reader text NOT NULL,
  reason text NOT NULL CHECK (length(btrim(reason)) >= 12),
  active boolean NOT NULL DEFAULT true,
  added_at timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE public.vehicle_observation_private_shapes IS
  'Rule rows: vehicle_observations rows whose structured_data contains structured_match are read directly only by a viewer tied to the vehicle (RESTRICTIVE policy vo_private_shape_read); everyone else reads them through reader. 20261126105000.';
-- A rule row names a reader that exists: a trigger, not a CHECK (to_regprocedure is not immutable, and a restore loads
-- rows before functions exist only if the check runs at load; pg_dump creates triggers after the data).
CREATE OR REPLACE FUNCTION public.vehicle_observation_private_shapes_reader_check() RETURNS trigger
LANGUAGE plpgsql SET search_path TO 'pg_catalog', 'public' AS $f$
BEGIN
  IF to_regprocedure(NEW.reader) IS NULL THEN
    RAISE EXCEPTION 'vehicle_observation_private_shapes: reader % does not resolve to a function', NEW.reader
      USING ERRCODE = 'check_violation';
  END IF;
  RETURN NEW;
END $f$;
REVOKE ALL ON FUNCTION public.vehicle_observation_private_shapes_reader_check() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS vehicle_observation_private_shapes_reader_check ON public.vehicle_observation_private_shapes;
CREATE TRIGGER vehicle_observation_private_shapes_reader_check BEFORE INSERT OR UPDATE OF reader
  ON public.vehicle_observation_private_shapes FOR EACH ROW EXECUTE FUNCTION public.vehicle_observation_private_shapes_reader_check();
ALTER TABLE public.vehicle_observation_private_shapes ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS vehicle_observation_private_shapes_read ON public.vehicle_observation_private_shapes;
CREATE POLICY vehicle_observation_private_shapes_read ON public.vehicle_observation_private_shapes
  FOR SELECT TO anon, authenticated USING (true);
REVOKE ALL ON public.vehicle_observation_private_shapes FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.vehicle_observation_private_shapes TO anon, authenticated;
GRANT ALL ON public.vehicle_observation_private_shapes TO service_role;

INSERT INTO public.vehicle_observation_private_shapes (shape_key, structured_match, reader, reason)
VALUES ('image_deep_byok', '{"analysis_kind": "image_deep_byok"}',
        'public.vehicle_deep_reading_feed(uuid, timestamp with time zone, integer, uuid)',
        'a photo''s deep reading copied onto the car (place, narrative, OCR text, plate in labels); strangers read it through the feed, under the image rule rows')
ON CONFLICT (shape_key) DO NOTHING;

DROP POLICY IF EXISTS vo_private_shape_read ON public.vehicle_observations;
CREATE POLICY vo_private_shape_read ON public.vehicle_observations AS RESTRICTIVE FOR SELECT TO anon, authenticated
  USING (
    NOT (COALESCE(structured_data, '{}'::jsonb) @> ANY (ARRAY(SELECT s.structured_match
                                                                FROM public.vehicle_observation_private_shapes s WHERE s.active)))
    OR COALESCE(public.vehicle_viewer_tied(vehicle_id), false)
  );

DO $verify$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'vehicle_observations'
                  AND policyname = 'vo_private_shape_read' AND permissive = 'RESTRICTIVE')
     OR NOT EXISTS (SELECT 1 FROM public.vehicle_observation_private_shapes WHERE shape_key = 'image_deep_byok' AND active)
     OR EXISTS (SELECT 1 FROM public.vehicle_observation_private_shapes WHERE to_regprocedure(reader) IS NULL)
     OR has_table_privilege('anon', 'public.vehicle_observation_private_shapes', 'INSERT') THEN
    RAISE EXCEPTION 'vo_private_shape_read or its rule row was not created as expected';
  END IF;
END
$verify$;
COMMIT;

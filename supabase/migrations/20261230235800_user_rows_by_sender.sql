-- A row a person sends is theirs from the moment it lands.
--
-- WHY. Skylar, 2026-12-30: "the data coming from a user is user source data so it can be rls protected immediately right there".
--   ingest-observation now writes the sender's account (vehicle_observations.submitted_by_user_id) in the insert itself, for a person signed in or calling
--   with their own key. This file is the other half: one policy that reads that key, so no later step has to sort such a row by what it says.
-- WHAT.
--   vo_user_row_private_read   a row that carries a person's key is read by that person, by the people of the car it is about (vehicle_viewer_tied), and by
--                              everyone when its source is labelled as shown. A row without a key (a public page, a feed, our own readings) keeps the
--                              policies it had.
--   observation_sources.user_row_visibility   the label: shown = everyone reads the rows people file under this source; hidden or empty = closed. Nine sources
--                              are labelled here: the eight that hold a build's published wiring specification, and the photo readings car pages show. To change it:
--                              UPDATE observation_sources SET user_row_visibility = 'shown' WHERE slug = '...';
--   viewer_text.user_row_open  the one test, called by the policy and by the readers below.
--   Readers that run as their owner, past row security, and answer visitors: get_field_provenance, get_vehicle_specs (all three), listing_work_plan_read
--                              and treemap_family_models ask the same test. retained_projection_verdicts_for states what a visitor reads, so it asks for no
--                              key or a labelled source; a value drawn from a person's row goes with that row. The other readers run as whoever asks, answer
--                              with ids and counts, or keep the rule they were written with.
--   add_photo_comment          a note on one's own photo lands with its writer's key. Nothing else about it changes.
-- COST. The key is a column of the row in hand, and a row without one is settled by that comparison. A row with one costs a lookup of its source by primary key.
--   Measured on production, read only, as a visitor on the four busiest reads of the table: the same index and the same plan each time; the build with the most
--   such rows reads a tenth more pages (475 to 500 ms), the other three were not slower.
-- NOT HERE. No observation changes.
-- Undo: supabase/rollbacks/20261230235800_user_rows_by_sender_down.sql. Contract: supabase/sql/test_user_rows_by_sender.sql.
SET statement_timeout = '60s';
SET lock_timeout = '5s';

DO $guard$
DECLARE
  c_public CONSTANT text := 'public.observation_is_public(o.kind,o.structured_data)';
  r record; v_def text;
BEGIN
  IF to_regnamespace('viewer_text') IS NULL OR to_regprocedure('public.vehicle_viewer_tied(uuid)') IS NULL
     OR to_regprocedure('public.add_photo_comment(uuid,text)') IS NULL THEN
    RAISE EXCEPTION 'user_rows_by_sender: the viewer_text schema, vehicle_viewer_tied(uuid) and add_photo_comment(uuid,text) must be live first';
  END IF;
  -- Each reader patched below still holds the line its patch stands on, as many times as the patch expects.
  FOR r IN SELECT * FROM (VALUES
    ('public.get_field_provenance(uuid,text)', 1, E'      and (' || c_public || E'\n'),
    ('public.retained_projection_verdicts_for(uuid[])', 1, E'     AND coalesce(p.extraction_method, \'\') <> ALL (ARRAY[\'garage_owner_correction_v1\', \'owner_statement_v1\',\n'),
    ('public.get_vehicle_specs(uuid)', 2, c_public), ('public.get_vehicle_specs(uuid[],boolean)', 1, c_public),
    ('public.get_vehicle_specs(uuid[],boolean,jsonb)', 1, c_public), ('public.listing_work_plan_read(uuid)', 1, replace(c_public, ',', ', ')),
    ('public.treemap_family_models(text,text,boolean,uuid,integer)', 2, c_public)) x(reader, places, anchor) LOOP
    v_def := pg_get_functiondef(r.reader::regprocedure);
    IF position('user_rows_v1' IN v_def) = 0 AND (length(v_def) - length(replace(v_def, r.anchor, ''))) / length(r.anchor) <> r.places THEN
      RAISE EXCEPTION '%: the line this patch stands on is not there % time(s); re-read the reader', r.reader, r.places;
    END IF;
  END LOOP;
END $guard$;

-- Every landing row reads this table, so the column waits for its lock in short tries.
DO $label$
BEGIN
  SET LOCAL lock_timeout = '1s';
  FOR i IN 1..20 LOOP
    BEGIN
      ALTER TABLE public.observation_sources ADD COLUMN IF NOT EXISTS user_row_visibility text
        CONSTRAINT observation_sources_user_row_visibility_check CHECK (user_row_visibility IN ('shown', 'hidden'));
      RETURN;
    EXCEPTION WHEN lock_not_available OR deadlock_detected THEN
      IF i = 20 THEN RAISE; END IF;
      PERFORM pg_sleep(1.5);
    END;
  END LOOP;
END $label$;
COMMENT ON COLUMN public.observation_sources.user_row_visibility IS
  'Who reads the observations people file under this source (rows with submitted_by_user_id). shown = everyone who reads the source''s other rows. hidden or NULL = the person who sent the row and the people of its car. Read by viewer_text.user_row_open, for policy vo_user_row_private_read.';

DO $shown$
DECLARE
  c_shown CONSTANT text[] := ARRAY['k5_cut_list_v2', 'k5_milspec_termination_inference', 'k5_wire_paths_yaml', 'k5_wire_labels_md',
    'k5_landmark_estimate_2026_05_22', 'k5_wire_closure_receipts', 'k5_splice_design', 'k5_owner_email_provenance', 'nuke-vision'];
BEGIN
  IF (SELECT count(*) FROM public.observation_sources WHERE slug = ANY (c_shown)) <> cardinality(c_shown) THEN
    RAISE EXCEPTION 'user_rows_by_sender: a source named here has no row in observation_sources; its pages would lose their rows';
  END IF;
  -- A label somebody set by hand stays.
  UPDATE public.observation_sources SET user_row_visibility = 'shown' WHERE slug = ANY (c_shown) AND user_row_visibility IS NULL;
END $shown$;

CREATE OR REPLACE FUNCTION viewer_text.user_row_open(p_submitted_by uuid, p_source_id uuid, p_vehicle_id uuid) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $f$
BEGIN
  -- In order: nobody's row, the reader's own, a source whose rows are shown, one of the car's people (and the service key).
  RETURN coalesce(p_submitted_by IS NULL OR p_submitted_by = (SELECT auth.uid())
    OR EXISTS (SELECT 1 FROM public.observation_sources s WHERE s.id = p_source_id AND s.user_row_visibility = 'shown')
    OR public.vehicle_viewer_tied(p_vehicle_id), false);
END $f$;
REVOKE ALL ON FUNCTION viewer_text.user_row_open(uuid, uuid, uuid) FROM PUBLIC;
-- A policy calls its functions as the reader.
GRANT EXECUTE ON FUNCTION viewer_text.user_row_open(uuid, uuid, uuid) TO anon, authenticated, service_role;
COMMENT ON FUNCTION viewer_text.user_row_open(uuid, uuid, uuid) IS
  'Whether the caller may read an observation, from whose row it is: nobody''s, the caller''s own, one of a source labelled shown (observation_sources.user_row_visibility), or one about a car the caller is tied to. Arguments: submitted_by_user_id, source_id, vehicle_id. Policy vo_user_row_private_read and the readers that run as their owner ask it.';

DO $policy$
BEGIN
  SET LOCAL lock_timeout = '2s';
  FOR i IN 1..15 LOOP
    BEGIN
      LOCK TABLE public.vehicle_observations IN ACCESS EXCLUSIVE MODE;
      DROP POLICY IF EXISTS vo_user_row_private_read ON public.vehicle_observations;
      CREATE POLICY vo_user_row_private_read ON public.vehicle_observations AS RESTRICTIVE FOR SELECT TO anon, authenticated
        USING (submitted_by_user_id IS NULL OR viewer_text.user_row_open(submitted_by_user_id, source_id, vehicle_id));
      RETURN;
    EXCEPTION WHEN lock_not_available OR deadlock_detected THEN
      IF i = 15 THEN RAISE; END IF;
      PERFORM pg_sleep(1.5);
    END;
  END LOOP;
END $policy$;

-- The readers that run as their owner and answer visitors. Each is patched where it already asks whether a row is public.
DO $readers$
DECLARE
  c_key CONSTANT text := $t$(o.submitted_by_user_id IS NULL OR viewer_text.user_row_open(o.submitted_by_user_id,o.source_id,o.vehicle_id)) /* user_rows_v1 */ AND $t$;
  r record; v_def text; v_new text;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.get_field_provenance(uuid,text)',
     E'      and (public.observation_is_public(o.kind,o.structured_data)\n',
     $t$      -- user_rows_v1 (20261230235800): vo_user_row_private_read closes a row a person sent, unless its source is labelled shown; a claim drawn
      -- from such a row goes with it.
      and ((select privileged from viewer)
        or ((o.submitted_by_user_id is null or viewer_text.user_row_open(o.submitted_by_user_id, o.source_id, o.vehicle_id))
          and (a.submitted_by_user_id is null or viewer_text.user_row_open(a.submitted_by_user_id, a.source_id, a.vehicle_id))))
$t$),
    ('public.retained_projection_verdicts_for(uuid[])',
     E'     AND coalesce(p.extraction_method, \'\') <> ALL (ARRAY[\'garage_owner_correction_v1\', \'owner_statement_v1\',\n',
     $t$     -- user_rows_v1 (20261230235800): vo_user_row_private_read closes a row a person sent to anon, unless its source is labelled shown: neither the
     -- source p nor the projection o may be such a row
     AND (p.submitted_by_user_id IS NULL
          OR EXISTS (SELECT 1 FROM public.observation_sources s WHERE s.id = p.source_id AND s.user_row_visibility = 'shown'))
     AND (o.submitted_by_user_id IS NULL
          OR EXISTS (SELECT 1 FROM public.observation_sources s WHERE s.id = o.source_id AND s.user_row_visibility = 'shown'))
$t$),
    ('public.get_vehicle_specs(uuid)', 'public.observation_is_public(o.kind,o.structured_data)', c_key),
    ('public.get_vehicle_specs(uuid[],boolean)', 'public.observation_is_public(o.kind,o.structured_data)', c_key),
    ('public.get_vehicle_specs(uuid[],boolean,jsonb)', 'public.observation_is_public(o.kind,o.structured_data)', c_key),
    ('public.listing_work_plan_read(uuid)', 'public.observation_is_public(o.kind, o.structured_data)', c_key),
    ('public.treemap_family_models(text,text,boolean,uuid,integer)', 'public.observation_is_public(o.kind,o.structured_data)', c_key)
  ) x(reader, anchor, term) LOOP
    v_def := pg_get_functiondef(r.reader::regprocedure);
    CONTINUE WHEN position('user_rows_v1' IN v_def) > 0;
    v_new := replace(v_def, r.anchor, r.term || r.anchor);
    IF v_new = v_def THEN RAISE EXCEPTION '%: the line this patch stands on is gone', r.reader; END IF;
    EXECUTE v_new;
  END LOOP;
END $readers$;

-- The register of readers that restate these policies records what is live now, but only when the policies differ from what it last recorded by the one
-- above and no other reader is on it.
DO $copies$
DECLARE
  c_filter CONSTANT text := $q$p.cmd IN ('SELECT', 'ALL')$q$;
  c_readers CONSTANT text[] := ARRAY['get_field_provenance(uuid,text)', 'retained_projection_verdicts_for(uuid[])'];
  v_without text; v_live text;
BEGIN
  IF to_regclass('public.private_row_policy_copies') IS NULL THEN RETURN; END IF;
  SELECT h.policy_hash INTO v_without
    FROM public.private_row_policy_hash('vehicle_observations', c_filter || $q$ AND p.policyname <> 'vo_user_row_private_read'$q$) h;
  SELECT h.policy_hash INTO v_live FROM public.private_row_policy_hash('vehicle_observations', c_filter) h;
  IF EXISTS (SELECT 1 FROM public.private_row_policy_copies c
              WHERE c.relation = 'vehicle_observations' AND c.policy_filter = c_filter AND c.active
                AND (c.recorded_hash NOT IN (v_without, v_live) OR c.reader <> ALL (c_readers))) THEN
    RAISE EXCEPTION 'the read policies of vehicle_observations, or the readers that restate them, changed by more than this file; re-read those readers';
  END IF;
  UPDATE public.private_row_policy_copies c
     SET recorded_hash = v_live, recorded_at = now(), note = c.note || ' | 20261230235800 adds vo_user_row_private_read'
   WHERE c.relation = 'vehicle_observations' AND c.policy_filter = c_filter AND c.active AND c.recorded_hash = v_without AND v_without <> v_live;
END $copies$;

-- The note a person writes on their own photo. Before: the row named its writer only inside observer_raw.
-- guardrail-allow(testimony-write): add_photo_comment: the existing writer of a note on one's own photo, as production runs it; no new writer, its insert gains the writer's key.
CREATE OR REPLACE FUNCTION public.add_photo_comment(p_image_id uuid, p_comment text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_owner   uuid;
  v_vehicle uuid;
  v_source  uuid;
  v_text    text := btrim(p_comment);
  v_hash    text;
  v_obs_id  uuid;
BEGIN
  SELECT user_id, vehicle_id INTO v_owner, v_vehicle
  FROM vehicle_images WHERE id = p_image_id;
  IF v_owner IS NULL OR v_owner <> auth.uid() THEN
    RETURN jsonb_build_object('ok', false, 'error', 'not_authorized');
  END IF;
  IF v_text IS NULL OR length(v_text) = 0 THEN
    RETURN jsonb_build_object('ok', false, 'error', 'empty');
  END IF;

  SELECT id INTO v_source FROM observation_sources WHERE slug = 'owner-input';

  v_hash := md5('owner_comment|' || p_image_id::text || '|' || v_text);
  SELECT id INTO v_obs_id FROM vehicle_observations WHERE content_hash = v_hash LIMIT 1;
  IF v_obs_id IS NOT NULL THEN
    RETURN jsonb_build_object('ok', true, 'observation_id', v_obs_id, 'duplicate', true);
  END IF;

  INSERT INTO vehicle_observations (
    vehicle_id, observed_at, source_id, kind, content_text, content_hash,
    structured_data, confidence, confidence_score, observer_raw, submitted_by_user_id
  ) VALUES (
    v_vehicle, now(), v_source, 'comment', v_text, v_hash,
    jsonb_build_object(
      'analysis_kind', 'owner_comment',
      'image_id', p_image_id::text,
      'needs_distill', true
    ),
    'high', 0.95,
    jsonb_build_object('owner_user_id', auth.uid(), 'authored', 'owner_free_text'),
    auth.uid()
  )
  RETURNING id INTO v_obs_id;

  RETURN jsonb_build_object('ok', true, 'observation_id', v_obs_id, 'image_id', p_image_id);
END;
$function$;

DO $verify$
BEGIN
  IF (SELECT count(*) FROM pg_policies p WHERE p.schemaname = 'public' AND p.tablename = 'vehicle_observations' AND p.policyname = 'vo_user_row_private_read'
        AND p.permissive = 'RESTRICTIVE' AND p.cmd = 'SELECT' AND p.roles @> '{anon,authenticated}'::name[]) <> 1
     OR NOT has_function_privilege('anon', 'viewer_text.user_row_open(uuid,uuid,uuid)', 'EXECUTE')
     OR NOT has_function_privilege('authenticated', 'viewer_text.user_row_open(uuid,uuid,uuid)', 'EXECUTE')
     OR has_function_privilege('anon', 'public.add_photo_comment(uuid,text)', 'EXECUTE') THEN
    RAISE EXCEPTION 'the policy on rows people send, or a grant it needs, was not created as expected';
  END IF;
END $verify$;

RESET lock_timeout;
RESET statement_timeout;

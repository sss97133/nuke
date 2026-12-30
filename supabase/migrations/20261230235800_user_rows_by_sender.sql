-- A row a person sends is theirs from the moment it lands.
--
-- WHY. Skylar, 2026-12-30: "the data coming from a user is user source data so it can be rls protected immediately right there".
--   ingest-observation now writes the sender's account (vehicle_observations.submitted_by_user_id) in the insert itself, for a person signed in or calling
--   with their own key. This file is the other half: the policies that read that key, so no later step has to sort such a row by what it says.
-- WHAT.
--   vo_own_row_read            a person reads every row that carries their key, on whichever car. Until now they could not read back what they sent about a
--                              car that is not theirs, unless every visitor could.
--   vo_user_row_private_read   nobody else reads it but the people of the car it is about (vehicle_viewer_tied) or, for a row about a company, those who run
--                              the company (vo_subject_owner_read), and everyone when its source is labelled as shown. A row without a key (a public page, a
--                              feed, our own readings) keeps the policies it had.
--   observation_sources.user_row_visibility   the label: shown = everyone reads the rows people file under this source; hidden or empty = closed. Nine sources
--                              are labelled here: the seven that hold a build's published wiring specification, the photo readings car pages show, and
--                              owner-shown. To change it: UPDATE observation_sources SET user_row_visibility = 'shown' WHERE slug = '...';
--   owner-shown                a new source: what an owner puts on their car's public page on purpose. set_vehicle_before_image and set_vehicle_build_image file
--                              the two pictures of a build under it, so a visitor still sees the pair.
--   viewer_text.user_row_open  the one test, called by the policy and by the readers below.
--   Readers that run as their owner, past row security, and answer visitors: get_field_provenance, get_vehicle_specs (all three), listing_work_plan_read,
--                              treemap_family_models and vehicle_build_log_public ask the same test. retained_projection_verdicts_for states what a visitor
--                              reads, so it asks for no key or a labelled source; a value drawn from a person's row goes with that row. The other readers run
--                              as whoever asks, answer with ids and counts, or keep the rule they were written with: a job's readers show a visitor the rows
--                              of a job its owner has opened, and the readers of photo readings follow the photo.
--   detect_field_conflicts     folds one value per field that everyone reads, the newest listing's first. It now takes the rows everyone may read, by the same
--                              two conditions: a person's newer row would have won the fold and then been closed, and the car's public value with it.
--   add_photo_comment          a note on one's own photo lands with its writer's key. Nothing else about it changes.
--   private_row_probes         the four-hourly watch opens ten rows people sent, and ten values drawn from such rows, as a visitor and as another account.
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
     OR to_regprocedure('public.add_photo_comment(uuid,text)') IS NULL OR to_regclass('public.private_row_probes') IS NULL THEN
    RAISE EXCEPTION 'user_rows_by_sender: the viewer_text schema, vehicle_viewer_tied(uuid), add_photo_comment(uuid,text) and private_row_probes must be live first';
  END IF;
  -- Each function patched below still holds the line its patch stands on, as many times as the patch expects.
  FOR r IN SELECT * FROM (VALUES
    ('public.get_field_provenance(uuid,text)', 1, E'      and (' || c_public || E'\n'),
    ('public.retained_projection_verdicts_for(uuid[])', 1, E'     AND coalesce(p.extraction_method, \'\') <> ALL (ARRAY[\'garage_owner_correction_v1\', \'owner_statement_v1\',\n'),
    ('public.get_vehicle_specs(uuid)', 2, c_public), ('public.get_vehicle_specs(uuid[],boolean)', 1, c_public),
    ('public.get_vehicle_specs(uuid[],boolean,jsonb)', 1, c_public), ('public.listing_work_plan_read(uuid)', 1, replace(c_public, ',', ', ')),
    ('public.treemap_family_models(text,text,boolean,uuid,integer)', 2, c_public),
    ('public.vehicle_build_log_public(uuid)', 1, 'o.kind = ''work_record'''),
    ('public.detect_field_conflicts(uuid)', 1, E'      AND ' || replace(c_public, ',', ', ') || E'\n'),
    ('public.set_vehicle_before_image(uuid,uuid)', 1, 'slug=''owner-input'''),
    ('public.set_vehicle_build_image(uuid,uuid,text)', 1, 'slug=''owner-input''')) x(reader, places, anchor) LOOP
    v_def := pg_get_functiondef(r.reader::regprocedure);
    IF position('user_rows_v1' IN v_def) = 0 AND position('slug=''owner-shown''' IN v_def) = 0 AND (length(v_def) - length(replace(v_def, r.anchor, ''))) / length(r.anchor) <> r.places THEN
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
  'Who reads the observations people file under this source (rows with submitted_by_user_id). shown = everyone who reads the source''s other rows. hidden or NULL = the person who sent the row and the people of its car. To close a source write hidden: 20261230235800 labels its nine again when it finds them empty. Read by viewer_text.user_row_open, for policy vo_user_row_private_read.';

INSERT INTO public.observation_sources (slug, display_name, category, base_trust_score, supported_observations, notes)
VALUES ('owner-shown', 'Shown by the owner', 'owner', 0.70, ARRAY['media', 'specification']::public.observation_kind[],
  'What an owner puts on their car''s public page on purpose: the before and after pictures of a build, a build''s specification. The rows carry the owner''s key and everyone reads them.')
ON CONFLICT (slug) DO NOTHING;

DO $shown$
DECLARE
  c_shown CONSTANT text[] := ARRAY['k5_cut_list_v2', 'k5_milspec_termination_inference', 'k5_wire_paths_yaml', 'k5_wire_labels_md',
    'k5_landmark_estimate_2026_05_22', 'k5_wire_closure_receipts', 'k5_splice_design', 'nuke-vision', 'owner-shown'];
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
        USING (submitted_by_user_id IS NULL OR viewer_text.user_row_open(submitted_by_user_id, source_id, vehicle_id)
               -- A row about a company has no car. vo_subject_owner_read lets those who run the company read it, whichever of them sent it. The source left
               -- out is the one everyone reads (vo_public_broadcast_read).
               OR (vehicle_id IS NULL AND subject_type = 'organization' AND source_id IS DISTINCT FROM 'e980c7bd-404f-41f6-8a17-1c7cabd1d8a4'::uuid));
      DROP POLICY IF EXISTS vo_own_row_read ON public.vehicle_observations;
      CREATE POLICY vo_own_row_read ON public.vehicle_observations FOR SELECT TO authenticated USING (submitted_by_user_id = (SELECT auth.uid()));
      RETURN;
    EXCEPTION WHEN lock_not_available OR deadlock_detected THEN
      IF i = 15 THEN RAISE; END IF;
      PERFORM pg_sleep(1.5);
    END;
  END LOOP;
END $policy$;

-- The readers that run as their owner and answer visitors, and the fold they read from. Each is patched where it already asks whether a row is public.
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
    ('public.treemap_family_models(text,text,boolean,uuid,integer)', 'public.observation_is_public(o.kind,o.structured_data)', c_key),
    ('public.vehicle_build_log_public(uuid)', 'o.kind = ''work_record''', c_key),
    ('public.detect_field_conflicts(uuid)', E'      AND public.observation_is_public(o.kind, o.structured_data)\n',
     $t$      -- user_rows_v1 (20261230235800): everyone reads the value this fold leaves, so it takes no row that is closed to them.
      AND (o.submitted_by_user_id IS NULL OR s.user_row_visibility = 'shown')
$t$)
  ) x(reader, anchor, term) LOOP
    v_def := pg_get_functiondef(r.reader::regprocedure);
    CONTINUE WHEN position('user_rows_v1' IN v_def) > 0;
    v_new := replace(v_def, r.anchor, r.term || r.anchor);
    IF v_new = v_def THEN RAISE EXCEPTION '%: the line this patch stands on is gone', r.reader; END IF;
    EXECUTE v_new;
  END LOOP;
END $readers$;

-- The two pictures an owner picks for the page everyone sees were filed as the owner's own words, whose source is closed.
DO $pictures$
DECLARE f text; v_def text;
BEGIN
  FOREACH f IN ARRAY ARRAY['public.set_vehicle_before_image(uuid,uuid)', 'public.set_vehicle_build_image(uuid,uuid,text)'] LOOP
    v_def := pg_get_functiondef(f::regprocedure);
    CONTINUE WHEN position('slug=''owner-shown''' IN v_def) > 0;
    EXECUTE replace(v_def, 'slug=''owner-input''', 'slug=''owner-shown''');
  END LOOP;
END $pictures$;

-- The register of readers that restate these policies records what is live now, but only when the policies differ from what it last recorded by the two
-- above and no other reader is on it. What the two readers on it answer is stated for a visitor, or for the car's people: vo_own_row_read adds to neither.
DO $copies$
DECLARE
  c_filter CONSTANT text := $q$p.cmd IN ('SELECT', 'ALL')$q$;
  c_readers CONSTANT text[] := ARRAY['get_field_provenance(uuid,text)', 'retained_projection_verdicts_for(uuid[])'];
  v_without text; v_live text;
BEGIN
  IF to_regclass('public.private_row_policy_copies') IS NULL THEN RETURN; END IF;
  SELECT h.policy_hash INTO v_without
    FROM public.private_row_policy_hash('vehicle_observations', c_filter || $q$ AND p.policyname NOT IN ('vo_user_row_private_read', 'vo_own_row_read')$q$) h;
  SELECT h.policy_hash INTO v_live FROM public.private_row_policy_hash('vehicle_observations', c_filter) h;
  IF EXISTS (SELECT 1 FROM public.private_row_policy_copies c
              WHERE c.relation = 'vehicle_observations' AND c.policy_filter = c_filter AND c.active
                AND (c.recorded_hash NOT IN (v_without, v_live) OR c.reader <> ALL (c_readers))) THEN
    RAISE EXCEPTION 'the read policies of vehicle_observations, or the readers that restate them, changed by more than this file; re-read those readers';
  END IF;
  UPDATE public.private_row_policy_copies c
     SET recorded_hash = v_live, recorded_at = now(), note = c.note || ' | 20261230235800 adds vo_user_row_private_read and vo_own_row_read'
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
     OR (SELECT count(*) FROM pg_policies p WHERE p.schemaname = 'public' AND p.tablename = 'vehicle_observations' AND p.policyname = 'vo_own_row_read'
        AND p.permissive = 'PERMISSIVE' AND p.cmd = 'SELECT' AND p.roles = '{authenticated}'::name[]) <> 1
     OR NOT has_function_privilege('anon', 'viewer_text.user_row_open(uuid,uuid,uuid)', 'EXECUTE')
     OR NOT has_function_privilege('authenticated', 'viewer_text.user_row_open(uuid,uuid,uuid)', 'EXECUTE')
     OR has_function_privilege('anon', 'public.add_photo_comment(uuid,text)', 'EXECUTE') THEN
    RAISE EXCEPTION 'the policies on rows people send, or a grant they need, were not created as expected';
  END IF;
END $verify$;

INSERT INTO public.private_row_probes (rank, relation, row_key, subject_kind, subject_column, owner_lane, note, sample_filter, sample_size)
SELECT x.rank, 'vehicle_observations', 'id', 'user', x.subject, 'user-rows', x.note, x.filter, 10
  FROM (VALUES
    (65, 'submitted_by_user_id', 'a row a person sent about a public car is read by them and the people of that car',
     $q$x.vehicle_id IS NOT NULL AND public.observation_is_public(x.kind, x.structured_data) AND NOT EXISTS (SELECT 1 FROM public.observation_sources s WHERE s.id = x.source_id AND s.user_row_visibility = 'shown') AND EXISTS (SELECT 1 FROM public.vehicles v WHERE v.id = x.vehicle_id AND v.is_public AND v.deleted_at IS NULL)$q$),
    (66, 'source_observation_id', 'a value drawn from a row a person sent goes with that row',
     $q$x.submitted_by_user_id IS NULL AND x.vehicle_id IN (SELECT k.vehicle_id FROM public.vehicle_observations k WHERE k.submitted_by_user_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.observation_sources s WHERE s.id = k.source_id AND s.user_row_visibility = 'shown')) AND EXISTS (SELECT 1 FROM public.vehicle_observations k WHERE k.id = x.source_observation_id AND k.submitted_by_user_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.observation_sources s WHERE s.id = k.source_id AND s.user_row_visibility = 'shown'))$q$)) x (rank, subject, note, filter)
 WHERE NOT EXISTS (SELECT 1 FROM public.private_row_probes p WHERE p.relation = 'vehicle_observations' AND p.subject_column = x.subject);

RESET lock_timeout;
RESET statement_timeout;

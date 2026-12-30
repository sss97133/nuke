-- Reverse 20261230235800_user_rows_by_sender: the two policies, their test, the label and the watch's two lines go, the readers, the fold, the two writers of a
-- build's pictures and add_photo_comment take their earlier text again, and the register of readers that restate the policies records the ones that are left
-- (its notes keep both dates). No observation changes: a row keeps the key and the source it landed with, so the source owner-shown stays, and from here on the
-- older policies alone decide who reads it. The labels are lost; the file sets them again when it is applied again.
-- First put mcp-connector/advisor/public.ts back to its version before this change: it filters on the label.
SET statement_timeout = '60s';
SET lock_timeout = '5s';

DO $policy$
BEGIN
  SET LOCAL lock_timeout = '2s';
  FOR i IN 1..15 LOOP
    BEGIN
      DROP POLICY IF EXISTS vo_user_row_private_read ON public.vehicle_observations;
      DROP POLICY IF EXISTS vo_own_row_read ON public.vehicle_observations;
      RETURN;
    EXCEPTION WHEN lock_not_available OR deadlock_detected THEN
      IF i = 15 THEN RAISE; END IF;
      PERFORM pg_sleep(1.5);
    END;
  END LOOP;
END $policy$;
DELETE FROM public.private_row_probes WHERE owner_lane = 'user-rows';

DO $readers$
DECLARE
  c_key CONSTANT text := $t$(o.submitted_by_user_id IS NULL OR viewer_text.user_row_open(o.submitted_by_user_id,o.source_id,o.vehicle_id)) /* user_rows_v1 */ AND $t$;
  r record; v_def text; v_new text;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.get_field_provenance(uuid,text)',
     $t$      -- user_rows_v1 (20261230235800): vo_user_row_private_read closes a row a person sent, unless its source is labelled shown; a claim drawn
      -- from such a row goes with it.
      and ((select privileged from viewer)
        or ((o.submitted_by_user_id is null or viewer_text.user_row_open(o.submitted_by_user_id, o.source_id, o.vehicle_id))
          and (a.submitted_by_user_id is null or viewer_text.user_row_open(a.submitted_by_user_id, a.source_id, a.vehicle_id))))
$t$),
    ('public.retained_projection_verdicts_for(uuid[])',
     $t$     -- user_rows_v1 (20261230235800): vo_user_row_private_read closes a row a person sent to anon, unless its source is labelled shown: neither the
     -- source p nor the projection o may be such a row
     AND (p.submitted_by_user_id IS NULL
          OR EXISTS (SELECT 1 FROM public.observation_sources s WHERE s.id = p.source_id AND s.user_row_visibility = 'shown'))
     AND (o.submitted_by_user_id IS NULL
          OR EXISTS (SELECT 1 FROM public.observation_sources s WHERE s.id = o.source_id AND s.user_row_visibility = 'shown'))
$t$),
    ('public.get_vehicle_specs(uuid)', c_key),
    ('public.get_vehicle_specs(uuid[],boolean)', c_key),
    ('public.get_vehicle_specs(uuid[],boolean,jsonb)', c_key),
    ('public.listing_work_plan_read(uuid)', c_key),
    ('public.treemap_family_models(text,text,boolean,uuid,integer)', c_key),
    ('public.vehicle_build_log_public(uuid)', c_key),
    ('public.detect_field_conflicts(uuid)',
     $t$      -- user_rows_v1 (20261230235800): everyone reads the value this fold leaves, so it takes no row that is closed to them.
      AND (o.submitted_by_user_id IS NULL OR s.user_row_visibility = 'shown')
$t$)
  ) x(reader, term) LOOP
    v_def := pg_get_functiondef(r.reader::regprocedure);
    CONTINUE WHEN position('user_rows_v1' IN v_def) = 0;
    v_new := replace(v_def, r.term, '');
    IF position('user_rows_v1' IN v_new) > 0 THEN RAISE EXCEPTION '%: the user_rows_v1 term is not the text this file expects', r.reader; END IF;
    EXECUTE v_new;
  END LOOP;
END $readers$;

DO $pictures$
DECLARE f text;
BEGIN
  FOREACH f IN ARRAY ARRAY['public.set_vehicle_before_image(uuid,uuid)', 'public.set_vehicle_build_image(uuid,uuid,text)'] LOOP
    EXECUTE replace(pg_get_functiondef(f::regprocedure), 'slug=''owner-shown''', 'slug=''owner-input''');
  END LOOP;
END $pictures$;

DO $copies$
BEGIN
  IF to_regclass('public.private_row_policy_copies') IS NULL THEN RETURN; END IF;
  UPDATE public.private_row_policy_copies c
     SET recorded_hash = h.policy_hash, recorded_at = now(), note = c.note || ' | 20261230235800 undone'
    FROM public.private_row_policy_hash('vehicle_observations', $q$p.cmd IN ('SELECT', 'ALL')$q$) h
   WHERE c.relation = 'vehicle_observations' AND c.policy_filter = $q$p.cmd IN ('SELECT', 'ALL')$q$ AND c.active AND c.recorded_hash <> h.policy_hash
     AND c.reader IN ('get_field_provenance(uuid,text)', 'retained_projection_verdicts_for(uuid[])');
END $copies$;

DO $comment$
DECLARE
  v_def text := pg_get_functiondef('public.add_photo_comment(uuid,text)'::regprocedure);
  v_new text;
BEGIN
  v_new := replace(replace(v_def, 'observer_raw, submitted_by_user_id' || E'\n  ) VALUES (', 'observer_raw' || E'\n  ) VALUES ('),
                   $a$'authored', 'owner_free_text'),$a$ || E'\n    auth.uid()\n', $a$'authored', 'owner_free_text')$a$ || E'\n');
  IF position('submitted_by_user_id' IN v_new) > 0 THEN RAISE EXCEPTION 'add_photo_comment is not the text this file expects'; END IF;
  EXECUTE v_new;
END $comment$;

DROP FUNCTION IF EXISTS viewer_text.user_row_open(uuid, uuid, uuid);
DO $label$
BEGIN
  SET LOCAL lock_timeout = '1s';
  FOR i IN 1..20 LOOP
    BEGIN
      ALTER TABLE public.observation_sources DROP COLUMN IF EXISTS user_row_visibility;
      RETURN;
    EXCEPTION WHEN lock_not_available OR deadlock_detected THEN
      IF i = 20 THEN RAISE; END IF;
      PERFORM pg_sleep(1.5);
    END;
  END LOOP;
END $label$;
RESET lock_timeout;
RESET statement_timeout;

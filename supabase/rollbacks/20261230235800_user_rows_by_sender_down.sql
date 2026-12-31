-- Reverse 20261230235800_user_rows_by_sender: the two policies, their test, the label, the watch's five lines and the daily count go, the readers, the fold, the two writers of a
-- build's pictures and add_photo_comment take their earlier text again, and the register of readers that restate the policies records the ones that are left
-- (its notes keep both dates). No observation changes: a row keeps the key and the source it landed with, so the source owner-shown stays, and from here on the
-- older policies alone decide who reads it. The labels are lost; the file sets them again when it is applied again.
SET statement_timeout = '60s';
SET lock_timeout = '5s';

-- What has been built on this file since goes first: PostgreSQL does not see a call inside a function's text, so the drops below would break the caller without a word.
DO $guard$
DECLARE v text;
BEGIN
  SELECT string_agg(p.oid::regprocedure::text, ', ' ORDER BY p.oid::regprocedure::text) INTO v FROM pg_proc p
   WHERE p.prosrc ~ '\m(user_row_open|user_row_shown|user_row_visibility)\M|viewer_text\.closed_sources' AND position('user_rows_v1' IN p.prosrc) = 0
     AND NOT (p.pronamespace = 'viewer_text'::regnamespace AND p.proname IN ('user_row_open', 'user_row_shown', 'closed_sources'));
  IF v IS NOT NULL THEN RAISE EXCEPTION 'undo of 20261230235800: % still read(s) what this file takes away; undo that first', v; END IF;
END $guard$;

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
DELETE FROM public.done_check_runs WHERE key = 'user-rows-patches-in-place';
DELETE FROM public.done_checks WHERE key = 'user-rows-patches-in-place';
DELETE FROM public.vehicle_observation_private_shapes WHERE shape_key = 'receipt_lines_batch_2026_05_23';

DO $readers$
DECLARE
  c_key CONSTANT text := $t$((o.submitted_by_user_id IS NULL AND (o.source_id = ANY ((SELECT viewer_text.closed_sources())::uuid[])) IS NOT TRUE AND (o.source_id IS NOT NULL OR o.extracted_by IS NULL OR public.is_public_page(o.source_url))) OR viewer_text.user_row_open(o.submitted_by_user_id,o.source_id,o.vehicle_id,o.structured_data->>'image_id')) /* user_rows_v1 */ AND $t$;
  c_log CONSTANT text := $t$(((o.source_id = ANY ((SELECT viewer_text.closed_sources())::uuid[])) IS NOT TRUE
         AND CASE WHEN o.submitted_by_user_id IS NULL THEN o.source_id IS NOT NULL OR o.extracted_by IS NULL OR public.is_public_page(o.source_url)
                  ELSE public.vehicle_user_has_access(o.vehicle_id, o.submitted_by_user_id) END)
     OR viewer_text.user_row_open(o.submitted_by_user_id, o.source_id, o.vehicle_id, o.structured_data->>'image_id')) /* user_rows_v1 */ AND $t$;
  r record; v_def text; v_new text;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.get_field_provenance(uuid,text)',
     $t$      -- user_rows_v1 (20261230235800): vo_user_row_private_read closes a row a person sent, unless everyone may read it, and a person's papers; a
      -- claim drawn from such a row goes with it.
      and ((select privileged from viewer)
        or (((o.submitted_by_user_id is null and (o.source_id = any ((select viewer_text.closed_sources())::uuid[])) is not true
              and (o.source_id is not null or o.extracted_by is null or public.is_public_page(o.source_url)))
             or viewer_text.user_row_open(o.submitted_by_user_id, o.source_id, o.vehicle_id, o.structured_data ->> 'image_id'))
          and ((a.submitted_by_user_id is null and (a.source_id = any ((select viewer_text.closed_sources())::uuid[])) is not true
              and (a.source_id is not null or a.extracted_by is null or public.is_public_page(a.source_url)))
             or viewer_text.user_row_open(a.submitted_by_user_id, a.source_id, a.vehicle_id, a.structured_data ->> 'image_id'))))
$t$),
    ('public.retained_projection_verdicts_for(uuid[])',
     $t$     -- user_rows_v1 (20261230235800): vo_user_row_private_read closes a row a person sent to anon, unless everyone may read it, and a person's
     -- papers: neither the source p nor the projection o may be such a row
     AND NOT EXISTS (SELECT 1 FROM public.observation_sources s WHERE s.id IN (p.source_id, o.source_id) AND s.user_row_visibility = 'hidden')
     AND NOT EXISTS (SELECT 1 FROM (VALUES (p.submitted_by_user_id, p.source_id, p.source_url, p.extracted_by), (o.submitted_by_user_id, o.source_id, o.source_url, o.extracted_by)) n(sender, source, page, writer)
                      WHERE n.sender IS NULL AND n.source IS NULL AND n.writer IS NOT NULL AND NOT public.is_public_page(n.page))
     AND (p.submitted_by_user_id IS NULL OR viewer_text.user_row_shown(p.submitted_by_user_id, p.source_id, p.vehicle_id, p.structured_data ->> 'image_id'))
     AND (o.submitted_by_user_id IS NULL OR viewer_text.user_row_shown(o.submitted_by_user_id, o.source_id, o.vehicle_id, o.structured_data ->> 'image_id'))
$t$),
    ('public.get_vehicle_specs(uuid)', c_key),
    ('public.get_vehicle_specs(uuid[],boolean)', c_key),
    ('public.get_vehicle_specs(uuid[],boolean,jsonb)', c_key),
    ('public.listing_work_plan_read(uuid)', c_key),
    ('public.treemap_family_models(text,text,boolean,uuid,integer)', c_key),
    ('public.vehicle_build_log_public(uuid)', c_log),
    ('public.detect_field_conflicts(uuid)',
     $t$      -- user_rows_v1 (20261230235800): everyone reads the value this fold leaves, so it takes no row that is closed to them.
      AND s.user_row_visibility IS DISTINCT FROM 'hidden'
      AND (o.submitted_by_user_id IS NOT NULL OR o.source_id IS NOT NULL OR o.extracted_by IS NULL OR public.is_public_page(o.source_url))
      AND (o.submitted_by_user_id IS NULL OR viewer_text.user_row_shown(o.submitted_by_user_id, o.source_id, o.vehicle_id, o.structured_data ->> 'image_id'))
$t$)
  ) x(reader, term) LOOP
    v_def := pg_get_functiondef(r.reader::regprocedure);
    CONTINUE WHEN position('user_rows_v1' IN v_def) = 0;
    v_new := replace(v_def, r.term, '');
    IF position('user_rows_v1' IN v_new) > 0 THEN RAISE EXCEPTION '%: the user_rows_v1 term is not the text this file expects', r.reader; END IF;
    EXECUTE v_new;
  END LOOP;
END $readers$;

DO $pick$
DECLARE
  c_pick CONSTANT text := $t$(( SELECT (NOT row_security_active('public.vehicle_observations'::text))) OR vehicle_observation_readable(o.id))$t$;
  -- as the server prints what the file put in its place
  c_term CONSTANT text := $t$CASE
                    WHEN ( SELECT (NOT row_security_active('public.vehicle_observations'::text))) THEN (((o.submitted_by_user_id IS NULL) AND ((o.source_id = ANY (( SELECT viewer_text.closed_sources() AS closed_sources)::uuid[])) IS NOT TRUE) AND ((o.source_id IS NOT NULL) OR (o.extracted_by IS NULL) OR is_public_page(o.source_url))) OR viewer_text.user_row_open(o.submitted_by_user_id, o.source_id, o.vehicle_id, (o.structured_data ->> 'image_id'::text)))
                    ELSE vehicle_observation_readable(o.id)
                END$t$;
  v_def text := pg_get_viewdef('public.vehicle_canonical'::regclass);
  v_options text := (SELECT ' WITH (' || array_to_string(c.reloptions, ', ') || ')' FROM pg_class c WHERE c.oid = 'public.vehicle_canonical'::regclass);
BEGIN
  IF position('user_row_open' IN v_def) = 0 THEN RETURN; END IF;
  v_def := replace(v_def, c_term, c_pick);
  IF position('user_row_open' IN v_def) > 0 THEN RAISE EXCEPTION 'vehicle_canonical: its test is not the text this file expects'; END IF;
  SET LOCAL lock_timeout = '2s';
  FOR i IN 1..15 LOOP
    BEGIN
      EXECUTE 'CREATE OR REPLACE VIEW public.vehicle_canonical' || coalesce(v_options, '') || ' AS ' || v_def;
      RETURN;
    EXCEPTION WHEN lock_not_available OR deadlock_detected THEN
      IF i = 15 THEN RAISE; END IF;
      PERFORM pg_sleep(1.5);
    END;
  END LOOP;
END $pick$;
REVOKE EXECUTE ON FUNCTION public.is_public_page(text) FROM anon, authenticated;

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

DROP FUNCTION IF EXISTS viewer_text.user_row_open(uuid, uuid, uuid, text);
DROP FUNCTION IF EXISTS viewer_text.user_row_shown(uuid, uuid, uuid, text);
DROP FUNCTION IF EXISTS viewer_text.closed_sources();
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

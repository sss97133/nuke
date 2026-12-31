-- Undoes 20261231062500_timeline_rows_by_kind.sql: timeline rows are read as before it. The ten readers and the view get their earlier text back in place, so what others changed there since
-- stays. Run it as a reviewed migration, never by hand. Safe to run twice.
-- What stays, on purpose: the label table (somebody may have changed a label since) and the functions in viewer_text; public.vehicle_timeline_rows, which a page asks,
-- goes on giving the lines the labels leave open. And
-- search_timeline_events_fulltext keeps the asker's rights: it finds no table and answers nobody, and as its owner it would open every row to whoever repairs it.
-- What it cannot take out it says before its first change: the texts it is going to put back are tried on a car and taken back first.
SET statement_timeout = '60s';
SET lock_timeout = '5s';

-- Checked before the first change: every patched reader still holds each patch once, and none asks these functions without the mark, which a rewrite of its text could have dropped.
CREATE TEMP TABLE IF NOT EXISTS timeline_patches (n integer, f text, anchor text, instead text);
TRUNCATE timeline_patches;
INSERT INTO timeline_patches (n, f, anchor, instead) VALUES
  (1, 'public.get_vehicle_profile_data(uuid)', E'event_date, image_urls,\n               metadata, created_at, updated_at',
      E'event_date, viewer_text.timeline_pictures(vehicle_id, user_id, image_urls) AS image_urls /* timeline_kinds_v1 */, coalesce(cardinality(image_urls), 0) AS pictures,\n               viewer_text.timeline_meta(vehicle_id, user_id, metadata) AS metadata, created_at, updated_at'),
  (2, 'public.get_vehicle_profile_data(uuid)', E'OR user_id = v_uid)\n        ORDER BY event_date DESC\n        LIMIT 100',
      E'OR user_id = v_uid)\n          -- timeline_kinds_v1: timeline_events_kind_read restated; the line of a photo row stays, its pictures come from vehicle_images.\n          AND (v_service OR user_id = v_uid OR viewer_text.timeline_row_open(vehicle_id, user_id, source, event_type, false))\n        ORDER BY event_date DESC\n        LIMIT 100'),
  (3, 'public.get_vehicle_profile_data(uuid)', E'(SELECT COUNT(*) FROM public.timeline_events WHERE vehicle_id = p_vehicle_id\n        AND (v_service',
      E'(SELECT COUNT(*) FROM public.timeline_events WHERE vehicle_id = p_vehicle_id\n        AND (v_service OR user_id = v_uid OR viewer_text.timeline_row_open(vehicle_id, user_id, source, event_type, false))\n        AND (v_service'),
  (4, 'public.get_vehicle_profile_data(uuid)', E'(SELECT MAX(created_at) FROM public.timeline_events WHERE vehicle_id = p_vehicle_id\n        AND (v_service',
      E'(SELECT MAX(created_at) FROM public.timeline_events WHERE vehicle_id = p_vehicle_id\n        AND (v_service OR user_id = v_uid OR viewer_text.timeline_row_open(vehicle_id, user_id, source, event_type, false))\n        AND (v_service'),
  (5, 'public.vehicle_graph_edges(uuid)', E'FROM v JOIN public.vehicle_timeline_events e ON e.vehicle_id = v.id\n    GROUP BY 1',
      E'FROM v JOIN public.vehicle_timeline_events e ON e.vehicle_id = v.id\n    WHERE (e.user_id = (SELECT auth.uid()) OR viewer_text.timeline_row_open(e.vehicle_id, e.user_id, e.source, e.event_type, false)) /* timeline_kinds_v1 */\n    GROUP BY 1'),
  (6, 'public.vehicle_profile_read(uuid)', 'SELECT event_date, event_type, created_at FROM public.timeline_events WHERE vehicle_id = p_vehicle_id',
      'SELECT event_date, event_type, created_at FROM viewer_text.timeline_lines(p_vehicle_id) /* timeline_kinds_v1 */'),
  (7, 'public.get_vehicle_mileage_history(uuid)', E'FROM timeline_events te\n  WHERE te.vehicle_id = p_vehicle_id\n    AND te.mileage_at_event IS NOT NULL',
      E'FROM viewer_text.timeline_lines(p_vehicle_id) te /* timeline_kinds_v1 */\n  WHERE te.mileage_at_event IS NOT NULL'),
  (8, 'public.get_service_vehicles_for_org(uuid)', 'ELSE COALESCE(array_length(te.image_urls, 1), 0)', 'ELSE te.pictures'),
  (9, 'public.get_service_vehicles_for_org(uuid)', E'FROM timeline_events te\n    JOIN service_vehicles sv ON sv.vehicle_id = te.vehicle_id\n',
      E'FROM service_vehicles sv\n    CROSS JOIN LATERAL viewer_text.timeline_lines(sv.vehicle_id) te /* timeline_kinds_v1 */\n'),
  (10, 'public.get_org_page(uuid,timestamptz,integer)', E'FROM timeline_events te\n        WHERE te.organization_id = p_org_id AND te.vehicle_id IS NOT NULL',
      E'FROM viewer_text.timeline_shop_lines(p_org_id) te /* timeline_kinds_v1 */\n        WHERE te.vehicle_id IS NOT NULL'),
  (11, 'public.org_vehicle_contact(uuid,timestamptz,double precision,integer)', E'FROM timeline_events te\n    WHERE te.organization_id = p_org_id\n      AND te.vehicle_id IS NOT NULL',
      E'FROM viewer_text.timeline_shop_lines(p_org_id) te /* timeline_kinds_v1 */\n    WHERE te.vehicle_id IS NOT NULL'),
  (12, 'public.user_org_relations(uuid,timestamptz)', E'FROM timeline_events te\n    JOIN m USING (organization_id)\n',
      E'FROM m CROSS JOIN LATERAL viewer_text.timeline_shop_lines(m.organization_id) te /* timeline_kinds_v1 */\n'),
  (13, 'public.get_vehicle_work_sessions(uuid)', E'WITH work_sessions AS (\n',
      E'WITH lines AS MATERIALIZED (  -- timeline_kinds_v1: the lines the asker may read, asked for once\n    SELECT l.event_date, l.labor_hours FROM viewer_text.timeline_lines(p_vehicle_id) l WHERE l.labor_hours IS NOT NULL\n  ), work_sessions AS (\n'),
  (14, 'public.get_vehicle_work_sessions(uuid)', E'FROM timeline_events te\n         WHERE te.vehicle_id = p_vehicle_id\n           AND DATE(te.event_date)',
      E'FROM lines te\n         WHERE DATE(te.event_date)'),
  (15, 'public.vehicle_price_signal(uuid[])', E'WHERE vehicle_id = ANY(vehicle_ids)\n    AND (event_type IN (',
      E'WHERE vehicle_id = ANY(vehicle_ids)\n    AND (user_id = (SELECT auth.uid()) OR viewer_text.timeline_row_open(vehicle_id, user_id, source, event_type, false)) /* timeline_kinds_v1 */\n    AND (event_type IN (');

DO $check$
DECLARE r record; v_def text; v_texts text[] := '{}'; v_text text; v_car uuid;
BEGIN
  FOR r IN SELECT p.f, array_agg(p.instead ORDER BY p.n) AS insteads, array_agg(p.anchor ORDER BY p.n) AS anchors FROM timeline_patches p GROUP BY p.f LOOP
    CONTINUE WHEN to_regprocedure(r.f) IS NULL;
    v_def := pg_get_functiondef(to_regprocedure(r.f));
    IF position('timeline_kinds_v1' IN v_def) = 0 THEN
      IF v_def ~ 'viewer_text\.timeline_' THEN
        RAISE EXCEPTION 'timeline_rows_by_kind_down: % asks the timeline functions but lost the mark of this patch; take it out by hand in a migration of its own', r.f;
      END IF;
      CONTINUE;
    END IF;
    FOR i IN 1..cardinality(r.insteads) LOOP
      IF (length(v_def) - length(replace(v_def, r.insteads[i], ''))) <> length(r.insteads[i]) THEN
        RAISE EXCEPTION 'timeline_rows_by_kind_down: % no longer holds, once, what patch % put there; take it out by hand in a migration of its own', r.f, i;
      END IF;
    END LOOP;
    FOR i IN 1..cardinality(r.insteads) LOOP v_def := replace(v_def, r.insteads[i], r.anchors[i]); END LOOP;
    IF v_def ~ 'viewer_text\.timeline_' THEN RAISE EXCEPTION 'timeline_rows_by_kind_down: % asks a timeline function in later work too; take that out first', r.f; END IF;
    v_texts := v_texts || v_def;
  END LOOP;
  v_def := pg_get_viewdef('public.sold_vehicle_proof'::regclass);
  IF position('viewer_text.' IN regexp_replace(v_def, ' AND \(\(te\.user_id = \( SELECT auth\.uid\(\) AS uid\)\) OR viewer_text\.timeline_row_open\(te\.vehicle_id, te\.user_id, te\.source, te\.event_type, false\)\)', '')) > 0 THEN
    RAISE EXCEPTION 'timeline_rows_by_kind_down: public.sold_vehicle_proof no longer holds, once, what this patch put there; take it out by hand in a migration of its own';
  END IF;
  SELECT t.vehicle_id INTO v_car FROM public.timeline_events t JOIN public.vehicles v ON v.id = t.vehicle_id WHERE v.is_public AND v.deleted_at IS NULL LIMIT 1;
  BEGIN
    FOREACH v_text IN ARRAY v_texts LOOP EXECUTE v_text; END LOOP;
    IF v_car IS NOT NULL AND public.get_vehicle_profile_data(v_car) IS NULL THEN RAISE EXCEPTION 'the page of a car no longer answers'; END IF;
    PERFORM public.vehicle_graph_edges(v_car), public.vehicle_profile_read(v_car), public.get_vehicle_mileage_history(v_car);
    PERFORM count(*) FROM public.get_service_vehicles_for_org(gen_random_uuid()), public.org_vehicle_contact(gen_random_uuid(), now()), public.get_vehicle_work_sessions(v_car), public.vehicle_price_signal(ARRAY[v_car]);
    PERFORM public.get_org_page(gen_random_uuid(), now(), 1), public.user_org_relations(gen_random_uuid(), now());
    RAISE EXCEPTION USING ERRCODE = 'TL001';
  EXCEPTION
    WHEN SQLSTATE 'TL001' THEN NULL;  -- every text answers; what was tried is taken back
    WHEN OTHERS THEN RAISE EXCEPTION 'timeline_rows_by_kind_down: a reader would not answer with its earlier text (%); later work in it uses what only the new line reader has', SQLERRM;
  END;
  FOR r IN SELECT p.oid::regprocedure::text AS f FROM pg_proc p WHERE p.prokind = 'f' AND p.pronamespace <> 'viewer_text'::regnamespace AND p.prosrc ~ 'viewer_text\.(timeline_|car_is_a_persons|names_our_picture)'
              AND p.oid <> ALL (SELECT to_regprocedure(t.f) FROM timeline_patches t WHERE to_regprocedure(t.f) IS NOT NULL) LOOP
    RAISE WARNING 'timeline_rows_by_kind_down: % asks the timeline functions too and goes on doing so', r.f;
  END LOOP;
END $check$;

-- The policies before the readers: a page that asked the table with its old text while the rule still stands would show, for that moment, fewer lines than before or after.
-- With the policy goes the readers' recorded copy of the read rule, but only when nothing else moved it since: a copy that was out of step stays so, and rings. One that is out of step
-- because somebody dropped this policy by hand is put right here: the rules that are left are then the ones the file was written from.
DO $policy$
DECLARE
  c_filter CONSTANT text := $q$p.cmd IN ('SELECT', 'ALL')$q$;
  c_note CONSTANT text := ' | 20261231062500 adds timeline_events_kind_read, restated through viewer_text.timeline_row_open';
  v_was text; v_live text;
BEGIN
  SET LOCAL lock_timeout = '2s';
  FOR i IN 1..15 LOOP
    BEGIN
      LOCK TABLE public.timeline_events, public.vehicle_timeline IN ACCESS EXCLUSIVE MODE;
      SELECT h.policy_hash INTO v_was FROM public.private_row_policy_hash('timeline_events', c_filter) h;
      DROP POLICY IF EXISTS timeline_events_kind_read ON public.timeline_events;
      DROP POLICY IF EXISTS vehicle_timeline_kind_read ON public.vehicle_timeline;
      SELECT h.policy_hash INTO v_live FROM public.private_row_policy_hash('timeline_events', c_filter) h;
      DELETE FROM public.private_row_policy_copies c WHERE c.owner_lane = 'timeline-rows';
      UPDATE public.private_row_policy_copies c
         SET recorded_hash = v_live, recorded_at = now(), note = replace(c.note, c_note, '')
       WHERE c.relation = 'timeline_events' AND c.policy_filter = c_filter AND c.active AND c.recorded_hash <> v_live
         AND (c.recorded_hash = v_was OR (v_live = '59207833e1b8f9ab3f0dfd6663388f71' AND position(c_note IN c.note) > 0));
      RETURN;
    EXCEPTION WHEN lock_not_available OR deadlock_detected THEN
      IF i = 15 THEN RAISE; END IF;
      PERFORM pg_sleep(1.5);
    END;
  END LOOP;
END $policy$;

DO $readers$
DECLARE r record; v_new text;
BEGIN
  FOR r IN SELECT p.f, array_agg(p.anchor ORDER BY p.n) AS anchors, array_agg(p.instead ORDER BY p.n) AS insteads FROM timeline_patches p GROUP BY p.f LOOP
    CONTINUE WHEN to_regprocedure(r.f) IS NULL;
    v_new := pg_get_functiondef(to_regprocedure(r.f));
    CONTINUE WHEN position('timeline_kinds_v1' IN v_new) = 0;
    FOR i IN 1..cardinality(r.insteads) LOOP v_new := replace(v_new, r.insteads[i], r.anchors[i]); END LOOP;
    IF v_new ~ 'viewer_text\.timeline_' THEN RAISE EXCEPTION 'timeline_rows_by_kind_down: % would still ask a timeline function', r.f; END IF;
    EXECUTE v_new;
  END LOOP;
END $readers$;

DO $sold$
DECLARE v_def text := pg_get_viewdef('public.sold_vehicle_proof'::regclass);
BEGIN
  IF position('viewer_text.timeline_row_open' IN v_def) > 0 THEN
    EXECUTE 'CREATE OR REPLACE VIEW public.sold_vehicle_proof WITH (security_barrier = true) AS ' || regexp_replace(v_def, ' AND \(\(te\.user_id = \( SELECT auth\.uid\(\) AS uid\)\) OR viewer_text\.timeline_row_open\(te\.vehicle_id, te\.user_id, te\.source, te\.event_type, false\)\)', '');
  END IF;
END $sold$;
ALTER VIEW public.labor_rate_comparison RESET (security_invoker);
DELETE FROM public.private_row_probes WHERE owner_lane = 'timeline-rows';
DELETE FROM public.done_check_runs WHERE key IN ('timeline-kinds-have-a-label', 'timeline-kinds-patches-in-place');
DELETE FROM public.done_checks WHERE key IN ('timeline-kinds-have-a-label', 'timeline-kinds-patches-in-place');
DROP TABLE timeline_patches;

RESET lock_timeout;
RESET statement_timeout;

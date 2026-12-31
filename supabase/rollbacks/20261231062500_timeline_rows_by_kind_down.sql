-- Undoes 20261231062500_timeline_rows_by_kind.sql: timeline rows are read as before it. The two readers get their earlier text back in place, so what others
-- changed there since stays. Run it as a reviewed migration, never by hand. Safe to run twice.
SET statement_timeout = '60s';
SET lock_timeout = '5s';

-- The readers first: they ask the functions this file drops.
DO $readers$
DECLARE r record; v_def text; v_new text;
BEGIN
  FOR r IN SELECT x.f, array_agg(x.anchor ORDER BY x.n) AS anchors, array_agg(x.instead ORDER BY x.n) AS insteads
             FROM (VALUES
      (1, 'public.get_vehicle_profile_data(uuid)', E'event_date, image_urls,\n               metadata, created_at, updated_at',
          E'event_date, viewer_text.timeline_pictures(vehicle_id, user_id, image_urls) AS image_urls /* timeline_kinds_v1 */,\n               viewer_text.timeline_meta(vehicle_id, user_id, metadata) AS metadata, created_at, updated_at'),
      (2, 'public.get_vehicle_profile_data(uuid)', E'OR user_id = v_uid)\n        ORDER BY event_date DESC\n        LIMIT 100',
          E'OR user_id = v_uid)\n          -- timeline_kinds_v1: timeline_events_kind_read restated; the line of a photo row stays, its pictures come from vehicle_images.\n          AND (v_service OR user_id = v_uid OR viewer_text.timeline_row_open(vehicle_id, user_id, source, event_type, false))\n        ORDER BY event_date DESC\n        LIMIT 100'),
      (3, 'public.get_vehicle_profile_data(uuid)', E'(SELECT COUNT(*) FROM public.timeline_events WHERE vehicle_id = p_vehicle_id\n        AND (v_service',
          E'(SELECT COUNT(*) FROM public.timeline_events WHERE vehicle_id = p_vehicle_id\n        AND (v_service OR user_id = v_uid OR viewer_text.timeline_row_open(vehicle_id, user_id, source, event_type, false))\n        AND (v_service'),
      (4, 'public.get_vehicle_profile_data(uuid)', E'(SELECT MAX(created_at) FROM public.timeline_events WHERE vehicle_id = p_vehicle_id\n        AND (v_service',
          E'(SELECT MAX(created_at) FROM public.timeline_events WHERE vehicle_id = p_vehicle_id\n        AND (v_service OR user_id = v_uid OR viewer_text.timeline_row_open(vehicle_id, user_id, source, event_type, false))\n        AND (v_service'),
      (5, 'public.vehicle_graph_edges(uuid)', E'FROM v JOIN public.vehicle_timeline_events e ON e.vehicle_id = v.id\n    GROUP BY 1',
          E'FROM v JOIN public.vehicle_timeline_events e ON e.vehicle_id = v.id\n    WHERE viewer_text.timeline_row_open(e.vehicle_id, e.user_id, e.source, e.event_type, false) /* timeline_kinds_v1 */\n    GROUP BY 1')) x (n, f, anchor, instead)
            GROUP BY x.f LOOP
    v_def := pg_get_functiondef(to_regprocedure(r.f));
    IF position('timeline_kinds_v1' IN v_def) = 0 THEN CONTINUE; END IF;
    v_new := v_def;
    FOR i IN 1..cardinality(r.insteads) LOOP
      IF (length(v_new) - length(replace(v_new, r.insteads[i], ''))) <> length(r.insteads[i]) THEN
        RAISE EXCEPTION 'timeline_rows_by_kind_down: % no longer holds, once, what patch % put there; take it out by hand in a migration of its own', r.f, i;
      END IF;
      v_new := replace(v_new, r.insteads[i], r.anchors[i]);
    END LOOP;
    IF v_new ~ 'viewer_text\.timeline_' THEN RAISE EXCEPTION 'timeline_rows_by_kind_down: % still asks a function this file drops', r.f; END IF;
    EXECUTE v_new;
  END LOOP;
END $readers$;

-- With the policy goes the reader's recorded copy of the read rule, but only when nothing else moved it since: a copy that was out of step stays so, and rings.
DO $policy$
DECLARE
  c_filter CONSTANT text := $q$p.cmd IN ('SELECT', 'ALL')$q$;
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
      UPDATE public.private_row_policy_copies c
         SET recorded_hash = v_live, recorded_at = now(), note = replace(c.note, ' | 20261231062500 adds timeline_events_kind_read, restated through viewer_text.timeline_row_open', '')
       WHERE c.relation = 'timeline_events' AND c.policy_filter = c_filter AND c.active AND c.recorded_hash = v_was AND v_was <> v_live;
      RETURN;
    EXCEPTION WHEN lock_not_available OR deadlock_detected THEN
      IF i = 15 THEN RAISE; END IF;
      PERFORM pg_sleep(1.5);
    END;
  END LOOP;
END $policy$;

ALTER VIEW public.labor_rate_comparison RESET (security_invoker);
ALTER FUNCTION public.search_timeline_events_fulltext(text, integer) SECURITY DEFINER;
DELETE FROM public.private_row_probes WHERE owner_lane = 'timeline-rows';

DROP FUNCTION IF EXISTS viewer_text.timeline_pictures(uuid, uuid, text[]);
DROP FUNCTION IF EXISTS viewer_text.timeline_meta(uuid, uuid, jsonb);
DROP FUNCTION IF EXISTS viewer_text.timeline_row_open(uuid, uuid, text, text, boolean);
DROP FUNCTION IF EXISTS viewer_text.names_our_picture(text[], jsonb, jsonb);
DROP FUNCTION IF EXISTS viewer_text.timeline_kinds(text, text);
DROP TABLE IF EXISTS public.timeline_row_labels;

RESET lock_timeout;
RESET statement_timeout;

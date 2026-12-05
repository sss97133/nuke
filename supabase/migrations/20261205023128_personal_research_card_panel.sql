-- Extend the private Explore event by its existing account + event key.
-- The displayed frame and printed slot come from the panel callback. Its rule
-- row is resolved at admission (frame-specific first, then '*'); this makes
-- no claim about which revision/geometry a previous app loaded on the device.
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '8s';

ALTER TABLE public.feed_signals DROP CONSTRAINT feed_signals_kind_check,
  ADD CONSTRAINT feed_signals_kind_check CHECK (kind IN (
    'impression','dwell','page','photo','open_listing','open_profile','press',
    'choice','follow','share','comment_open','tune','zone_panel_open'
  ));
CREATE TABLE private.research_card_panels (
  user_id uuid NOT NULL,
  event_id uuid NOT NULL,
  vehicle_id uuid NOT NULL REFERENCES public.vehicles(id) ON DELETE CASCADE,
  frame_key text NOT NULL REFERENCES public.card_frames(key),
  rule_frame_key text NOT NULL,
  zone_key text NOT NULL,
  datum_key text REFERENCES public.card_zone_datums(datum_key),
  PRIMARY KEY (user_id,event_id),
  FOREIGN KEY (user_id,event_id) REFERENCES public.feed_signals(user_id,id) ON DELETE CASCADE,
  FOREIGN KEY (rule_frame_key,zone_key) REFERENCES public.card_frame_zones(frame_key,zone_key),
  CHECK (rule_frame_key IN (frame_key,'*')),
  CHECK (zone_key IN ('seller','title','cylinders','set','imprint')),
  CHECK (datum_key IS NULL OR (zone_key,datum_key) IN (('seller','seller_type'),('title','title_status'),('imprint','design_credit')))
);
COMMENT ON TABLE private.research_card_panels IS
  'One printed Explore panel detail per account-bound feed event. Actual rendered frame and tapped slot are recorded separately from the rule matched at admission. No field values or coordinates.';
ALTER TABLE private.research_card_panels ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.research_card_panels FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON private.research_card_panels TO authenticated;
CREATE POLICY own_research_card_panels ON private.research_card_panels FOR SELECT TO authenticated
  USING (user_id = (SELECT auth.uid()));

CREATE FUNCTION private.record_my_research_batch(
  p_events jsonb, p_capture_user_id uuid, p_client text, p_surface text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
  previous_ack jsonb;
  panel_ack jsonb;
  regular_events jsonb;
BEGIN
  -- Preserve the old validation, limits and error shapes for every old caller.
  IF jsonb_typeof(p_events) IS DISTINCT FROM 'array' THEN
    RETURN private.record_my_research_signals(p_events, p_capture_user_id, p_client, p_surface);
  END IF;
  IF jsonb_array_length(p_events) > 200 OR p_client IS DISTINCT FROM 'ios'
     OR p_surface IS DISTINCT FROM 'explore_browse'
     OR NOT EXISTS (SELECT FROM jsonb_array_elements(p_events) e WHERE e->>'kind'='zone_panel_open') THEN
    RETURN private.record_my_research_signals(p_events, p_capture_user_id, p_client, p_surface);
  END IF;

  SELECT coalesce(jsonb_agg(value ORDER BY ordinality),'[]'::jsonb) INTO regular_events
  FROM jsonb_array_elements(p_events) WITH ORDINALITY
  WHERE value->>'kind' IS DISTINCT FROM 'zone_panel_open';
  -- This checks nonnull auth.uid() == p_capture_user_id even for a panel-only
  -- batch. A mismatch raises before a panel row can be observed or inserted.
  previous_ack := private.record_my_research_signals(regular_events, p_capture_user_id, p_client, p_surface);
  IF previous_ack->'ok' IS DISTINCT FROM 'true'::jsonb THEN RETURN previous_ack; END IF;

  WITH raw AS MATERIALIZED (
    SELECT value AS e, ordinality AS ordinal
    FROM jsonb_array_elements(p_events) WITH ORDINALITY WHERE value->>'kind'='zone_panel_open'
  ), eligible AS MATERIALIZED (
    SELECT r.ordinal, p.id, p.vehicle_id, p.session_id, p.at, p.item_id, p.source, p."position",
           f.key AS frame_key, z.frame_key AS rule_frame_key, z.zone_key, d.datum_key
    FROM raw r
    -- Reuse the app event parser for clocks, UUIDs, bounded item and position.
    -- 'press' here is only parser input. The stored kind is zone_panel_open.
    CROSS JOIN LATERAL public.feed_signals_parse(
      CASE WHEN pg_input_is_valid(r.e->>'at','timestamptz')
           THEN jsonb_build_array(r.e || '{"kind":"press"}'::jsonb) ELSE '[]'::jsonb END
    ) p
    JOIN public.vehicles v ON v.id=p.vehicle_id AND v.is_public IS TRUE
      AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
    JOIN public.card_frames f ON f.key=r.e->>'frame_key' AND f.retired_at IS NULL
    CROSS JOIN LATERAL (
      SELECT rule.frame_key,rule.zone_key FROM public.card_frame_zones rule
      WHERE rule.zone_key=r.e->>'zone_key' AND rule.frame_key IN (f.key,'*') AND rule.retired_at IS NULL
      ORDER BY (rule.frame_key=f.key) DESC LIMIT 1
    ) z
    LEFT JOIN public.card_zone_datums d ON d.datum_key=r.e->>'datum_key'
    WHERE z.zone_key IN ('seller','title','cylinders','set','imprint')
      AND (r.e->>'datum_key' IS NULL OR (z.zone_key,d.datum_key) IN (('seller','seller_type'),('title','title_status'),('imprint','design_credit')))
  ), first_event AS MATERIALIZED (
    SELECT DISTINCT ON (id) * FROM eligible ORDER BY id,ordinal
  ), inserted AS (
    INSERT INTO public.feed_signals
      (id,user_id,session_id,at,item_id,vehicle_id,source,kind,position,client,surface,capture_account_checked)
    SELECT id,p_capture_user_id,session_id,at,item_id,vehicle_id,source,'zone_panel_open',"position",p_client,p_surface,true
    FROM first_event ON CONFLICT (user_id,id) DO NOTHING RETURNING id,user_id,vehicle_id
  ), panels AS (
    INSERT INTO private.research_card_panels(user_id,event_id,vehicle_id,frame_key,rule_frame_key,zone_key,datum_key)
    SELECT i.user_id,i.id,i.vehicle_id,e.frame_key,e.rule_frame_key,e.zone_key,e.datum_key
    FROM inserted i JOIN first_event e USING (id) RETURNING event_id
  ), skipped AS (
    SELECT r.* FROM raw r WHERE NOT EXISTS (SELECT FROM eligible e WHERE e.ordinal=r.ordinal)
  )
  SELECT jsonb_build_object('accepted',(SELECT count(*) FROM panels),'skipped',(SELECT count(*) FROM skipped),
    'skipped_ids',coalesce((SELECT jsonb_agg(e->>'id' ORDER BY ordinal) FROM skipped
                            WHERE pg_input_is_valid(e->>'id','uuid')),'[]'::jsonb)) INTO panel_ack;

  RETURN jsonb_build_object('ok',true,'received',jsonb_array_length(p_events),
    'accepted',(previous_ack->>'accepted')::integer+(panel_ack->>'accepted')::integer,
    'skipped',(previous_ack->>'skipped')::integer+(panel_ack->>'skipped')::integer,
    'skipped_ids',(previous_ack->'skipped_ids') || (panel_ack->'skipped_ids'));
END;
$$;
REVOKE ALL ON FUNCTION private.record_my_research_batch(jsonb,uuid,text,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION private.record_my_research_batch(jsonb,uuid,text,text) TO authenticated;

CREATE OR REPLACE FUNCTION public.record_my_research_signals(
  p_events jsonb,p_capture_user_id uuid,p_client text DEFAULT 'ios',p_surface text DEFAULT 'explore_browse'
) RETURNS jsonb LANGUAGE sql SECURITY INVOKER
RETURN private.record_my_research_batch(p_events,p_capture_user_id,p_client,p_surface);

-- One-to-one enrichment preserves the previous count and receipt grain. zone_panels
-- is a named subset of other_events for clients reading the original summary.
CREATE OR REPLACE FUNCTION private.my_research_activity(p_detail boolean, p_make text, p_model text)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER
RETURN (
  WITH eligible AS (
    SELECT s.id, s.vehicle_id, s.at, s.kind, s.dwell_ms, s.page_kind, s.client, s.surface,
           panel.frame_key,panel.rule_frame_key,panel.zone_key,panel.datum_key,
           coalesce(nullif(btrim(m.display_name), ''), btrim(v.make), '') AS make,
           coalesce(btrim(v.model), '') AS model, v.year
    FROM public.feed_signals s
    JOIN public.vehicles v ON v.id = s.vehicle_id
    LEFT JOIN private.research_card_panels panel
      ON panel.user_id=s.user_id AND panel.event_id=s.id AND panel.vehicle_id=s.vehicle_id
    LEFT JOIN public.canonical_makes m ON m.id = v.canonical_make_id
    WHERE s.user_id = (SELECT auth.uid()) AND s.capture_account_checked
      AND s.at >= now() - interval '30 days' AND s.at <= now()
      AND (s.kind <> 'zone_panel_open' OR panel.event_id IS NOT NULL)
      AND (s.kind <> 'dwell' OR s.dwell_ms IS NOT NULL)
      AND v.is_public IS TRUE AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
      AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
  ), grouped_events AS (
    SELECT e.*, CASE WHEN p_detail THEN e.vehicle_id END AS detail_id,
           CASE WHEN p_detail THEN row_number() OVER (PARTITION BY e.vehicle_id ORDER BY e.at DESC, e.id DESC) END AS recent
    FROM eligible e
    WHERE NOT p_detail OR (e.make = p_make AND e.model = p_model)
  ), groups AS (
    SELECT e.make, e.model, detail_id, max(e.at) AS last_at,
      jsonb_build_object(
        'event_count', count(*), 'vehicle_count', count(DISTINCT e.vehicle_id),
        'active_days', count(DISTINCT (e.at AT TIME ZONE 'UTC')::date),
        'impressions', count(*) FILTER (WHERE kind = 'impression'),
        'opens', count(*) FILTER (WHERE kind IN ('open_listing', 'open_profile')),
        'photo_views', count(*) FILTER (WHERE kind = 'photo'),
        'dwell_events', count(*) FILTER (WHERE kind = 'dwell'),
        'dwell_ms', coalesce(sum(dwell_ms) FILTER (WHERE kind = 'dwell'), 0),
        'zone_panels', count(*) FILTER (WHERE kind = 'zone_panel_open'),
        'other_events', count(*) FILTER (WHERE kind NOT IN ('impression','open_listing','open_profile','photo','dwell')),
        'last_at', max(e.at)
      ) || CASE WHEN p_detail THEN jsonb_build_object(
        'vehicle_id', detail_id, 'title', coalesce(nullif(concat_ws(' ', max(year), nullif(e.make,''), nullif(e.model,'')),''),'Vehicle'),
        'recent_events', jsonb_agg(jsonb_build_object('at',at,'kind',kind,'page_kind',page_kind,'client',client,'surface',surface) ||
                      CASE WHEN kind='zone_panel_open' THEN jsonb_build_object('frame_key',frame_key,'zone_key',zone_key,
                        'rule_frame_key',rule_frame_key,'datum_key',datum_key,'destination','panel') ELSE '{}'::jsonb END
                                   ORDER BY at DESC,id DESC) FILTER (WHERE recent <= 5)
      ) ELSE jsonb_build_object('make', e.make, 'model', e.model) END AS body
    FROM grouped_events e GROUP BY e.make, e.model, detail_id
  ), panel_events AS (
    SELECT zone_key,vehicle_id,at,year,make,model,id
    FROM grouped_events WHERE kind='zone_panel_open'
  ), latest_panel AS (
    SELECT DISTINCT ON (zone_key) zone_key,vehicle_id,at,
           coalesce(nullif(concat_ws(' ',year,nullif(make,''),nullif(model,'')),''),'Vehicle') AS title
    FROM panel_events ORDER BY zone_key,at DESC,id DESC
  ), panel_focus AS (
    SELECT e.zone_key,count(*) AS event_count,count(DISTINCT e.vehicle_id) AS vehicle_count,
           count(DISTINCT (e.make,e.model)) AS topic_count,count(DISTINCT (e.at AT TIME ZONE 'UTC')::date) AS active_days,
           l.at AS last_at,l.vehicle_id AS latest_vehicle_id,l.title AS latest_vehicle_title
    FROM panel_events e JOIN latest_panel l USING (zone_key)
    GROUP BY e.zone_key,l.at,l.vehicle_id,l.title
  ), capped AS (
    SELECT body, last_at, make, model, detail_id, count(*) OVER () AS matched
    FROM groups ORDER BY last_at DESC, make, model, detail_id LIMIT 50
  )
  SELECT jsonb_build_object(
    'account_id', (SELECT auth.uid()), 'window_start', now() - interval '30 days', 'window_end', now(),
    CASE WHEN p_detail THEN 'total_vehicles' ELSE 'total_topics' END, coalesce(max(matched), 0),
    CASE WHEN p_detail THEN 'vehicles' ELSE 'topics' END,
      coalesce(jsonb_agg(body ORDER BY last_at DESC, make, model, detail_id), '[]'::jsonb)
  ) || jsonb_build_object('panel_focus', coalesce(
    (SELECT jsonb_agg(to_jsonb(f) ORDER BY f.event_count DESC,f.last_at DESC,f.zone_key) FROM panel_focus f),'[]'::jsonb
  )) FROM capped
);

COMMIT;

BEGIN;
SET LOCAL lock_timeout='2s';
SET LOCAL statement_timeout='8s';

-- An explicit lightbox open has an image identity. The existing iOS "photo"
-- event retains the furthest position reached and has no image identity.
ALTER TABLE public.feed_signals DROP CONSTRAINT feed_signals_kind_check,
  ADD CONSTRAINT feed_signals_kind_check CHECK(kind IN (
    'impression','dwell','page','photo','open_listing','open_profile','press',
    'choice','follow','share','comment_open','tune','zone_panel_open','photo_open'
  ));

-- The event itself owns the gallery key. Removing the image clears the key
-- without deleting historical events, and the read policy then withholds the row.
ALTER TABLE public.feed_signals
  ADD COLUMN image_id uuid REFERENCES public.vehicle_images(id) ON DELETE SET NULL,
  ADD CONSTRAINT feed_signals_photo_subject CHECK (
    (kind <> 'photo_open' AND image_id IS NULL) OR
    (kind = 'photo_open' AND capture_account_checked AND vehicle_id IS NOT NULL
     AND client = 'web' AND surface = 'vehicle_profile' AND item_id = 'vehicle:' || vehicle_id::text)
  );
CREATE INDEX feed_signals_image_id ON public.feed_signals(image_id) WHERE image_id IS NOT NULL;
COMMENT ON COLUMN public.feed_signals.image_id IS
  'Exact gallery image admitted on an account-bound photo open. The authenticated owner sees the row only while the image is public.';

-- Legacy app clients retain their existing column grants and event kinds.
-- The definer writer below is the sole admission path for the new kind.
ALTER POLICY feed_signals_insert_own ON public.feed_signals
  WITH CHECK (user_id = (SELECT auth.uid()) AND kind <> 'photo_open' AND image_id IS NULL);

-- The gallery permits tied viewers to see some private custody photos. Private
-- research receipts are limited further to pictures also visible to the public.
-- All image and reading lookups start from a single PK. Return a boolean only.
CREATE FUNCTION private.public_research_photo(p_image_id uuid,p_vehicle_id uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
  SELECT EXISTS (
    SELECT FROM public.vehicle_images i JOIN public.vehicles v ON v.id=i.vehicle_id
    WHERE i.id=p_image_id AND i.vehicle_id=p_vehicle_id
      AND v.is_public IS TRUE AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
      AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
      AND NOT coalesce(i.is_sensitive,false) AND public.vehicle_image_gallery_eligible(i)
      -- A keyed custody privacy reading remains private even for its uploader.
      AND (public.image_stage_custody_external(i.is_external,i.user_id,i.source,i.exif_data)
           OR NOT EXISTS (SELECT FROM public.photo_extracted_fields f
                          JOIN public.image_privacy_rules r ON r.field_name=f.field_name AND r.enabled AND r.applies_to='custody'
                          WHERE f.image_id=i.id AND length(regexp_replace(upper(f.value),'[^A-Z0-9]','','g'))>=r.min_alnum))
  );
$$;
REVOKE ALL ON FUNCTION private.public_research_photo(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION private.public_research_photo(uuid,uuid) TO authenticated;
-- The permissive owner policy still applies to every row. The restrictive
-- policy also covers raw SELECT and exports with the authenticated user's role.
CREATE POLICY feed_signals_visible_photo ON public.feed_signals AS RESTRICTIVE FOR SELECT TO authenticated
  USING (CASE WHEN kind = 'photo_open' THEN
    capture_account_checked AND image_id IS NOT NULL AND private.public_research_photo(image_id,vehicle_id)
    ELSE true END);

CREATE FUNCTION private.record_research_photo_batch(p_events jsonb,p_capture_user_id uuid,p_client text,p_surface text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE
  baseline jsonb;
  photos jsonb;
  other_events jsonb;
BEGIN
  IF jsonb_typeof(p_events) IS DISTINCT FROM 'array' THEN
    RETURN private.record_my_research_batch(p_events,p_capture_user_id,p_client,p_surface);
  END IF;
  IF jsonb_array_length(p_events)>200 OR p_client IS DISTINCT FROM 'web' OR p_surface IS DISTINCT FROM 'vehicle_profile'
     OR NOT EXISTS(SELECT FROM jsonb_array_elements(p_events) e WHERE e->>'kind'='photo_open') THEN
    RETURN private.record_my_research_batch(p_events,p_capture_user_id,p_client,p_surface);
  END IF;
  SELECT coalesce(jsonb_agg(value ORDER BY ordinality),'[]'::jsonb) INTO other_events
  FROM jsonb_array_elements(p_events) WITH ORDINALITY WHERE value->>'kind' IS DISTINCT FROM 'photo_open';
  -- The established writer authenticates the capture-time account before any
  -- photo read or admission, including a batch containing only photo events.
  baseline:=private.record_my_research_batch(other_events,p_capture_user_id,p_client,p_surface);
  IF baseline->'ok' IS DISTINCT FROM 'true'::jsonb THEN RETURN baseline; END IF;

  WITH raw AS MATERIALIZED (
    SELECT value e,ordinality,CASE WHEN pg_input_is_valid(value->>'image_id','uuid') THEN (value->>'image_id')::uuid END AS image_id
    FROM jsonb_array_elements(p_events) WITH ORDINALITY WHERE value->>'kind'='photo_open'
  ), valid AS MATERIALIZED (
    SELECT r.ordinality,r.image_id,p.id,p.session_id,p.vehicle_id,p.at,p.item_id
    FROM raw r CROSS JOIN LATERAL public.feed_signals_parse(
      CASE WHEN pg_input_is_valid(r.e->>'at','timestamptz') THEN jsonb_build_array(jsonb_build_object(
        'id',r.e->>'id','session_id',r.e->>'session_id','at',r.e->>'at','item_id',r.e->>'item_id',
        'vehicle_id',r.e->>'vehicle_id','kind','open_profile','source','nuke_web')) ELSE '[]'::jsonb END) p
    WHERE r.image_id IS NOT NULL AND p.item_id='image:'||r.image_id::text
      AND private.public_research_photo(r.image_id,p.vehicle_id)
  ), first_event AS MATERIALIZED (
    SELECT DISTINCT ON (id) * FROM valid ORDER BY id,ordinality
  ), inserted AS (
    INSERT INTO public.feed_signals(id,user_id,session_id,at,item_id,vehicle_id,image_id,source,kind,client,surface,capture_account_checked)
    SELECT id,p_capture_user_id,session_id,at,'vehicle:'||vehicle_id::text,vehicle_id,image_id,'nuke_web','photo_open','web','vehicle_profile',true
    FROM first_event ON CONFLICT(user_id,id) DO NOTHING RETURNING id
  ), skipped AS (
    SELECT r.e,r.ordinality FROM raw r WHERE NOT EXISTS(SELECT FROM valid v WHERE v.ordinality=r.ordinality)
  )
  SELECT jsonb_build_object('accepted',(SELECT count(*) FROM inserted),'skipped',(SELECT count(*) FROM skipped),
    'skipped_ids',coalesce((SELECT jsonb_agg(e->>'id' ORDER BY ordinality) FROM skipped WHERE pg_input_is_valid(e->>'id','uuid')),'[]'::jsonb)) INTO photos;
  RETURN jsonb_build_object('ok',true,'received',jsonb_array_length(p_events),
    'accepted',(baseline->>'accepted')::int+(photos->>'accepted')::int,
    'skipped',(baseline->>'skipped')::int+(photos->>'skipped')::int,'skipped_ids',(baseline->'skipped_ids')||(photos->'skipped_ids'));
END $$;
REVOKE ALL ON FUNCTION private.record_research_photo_batch(jsonb,uuid,text,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION private.record_research_photo_batch(jsonb,uuid,text,text) TO authenticated;
CREATE OR REPLACE FUNCTION public.record_my_research_signals(
  p_events jsonb,p_capture_user_id uuid,p_client text DEFAULT 'ios',p_surface text DEFAULT 'explore_browse'
) RETURNS jsonb LANGUAGE sql SECURITY INVOKER
RETURN private.record_research_photo_batch(p_events,p_capture_user_id,p_client,p_surface);

CREATE OR REPLACE FUNCTION private.my_research_activity(p_detail boolean, p_make text, p_model text)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER
RETURN (
  -- Evaluate the owner's time window and its photo read policy once, before joining vehicles.
  WITH owner_events AS MATERIALIZED (
    SELECT s.id,s.user_id,s.vehicle_id,s.at,s.kind,s.dwell_ms,s.page_kind,s.client,s.surface,s.image_id
    FROM public.feed_signals s
    WHERE s.user_id=(SELECT auth.uid()) AND s.capture_account_checked
      AND s.at>=now()-interval '30 days' AND s.at<=now()
      AND (s.kind<>'dwell' OR s.dwell_ms IS NOT NULL)
  ), eligible AS (
    SELECT s.id, s.vehicle_id, s.at, s.kind, s.dwell_ms, s.page_kind, s.client, s.surface,
           panel.frame_key,panel.rule_frame_key,panel.zone_key,panel.datum_key,s.image_id,
           coalesce(nullif(btrim(m.display_name), ''), btrim(v.make), '') AS make,
           coalesce(btrim(v.model), '') AS model, v.year
    FROM owner_events s
    JOIN public.vehicles v ON v.id = s.vehicle_id
    LEFT JOIN private.research_card_panels panel
      ON panel.user_id=s.user_id AND panel.event_id=s.id AND panel.vehicle_id=s.vehicle_id
    LEFT JOIN public.canonical_makes m ON m.id = v.canonical_make_id
    WHERE (s.kind <> 'zone_panel_open' OR panel.event_id IS NOT NULL)
      AND v.is_public IS TRUE AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
      AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
  ), grouped_events AS (
    SELECT e.*, CASE WHEN p_detail THEN e.vehicle_id END AS detail_id,
           CASE WHEN p_detail THEN row_number() OVER (PARTITION BY e.vehicle_id ORDER BY e.at DESC, e.id DESC) END AS recent
    FROM eligible e
    WHERE NOT p_detail OR (e.make = p_make AND e.model = p_model)
  ), photo_counts AS (
    SELECT vehicle_id,image_id,count(*) AS opens,max(at) AS last_at
    FROM grouped_events WHERE p_detail AND kind='photo_open' GROUP BY vehicle_id,image_id
  ), recent_photos AS (
    SELECT q.vehicle_id,jsonb_agg(jsonb_build_object('image_id',q.image_id,'opens',q.opens,'last_at',q.last_at)
                                 ORDER BY q.last_at DESC,q.image_id) AS photos
    FROM (SELECT p.*,row_number() OVER(PARTITION BY vehicle_id ORDER BY last_at DESC,image_id) AS ordinal FROM photo_counts p) q
    WHERE q.ordinal<=10 GROUP BY q.vehicle_id
  ), groups AS (
    SELECT e.make, e.model, detail_id, max(e.at) AS last_at,
      jsonb_build_object(
        'event_count', count(*), 'vehicle_count', count(DISTINCT e.vehicle_id),
        'active_days', count(DISTINCT (e.at AT TIME ZONE 'UTC')::date),
        'impressions', count(*) FILTER (WHERE kind = 'impression'),
        'opens', count(*) FILTER (WHERE kind IN ('open_listing', 'open_profile')),
        'photo_views', count(*) FILTER (WHERE kind IN ('photo','photo_open')),
        'photo_opens', count(*) FILTER (WHERE kind='photo_open'),
        'distinct_photos', count(DISTINCT image_id) FILTER (WHERE kind='photo_open'),
        'dwell_events', count(*) FILTER (WHERE kind = 'dwell'),
        'dwell_ms', coalesce(sum(dwell_ms) FILTER (WHERE kind = 'dwell'), 0),
        'zone_panels', count(*) FILTER (WHERE kind = 'zone_panel_open'),
        'other_events', count(*) FILTER (WHERE kind NOT IN ('impression','open_listing','open_profile','photo','photo_open','dwell')),
        'last_at', max(e.at)
      ) || CASE WHEN p_detail THEN jsonb_build_object(
        'vehicle_id', detail_id, 'photos',coalesce((SELECT p.photos FROM recent_photos p WHERE p.vehicle_id=e.detail_id),'[]'::jsonb),
        'title', coalesce(nullif(concat_ws(' ', max(year), nullif(e.make,''), nullif(e.model,'')),''),'Vehicle'),
        'recent_events', jsonb_agg(jsonb_build_object('at',at,'kind',kind,'page_kind',page_kind,'client',client,'surface',surface) ||
                      CASE WHEN kind='zone_panel_open' THEN jsonb_build_object('frame_key',frame_key,'zone_key',zone_key,
                        'rule_frame_key',rule_frame_key,'datum_key',datum_key,'destination','panel')
                        WHEN kind='photo_open' THEN jsonb_build_object('image_id',image_id,'destination','photo') ELSE '{}'::jsonb END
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
           count(DISTINCT (e.make,e.model)) AS topic_count,
           count(DISTINCT (e.at AT TIME ZONE 'UTC')::date) AS active_days,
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

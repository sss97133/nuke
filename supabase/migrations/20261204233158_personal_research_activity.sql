-- A private 30-day map of which vehicle records a member explored. The previous
-- app could upload a device queue under a different account. Its events remain
-- available to their existing readers and cannot acquire the new qualification.
BEGIN;
SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '8s';

ALTER TABLE public.feed_signals
  ADD COLUMN capture_account_checked boolean NOT NULL DEFAULT false;
COMMENT ON COLUMN public.feed_signals.capture_account_checked IS
  'Set only on fresh rows from the writer that compares the capture-time account with the authenticated caller.';

-- Preserve every previously insertable column for prior clients. They cannot
-- mark a row or update one after the fact. A retried legacy id never upgrades it.
REVOKE INSERT ON public.feed_signals FROM authenticated;
GRANT INSERT (id, user_id, session_id, at, received_at, surface, item_id,
              vehicle_id, source, kind, page_kind, page_index, photo_index,
              dwell_ms, choice, position, tuned, client)
  ON public.feed_signals TO authenticated;

CREATE SCHEMA IF NOT EXISTS private;
CREATE FUNCTION private.record_my_research_signals(
  p_events jsonb, p_capture_user_id uuid, p_client text, p_surface text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
  caller uuid := auth.uid();
  received integer;
  result jsonb;
BEGIN
  IF caller IS NULL OR p_capture_user_id IS DISTINCT FROM caller THEN
    RAISE EXCEPTION 'A matching capture account is required' USING ERRCODE = '42501';
  END IF;
  IF (p_client = 'ios' AND p_surface = 'explore_browse'
      OR p_client = 'web' AND p_surface = 'vehicle_profile') IS NOT TRUE THEN
    RETURN jsonb_build_object('ok', false, 'error', 'unknown_surface');
  END IF;
  IF jsonb_typeof(p_events) IS DISTINCT FROM 'array' THEN
    RETURN jsonb_build_object('ok', false, 'error', 'not_an_array');
  END IF;
  received := jsonb_array_length(p_events);
  IF received > 200 THEN
    RETURN jsonb_build_object('ok', false, 'error', 'too_many', 'max', 200);
  END IF;

  WITH raw AS MATERIALIZED (
    SELECT value AS event, ordinality AS ordinal
    FROM jsonb_array_elements(p_events) WITH ORDINALITY
  ), parsed AS MATERIALIZED (
    SELECT r.ordinal, p.*
    FROM raw r
    CROSS JOIN LATERAL public.feed_signals_parse(
      -- Its ISO pattern checks syntax. A syntactically plausible impossible
      -- date must not stall other valid events in the oldest queued batch.
      CASE WHEN NOT coalesce(pg_input_is_valid(r.event->>'at', 'timestamptz'), false) THEN '[]'::jsonb
           WHEN p_client = 'web' THEN jsonb_build_array(r.event - ARRAY[
             'page_kind','page_index','photo_index','dwell_ms','choice','position','tuned'])
           ELSE jsonb_build_array(r.event) END
    ) p
    WHERE p_client = 'ios'
       OR (p.kind = 'open_profile' AND p.item_id = 'vehicle:' || p.vehicle_id::text
           AND EXISTS (
             SELECT FROM public.vehicles v WHERE v.id = p.vehicle_id AND v.is_public IS TRUE
               AND v.deleted_at IS NULL AND v.merged_into_vehicle_id IS NULL
               AND v.listing_kind IS DISTINCT FROM 'non_vehicle_item'
           ))
  ), inserted AS (
    INSERT INTO public.feed_signals
      (id, user_id, session_id, at, item_id, vehicle_id, source, kind, page_kind,
       page_index, photo_index, dwell_ms, choice, position, tuned, client, surface, capture_account_checked)
    SELECT id, caller, session_id, at, item_id, vehicle_id,
           CASE WHEN p_client = 'web' THEN 'nuke_web' ELSE source END, kind, page_kind,
           page_index, photo_index, dwell_ms, choice, position, tuned, p_client, p_surface, true
    FROM parsed
    ON CONFLICT (user_id, id) DO NOTHING
    RETURNING id
  ), skipped AS (
    SELECT r.event, r.ordinal FROM raw r
    WHERE NOT EXISTS (SELECT FROM parsed p WHERE p.ordinal = r.ordinal)
  )
  SELECT jsonb_build_object(
    'ok', true, 'received', received, 'accepted', (SELECT count(*) FROM inserted),
    'skipped', (SELECT count(*) FROM skipped),
    'skipped_ids', coalesce((SELECT jsonb_agg(event->>'id' ORDER BY ordinal)
                             FROM skipped WHERE pg_input_is_valid(event->>'id','uuid')), '[]'::jsonb)
  ) INTO result;
  RETURN result;
END;
$$;

-- The SQL-standard body binds the private function at definition time. App
-- roles need EXECUTE on precisely that function and no USAGE on private.
CREATE FUNCTION public.record_my_research_signals(
  p_events jsonb, p_capture_user_id uuid,
  p_client text DEFAULT 'ios', p_surface text DEFAULT 'explore_browse'
) RETURNS jsonb LANGUAGE sql SECURITY INVOKER
RETURN private.record_my_research_signals(p_events, p_capture_user_id, p_client, p_surface);

-- Both projections use an identical evidence window, visibility rule and
-- event vocabulary. The date index bounds the read to this caller's month.
CREATE FUNCTION private.my_research_activity(p_detail boolean, p_make text, p_model text)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER
RETURN (
  WITH eligible AS (
    SELECT s.id, s.vehicle_id, s.at, s.kind, s.dwell_ms, s.page_kind, s.client, s.surface,
           coalesce(nullif(btrim(m.display_name), ''), btrim(v.make), '') AS make,
           coalesce(btrim(v.model), '') AS model, v.year
    FROM public.feed_signals s
    JOIN public.vehicles v ON v.id = s.vehicle_id
    LEFT JOIN public.canonical_makes m ON m.id = v.canonical_make_id
    WHERE s.user_id = (SELECT auth.uid()) AND s.capture_account_checked
      AND s.at >= now() - interval '30 days' AND s.at <= now()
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
        'other_events', count(*) FILTER (WHERE kind NOT IN ('impression','open_listing','open_profile','photo','dwell')),
        'last_at', max(e.at)
      ) || CASE WHEN p_detail THEN jsonb_build_object(
        'vehicle_id', detail_id, 'title', coalesce(nullif(concat_ws(' ', max(year), nullif(e.make,''), nullif(e.model,'')),''),'Vehicle'),
        'recent_events', jsonb_agg(jsonb_build_object('at',at,'kind',kind,'page_kind',page_kind,'client',client,'surface',surface)
                                   ORDER BY at DESC,id DESC) FILTER (WHERE recent <= 5)
      ) ELSE jsonb_build_object('make', e.make, 'model', e.model) END AS body
    FROM grouped_events e GROUP BY e.make, e.model, detail_id
  ), capped AS (
    SELECT body, last_at, make, model, detail_id, count(*) OVER () AS matched
    FROM groups ORDER BY last_at DESC, make, model, detail_id LIMIT 50
  )
  SELECT jsonb_build_object(
    'account_id', (SELECT auth.uid()), 'window_start', now() - interval '30 days', 'window_end', now(),
    CASE WHEN p_detail THEN 'total_vehicles' ELSE 'total_topics' END, coalesce(max(matched), 0),
    CASE WHEN p_detail THEN 'vehicles' ELSE 'topics' END,
      coalesce(jsonb_agg(body ORDER BY last_at DESC, make, model, detail_id), '[]'::jsonb)
  ) FROM capped
);

CREATE FUNCTION public.get_my_research_activity() RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER RETURN private.my_research_activity(false, NULL, NULL);
CREATE FUNCTION public.get_my_research_activity_detail(p_make text, p_model text) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER RETURN private.my_research_activity(true, p_make, p_model);

REVOKE ALL ON FUNCTION private.record_my_research_signals(jsonb,uuid,text,text),
  public.record_my_research_signals(jsonb,uuid,text,text), private.my_research_activity(boolean,text,text),
  public.get_my_research_activity(), public.get_my_research_activity_detail(text,text)
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.record_my_research_signals(jsonb,uuid,text,text),
  public.record_my_research_signals(jsonb,uuid,text,text), private.my_research_activity(boolean,text,text),
  public.get_my_research_activity(), public.get_my_research_activity_detail(text,text)
  TO authenticated;

COMMENT ON FUNCTION public.record_my_research_signals(jsonb,uuid,text,text) IS
  'Account-checked, replay-safe iOS Explore and web vehicle-profile signals. The capture account must match auth.uid().';
COMMENT ON FUNCTION public.get_my_research_activity() IS
  'My 30-day vehicle research activity, grouped by current visible make/model; at most 50 topics in recency order. Day boundaries are UTC.';
COMMENT ON FUNCTION public.get_my_research_activity_detail(text,text) IS
  'My 30-day research activity for a make/model, up to 50 currently visible vehicles with up to five recent events each.';

COMMIT;

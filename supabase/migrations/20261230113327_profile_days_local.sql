-- profile_days_local (20261230113327): a person's profile reads the day where they were, not the day in London.
--
-- WHY. The profile's calendar, the day it opens, and the latest work on Today cut days at midnight UTC: 4 pm in Las Vegas. Measured on the
-- one library with a map (2026-12-30): 593 of 2,068 work sessions and 10,431 of 27,667 located photos sat on another day than the one they
-- happened on, 150 of the 857 work days on the calendar were days nobody worked, and Today printed 2,068 sessions as "days understood".
-- work_days() (20261230101517) already has the days; these four readers now use the same ones. They move together because a day tapped on
-- one opens another.
--
-- taken_at was checked first: it is a true instant for every large source (the camera's own clock is 7 or 8 hours behind it, and 84-88% of
-- located photos fall between 7 am and 8 pm once shifted, 20-48% before). 260 photos hold camera time instead; 2 of them change day.
--
-- WHAT
--   photo_days(person, day)      each photo's local day: its own longitude, else that of the last photo with a place, the rule work_visits()
--                                follows for sessions. One day reads one index range.
--   work_visit_facts(person)     a visit (work_visits) with what its sessions say: title, type, story, frames, one cost.
--   profile_day_counts(person)   photos, events and work of each day. The calendar and the capped list are two shapes of it.
--   get_user_contribution_calendar, get_user_contribution_days, get_user_day_receipt, get_user_understanding: same names, arguments, shapes
--   and grants. Work counts visits; a visit over midnight is on both days with its minutes and cost on the last. Photo counts do not change,
--   only the day each photo is on.
--   get_user_understanding also stops showing one signed-in person another person's work on cars that are not public.
--   done_checks counts the sessions whose stored date is not a day they happened on: 595 of 2,083 when written.
--
-- NOT CHANGED: work_sessions.session_date is still the UTC date, and 17 readers a person can call use it, a car's own day pages among them.
-- They come right when the deriver writes the local day.
--
-- Undo: supabase/rollbacks/20261230113327_profile_days_local_down.sql
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

-- The bodies below were edited from these live ones. If a reader has moved on since, stop: rebuild it on the current body.
DO $guard$
DECLARE v_moved text;
BEGIN
  SELECT string_agg(x.name, ', ') INTO v_moved
    FROM (VALUES ('get_user_contribution_calendar', '9d8376b1400e3cab59dd575a0d007e01'),
                 ('get_user_contribution_days', '28d1f626dad2fdc150c875747c6c7b9e'),
                 ('get_user_day_receipt', '09926873951bb40cd1ee2101d0ed75f0'),
                 ('get_user_understanding', '52fa6ef6039646f479fb4a3bb341603c')) AS x (name, was)
   WHERE NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname = x.name
                        AND (md5(p.prosrc) = x.was OR p.prosrc ~ 'photo_days\(|work_visit_facts\(|profile_day_counts\('));
  IF v_moved IS NOT NULL THEN RAISE EXCEPTION 'profile_days_local: % changed since this was written', v_moved; END IF;
END $guard$;

-- Same rule and name as 20261230101517. Without its own search_path Postgres writes the body into the query: 36,000 photos cost 0.1 s instead of 0.6.
CREATE OR REPLACE FUNCTION public.day_at_longitude(p_at timestamptz, p_longitude numeric)
RETURNS date
LANGUAGE sql IMMUTABLE PARALLEL SAFE
AS $function$
  SELECT (pg_catalog.timezone('UTC', p_at) + pg_catalog.make_interval(secs => (coalesce(p_longitude, 0) * 240)::double precision))::date
$function$;

CREATE OR REPLACE FUNCTION public.photo_days(p_user uuid, p_day date DEFAULT NULL)
RETURNS TABLE (image_id uuid, vehicle_id uuid, at timestamptz, day date, day_from text)
LANGUAGE sql STABLE
SET search_path = public, pg_temp
AS $function$
  -- Reads two indexes and no photo row: idx_vehicle_images_capture_ledger for the person's photos in time order, then idx_vehicle_images_gps_cover by
  -- car and photo for where. Opening one person's 36,000 rows for a longitude each took over 10 s from a cold cache.
  WITH span AS (
    -- Wherever the person is, a local day lies between 12 hours before and 36 hours after midnight UTC of its date.
    SELECT coalesce((p_day - interval '12 hours') AT TIME ZONE 'UTC', '-infinity') AS a, coalesce((p_day + interval '36 hours') AT TIME ZONE 'UTC', 'infinity') AS b
  ), near AS MATERIALIZED (
    SELECT vi.id, vi.vehicle_id, coalesce(vi.taken_at, vi.created_at) AS at
      FROM vehicle_images vi
     WHERE vi.user_id = p_user
       AND coalesce(vi.taken_at, vi.created_at) >= (SELECT s.a FROM span s) AND coalesce(vi.taken_at, vi.created_at) < (SELECT s.b FROM span s)
  ), shot AS MATERIALIZED (
    -- One keyed lookup a photo, not a join: the planner expects 1 row where this index holds 21,565 and scans it once per photo.
    -- It holds the photos whose file has arrived. One still on its way is read at the last place before it.
    SELECT n.*, CASE WHEN n.vehicle_id IS NULL THEN (SELECT g.longitude FROM vehicle_images g WHERE g.vehicle_id IS NULL AND g.id = n.id
                                                        AND g.latitude IS NOT NULL AND g.longitude IS NOT NULL AND nullif(btrim(g.image_url), '') IS NOT NULL)
                     ELSE (SELECT g.longitude FROM vehicle_images g WHERE g.vehicle_id = n.vehicle_id AND g.id = n.id
                              AND g.latitude IS NOT NULL AND g.longitude IS NOT NULL AND nullif(btrim(g.image_url), '') IS NOT NULL) END AS lon
      FROM near n
  ), runs AS MATERIALIZED (
    SELECT s.*, count(s.lon) OVER (ORDER BY s.at, s.id) AS run FROM shot s
  ), placed AS (
    -- A photo with no place is read at the last place before it; older than any place, at the first one.
    SELECT r.*, coalesce(r.lon, first_value(r.lon) OVER (PARTITION BY r.run ORDER BY r.at, r.id),
                         -- (written so that only the person's own time index fits: the gps indexes would be read whole)
                         CASE WHEN r.run = 0 THEN coalesce(
                           (SELECT g.longitude FROM vehicle_images g WHERE p_day IS NOT NULL AND g.user_id = p_user AND coalesce(g.taken_at, g.created_at) < (SELECT s.a FROM span s)
                               AND (g.latitude + g.longitude) IS NOT NULL AND btrim(g.image_url) <> '' ORDER BY coalesce(g.taken_at, g.created_at) DESC LIMIT 1),
                           (SELECT f.lon FROM runs f WHERE f.run = 1 AND f.lon IS NOT NULL LIMIT 1),
                           (SELECT g.longitude FROM vehicle_images g WHERE p_day IS NOT NULL AND g.user_id = p_user AND coalesce(g.taken_at, g.created_at) >= (SELECT s.b FROM span s)
                               AND (g.latitude + g.longitude) IS NOT NULL AND btrim(g.image_url) <> '' ORDER BY coalesce(g.taken_at, g.created_at) LIMIT 1)) END) AS at_lon,
           -- Midnight UTC on the dot is a date an import stored as a time: it is that date.
           (r.at AT TIME ZONE 'UTC')::time = '00:00' AS date_only
      FROM runs r
  ), dated AS MATERIALIZED (
    SELECT p.id, p.vehicle_id, p.at, day_at_longitude(p.at, CASE WHEN NOT p.date_only THEN p.at_lon END) AS day,
           CASE WHEN p.date_only THEN 'date' WHEN p.lon IS NOT NULL THEN 'place' WHEN p.at_lon IS NOT NULL THEN 'last place' ELSE 'UTC' END AS day_from
      FROM placed p
  )
  SELECT d.id, d.vehicle_id, d.at, d.day, d.day_from FROM dated d WHERE p_day IS NULL OR d.day = p_day
$function$;
COMMENT ON FUNCTION public.photo_days(uuid, date) IS
  'The local day of each of a person''s photos (all, or one day''s), the rule work_visits() follows: the photo''s own longitude, else the last one before it. day_from says which: place, last place, date (stored without a time), UTC (no place known). A photo with no capture time is on the day it was uploaded.';
REVOKE ALL ON FUNCTION public.photo_days(uuid, date) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.photo_days(uuid, date) TO service_role;

CREATE OR REPLACE FUNCTION public.work_visit_facts(p_user uuid)
RETURNS TABLE (vehicle_id uuid, start_time timestamptz, days date[], last_day date, minutes integer, cost numeric, told_by uuid, title text, work_type text,
               session_type text, story text, frames integer, sorted_at timestamptz)
LANGUAGE sql STABLE
SET search_path = public, pg_temp
AS $function$
  -- The session that speaks for the visit first, then the others: one visit is often told twice, and each telling can hold what the other lacks.
  SELECT v.vehicle_id, v.start_time, v.days, v.days[cardinality(v.days)], v.minutes, t.cost, v.told_by, t.title, t.work_type, t.session_type, t.story, t.frames, t.sorted_at
    FROM work_visits(p_user) v
   CROSS JOIN LATERAL (
     SELECT (array_agg(w.total_job_cost ORDER BY w.id = v.told_by DESC, w.total_job_cost DESC, w.id) FILTER (WHERE w.total_job_cost > 0))[1] AS cost,
            (array_agg(w.title ORDER BY w.id = v.told_by DESC, w.id) FILTER (WHERE w.title <> ''))[1] AS title,
            (array_agg(w.work_type ORDER BY w.id = v.told_by DESC, w.id) FILTER (WHERE w.work_type <> ''))[1] AS work_type,
            (array_agg(w.session_type ORDER BY w.id = v.told_by DESC, w.id))[1] AS session_type,
            (array_agg(w.work_description ORDER BY w.id = v.told_by DESC, w.id) FILTER (WHERE w.work_description <> ''))[1] AS story,
            max(w.image_count) AS frames, min(w.created_at) AS sorted_at
       FROM work_sessions w WHERE w.id = ANY (v.session_ids)) t
$function$;
COMMENT ON FUNCTION public.work_visit_facts(uuid) IS
  'A person''s visits (work_visits) with what their sessions say: title, type, story, frames, and one cost. Minutes and cost belong to last_day. sorted_at: when the visit first reached the ledger.';
REVOKE ALL ON FUNCTION public.work_visit_facts(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.work_visit_facts(uuid) TO service_role;

CREATE OR REPLACE FUNCTION public.profile_day_counts(p_user uuid, p_whole boolean)
RETURNS TABLE (day date, photos integer, events integer, work integer, work_minutes integer, work_cost integer)
LANGUAGE sql STABLE
SET search_path = public, pg_temp
AS $function$
  -- p_whole: the person's own view. Anyone else gets what the public may see: gallery photos, events and work of cars that are public.
  WITH photo AS (
    SELECT d.day, count(*)::int AS n
      FROM photo_days(p_user) d
     WHERE p_whole OR EXISTS (SELECT 1 FROM vehicles c JOIN vehicle_images vi ON vi.id = d.image_id
                               WHERE c.id = d.vehicle_id AND c.is_public IS TRUE AND c.deleted_at IS NULL AND vi.vehicle_image_gallery_eligible IS TRUE
                                 AND vi.is_sensitive IS NOT TRUE AND vi.is_document IS NOT TRUE AND vi.doc_flag IS NOT TRUE)
     GROUP BY d.day
  ), evt AS (
    SELECT e.event_date AS day, count(*)::int AS n
      FROM vehicle_timeline_events e
     WHERE e.user_id = p_user
       AND (p_whole OR EXISTS (SELECT 1 FROM vehicles c WHERE c.id = e.vehicle_id AND c.is_public IS TRUE AND c.deleted_at IS NULL))
     GROUP BY e.event_date
  ), wk AS (
    SELECT g.day, count(*)::int AS n, sum(w.minutes) FILTER (WHERE g.day = w.last_day) AS minutes, sum(w.cost) FILTER (WHERE g.day = w.last_day) AS cost
      FROM work_visit_facts(p_user) w CROSS JOIN LATERAL unnest(w.days) AS g (day)
     WHERE p_whole OR EXISTS (SELECT 1 FROM vehicles c WHERE c.id = w.vehicle_id AND c.is_public IS TRUE AND c.deleted_at IS NULL)
     GROUP BY g.day
  )
  SELECT x.day, coalesce(p.n, 0), coalesce(e.n, 0), coalesce(w.n, 0), coalesce(w.minutes, 0)::int, round(coalesce(w.cost, 0))::int
    FROM (SELECT photo.day FROM photo UNION SELECT evt.day FROM evt UNION SELECT wk.day FROM wk) x
    LEFT JOIN photo p ON p.day = x.day
    LEFT JOIN evt e ON e.day = x.day
    LEFT JOIN wk w ON w.day = x.day
   WHERE x.day >= DATE '2000-01-01'
$function$;
COMMENT ON FUNCTION public.profile_day_counts(uuid, boolean) IS
  'Photos, events and work of each of a person''s local days since 2000: their own view, or the public one. The caller decides which; get_user_contribution_calendar() and get_user_contribution_days() are its two shapes.';
REVOKE ALL ON FUNCTION public.profile_day_counts(uuid, boolean) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.profile_day_counts(uuid, boolean) TO service_role;

CREATE OR REPLACE FUNCTION public.get_user_contribution_calendar(p_user_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  -- Money is the owner's: the day's work cost reaches the signed-in user whose sessions they are;
  -- every other caller gets the same calendar with work_cost null and money_masked true.
  SELECT COALESCE(jsonb_agg(jsonb_build_object(
           'day',          to_char(c.day, 'YYYY-MM-DD'),
           'photos',       c.photos,
           'events',       c.events,
           'work',         c.work,
           'work_minutes', c.work_minutes,
           'work_cost',    CASE WHEN v.is_owner THEN c.work_cost ELSE NULL END,
           'money_masked', NOT v.is_owner
         ) ORDER BY c.day), '[]'::jsonb)
  FROM (SELECT coalesce(auth.uid() = p_user_id, false) AS is_owner) v
  CROSS JOIN LATERAL profile_day_counts(p_user_id, v.is_owner) c;
$function$;

CREATE OR REPLACE FUNCTION public.get_user_contribution_days(p_user_id uuid)
 RETURNS TABLE(day date, kind text, n integer)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT c.day, k.kind, k.n
  FROM profile_day_counts(p_user_id, coalesce(auth.uid() = p_user_id, false)) c
  CROSS JOIN LATERAL (VALUES ('photo'::text, c.photos), ('event', c.events), ('work', c.work)) AS k (kind, n)
  WHERE k.n > 0
  -- DESC so the newest days survive PostgREST's 1000-row cap (was ORDER BY 1,2
  -- which kept the oldest 1000 and hid everything after 2020-03-20).
  ORDER BY c.day DESC, k.kind;
$function$;

CREATE OR REPLACE FUNCTION public.get_user_day_receipt(p_user_id uuid, p_date date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_is_owner boolean := (auth.uid() = p_user_id);
  v_shot uuid[] := ARRAY(SELECT d.image_id FROM photo_days(p_user_id, p_date) d);
  v_photos jsonb;
  v_work jsonb;
  v_receipts jsonb := '[]'::jsonb;
  v_facets jsonb;
  v_gaps jsonb;
  -- definer_readers_scan_rules_v1 (20261125234700): the image rule rows, compiled by 20261125200000.
  v_rules public.image_scan_rule[] := COALESCE(
    (SELECT c.rules FROM public.image_scan_rules_compiled c WHERE c.surface = 'vehicle_images.ai_scan_metadata'),
    public.image_scan_rules('vehicle_images.ai_scan_metadata'));
BEGIN
  SELECT COALESCE(jsonb_agg(jsonb_build_object(
           'id', s.id, 'url', s.image_url, 'thumb', COALESCE(s.thumbnail_url, s.image_url),
           'vehicle_id', s.vehicle_id, 'taken_at', s.taken_at,
           'file_name', CASE WHEN v_is_owner IS TRUE THEN s.file_name END,
           'narrative', NULLIF(s.narrative, ''),
           'components', s.components,
           'part_numbers', s.part_numbers,
           'intent', COALESCE(s.confirmed_intent, s.model_intent),
           'intent_confidence', s.intent_confidence,
           'intent_confirmed', s.intent_confirmed,
           'owner_note', CASE WHEN v_is_owner IS TRUE THEN s.owner_note END,
           'analyzed_by', s.analyzed_by,
           'analyzed_at', s.analyzed_at
         ) ORDER BY s.taken_at), '[]'::jsonb)
  INTO v_photos
  FROM (
    SELECT vi.id, vi.image_url, vi.thumbnail_url, vi.vehicle_id, vi.taken_at, vi.file_name,
           a.structured_data->>'narrative_one_line' AS narrative,
           (SELECT jsonb_agg(c->>'label')
              FROM jsonb_array_elements(COALESCE(a.structured_data->'components_seen','[]'::jsonb)) c
              WHERE c->>'label' IS NOT NULL) AS components,
           (SELECT jsonb_agg(t->>'text')
              FROM jsonb_array_elements(COALESCE(a.structured_data->'text_regions','[]'::jsonb)) t
              WHERE t->>'text' IS NOT NULL) AS part_numbers,
           a.structured_data->>'intent' AS model_intent,
           a.structured_data->>'intent_confirmed_value' AS confirmed_intent,
           NULLIF(a.structured_data->>'intent_confidence','')::numeric AS intent_confidence,
           NULLIF(a.structured_data->>'intent_owner_confirmed','')::boolean AS intent_confirmed,
           -- Owner's own words about this frame (latest), surfaced as primary voice.
           -- Prune by vehicle_id FIRST (idx_observations_vehicle_comment_bid) so this
           -- never seq-scans the 7.5M-row observations table — it lands on the handful
           -- of comments for this vehicle, then filters to this image.
           (SELECT oc.content_text
              FROM vehicle_observations oc
              WHERE oc.vehicle_id = vi.vehicle_id
                AND oc.kind = 'comment'
                AND oc.structured_data->>'analysis_kind' = 'owner_comment'
                AND oc.structured_data->>'image_id' = vi.id::text
              ORDER BY oc.observed_at DESC
              LIMIT 1) AS owner_note,
           a.agent_model AS analyzed_by,
           a.ingested_at AS analyzed_at
    FROM vehicle_images vi
    LEFT JOIN vehicles v ON v.id = vi.vehicle_id
    LEFT JOIN LATERAL (
      -- The stored copy is the photo's byok_deep_analysis: a caller other than p_user_id reads it through the worker,
      -- under the image rule rows (raw again for the uploader, a tied caller and service_role).
      SELECT CASE WHEN v_is_owner IS TRUE THEN o.structured_data
                  ELSE public.image_scan_metadata_for_viewer(jsonb_build_object('byok_deep_analysis', o.structured_data),
                         vi.user_id, vi.vehicle_id, v_rules) -> 'byok_deep_analysis' END AS structured_data,
             o.agent_model, o.ingested_at
      FROM vehicle_observations o
      WHERE o.structured_data->>'analysis_kind' = 'image_deep_byok'
        AND o.structured_data->>'image_id' = vi.id::text
        AND o.is_superseded IS NOT TRUE
        AND NOT public.image_reading_tier_is_automatic(o.agent_tier)  -- (20261121230000) a thin reading is not shown as the photo's reading
      ORDER BY o.ingested_at DESC
      LIMIT 1
    ) a ON true
    WHERE vi.user_id = p_user_id
      AND vi.taken_at IS NOT NULL AND vi.id = ANY (v_shot)  -- (20261230113327) the person's local day
      AND COALESCE(vi.is_duplicate, false) = false
      AND (v_is_owner OR (vi.vehicle_image_gallery_eligible IS TRUE AND vi.is_sensitive IS NOT TRUE
        AND vi.is_document IS NOT TRUE AND vi.doc_flag IS NOT TRUE AND EXISTS (SELECT 1 FROM public.vehicles visible_vehicle WHERE visible_vehicle.id=vi.vehicle_id AND visible_vehicle.is_public IS TRUE AND visible_vehicle.deleted_at IS NULL)))
    ORDER BY vi.taken_at
    LIMIT 60
  ) s;

  -- A visit that crosses local midnight is on both days; its minutes and its cost are on the last one, once.
  SELECT COALESCE(jsonb_agg(jsonb_build_object(
           'id', w.told_by,
           -- a stranger gets the closed work_type vocabulary, not the owner's free-text title
           'title', CASE WHEN v_is_owner IS TRUE THEN COALESCE(w.title, w.work_type, 'work session')
                         ELSE COALESCE(w.work_type, 'work session') END,
           'vehicle_id', w.vehicle_id,
           'duration_minutes', CASE WHEN w.last_day = p_date THEN w.minutes END,
           'total_job_cost', CASE WHEN v_is_owner AND w.last_day = p_date THEN w.cost END,
           'session_type', w.session_type
         ) ORDER BY w.start_time, w.told_by), '[]'::jsonb)
  INTO v_work
  FROM work_visit_facts(p_user_id) w
  WHERE p_date = ANY (w.days)
    AND (v_is_owner OR EXISTS (SELECT 1 FROM public.vehicles visible_vehicle WHERE visible_vehicle.id=w.vehicle_id AND visible_vehicle.is_public IS TRUE AND visible_vehicle.deleted_at IS NULL));

  IF v_is_owner THEN
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
             'id', r.id, 'vendor', r.vendor_name, 'total', r.total_amount,
             'vehicle_id', r.vehicle_id) ORDER BY r.total_amount DESC NULLS LAST), '[]'::jsonb)
    INTO v_receipts
    FROM receipts r
    WHERE r.user_id = p_user_id
      AND p_date IN (r.transaction_date, r.purchase_date, r.receipt_date);
  END IF;

  -- 20261029090000: gaps over 60 minutes between this user's consecutive photos that day (the same rows the photo
  -- list reads, without its 60-row cap), each with the owner testimony session that covers it.
  SELECT COALESCE(jsonb_agg(jsonb_build_object(
           'start', g.prev_at, 'end', g.taken_at,
           'minutes', floor(extract(epoch FROM g.taken_at - g.prev_at) / 60)::integer,
           'vehicle_id', CASE WHEN g.prev_vehicle_id = g.vehicle_id THEN g.vehicle_id END,
           'before_image_id', g.prev_id, 'after_image_id', g.id,
           'testimony_id', t.id) ORDER BY g.prev_at), '[]'::jsonb)
  INTO v_gaps
  FROM (
    SELECT vi.id, vi.vehicle_id, vi.taken_at,
           lag(vi.id) OVER w AS prev_id, lag(vi.vehicle_id) OVER w AS prev_vehicle_id, lag(vi.taken_at) OVER w AS prev_at
    FROM vehicle_images vi
    LEFT JOIN vehicles v ON v.id = vi.vehicle_id
    WHERE vi.user_id = p_user_id
      AND vi.taken_at IS NOT NULL AND vi.id = ANY (v_shot)  -- (20261230113327) the person's local day
      AND COALESCE(vi.is_duplicate, false) = false
      AND (v_is_owner OR (vi.vehicle_image_gallery_eligible IS TRUE AND vi.is_sensitive IS NOT TRUE
        AND vi.is_document IS NOT TRUE AND vi.doc_flag IS NOT TRUE AND EXISTS (SELECT 1 FROM public.vehicles visible_vehicle WHERE visible_vehicle.id=vi.vehicle_id AND visible_vehicle.is_public IS TRUE AND visible_vehicle.deleted_at IS NULL)))
      AND v_is_owner
    WINDOW w AS (ORDER BY vi.taken_at, vi.id)
  ) g
  LEFT JOIN LATERAL (
    SELECT ws.id FROM work_sessions ws
    WHERE ws.user_id = p_user_id AND ws.session_date BETWEEN p_date - 1 AND p_date + 1 AND ws.session_type = 'owner_testimony'
      AND tstzrange(ws.start_time, ws.end_time) && tstzrange(g.prev_at, g.taken_at)
    ORDER BY ws.start_time, ws.id LIMIT 1
  ) t ON true
  WHERE g.prev_at IS NOT NULL AND g.taken_at - g.prev_at > interval '60 minutes';

  v_facets := jsonb_build_object(
    'photos', jsonb_array_length(v_photos),
    'work', jsonb_array_length(v_work),
    'receipts', jsonb_array_length(v_receipts),
    'gaps', jsonb_array_length(v_gaps)
  );

  RETURN jsonb_build_object(
    'date', p_date,
    'is_owner_view', v_is_owner,
    'photos', v_photos,
    'work_sessions', v_work,
    'receipts', v_receipts,
    'gaps', v_gaps,
    'facets', v_facets
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_user_understanding(p_user_id uuid, p_limit integer DEFAULT 12)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  WITH viewer AS (SELECT coalesce(auth.uid() = p_user_id, false) AS is_owner),
  w AS MATERIALIZED (
    -- Somebody else sees the work done on cars that are public, by its type and not by the person's own title.
    SELECT f.* FROM work_visit_facts(p_user_id) f
    WHERE (SELECT is_owner FROM viewer)
       OR EXISTS (SELECT 1 FROM public.vehicles c WHERE c.id = f.vehicle_id AND c.is_public IS TRUE AND c.deleted_at IS NULL)
  )
  SELECT jsonb_build_object(
    'is_owner_view',     (auth.uid() = p_user_id),
    'days_understood',   (SELECT count(DISTINCT g.day) FROM w CROSS JOIN LATERAL unnest(w.days) AS g (day)),
    'frames_understood', (SELECT coalesce(sum(w.frames), 0) FROM w),
    'days_today',        (SELECT count(DISTINCT g.day) FROM w CROSS JOIN LATERAL unnest(w.days) AS g (day)
                          WHERE (w.sorted_at AT TIME ZONE 'America/Los_Angeles')::date = (now() AT TIME ZONE 'America/Los_Angeles')::date),
    'latest', (
      -- LATEST means the most recent days of WORK, one row a car and day.
      SELECT coalesce(jsonb_agg(jsonb_build_object(
               'date', l.last_day, 'vehicle_id', l.vehicle_id,
               'make', v.make, 'model', v.model, 'frames', l.frames,
               'title', CASE WHEN (SELECT is_owner FROM viewer) THEN COALESCE(l.title, l.work_type, 'work session') ELSE COALESCE(l.work_type, 'work session') END,
               'story', l.story,
               'minutes', l.minutes,
               'cost', CASE WHEN (SELECT is_owner FROM viewer) THEN l.cost ELSE NULL END
             ) ORDER BY l.last_day DESC, l.start_time DESC), '[]'::jsonb)
      FROM (SELECT DISTINCT ON (w.last_day, w.vehicle_id) w.* FROM w
            ORDER BY w.last_day DESC, w.vehicle_id, w.minutes DESC NULLS LAST, w.start_time LIMIT GREATEST(p_limit, 0)) l
      LEFT JOIN public.vehicles v ON v.id = l.vehicle_id
    )
  );
$function$;

-- What is left, counted once a day: the date stored on a session is still the UTC one. The deriver writes it; when it groups photos by
-- photo_days(), every reader that uses session_date is right without being touched.
INSERT INTO public.done_checks (key, expectation, said_done_in, count_sql) VALUES
  ('work-sessions-dated-where-they-happened', 'Every work session carries the date of the day it happened, where it happened.', 'migration 20261230113327',
   $q$SELECT count(*) FILTER (WHERE w.session_date <> ALL (v.days)) AS left_n, count(*) AS of_n
        FROM (SELECT DISTINCT x.user_id FROM public.work_sessions x WHERE x.user_id IS NOT NULL) u
       CROSS JOIN LATERAL public.work_visits(u.user_id) v
        JOIN public.work_sessions w ON w.id = ANY (v.session_ids)$q$)
ON CONFLICT (key) DO NOTHING;

COMMIT;

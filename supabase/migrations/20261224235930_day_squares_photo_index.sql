-- The garage's day squares count photo days from an index instead of reading the photo rows.
--
-- Defect: get_vehicle_contribution_days_batch reads the vehicle_images row of every dated photo of every car asked for, to learn
-- which days have one. Cold, that is the slowest part of the iOS and web garage.
-- Change: the photo part moves, rules unchanged, to vehicle_photo_activity_days(uuid[]), and idx_vehicle_images_activity_day holds
-- exactly the rows those rules keep. The reader's SET enable_indexscan = off also rules out index-only scans, so the photo part
-- needs a function with its own setting; the other parts keep the bitmap scans of 20261121051500.
-- The index follows each row in the same transaction, so a photo that is moved, superseded, marked duplicate or re-dated is right
-- at the next read, with no trigger, job or second copy.
-- Visibility: unchanged. The helper has no gate, so only its owner may run it; the reader passes it gated ids only.
-- Measured on production 2026-12-24, read only, 128 cars, as their owner, photo part only:
--   now                 27,545 photos, 16,817 heap pages, 15,390 of them read from disk, 3.8 s
--   the index-only path 396 heap fetches for the same photos, measured on vehicle_images_taken_date (vehicle_id, taken_at)
-- Write cost: no vehicle_images update is HOT today (0 of 1,103,264 since 2026-12-23), so none is lost. About 0.4% of rows qualify
-- for the index (115 of 28,528 sampled); 0 of 439 sampled rows updated in the last 32 h did.
-- Order: the index is built first, by hand: supabase/sql/build_idx_vehicle_images_activity_day.sql. This refuses without it.
-- Refuses a body it was not written from; a replay changes nothing.
-- Undo: supabase/sql/revert_20261224235930_day_squares_photo_index.sql
-- Contract: supabase/sql/test_day_squares_photo_index.sql

BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

DO $guard$
DECLARE r record; v_md5 text; v_def text;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.get_vehicle_contribution_days_batch(uuid[])', '02c2c4c4bf1c74b19db5a06661595ab3', '18dd5d13065a8e2c4656fd53db2ffec7'),
    -- the index spells this rule out; another body would not match it
    ('public.vehicle_image_taken_at_is_load_time(timestamptz,timestamptz,jsonb)', '5768bf2ee5bbbe1df672bd7b44df6443', '5768bf2ee5bbbe1df672bd7b44df6443')
  ) x(fn, from_md5, to_md5) LOOP
    SELECT md5(prosrc) INTO v_md5 FROM pg_proc WHERE oid = to_regprocedure(r.fn);
    IF v_md5 IS NULL OR v_md5 NOT IN (r.from_md5, r.to_md5) THEN
      RAISE EXCEPTION '% has a body this migration was not written from (md5 %)', r.fn, coalesce(v_md5, 'missing');
    END IF;
  END LOOP;
  -- a setting, SECURITY DEFINER or another volatility stops Postgres inlining the rule, and then the index never matches
  IF NOT EXISTS (SELECT 1 FROM pg_proc WHERE oid = 'public.vehicle_image_taken_at_is_load_time(timestamptz,timestamptz,jsonb)'::regprocedure
                    AND proconfig IS NULL AND NOT prosecdef AND provolatile = 'i') THEN
    RAISE EXCEPTION 'vehicle_image_taken_at_is_load_time can no longer be inlined, so the photo index would not be used';
  END IF;
  SELECT pg_get_indexdef(i.indexrelid) INTO v_def FROM pg_index i
   WHERE i.indexrelid = to_regclass('public.idx_vehicle_images_activity_day') AND i.indisvalid;
  IF v_def IS NULL OR v_def NOT LIKE '%(vehicle_id, taken_at, vision_gate_status) WHERE (%created_at_fallback%' THEN
    RAISE EXCEPTION 'idx_vehicle_images_activity_day is missing, invalid or not as intended (%); run supabase/sql/build_idx_vehicle_images_activity_day.sql first', coalesce(v_def, 'none');
  END IF;
END $guard$;

COMMENT ON INDEX public.idx_vehicle_images_activity_day IS
'Photos that count as activity, by car and time, for vehicle_photo_activity_days. Its WHERE spells out vehicle_image_taken_at_is_load_time: change that function and this index together, or the reader goes back to reading photo rows.';

CREATE OR REPLACE FUNCTION public.vehicle_photo_activity_days(p_vehicle_ids uuid[])
 RETURNS TABLE(vehicle_id uuid, day date, photos integer)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
 SET enable_indexscan TO 'on'
AS $function$
  -- No visibility gate: the caller passes ids it has already gated. Each clause below is one the index is built on or a column in it;
  -- a clause on any other column makes this read every photo row again.
  select vi.vehicle_id, vi.taken_at::date, count(*)::int
    from vehicle_images vi
   where vi.vehicle_id = any(p_vehicle_ids)
     and vi.taken_at is not null and vi.taken_at >= '2000-01-01'
     and not coalesce(vi.is_duplicate, false) and not coalesce(vi.is_superseded, false)
     and coalesce(vi.vision_gate_status::text, '') not like 'rejected%'
     and coalesce(vi.image_vehicle_match_status, '') not in ('mismatch', 'unrelated')
     and not public.vehicle_image_taken_at_is_load_time(vi.taken_at, vi.created_at, vi.exif_data)
   group by 1, 2
$function$;
REVOKE ALL ON FUNCTION public.vehicle_photo_activity_days(uuid[]) FROM PUBLIC, anon, authenticated, service_role;
COMMENT ON FUNCTION public.vehicle_photo_activity_days(uuid[]) IS
'Photos per car and day that count as activity, read from idx_vehicle_images_activity_day. Internal and ungated: only get_vehicle_contribution_days_batch calls it, with ids its caller may see.';

CREATE OR REPLACE FUNCTION public.get_vehicle_contribution_days_batch(p_vehicle_ids uuid[])
 RETURNS TABLE(vehicle_id uuid, first_day date, last_day date, active_days integer, photos integer, work_days integer, events integer, documents integer, days jsonb)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
 SET enable_indexscan TO 'off'
AS $function$
  with me as materialized (select auth.uid() as uid, auth.role() as role),
  gate as materialized (
    -- each vehicle, only if this caller may see it (the rule get_vehicle_day_depth uses)
    select v.id
      from vehicles v cross join me
     where v.id = any(p_vehicle_ids[1:500])
       and ((v.is_public is true and v.deleted_at is null)
            or me.role = 'service_role'
            or (me.uid is not null
                and (v.user_id = me.uid or v.owner_id = me.uid or v.uploaded_by = me.uid
                     or vehicle_user_has_access(v.id, me.uid))))
  ),
  -- the gated ids as one array, so each source is read by one bitmap scan over all of them
  ids as materialized (select coalesce(array_agg(gate.id), '{}'::uuid[]) as a from gate),
  d as (
    -- The sources of the profile timeline (get_vehicle_contribution_days), set-based, held to
    -- the rules compute_vehicle_activity uses for genuine activity: no superseded, duplicate,
    -- rejected or mismatched photo, no photo dated by its load, no unconfirmed capture-derived
    -- session, no system-dated or import-dated event.
    -- Photos come from vehicle_photo_activity_days, which answers from an index; the rules are there.
    select p.vehicle_id, p.day, 'photo'::text as kind, p.photos as n
      from public.vehicle_photo_activity_days((select ids.a from ids)) p
    union all
    select ws.vehicle_id, ws.session_date, 'work', count(*)::int
      from work_sessions ws
     where ws.vehicle_id = any((select ids.a from ids)::uuid[])
       and ws.session_date >= '2000-01-01'
       and not (coalesce(ws.status, '') = 'derived' and coalesce(ws.session_type, '') = 'capture_derived'
                and ws.owner_confirmed_at is null)
     group by 1, 2
    union all
    select t.vehicle_id, t.event_date, 'event', count(*)::int
      from timeline_events t
     where t.vehicle_id = any((select ids.a from ids)::uuid[])
       and t.event_date >= '2000-01-01'
       and public.timeline_event_is_genuine_activity(t.event_type, t.source, t.data_source, t.metadata, t.merged_from_vehicle_id, t.event_date, t.created_at)
     group by 1, 2
    union all
    select l.vehicle_id, l.page_date, 'document', count(*)::int
      from receipt_vehicle_links l
      join receipts r on r.id = l.receipt_id
     where l.vehicle_id = any((select ids.a from ids)::uuid[])
       and l.status = 'linked' and l.retired_at is null
       and l.page_date is not null and l.page_date >= '2000-01-01'
       and coalesce(r.is_superseded, false) = false and r.duplicate_of is null
     group by 1, 2
  ),
  dd as (
    -- a camera clock set in the future is not a day on the record
    select * from d where day <= current_date + 1
  ),
  m as (
    select dd.vehicle_id, dd.day as wk,
           coalesce(sum(dd.n) filter (where dd.kind = 'photo'), 0)::int as p,
           coalesce(sum(dd.n) filter (where dd.kind = 'work'), 0)::int as w,
           coalesce(sum(dd.n) filter (where dd.kind = 'event'), 0)::int as e,
           coalesce(sum(dd.n) filter (where dd.kind = 'document'), 0)::int as doc
      from dd group by 1, 2
  ),
  t as (
    select dd.vehicle_id, min(dd.day) as first_day, max(dd.day) as last_day,
           count(distinct dd.day)::int as active_days,
           count(distinct dd.day) filter (where dd.kind = 'work')::int as work_days
      from dd group by 1
  )
  select t.vehicle_id, t.first_day, t.last_day, t.active_days,
         sum(m.p)::int as photos, t.work_days, sum(m.e)::int as events, sum(m.doc)::int as documents,
         jsonb_agg(jsonb_build_array(m.wk, m.p, m.w, m.e, m.doc) order by m.wk) as days
    from t join m using (vehicle_id)
   group by t.vehicle_id, t.first_day, t.last_day, t.active_days, t.work_days
$function$;

COMMIT;

-- Undo of 20261224235930_day_squares_photo_index.sql: the reader's body as it was live on 2026-12-24, then the helper goes.
-- The index stays and is harmless; to remove it too: DROP INDEX CONCURRENTLY public.idx_vehicle_images_activity_day;
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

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
    select vi.vehicle_id, vi.taken_at::date as day, 'photo'::text as kind, count(*)::int as n
      from vehicle_images vi
     where vi.vehicle_id = any((select ids.a from ids)::uuid[])
       and vi.taken_at is not null and vi.taken_at >= '2000-01-01'
       and not coalesce(vi.is_duplicate, false) and not coalesce(vi.is_superseded, false)
       and coalesce(vi.vision_gate_status::text, '') not like 'rejected%'
       and coalesce(vi.image_vehicle_match_status, '') not in ('mismatch', 'unrelated')
       and not public.vehicle_image_taken_at_is_load_time(vi.taken_at, vi.created_at, vi.exif_data)
     group by 1, 2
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

DROP FUNCTION IF EXISTS public.vehicle_photo_activity_days(uuid[]);
COMMIT;

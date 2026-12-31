-- The four functions 20261224230000_garage_cold_reads.sql changes, as live on production 2026-12-24 (pg_get_functiondef), with grants and comments.
CREATE OR REPLACE FUNCTION public.timeline_event_is_genuine_activity(p_type text, p_source text, p_data_source text, p_meta jsonb, p_merged_from uuid, p_date date)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  select p_date is not null and p_date <= current_date and p_date >= date '1950-01-01'
    and p_merged_from is null
    and coalesce(p_type, '') not in ('pending_analysis', 'photo_session', 'batch_image_upload', 'profile_merged')
    and coalesce(p_source, '')      !~* '(owner_request|profile_fix|merge|backfill|repoint|recompute|migration)'
    and coalesce(p_data_source, '') !~* '(owner_request|profile_fix|merge|backfill|repoint|recompute|migration)'
    and coalesce(p_meta ->> 'added_by', '') !~* 'owner_request'
    and coalesce(p_meta ->> 'source', '')   !~* '(owner_request|profile_fix|backfill)'
    -- an import's rows about the profile: created, photos added (dated by upload_date), a sale built from the record
    and coalesce(p_meta ->> 'entry_type', '') <> 'profile_creation'
    and not coalesce(p_meta ?| array['upload_date', 'vehicle_source'], false)
    -- a listing found or backfilled later is a discovery, not something done to the car
    and coalesce(p_meta ->> 'discovery', '') <> 'true'
    and coalesce(p_meta ->> 'backfilled', '') <> 'true';
$function$;
CREATE OR REPLACE FUNCTION public.timeline_event_is_genuine_activity(p_type text, p_source text, p_data_source text, p_meta jsonb, p_merged_from uuid, p_date date, p_created_at timestamp with time zone)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  select public.timeline_event_is_genuine_activity(p_type, p_source, p_data_source, p_meta, p_merged_from, p_date)
    and not (coalesce(p_type, '') in ('auction_listed', 'auction_started', 'auction_ended', 'auction_sold', 'auction_reserve_not_met')
             and p_created_at is not null
             and p_date = (p_created_at at time zone 'UTC')::date
             and nullif(p_meta ->> 'start_date', '') is null
             and nullif(p_meta ->> 'end_date', '') is null);
$function$;
COMMENT ON FUNCTION public.timeline_event_is_genuine_activity(text,text,text,jsonb,uuid,date,timestamptz) IS 'Genuine-activity rule for a timeline event with its row creation time: the six-argument rule, and not an auction row dated the day it was written with no listing-side start or end date.';
CREATE OR REPLACE FUNCTION public.get_my_garage_owner_corrections(p_user_id uuid DEFAULT auth.uid(), p_include_unresolved boolean DEFAULT false)
 RETURNS TABLE(id uuid, vehicle_id uuid, correction jsonb, observed_at timestamp with time zone, cover_image_url text, source_excerpt text)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  SELECT o.id,o.vehicle_id,o.structured_data->'correction',o.observed_at,i.image_url,CASE WHEN p_include_unresolved THEN viewer_text.observation_text(o.id) END
  FROM public.vehicle_observations o
  LEFT JOIN public.vehicle_images i ON i.id=(o.structured_data->>'image_id')::uuid AND i.vehicle_id=o.vehicle_id
    AND i.user_id=p_user_id AND coalesce(i.vision_gate_status,'approved')='approved'
    AND i.is_superseded IS NOT TRUE AND i.is_duplicate IS NOT TRUE AND i.is_document IS NOT TRUE
    AND coalesce(i.image_vehicle_match_status,'pending') NOT IN ('mismatch','unrelated')
  WHERE (auth.uid()=p_user_id OR auth.role()='service_role') AND o.submitted_by_user_id=p_user_id
    AND o.subject_type='user' AND o.subject_id=p_user_id
    AND o.extraction_method='garage_owner_correction_v1' AND o.is_superseded IS NOT TRUE
    AND (p_include_unresolved OR o.vehicle_id IS NOT NULL);
$function$;
COMMENT ON FUNCTION public.get_my_garage_owner_corrections(uuid,boolean) IS 'Private account projection. Identified-only by default for existing clients; explicit unresolved opt-in returns raw labelled statements and source excerpts, outside vehicle and asset totals.';
CREATE OR REPLACE FUNCTION public.get_my_reaction_state()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  with me as (select auth.uid() as uid),
  win as (
    select coalesce(max(max_days_since_active), 0) + 1 as lookback from public.reaction_state_rule
  ),
  days as (
    select coalesce(vi.taken_at, vi.created_at)::date as d
      from public.vehicle_images vi, me, win
     where vi.user_id = me.uid
       and coalesce(vi.taken_at, vi.created_at) >= current_date - win.lookback
       and coalesce(vi.taken_at, vi.created_at) < current_date + 1
    union
    select vte.event_date
      from public.vehicle_timeline_events vte, me, win
     where vte.user_id = me.uid
       and vte.event_date between current_date - win.lookback and current_date
    union
    select ws.session_date
      from public.work_sessions ws, me, win
     where ws.user_id = me.uid
       and ws.session_date between current_date - win.lookback and current_date
  ),
  f as (
    select count(*) filter (where d > current_date - 7)::int as active_days_7,
           max(d) as last_active_day,
           current_date - max(d) as days_since_active
      from days
  ),
  pick as (
    select r.state, r.rank
      from public.reaction_state_rule r, f
     where f.active_days_7 >= r.min_active_days_7
       and (r.max_days_since_active is null
            or (f.days_since_active is not null and f.days_since_active <= r.max_days_since_active))
     order by r.rank
     limit 1
  )
  select case when (select uid from me) is null then null else jsonb_build_object(
    'state',             (select state from pick),
    'rule_rank',         (select rank from pick),
    'active_days_7',     f.active_days_7,
    'last_active_day',   f.last_active_day,
    'days_since_active', f.days_since_active,
    'as_of',             current_date,
    'kinds',             jsonb_build_array('photo', 'event', 'work'),
    'reader',            'get_my_reaction_state'
  ) end
  from f;
$function$;
COMMENT ON FUNCTION public.get_my_reaction_state() IS 'The signed-in caller''s reactor state (goated, active, dormant, chopped) by reaction_state_rule, with active_days_7, last_active_day and days_since_active. Null for a caller with no session. Read by the iOS app (ReactorIcon.swift) to pick its Home Screen icon.';
REVOKE ALL ON FUNCTION public.get_my_garage_owner_corrections(uuid,boolean), public.get_my_reaction_state() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_my_garage_owner_corrections(uuid,boolean), public.get_my_reaction_state() TO service_role, authenticated;
GRANT EXECUTE ON FUNCTION public.timeline_event_is_genuine_activity(text,text,text,jsonb,uuid,date), public.timeline_event_is_genuine_activity(text,text,text,jsonb,uuid,date,timestamptz) TO service_role;

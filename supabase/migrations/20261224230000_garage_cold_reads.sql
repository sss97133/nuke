-- Three garage reads touch fewer pages: owner corrections, reaction state, and the event filter behind the day squares.
--
-- Defect: a page not in memory costs the iOS garage about 5 ms, and these readers read pages they then discard.
--   * get_my_garage_owner_corrections joins vehicle_images in the same query as its own filter. Row security holds the id match
--     back to a filter, so it reads the caller's photos on those cars to find a few covers.
--   * get_my_reaction_state takes its date bound from a joined CTE, so the bound is a join filter and all of the caller's
--     timeline events are read to keep about a month of them.
--   * timeline_event_is_genuine_activity (both forms) carries SET search_path, which stops the planner from inlining it. The day
--     squares pay a nested function call with a settings change per event.
-- Change:
--   * corrections: the filtered rows are materialized first, then each cover is read by primary key.
--   * reaction state: the user and lookback are scalar subqueries, so two existing indexes are combined.
--   * event filter: RESET search_path; bodies unchanged. Both run as the caller and name the only function they use with its schema.
--   Signatures, results, grants, owners and security mode stay. No index and no table is changed.
-- Measured on production 2026-12-24, read only, EXPLAIN (ANALYZE, BUFFERS), as one signed-in owner:
--   corrections (generic plan, cached)      13,816 pages 135 ms -> 1,451 pages 26 ms; same rows for both parameter values
--   reaction state, inner query             4,302 pages -> 263 pages; same days
--   day squares, 128 cars (cached)          24,172 pages 470 ms -> 24,132 pages 184 ms; filter agrees on all 2,739 events
-- Not fixed here: a cold day-squares read is mostly vehicle_images pages, which this does not reduce.
-- Refuses a body it was not written from; a replay changes nothing.
-- Undo: supabase/sql/revert_20261224230000_garage_cold_reads.sql
-- Contract: supabase/sql/test_garage_cold_reads.sql

BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

DO $guard$
DECLARE r record; v_md5 text;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('public.get_my_garage_owner_corrections(uuid,boolean)', '6e4eb2fe9d982a07ca2802a6bea96841', '3cff42b446038ab110dc4dc67e65b527'),
    ('public.get_my_reaction_state()', 'd8c93f854f3386091f83f1a1a0a757e7', '4d542c0446ee410d435e22f108c6bdad'),
    ('public.timeline_event_is_genuine_activity(text,text,text,jsonb,uuid,date)', 'fd0564fe987fb92928a2da100ed789b4', 'fd0564fe987fb92928a2da100ed789b4'),
    ('public.timeline_event_is_genuine_activity(text,text,text,jsonb,uuid,date,timestamptz)', '13c1076e38de631cb28cfaa089cd0353', '13c1076e38de631cb28cfaa089cd0353')
  ) x(fn, from_md5, to_md5) LOOP
    SELECT md5(prosrc) INTO v_md5 FROM pg_proc WHERE oid = to_regprocedure(r.fn);
    IF v_md5 IS NULL OR v_md5 NOT IN (r.from_md5, r.to_md5) THEN
      RAISE EXCEPTION '% has a body this migration was not written from (md5 %)', r.fn, coalesce(v_md5, 'missing');
    END IF;
  END LOOP;
END $guard$;

CREATE OR REPLACE FUNCTION public.get_my_garage_owner_corrections(p_user_id uuid DEFAULT auth.uid(), p_include_unresolved boolean DEFAULT false)
 RETURNS TABLE(id uuid, vehicle_id uuid, correction jsonb, observed_at timestamp with time zone, cover_image_url text, source_excerpt text)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  -- The caller's corrections first, then each cover by primary key. As one join, row security holds the id match back to a
  -- filter and every photo of the caller on those cars is read.
  WITH c AS MATERIALIZED (
    SELECT o.id,o.vehicle_id,o.structured_data->'correction' AS correction,o.observed_at,(o.structured_data->>'image_id')::uuid AS image_id
    FROM public.vehicle_observations o
    WHERE (auth.uid()=p_user_id OR auth.role()='service_role') AND o.submitted_by_user_id=p_user_id
      AND o.subject_type='user' AND o.subject_id=p_user_id
      AND o.extraction_method='garage_owner_correction_v1' AND o.is_superseded IS NOT TRUE
      AND (p_include_unresolved OR o.vehicle_id IS NOT NULL)
  )
  SELECT c.id,c.vehicle_id,c.correction,c.observed_at,i.image_url,CASE WHEN p_include_unresolved THEN viewer_text.observation_text(c.id) END
  FROM c
  LEFT JOIN public.vehicle_images i ON i.id=c.image_id AND i.vehicle_id=c.vehicle_id
    AND i.user_id=p_user_id AND coalesce(i.vision_gate_status,'approved')='approved'
    AND i.is_superseded IS NOT TRUE AND i.is_duplicate IS NOT TRUE AND i.is_document IS NOT TRUE
    AND coalesce(i.image_vehicle_match_status,'pending') NOT IN ('mismatch','unrelated');
$function$;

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
      -- user and lookback as scalars, so the date bound reaches an index; joined, every event of the caller is read
      from public.vehicle_timeline_events vte
     where vte.user_id = (select me.uid from me)
       and vte.event_date between current_date - (select win.lookback from win) and current_date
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

ALTER FUNCTION public.timeline_event_is_genuine_activity(text,text,text,jsonb,uuid,date) RESET search_path;
ALTER FUNCTION public.timeline_event_is_genuine_activity(text,text,text,jsonb,uuid,date,timestamptz) RESET search_path;
COMMENT ON FUNCTION public.timeline_event_is_genuine_activity(text,text,text,jsonb,uuid,date) IS
  'Genuine-activity rule for a timeline event. No SET clause on purpose: with one, the planner cannot inline it into the readers that call it per row.';

COMMIT;

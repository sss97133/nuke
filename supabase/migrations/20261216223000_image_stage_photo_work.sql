-- The work reading of a photo becomes a stage of the existing queue.
--
-- record_photo_work_readings had one caller, a script run by hand. Measured 2026-12-16: every row it ever wrote (13,821)
-- carries analyzed_at 2026-10-26 00:51-00:59 UTC. Nothing queued a photo for it, so nothing arriving later was read,
-- filed or not: 557 readable photos taken since then had no reading, 486 of them filed. The vehicle gate (image_stage_photo_block,
-- 'unfiled') belongs to deep_reading and keyed_values and stays as it is. The writer needs no vehicle.
--
-- No new table, reader, prompt, cron job or grant to a signed-in role. The stage runs the existing pass (photo_work_v2)
-- in the existing subscription reader, under its own daily cap, and lands through the existing writer.
-- Ships OFF: without platform_config image_stage_photo_work {"enabled": true} image_stage_gaps returns no row for it.
-- Arrivals and history stay apart: only a photo taken on or after captured_from, and landed within arrival_days of being
-- taken, is due. An old library uploaded today is never queued here.
-- Contract: supabase/sql/test_image_stage_photo_work.sql. Revert: supabase/rollbacks/20261216223000_image_stage_photo_work_down.sql.
begin;
set local statement_timeout = '9s';
set local lock_timeout = '2s';
select pg_advisory_xact_lock(hashtextextended('reconcile_image_stages', 0));

do $guard$
begin
  if (select md5(prosrc) from pg_proc where oid = 'public.image_stage_gaps(uuid[])'::regprocedure) <> '5ee011592525127e50e4defbbdb77bd1'
     or (select md5(prosrc) from pg_proc where oid = 'public.image_stage_stage_room(text)'::regprocedure) <> 'f30e9a645ef8c41095bae9bc1142e584' then
    raise exception 'image_stage_gaps or image_stage_stage_room changed. Rebuild this migration on the current bodies.';
  end if;
end $guard$;

alter table public.image_pipeline_stages drop constraint image_pipeline_stages_applies_when_check;
alter table public.image_pipeline_stages add constraint image_pipeline_stages_applies_when_check
  check (applies_when in ('always', 'document_like', 'filed_for_reading', 'deep_reading_landed', 'own_recent_photo'));

-- Why one photo is not read for work, or null when it is due. Personal and sensitive photos, and photos whose pixels
-- stayed on the phone, are held here as everywhere. An undecided vehicle is not a hold: the reading is about the person's
-- day, and the writer leaves its vehicle_id null. A photo the first read called not automotive is held, because the pass
-- also lists goods and a holiday photo would put its contents in the person's assets.
create function public.image_stage_work_block(p_cfg jsonb, p_user_id uuid, p_gate text, p_document boolean, p_sensitive boolean,
  p_duplicate boolean, p_superseded boolean, p_external boolean, p_url text, p_ai_status text, p_automotive text,
  p_taken_at timestamptz, p_created_at timestamptz)
returns text language sql stable set search_path to 'pg_catalog' as $block$
  select case
    when p_duplicate is true then 'duplicate'
    when p_superseded is true then 'superseded'
    when p_sensitive is true then 'sensitive'
    when p_gate = 'rejected_personal' then 'personal'
    when p_external is true then 'external'
    when p_url is null or p_url !~ '^https?://' then 'no_pixels'
    when p_document is true then 'document'
    when p_taken_at is null then 'no_capture_time'
    when p_created_at - p_taken_at > make_interval(days => case when jsonb_typeof(p_cfg -> 'arrival_days') = 'number'
           then least(greatest((p_cfg ->> 'arrival_days')::numeric, 0), 365)::int else 14 end) then 'historical'
    when p_ai_status is distinct from 'completed' then 'no_first_read'
    when p_automotive = 'false' then 'not_automotive'
    when p_cfg -> 'enabled' is distinct from 'true'::jsonb or jsonb_typeof(p_cfg -> 'user_ids') is distinct from 'array'
      or not coalesce(p_cfg -> 'user_ids' ? p_user_id::text, false) then 'stage_off'
    when p_cfg ->> 'captured_from' is null or p_taken_at < (p_cfg ->> 'captured_from')::timestamptz then 'before_start'
  end $block$;

-- Change only the verified bodies, and check every fragment landed.
do $patch$
declare d text; n text;
begin
  d := pg_get_functiondef('public.image_stage_gaps(uuid[])'::regprocedure);
  n := replace(d, $a$             and (s.applies_when = 'filed_for_reading' or kp.id is not null)))
$a$, $b$             and (s.applies_when = 'filed_for_reading' or kp.id is not null))
         -- the work reading of an arriving photo (20261216223000): no vehicle needed. Any reading of this pass satisfies it,
         -- a withdrawn one too: what a person withdrew is not read back in.
         or (s.applies_when = 'own_recent_photo'
             and public.image_stage_work_block((select pc.config_value from public.platform_config pc where pc.config_key = 'image_stage_photo_work'),
                   v.user_id, v.vision_gate_status::text, v.is_document is true or v.doc_flag is true, v.is_sensitive, v.is_duplicate, v.is_superseded,
                   public.image_stage_custody_external(v.is_external, v.user_id, v.source, v.exif_data), v.image_url, v.ai_processing_status,
                   v.ai_scan_metadata #>> '{classification,is_automotive}', v.taken_at, v.created_at) is null
             -- the vehicles the owner keeps out of deep readings stay out of this one too
             and not coalesce((select pc.config_value -> 'exclude_vehicle_ids' ? v.vehicle_id::text from public.platform_config pc where pc.config_key = 'image_stage_deep_reading'), false)
             and not exists (select 1 from public.image_analysis_records a
                              where a.image_id = v.id and a.inferred_findings ? 'photo_work_pass'
                                and a.inferred_findings ->> 'photo_work_pass' = s.contract)))
$b$);
  if n = d then raise exception 'image_stage_gaps: fragment not found'; end if;
  execute n;

  -- the stage's own room in the queue, so a stopped reader cannot fill max_open and hold back first reads
  d := pg_get_functiondef('public.image_stage_stage_room(text)'::regprocedure);
  n := replace(d, $a$- (select count(*) from public.image_stage_work w where w.stage = s.stage and w.status in ('queued', 'claimed')), 0)::int end
$a$, $b$- (select count(*) from public.image_stage_work w where w.stage = s.stage and w.status in ('queued', 'claimed')), 0)::int
              when s.applies_when = 'own_recent_photo' then
                greatest(20 - (select count(*) from public.image_stage_work w where w.stage = s.stage and w.status in ('queued', 'claimed')), 0)::int end
$b$);
  if n = d then raise exception 'image_stage_stage_room: fragment not found'; end if;
  execute n;
  -- the hourly watch names this stage when it stalls, under its own switch: work readings stopped for 51 days unseen
  d := pg_get_functiondef('public.assay_photo_reading_flow(boolean)'::regprocedure);
  if (length(d) - length(replace(d, 'IF v_stage_on AND v_scope_on AND v_rs_', ''))) / length('IF v_stage_on AND v_scope_on AND v_rs_') <> 2 then
    raise exception 'assay_photo_reading_flow: the two stage alarms were not found'; end if;
  n := replace(d, $a$FOR v_rs IN SELECT s.stage, s.live_daily_cap FROM image_pipeline_stages s WHERE s.applies_when IN ('filed_for_reading', 'deep_reading_landed') ORDER BY s.stage LOOP$a$,
    $b$FOR v_rs IN SELECT s.stage, s.live_daily_cap, CASE WHEN s.applies_when = 'own_recent_photo' THEN coalesce((SELECT pc.config_value -> 'enabled' = 'true'::jsonb FROM platform_config pc WHERE pc.config_key = 'image_stage_photo_work'), false) ELSE v_scope_on END AS in_scope FROM image_pipeline_stages s WHERE s.applies_when IN ('filed_for_reading', 'deep_reading_landed', 'own_recent_photo') ORDER BY s.stage LOOP$b$);
  if n = d then raise exception 'assay_photo_reading_flow: fragment not found'; end if;
  execute replace(n, 'IF v_stage_on AND v_scope_on AND v_rs_', 'IF v_stage_on AND v_rs.in_scope AND v_rs_');
end $patch$;

insert into public.image_pipeline_stages (stage, producer, required_version, required, applies_when, max_attempts, contract, description,
  daily_cap, live_min_reserved)
values ('photo_work', 'subscription-frame-classifier', 1, true, 'own_recent_photo', 6, 'photo_work_v2',
  'Work reading of a photo the person just took: activity, skills, tools and parts in view, through record_photo_work_readings. Needs no vehicle. In scope only per platform_config image_stage_photo_work.',
  60, 30);

insert into public.platform_config (config_key, config_value)
values ('image_stage_photo_work', jsonb_build_object('enabled', false, 'user_ids', '[]'::jsonb, 'captured_from', '2026-10-26', 'arrival_days', 14))
on conflict (config_key) do nothing;

-- Where each arriving photo stands on the way to a work reading: one row per state, with who acts next. Bounded by the
-- arrival window and read on demand.
create function public.photo_work_arrivals(p_person uuid, p_from timestamptz, p_to timestamptz)
returns table(state text, held_by text, photos bigint, days bigint, newest_capture timestamptz)
language sql stable security definer set search_path to 'public', 'pg_temp' as $arrivals$
  with cfg as (select (select config_value from public.platform_config where config_key = 'image_stage_photo_work') c),
  x as (
    select v.id, v.taken_at,
      case when r.work then 'read_work' when r.work is not null then 'read_no_work'
           else coalesce(b.block, case when (select pc.config_value -> 'exclude_vehicle_ids' ? v.vehicle_id::text from public.platform_config pc where pc.config_key = 'image_stage_deep_reading') then 'vehicle_excluded' end, case when w.status is not null then 'queued' when cur.outcome is not null then 'tried_' || cur.outcome else 'due' end) end as st
    from public.vehicle_images v cross join cfg
    left join lateral (select bool_or(a.superseded_by is null and a.superseded_at is null
                          and coalesce(a.inferred_findings #>> '{work,activity}', 'none') not in ('none', 'inspection')) as work
                         from public.image_analysis_records a where a.image_id = v.id and a.inferred_findings ? 'photo_work_pass') r on true
    left join lateral (select public.image_stage_work_block(cfg.c, v.user_id, v.vision_gate_status::text, v.is_document is true or v.doc_flag is true,
                          v.is_sensitive, v.is_duplicate, v.is_superseded, public.image_stage_custody_external(v.is_external, v.user_id, v.source, v.exif_data),
                          v.image_url, v.ai_processing_status, v.ai_scan_metadata #>> '{classification,is_automotive}', v.taken_at, v.created_at) as block) b on true
    left join public.image_stage_work w on w.image_id = v.id and w.stage = 'photo_work' and w.status in ('queued', 'claimed')
    left join public.image_stage_current cur on cur.image_id = v.id and cur.stage = 'photo_work'
    where v.user_id = p_person and v.created_at >= p_from and v.created_at < p_to)
  select st, case when st in ('read_work', 'read_no_work') then 'none'
                  when st in ('personal', 'sensitive', 'no_pixels') then 'privacy: stays held'
                  when st in ('duplicate', 'superseded', 'external', 'document', 'not_automotive', 'no_capture_time') then 'not a work photo: stays held'
                  when st = 'vehicle_excluded' then 'image_stage_deep_reading exclude_vehicle_ids'
                  when st in ('historical', 'before_start') then 'history: needs its own budget'
                  when st = 'stage_off' then 'platform_config image_stage_photo_work'
                  when st = 'no_first_read' then 'classifier stage'
                  when st = 'due' then 'reconcile_image_stages'
                  else 'subscription reader' end,
         count(*), count(distinct (taken_at at time zone 'America/Los_Angeles')::date), max(taken_at)
  from x group by 1, 2 order by 3 desc $arrivals$;

revoke all on function public.image_stage_work_block(jsonb, uuid, text, boolean, boolean, boolean, boolean, boolean, text, text, text, timestamptz, timestamptz) from public, anon, authenticated;
revoke all on function public.photo_work_arrivals(uuid, timestamptz, timestamptz) from public, anon, authenticated;
grant execute on function public.image_stage_work_block(jsonb, uuid, text, boolean, boolean, boolean, boolean, boolean, text, text, text, timestamptz, timestamptz) to service_role;
grant execute on function public.photo_work_arrivals(uuid, timestamptz, timestamptz) to service_role;
commit;

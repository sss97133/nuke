-- Revert the cached queue and cursor change. In-flight work and receipts are kept.
begin;
set local statement_timeout = '9s';
set local lock_timeout = '2s';
select pg_advisory_xact_lock(hashtextextended('reconcile_image_stages', 0));

do $guard$
declare
  room text := (select md5(prosrc) from pg_proc where oid = 'public.image_stage_stage_room(text)'::regprocedure);
  scan text := (select md5(prosrc) from pg_proc where oid = 'public.reconcile_image_stages(integer)'::regprocedure);
begin
  if (room, scan) not in (('d5e4a653f5ca97a9614fbdd390f456d0', '22caed0a82f32d8dd63cee974d2049a9'),
                          ('f30e9a645ef8c41095bae9bc1142e584', 'd5695f3083a3672b849f2c9cfc3d6484')) then
    raise exception 'Unexpected room (%) or scan (%) body. Review changes first.', room, scan;
  end if;
end $guard$;

create or replace function public.image_stage_stage_room(p_stage text)
returns integer language sql stable set search_path to 'public', 'pg_temp' as $room$
  select case when s.applies_when in ('filed_for_reading', 'deep_reading_landed') then
           greatest(coalesce((select (pc.config_value ->> 'max_open')::int from public.platform_config pc
                               where pc.config_key = 'image_stage_deep_reading' and jsonb_typeof(pc.config_value -> 'max_open') = 'number'), 100)
                    - (select count(*) from public.image_stage_work w where w.stage = s.stage and w.status in ('queued', 'claimed')), 0)::int end
    from public.image_pipeline_stages s where s.stage = p_stage $room$;

-- Change only the cursor decision on the verified body. Verify the resulting
-- function, including every replaced fragment, before committing.
do $cursor$
declare
  fn regprocedure := 'public.reconcile_image_stages(integer)'::regprocedure;
  d text := pg_get_functiondef(fn);
begin
  if (select md5(prosrc) from pg_proc where oid = fn) = '22caed0a82f32d8dd63cee974d2049a9' then return; end if;
  d := replace(d, $from$v_taken_at timestamptz; v_more_keys boolean;$from$,
                  $to$v_taken_at timestamptz;$to$);
  d := replace(d, $from$    ), key_overflow as (
      -- First cached gap cut off by a partial batch. An exhausted daily cap
      -- or a stage with no room must let the scan move on to other stages.
      select image_id, created_at from capped
       where v_lane = 'backfill' and stage = 'keyed_values' and cap_left is null
         and stage_room > 0 and stage_rn = stage_room + 1
    ), taken as (
      -- A later gap of another stage may fit. Never pass the first omitted key.
      select g2.image_id, g2.created_at from gaps g2
       where not exists (select from key_overflow k where (g2.created_at, g2.image_id) >= (k.created_at, k.image_id))
       group by g2.image_id, g2.created_at$from$,
                  $to$    ), taken as (
      -- the last photo all of whose gaps fit in the budget
      select g2.image_id, g2.created_at from gaps g2 group by g2.image_id, g2.created_at$to$);
  d := replace(d, $from$(select created_at from taken),
             exists (select from key_overflow)
        into v_enq, v_gaps, v_taken_id, v_taken_at, v_more_keys;$from$,
                  $to$(select created_at from taken)
        into v_enq, v_gaps, v_taken_id, v_taken_at;$to$);
  d := replace(d, $from$elsif v_more_keys or v_gaps > greatest(v_lane_budget, 0) then$from$,
                  $to$elsif v_gaps > greatest(v_lane_budget, 0) then$to$);
  execute d;
  if (select md5(prosrc) from pg_proc where oid = fn) <> '22caed0a82f32d8dd63cee974d2049a9' then
    raise exception 'Unexpected result from the cached cursor patch';
  end if;
end $cursor$;

update public.platform_config
   set config_value = config_value - 'keyed_max_open'
 where config_key = 'image_stage_deep_reading' and config_value->'keyed_max_open' = '60'::jsonb;
commit;

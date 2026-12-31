-- Photo reading as a utility the person controls: on or off, whose plan it runs on, and what it used today.
--
-- Skylar, 2026-12-16: "the photo stuff should be controllable from the app ... like a utility its on or off and consumes
-- tokens from somewhere". Until now the only switch was platform_config, which a person cannot reach, and it covered the
-- stage queue only.
--
-- One row per person in photo_reading_switches; no row = on, as today. Off stops every background read at its claim:
--   claim_image_stage_work       first reads, deep readings, work readings, keyed values (both reader hosts)
--   claim_photo_pipeline_batch   the minute drain, which would otherwise take over unread photos on a paid key
--   photo_reading_on()           asked by the document reader, the fast probe and the one-photo edge route
-- Queued photos keep their place. Reading scope (who a reader serves at all) stays in platform_config.
-- Contract: supabase/sql/test_photo_reading_switch.sql. Revert: supabase/rollbacks/20261217003000_photo_reading_switch_down.sql.
begin;
set local statement_timeout = '9s';
set local lock_timeout = '2s';

create table public.photo_reading_switches (
  user_id uuid primary key references auth.users(id) on delete cascade,
  is_on boolean not null,
  changed_at timestamptz not null default now());
comment on table public.photo_reading_switches is
  'Whether a model may read a person''s photos in the background: one row per person who has used the switch, no row = on (grain: person). Written by set_photo_reading, checked by the photo claims.';
alter table public.photo_reading_switches enable row level security;
revoke all on public.photo_reading_switches from public, anon, authenticated;
grant select on public.photo_reading_switches to service_role;

create function public.photo_reading_on(p_user uuid) returns boolean
language sql stable security definer set search_path to 'pg_catalog' as
$$ select coalesce((select s.is_on from public.photo_reading_switches s where s.user_id = p_user), true) $$;

-- Whether the watch should expect readings: some served person has reading on, and not only since a moment ago (work that
-- waited while the switch was off is not a stall the minute it comes back).
create function public.photo_reading_expected() returns boolean
language sql stable security definer set search_path to 'pg_catalog' as $$
  select coalesce((
    select bool_or(s.user_id is null or (s.is_on and s.changed_at < now() - interval '6 hours'))
      from public.platform_config c
      cross join lateral jsonb_array_elements_text(case when jsonb_typeof(c.config_value -> 'user_ids') = 'array' then c.config_value -> 'user_ids' else '[]'::jsonb end) u(id)
      left join public.photo_reading_switches s on s.user_id::text = u.id
     where c.config_key = 'image_stage_reconciler'), true) $$;

-- The person's own switch and meter. `available` false: no reader serves this account, so there is nothing to switch.
-- `source` is who read last and on whose plan, from the usage rows. A read that reported no tokens is counted in `reads`
-- and not in `metered`, so a partial total is never shown as the whole.
create function public.my_photo_reading(p_tz text default 'America/Los_Angeles') returns jsonb
language plpgsql stable security definer set search_path to 'pg_catalog' as $$
declare me uuid := auth.uid(); z text := p_tz; day_start timestamptz; served boolean; result jsonb;
begin
  if me is null then raise exception 'Sign in to see your photo reading' using errcode = '42501'; end if;
  if not exists (select from pg_catalog.pg_timezone_names where name = z) then z := 'America/Los_Angeles'; end if;
  day_start := date_trunc('day', now() at time zone z) at time zone z;
  select coalesce(c.config_value -> 'enabled' = 'true'::jsonb and c.config_value -> 'user_ids' ? me::text, false) into served
    from public.platform_config c where c.config_key = 'image_stage_reconciler';
  select jsonb_build_object(
    'available', coalesce(served, false),
    'on', public.photo_reading_on(me),
    'changed_at', (select s.changed_at from public.photo_reading_switches s where s.user_id = me),
    'source', (select jsonb_build_object('agent', u.agent, 'paid_by', u.paid_by, 'last_read_at', u."timestamp")
                 from public.api_usage_logs u where u.user_id = me and u.unit = 'photo' and u.outcome = 'done'
                order by u."timestamp" desc limit 1),
    'today', (select jsonb_build_object('reads', count(*) filter (where u.outcome = 'done'),
                       'metered', count(*) filter (where u.outcome = 'done' and u.input_tokens is not null),
                       'tokens', coalesce(sum(coalesce(u.input_tokens, 0) + coalesce(u.output_tokens, 0)), 0),
                       'plan_limit', coalesce(bool_or(u.outcome = 'plan_limit'), false))
                from public.api_usage_logs u where u.user_id = me and u.unit = 'photo' and u."timestamp" >= day_start),
    'waiting', (select count(distinct w.image_id) from public.image_stage_work w join public.vehicle_images v on v.id = w.image_id
                 where w.status = 'queued' and v.user_id = me)) into result;
  return result;
end $$;

create function public.set_photo_reading(p_on boolean, p_tz text default 'America/Los_Angeles') returns jsonb
language plpgsql volatile security definer set search_path to 'pg_catalog' as $$
declare me uuid := auth.uid();
begin
  if me is null then raise exception 'Sign in to change your photo reading' using errcode = '42501'; end if;
  if p_on is null then raise exception 'Say on or off' using errcode = '22023'; end if;
  insert into public.photo_reading_switches as s (user_id, is_on) values (me, p_on)
  on conflict (user_id) do update set is_on = excluded.is_on, changed_at = now() where s.is_on is distinct from excluded.is_on;
  return public.my_photo_reading(p_tz);
end $$;

revoke all on function public.photo_reading_on(uuid), public.photo_reading_expected(), public.my_photo_reading(text),
  public.set_photo_reading(boolean, text) from public, anon, authenticated;
grant execute on function public.photo_reading_on(uuid), public.photo_reading_expected() to service_role;
grant execute on function public.my_photo_reading(text), public.set_photo_reading(boolean, text) to authenticated;

-- Each claim, and the watch. Every fragment must be found exactly as often as expected, or nothing changes.
do $patch$
declare p record; d text;
begin
  for p in select * from (values
    ('public.claim_image_stage_work(text,integer,integer,uuid)', 1,
     $a$      and (p_user_id is null or v.user_id = p_user_id)
      and v.is_duplicate is not true$a$,
     $b$      and (p_user_id is null or v.user_id = p_user_id)
      and not exists (select 1 from public.photo_reading_switches sw where sw.user_id = v.user_id and not sw.is_on)  -- the person's switch
      and v.is_duplicate is not true$b$),
    ('public.claim_photo_pipeline_batch(integer,integer)', 1,
     $a$v.user_id is not null and v.is_duplicate = false$a$,
     $b$v.user_id is not null and not exists (select 1 from public.photo_reading_switches sw where sw.user_id = v.user_id and not sw.is_on) and v.is_duplicate = false$b$),
    ('public.assay_photo_reading_flow(boolean)', 1, $a$IF v_waiting > 0 AND NOT v_live_6h THEN$a$, $b$IF v_waiting > 0 AND public.photo_reading_expected() AND NOT v_live_6h THEN$b$),
    ('public.assay_photo_reading_flow(boolean)', 1, $a$IF v_stage_on AND v_rs.in_scope AND v_rs_due > 0$a$, $b$IF v_stage_on AND public.photo_reading_expected() AND v_rs.in_scope AND v_rs_due > 0$b$),
    ('public.assay_photo_reading_flow(boolean)', 1, $a$IF v_stage_on AND v_stage_due > 0$a$, $b$IF v_stage_on AND public.photo_reading_expected() AND v_stage_due > 0$b$)
  ) t(fn, times, old, new) loop
    d := pg_get_functiondef(p.fn::regprocedure);
    if (length(d) - length(replace(d, p.old, ''))) / length(p.old) <> p.times then
      raise exception '%: expected fragment not found', p.fn; end if;
    execute replace(d, p.old, p.new);
  end loop;
end $patch$;
commit;

-- The reactor: the iOS app icon is a glass ball with a reaction inside, and its state is the
-- signed-in user's own activity. The fold and its thresholds live here; the app only renders.
--
--   reaction_state_rule        one row per state; first matching rank wins
--   get_my_reaction_state()    the caller's state, with the measures that chose it
--
-- Activity day = a day (UTC) on which the caller has a photo (vehicle_images.user_id, capture time,
-- else upload time), a timeline event (vehicle_timeline_events.user_id) or a work session
-- (work_sessions.user_id). Same three kinds as get_user_contribution_days, but bounded to the
-- window the rules need, so it answers in one indexed pass (the unbounded fold times out at 10 s
-- for a heavy account, measured 2026-12-03).
--
-- Touches: creates reaction_state_rule (4 rows) and one function. No existing table changes.

set lock_timeout = '5s';
set statement_timeout = '30s';

create table if not exists public.reaction_state_rule (
  state                 text primary key check (state in ('goated', 'active', 'dormant', 'chopped')),
  rank                  smallint not null unique,
  min_active_days_7     smallint not null default 0 check (min_active_days_7 between 0 and 7),
  max_days_since_active integer check (max_days_since_active is null or max_days_since_active >= 0),
  description           text not null,
  updated_at            timestamptz not null default now()
);

comment on table public.reaction_state_rule is
  'Thresholds for the iOS reactor icon. get_my_reaction_state() picks the lowest rank whose '
  'min_active_days_7 <= active days in the last 7 and whose max_days_since_active (null = no ceiling) '
  '>= days since the last active day. A user with no activity in the window matches only a null ceiling.';

alter table public.reaction_state_rule enable row level security;
drop policy if exists reaction_state_rule_read on public.reaction_state_rule;
create policy reaction_state_rule_read on public.reaction_state_rule for select to anon, authenticated using (true);
revoke all on public.reaction_state_rule from anon, authenticated;
grant select on public.reaction_state_rule to anon, authenticated;

insert into public.reaction_state_rule (state, rank, min_active_days_7, max_days_since_active, description) values
  ('goated',  1, 5, 1,    'chain reaction: active on 5 or more of the last 7 days, and today or yesterday'),
  ('active',  2, 0, 7,    'steady reaction: active within the last 7 days'),
  ('dormant', 3, 0, 30,   'idling: last active 8 to 30 days ago'),
  ('chopped', 4, 0, null, 'spent: no activity in the last 30 days')
on conflict (state) do nothing;

create or replace function public.get_my_reaction_state()
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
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
$$;

comment on function public.get_my_reaction_state() is
  'The signed-in caller''s reactor state (goated, active, dormant, chopped) by reaction_state_rule, with '
  'active_days_7, last_active_day and days_since_active. Null for a caller with no session. Read by the iOS '
  'app (ReactorIcon.swift) to pick its Home Screen icon.';

revoke all on function public.get_my_reaction_state() from public, anon;
grant execute on function public.get_my_reaction_state() to authenticated;

-- Every piece of work an AI agent does for a person is a row: which agent, who paid, what came back.
--
-- Before (2026-12-15): api_usage_logs held 15 rows in all. What a person's own Claude plan did on their photos (15,287
-- receipts) was only in image_stage_receipts, with the agent named in free text; a connected assistant showed on the
-- profile once per hourly login token (170 "API keys" for 5 connections), and nothing said which agent produced what.
--
-- 1. assistant_platforms: what counts as which agent (where its sign-in returns to, its client name, its model names)
--    and how a person connects it. Rule rows; every function below reads them.
-- 2. api_usage_logs: one row per unit of agent work. New nullable columns name the agent, model, tokens, list price,
--    units asked and done, outcome, payer and the photo receipt the row stands for. Existing writers are unaffected.
-- 3. file_stage_receipt_usage: photo receipt -> usage row. Called by a statement trigger on image_stage_receipts, which
--    can never fail a receipt, and by the job agent-usage-tick, which files whatever is missing (first run: history).
-- 4. agent_vehicle_facts: fold of the facts each agent filed on each car of a person who uses agents, from
--    vehicle_observations. A row made from a reading already stored (a projection, a copy) is not a new fact.
-- 5. connected_assistants(): one row per connection (oauth_login_sessions), not per hourly token.
--    disconnect_assistant(): the person ends one. v_user_connections reads the first and stops listing the tokens.
-- 6. my_agent_usage() and my_agent_outputs(): what the profile shows. Signed-in caller, own rows only.
--
-- Nuke sets no quota here. A person's own plan has its own limits; hitting one is recorded as outcome 'plan_limit'.
-- Tables touched: api_usage_logs, image_pipeline_stages and image_stage_receipts (columns, a trigger); vehicles and
-- auth.users only as the target of keys from the two new folds. No row of theirs changes except the two stage rules.
-- Steps 1-6 are one transaction over new objects. Each later step locks a table other work writes to, so each is its
-- own transaction: no two of those locks are ever held together. Every step can be run again.
--
-- Contract: supabase/sql/test_agent_usage.sql. Revert: supabase/sql/revert_20261215131500_agent_usage.sql.
begin;
set local statement_timeout = '60s';
set local lock_timeout = '2s';

do $guard$
declare
  v_live text := md5(pg_get_viewdef('public.v_user_connections'::regclass));
begin
  -- The reviewed body, or the one this migration leaves behind (it names the connection reader).
  if v_live <> 'd7cc43c7b1349a81c2d6c670462e09a2'
     and pg_get_viewdef('public.v_user_connections'::regclass) !~ 'connected_assistants\(\)' then
    raise exception 'v_user_connections drifted from the reviewed body (%); rebuild this migration on it', v_live;
  end if;
end $guard$;

-- ---------------------------------------------------------------- 1. which agent
create table if not exists public.assistant_platforms (
  key text primary key check (key ~ '^[a-z][a-z0-9_]{1,30}$'),
  name text not null,
  match_rank smallint not null unique,
  sign_in_hosts text[] not null default '{}',
  client_pattern text,
  model_pattern text,
  connect_url text check (connect_url ~ '^https://'),
  connect_prefilled boolean not null default false,
  connect_steps text[] not null default '{}',
  connect_source text check (connect_source ~ '^https://'),
  usage_url text check (usage_url ~ '^https://'),
  checked_on date,
  sort smallint not null,
  constraint assistant_platforms_connect_is_sourced
    check (cardinality(connect_steps) = 0 or (connect_source is not null and checked_on is not null))
);
comment on table public.assistant_platforms is
  'Which AI agent did a piece of work, and how a person connects it to Nuke (grain: one agent product). Rule rows read by assistant_platform_key(), my_agent_usage() and the usage writers. Writer: migrations.';
comment on column public.assistant_platforms.match_rank is 'Order the patterns are tried in; the lowest matching rank wins.';
comment on column public.assistant_platforms.sign_in_hosts is 'Hosts the product''s own OAuth sign-in returns to. The strongest evidence of which agent connected; a client name is only what the client calls itself.';
comment on column public.assistant_platforms.client_pattern is 'Case-insensitive regex on the OAuth client name. Read only for a sign-in that returns to the person''s own machine (http://localhost): anyone can register a client named "Claude".';
comment on column public.assistant_platforms.model_pattern is 'Case-insensitive regex on the model or reader name recorded on the work.';
comment on column public.assistant_platforms.connect_url is 'Opens the agent''s own screen for adding a connector. NULL when the vendor documents none.';
comment on column public.assistant_platforms.connect_prefilled is 'The link already carries Nuke''s name and address, so the person only confirms.';
comment on column public.assistant_platforms.connect_steps is 'What the person does there, in order. Empty: this is not something a person connects.';
comment on column public.assistant_platforms.connect_source is 'The vendor page the steps were read from.';
comment on column public.assistant_platforms.usage_url is 'The agent''s own page showing what is left of the person''s plan and when it resets. Nuke cannot read that. NULL when the vendor documents no address.';
comment on column public.assistant_platforms.checked_on is 'When the vendor''s pages were last read for this row.';

insert into public.assistant_platforms
  (key, name, match_rank, sign_in_hosts, client_pattern, model_pattern, connect_url, connect_prefilled, connect_steps, connect_source, usage_url, checked_on, sort)
values
  -- Readers Nuke pays for itself write the provider before the model: openai:gpt-4.1-mini.
  ('nuke', 'Nuke', 10, '{}', null, '^(openai|gemini|google|anthropic|xai|modal|yono|nuke)[:/]', null, false, '{}', null, null, null, 80),
  ('claude', 'Claude', 20, '{claude.ai,claude.com}', '\mclaude\M', 'claude|\m(opus|sonnet|haiku|fable|mythos)\M',
   'https://claude.ai/customize/connectors?modal=add-custom-connector&connectorName=Nuke&connectorUrl=https%3A%2F%2Fnuke.ag%2Fmcp', true,
   array['Claude opens with Nuke''s name and address filled in. Check them and confirm.', 'Sign in to Nuke.'],
   'https://claude.com/docs/connectors/building/directory-vs-custom', 'https://claude.ai/settings/usage', '2026-12-15', 10),
  ('chatgpt', 'ChatGPT', 30, '{chatgpt.com,chat.openai.com,platform.openai.com}', 'chatgpt|openai|codex', 'codex|chatgpt|\mgpt',
   'https://chatgpt.com/plugins', false,
   array['Press the plus, then Add custom MCP server.', 'Name it Nuke and paste the Nuke address.',
         'Set authentication (Nuke uses OAuth), accept the warning, then Create as a plugin.', 'Sign in to Nuke.'],
   'https://developers.openai.com/plugins/deploy/connect-chatgpt', 'https://chatgpt.com/codex/settings/usage', '2026-12-15', 20),
  ('grok', 'Grok', 40, '{grok.com,x.ai,accounts.x.ai}', '\mgrok\M', '\mgrok\M',
   'https://grok.com/connectors', false,
   array['Press New Connector, then Custom.', 'Paste the Nuke address.', 'Sign in to Nuke.'],
   'https://docs.grok.com/grok/connectors', null, '2026-12-15', 30),
  ('cursor', 'Cursor', 50, '{cursor.com,www.cursor.com}', '\mcursor\M', '\m(cursor|composer)\M',
   null, false,
   array['Add Nuke to ~/.cursor/mcp.json: {"mcpServers":{"nuke":{"url":"https://nuke.ag/mcp"}}}', 'Sign in to Nuke when Cursor asks.'],
   'https://docs.grok.com/build/agents-window/mcp', null, '2026-12-15', 40),
  ('api', 'Your code', 900, '{}', null, null, null, false, '{}', null, null, null, 90),
  ('other', 'Other agents', 999, '{}', null, null, null, false, '{}', null, null, null, 99)
on conflict (key) do update set
  name = excluded.name, match_rank = excluded.match_rank, sign_in_hosts = excluded.sign_in_hosts,
  client_pattern = excluded.client_pattern, model_pattern = excluded.model_pattern, connect_url = excluded.connect_url,
  connect_prefilled = excluded.connect_prefilled, connect_steps = excluded.connect_steps,
  connect_source = excluded.connect_source, usage_url = excluded.usage_url, checked_on = excluded.checked_on, sort = excluded.sort;

alter table public.assistant_platforms enable row level security;
drop policy if exists assistant_platforms_read on public.assistant_platforms;
create policy assistant_platforms_read on public.assistant_platforms for select to anon, authenticated using (true);
revoke all on public.assistant_platforms from anon, authenticated;
grant select on public.assistant_platforms to anon, authenticated, service_role;

create or replace function public.assistant_platform_key(p_redirect_uri text, p_client_name text, p_model text)
returns text language sql stable set search_path to 'public', 'pg_temp' as $fn$
  -- Where the sign-in returned to; for a sign-in on the person's own machine, what the client calls itself; for a piece
  -- of work, the model named on it. NULL: unknown.
  select coalesce(
    (select p.key from public.assistant_platforms p
      where lower(substring(p_redirect_uri from '^https://([^/:?#]+)')) = any (p.sign_in_hosts) order by p.match_rank limit 1),
    (select p.key from public.assistant_platforms p
      where p_redirect_uri ~ '^http://(localhost|127\.0\.0\.1|\[::1\])([:/]|$)' and p_client_name ~* p.client_pattern
      order by p.match_rank limit 1),
    (select p.key from public.assistant_platforms p where p_model ~* p.model_pattern order by p.match_rank limit 1))
$fn$;
comment on function public.assistant_platform_key(text, text, text) is
  'The assistant_platforms key for a connection (sign-in return address, client name) or a piece of work (model or reader name). NULL when no rule matches.';
revoke all on function public.assistant_platform_key(text, text, text) from public, anon, authenticated;
grant execute on function public.assistant_platform_key(text, text, text) to service_role;

-- ---------------------------------------------------------------- 2. the usage row: its columns are in step 7

-- ---------------------------------------------------------------- 3. photo receipt -> usage row
create or replace function public.stage_receipt_usage_outcome(p_stage text, p_outcome text, p_error_class text, p_detail jsonb)
returns text language sql immutable set search_path to 'public', 'pg_temp' as $fn$
  -- Usage is a read that reached the model. A photo that would not download, a missing tool, a signed-out reader, a policy
  -- skip, or finishing the filing of an earlier read never did, and returns NULL.
  select case
    when p_detail ? 'landing_finished' then null
    when p_outcome = 'succeeded' then 'done'
    when p_outcome = 'rate_limited' and p_error_class = 'reader_usage_limit' then 'plan_limit'
    when p_outcome in ('rate_limited', 'unavailable', 'failed') and (
      -- It answered and the answer could not be filed. A deep reading keeps its reads on the receipt; a first read is
      -- posted only after the model has answered.
      case when p_stage = 'deep_reading' then p_detail ? 'reads'
           else p_error_class ~ '^(orchestrator_|classifier_response_invalid$)' end
      -- It was asked and gave no usable answer.
      or p_error_class in ('reader_timeout', 'reader_output_invalid')
      -- The reader stopped. Receipts from before 2026-12-15 also say this for a sign-in that had run out.
      or (p_error_class = 'reader_exited'
          and coalesce(p_detail ->> 'why', '') !~* '(failed to authenticate|auth token|oauth|authorization header|log ?in)')
    ) then 'failed'
  end
$fn$;
comment on function public.stage_receipt_usage_outcome(text, text, text, jsonb) is
  'api_usage_logs.outcome for an image_stage_receipts row (stage, outcome, error_class, detail); NULL when the attempt never reached a model.';
revoke all on function public.stage_receipt_usage_outcome(text, text, text, jsonb) from public, anon, authenticated;
grant execute on function public.stage_receipt_usage_outcome(text, text, text, jsonb) to service_role;

create or replace function public.file_stage_receipt_usage(p_receipt_ids bigint[])
returns integer language plpgsql security definer set search_path to 'public', 'pg_temp' as $fn$
declare v_filed integer;
begin
  insert into public.api_usage_logs
    (user_id, resource, action, "timestamp", agent, model, unit, units, units_done, outcome, paid_by,
     input_tokens, output_tokens, list_cost_usd, receipt_id)
  select s.user_id, 'photo', s.stage, s.observed_at,
         coalesce(public.assistant_platform_key(null, null, s.reader), 'other'),
         coalesce(nullif(s.detail ->> 'model', ''), substring(s.reader from '(?:claude|gpt|gemini|grok)-[a-z0-9.-]*[0-9][a-z0-9.-]*')),
         'photo', 1, (s.outcome = 'done')::int, s.outcome,
         -- The reader says who paid. Receipts written before it did: the subscription reader runs on the account that
         -- owns the Mac, which is an administrator's, so only that account's photos were read on its owner's plan.
         case when s.detail ->> 'paid_by' in ('own_plan', 'nuke_plan', 'on_demand', 'api', 'nuke') then s.detail ->> 'paid_by'
              when s.reader ~* '\msubscription\M'
               and exists (select from public.admin_users a where a.user_id = s.user_id and a.is_active) then 'own_plan' end,
         t.input_tokens, t.output_tokens, t.list_cost_usd, s.id
    from (select r.id, r.stage, r.observed_at, r.detail, i.user_id,
                 public.stage_receipt_usage_outcome(r.stage, r.outcome, r.error_class, r.detail) as outcome,
                 coalesce(nullif(r.detail ->> 'reader', ''), r.detail ->> 'model') as reader
            from public.image_stage_receipts r
            join public.image_pipeline_stages p on p.stage = r.stage and p.uses_model
            join public.vehicle_images i on i.id = r.image_id and i.user_id is not null
           where r.id = any (p_receipt_ids)) s
    left join lateral (
      select sum(case when jsonb_typeof(x -> 'input_tokens') = 'number' then (x ->> 'input_tokens')::numeric end)::bigint as input_tokens,
             sum(case when jsonb_typeof(x -> 'output_tokens') = 'number' then (x ->> 'output_tokens')::numeric end)::bigint as output_tokens,
             sum(case when jsonb_typeof(x -> 'notional_cost_usd') = 'number' then (x ->> 'notional_cost_usd')::numeric end) as list_cost_usd
        from jsonb_array_elements(case when jsonb_typeof(s.detail -> 'reads') = 'array' then s.detail -> 'reads' else '[]'::jsonb end) x
    ) t on true
   where s.outcome is not null
  on conflict (receipt_id) do nothing;
  get diagnostics v_filed = row_count;
  return v_filed;
end $fn$;
comment on function public.file_stage_receipt_usage(bigint[]) is
  'Writes the api_usage_logs row for each photo receipt that reached a model and whose photo belongs to a person. Safe to repeat: one row per receipt. Callers: the trigger on image_stage_receipts and agent_usage_tick.';
revoke all on function public.file_stage_receipt_usage(bigint[]) from public, anon, authenticated;
grant execute on function public.file_stage_receipt_usage(bigint[]) to service_role;

create or replace function public.image_stage_receipts_usage()
returns trigger language plpgsql security definer set search_path to 'public', 'pg_temp' as $fn$
begin
  begin
    perform public.file_stage_receipt_usage((select array_agg(n.id) from new_receipts n));
  exception when others then
    -- A photo reading is never lost because its usage row was. agent_usage_tick files it within ten minutes.
    raise warning 'usage row not written for a photo receipt: % %', sqlstate, sqlerrm;
  end;
  return null;
end $fn$;
revoke all on function public.image_stage_receipts_usage() from public, anon, authenticated;

-- ---------------------------------------------------------------- 4. facts each agent filed, per car
create table if not exists public.agent_vehicle_facts (
  vehicle_id uuid not null,
  agent text not null references public.assistant_platforms (key),
  model text,
  filed_by uuid,
  facts integer not null check (facts > 0),
  first_at timestamptz not null,
  newest_at timestamptz not null,
  constraint agent_vehicle_facts_key unique nulls not distinct (vehicle_id, agent, model, filed_by)
);
comment on table public.agent_vehicle_facts is
  'Fold: how many facts each agent filed on a car (grain: vehicle x agent x model as recorded x account it filed under). Counts vehicle_observations rows that name an agent_model or came through a connected assistant, are not superseded, and were not made from a reading already stored (a projection or a copy). Only cars of people who use agents. Writer: agent_usage_tick. Reader: my_agent_usage, my_agent_outputs.';
comment on column public.agent_vehicle_facts.model is 'agent_model exactly as the row recorded it; self-reported by whoever filed it. NULL: not recorded.';
comment on column public.agent_vehicle_facts.filed_by is 'The account the fact was filed for: submitted_by_user_id, or the signed-in caller the connector or the events API recorded. NULL: filed with Nuke''s service key.';
create table if not exists public.agent_vehicle_fact_folds (
  vehicle_id uuid primary key,
  folded_at timestamptz not null,
  facts integer not null,
  ms integer not null
);
comment on table public.agent_vehicle_fact_folds is
  'The last agent_vehicle_facts fold of each car (grain: vehicle), including cars where no agent filed anything. Writer: agent_usage_tick.';
comment on column public.agent_vehicle_fact_folds.folded_at is 'When the count started reading. A car with observations newer than this is folded again, at most once an hour.';
comment on column public.agent_vehicle_fact_folds.facts is 'Facts counted for the car, all agents.';
comment on column public.agent_vehicle_fact_folds.ms is 'How long the count took, in milliseconds.';
alter table public.agent_vehicle_facts enable row level security;
alter table public.agent_vehicle_fact_folds enable row level security;
revoke all on public.agent_vehicle_facts, public.agent_vehicle_fact_folds from anon, authenticated;
grant select on public.agent_vehicle_facts, public.agent_vehicle_fact_folds to service_role;

create or replace function public.agent_usage_tick(p_receipts integer default 4000, p_cars integer default 20)
returns jsonb language plpgsql security definer set search_path to 'public', 'pg_temp' as $fn$
declare
  v_top bigint; v_low bigint; v_ids bigint[]; v_filed integer := 0; v_cars integer := 0; v_facts integer;
  v_start timestamptz := clock_timestamp(); v_car_start timestamptz; v_car uuid;
begin
  if not pg_try_advisory_xact_lock(hashtextextended('agent_usage_tick', 0)) then
    return jsonb_build_object('skipped', 'already running');
  end if;

  -- Receipts with no usage row: what the trigger missed (the newest 5,000 ids), then history, newest first.
  select max(receipt_id), min(receipt_id) into v_top, v_low from public.api_usage_logs where receipt_id is not null;
  select array_agg(id) into v_ids from (
    select r.id
      from public.image_stage_receipts r
      join public.image_pipeline_stages s on s.stage = r.stage and s.uses_model
      join public.vehicle_images i on i.id = r.image_id and i.user_id is not null
     where (v_top is null or r.id > v_top - 5000 or r.id < v_low)
       and public.stage_receipt_usage_outcome(r.stage, r.outcome, r.error_class, r.detail) is not null
       and not exists (select from public.api_usage_logs l where l.receipt_id = r.id)
     order by r.id desc
     limit greatest(p_receipts, 0)) missing;
  if v_ids is not null then v_filed := public.file_stage_receipt_usage(v_ids); end if;

  -- Cars of people who use agents: never folded first, then those with new observations, at most once an hour each.
  for v_car in
    select v.id
      from public.vehicles v
      left join public.agent_vehicle_fact_folds f on f.vehicle_id = v.id
      left join public.vehicle_live_metrics m on m.vehicle_id = v.id
     where v.user_id in (select l.user_id from public.api_usage_logs l where l.agent is not null
                         union
                         select s.user_id from public.oauth_login_sessions s where s.user_id is not null and s.access_key_id is not null)
       and v.deleted_at is null and v.merged_into_vehicle_id is null
       and (f.vehicle_id is null or (m.updated_at > f.folded_at and f.folded_at < now() - interval '1 hour'))
     order by f.folded_at nulls first, v.id
     limit greatest(p_cars, 0)
  loop
    -- The largest cars take up to 3 s each to read cold; start no new car late in the run.
    exit when clock_timestamp() - v_start > interval '8 seconds';
    v_car_start := clock_timestamp();
    delete from public.agent_vehicle_facts where vehicle_id = v_car;
    insert into public.agent_vehicle_facts (vehicle_id, agent, model, filed_by, facts, first_at, newest_at)
    -- The two doors a connected assistant files through, the connector and the events API, record who was signed in and with
    -- which agent; a model name alone is what the work says about itself.
    select v_car, coalesce(k.key, public.assistant_platform_key(null, null, g.agent_model), 'other'), g.agent_model, g.filed_by,
           sum(g.n), min(g.first_at), max(g.newest_at)
      from (select o.agent_model,
                   case when d.signed_in then o.observer_raw ->> 'agent' end as signed_in_agent,
                   coalesce(o.submitted_by_user_id,
                            case when d.signed_in and pg_input_is_valid(o.observer_raw ->> 'user_id', 'uuid')
                                 then (o.observer_raw ->> 'user_id')::uuid end) as filed_by,
                   count(*)::integer as n, min(o.ingested_at) as first_at, max(o.ingested_at) as newest_at
              from public.vehicle_observations o
             cross join lateral (select coalesce(o.observer_raw ->> 'via' in ('mcp-connector', 'api-v1-events'), false) as signed_in) d
             where o.vehicle_id = v_car and (o.agent_model is not null or d.signed_in)
               and o.is_superseded is not true
               -- Made from a reading already stored: the fact was counted when it was read.
               and o.source_observation_id is null and coalesce(o.extraction_method, '') !~ 'projection'
               and o.structured_data ->> 'answer_basis' is distinct from 'stored_reading'
             group by 1, 2, 3) g
      left join public.assistant_platforms k on k.key = g.signed_in_agent
     -- Such a fact names its filer in jsonb, which a deleted account leaves behind.
     where g.filed_by is null or exists (select from auth.users u where u.id = g.filed_by)
     group by 2, 3, 4;
    select coalesce(sum(facts), 0)::integer into v_facts from public.agent_vehicle_facts where vehicle_id = v_car;
    insert into public.agent_vehicle_fact_folds (vehicle_id, folded_at, facts, ms)
    values (v_car, v_car_start, v_facts, (extract(epoch from clock_timestamp() - v_car_start) * 1000)::integer)
    on conflict (vehicle_id) do update set folded_at = excluded.folded_at, facts = excluded.facts, ms = excluded.ms;
    v_cars := v_cars + 1;
  end loop;
  return jsonb_build_object('usage_rows', v_filed, 'cars', v_cars, 'ms', (extract(epoch from clock_timestamp() - v_start) * 1000)::integer);
end $fn$;
comment on function public.agent_usage_tick(integer, integer) is
  'Job agent-usage-tick, every 10 minutes: files usage rows for photo receipts that have none, then refolds agent_vehicle_facts for a few cars. Returns what it did.';
revoke all on function public.agent_usage_tick(integer, integer) from public, anon, authenticated;
grant execute on function public.agent_usage_tick(integer, integer) to service_role;

-- ---------------------------------------------------------------- 5. connections
create or replace function public.connected_assistants()
returns table (connection_id text, agent text, agent_name text, client_name text, returns_to text, scope text, status text,
               connected_at timestamptz, last_seen_at timestamptz, expires_at timestamptz)
language sql stable security definer set search_path to 'public', 'pg_temp' as $fn$
  select encode(sha256(convert_to('assistant-connection:' || s.session_id, 'UTF8')), 'hex'),
         p.key, p.name, c.client_name, lower(substring(s.redirect_uri from '^https?://(\[[^]]*\]|[^/:?#]+)')), s.scope,
         case when s.revoked_at is not null or k.is_active is not true then 'disconnected'
              when s.refresh_expires_at is null or s.refresh_expires_at <= now() then 'expired'
              else 'connected' end,
         s.completed_at,
         greatest(s.completed_at, s.prev_refresh_rotated_at, k.last_used_at),
         s.refresh_expires_at
    from public.oauth_login_sessions s
    join public.oauth_clients c on c.client_id = s.client_id
    join public.api_keys k on k.id = s.access_key_id
    join public.assistant_platforms p
      on p.key = coalesce(public.assistant_platform_key(s.redirect_uri, c.client_name, null), 'other')
   where s.user_id = (select auth.uid()) and s.completed_at is not null
$fn$;
comment on function public.connected_assistants() is
  'The signed-in person''s AI agent connections, one row each (an oauth_login_sessions row that was issued a token). last_seen_at is the agent''s newest sign of life: a token refresh or a call. returns_to is the host its sign-in came back to: the one thing about it a client cannot make up. connection_id is a digest; no session id, token or hash leaves the database.';
revoke all on function public.connected_assistants() from public, anon;
grant execute on function public.connected_assistants() to authenticated, service_role;

create or replace function public.disconnect_assistant(p_connection_id text)
returns boolean language plpgsql security definer set search_path to 'public', 'pg_temp' as $fn$
declare v_session text; v_key uuid;
begin
  if auth.uid() is null then raise exception 'Sign in first' using errcode = '42501'; end if;
  select s.session_id, s.access_key_id into v_session, v_key
    from public.oauth_login_sessions s
   where s.user_id = auth.uid() and s.revoked_at is null
     and encode(sha256(convert_to('assistant-connection:' || s.session_id, 'UTF8')), 'hex') = p_connection_id
     for update;
  if v_session is null then return false; end if;
  -- As revoke_mcp_oauth_credential does when the agent itself signs out.
  update public.api_keys set is_active = false where id = v_key;
  update public.oauth_login_sessions set revoked_at = now(), refresh_token_hash = null, prev_refresh_token_hash = null
   where session_id = v_session;
  return true;
end $fn$;
comment on function public.disconnect_assistant(text) is
  'The signed-in person ends one of their own agent connections: its token stops working at once. Returns false when the id is not one of theirs or is already ended.';
revoke all on function public.disconnect_assistant(text) from public, anon;
grant execute on function public.disconnect_assistant(text) to authenticated;

create or replace view public.v_user_connections with (security_invoker = true) as
 select ak.user_id,
    'api_key'::text as kind,
    ak.name as counterparty_name,
    ak.id::text as counterparty_id,
    array_to_string(ak.scopes, ' '::text) as scope,
        case
            when not ak.is_active then 'revoked'::text
            when ak.expires_at is not null and ak.expires_at < now() then 'expired'::text
            else 'active'::text
        end as status,
    ak.created_at as granted_at,
    ak.expires_at,
        case
            when not ak.is_active then 'dead'::text
            when ak.expires_at is not null and ak.expires_at < now() then 'dead'::text
            when ak.expires_at is not null and ak.expires_at < (now() + '7 days'::interval) then 'expiring'::text
            when ak.last_used_at is null then 'never_used'::text
            when ak.last_used_at < (now() - '30 days'::interval) then 'stale'::text
            else 'ok'::text
        end as health
   from public.api_keys ak
  -- 'oauth' is the hourly token of a connected assistant (exchange_mcp_oauth_credential): the connection is below.
  where ak.agent_registration_id is null and ak.key_prefix <> 'oauth' and ak.user_id = (select auth.uid())
union all
 select (select auth.uid()),
    'assistant'::text,
    case when a.agent = 'other' then concat(a.client_name, ' (', coalesce(a.returns_to, 'unknown address'), ')') else a.agent_name end,
    a.connection_id,
    a.scope,
    a.status,
    a.connected_at,
    a.expires_at,
        case
            when a.status <> 'connected' then 'dead'::text
            when a.expires_at < (now() + '7 days'::interval) then 'expiring'::text
            when a.last_seen_at < (now() - '30 days'::interval) then 'stale'::text
            else 'ok'::text
        end
   -- One row per agent. Adding the connector again signs in again, and the earlier sign-in lives on until it runs out: the
   -- newest live one speaks for the agent here, and my_agent_usage lists them all.
   from (select distinct on (c.agent, case when c.agent = 'other' then concat(c.client_name, ' ', c.returns_to) end) c.*
           from public.connected_assistants() c
          where c.status <> 'disconnected'
          order by c.agent, case when c.agent = 'other' then concat(c.client_name, ' ', c.returns_to) end,
                   (c.status = 'connected') desc, c.last_seen_at desc) a
UNION ALL
 SELECT ak.user_id,
    'agent'::text AS kind,
    COALESCE(ar.name, ak.name) AS counterparty_name,
    COALESCE(ar.id, ak.agent_registration_id) AS counterparty_id,
    array_to_string(ak.scopes, ' '::text) AS scope,
        CASE
            WHEN NOT ak.is_active THEN 'revoked'::text
            WHEN ak.expires_at IS NOT NULL AND ak.expires_at < now() THEN 'expired'::text
            ELSE COALESCE(ar.status, 'active'::text)
        END AS status,
    ak.created_at AS granted_at,
    ak.expires_at,
        CASE
            WHEN NOT ak.is_active THEN 'dead'::text
            WHEN ak.expires_at IS NOT NULL AND ak.expires_at < now() THEN 'dead'::text
            WHEN ak.expires_at IS NOT NULL AND ak.expires_at < (now() + '7 days'::interval) THEN 'expiring'::text
            WHEN COALESCE(ar.last_seen_at, ak.last_used_at) IS NULL THEN 'never_used'::text
            WHEN COALESCE(ar.last_seen_at, ak.last_used_at) < (now() - '30 days'::interval) THEN 'stale'::text
            ELSE 'ok'::text
        END AS health
   FROM public.api_keys ak
     LEFT JOIN public.agent_registrations ar ON ar.id = ak.agent_registration_id
  WHERE ak.agent_registration_id IS NOT NULL AND ak.user_id = (( SELECT auth.uid() AS uid))
UNION ALL
 SELECT uep.user_id,
    'external_account'::text AS kind,
    (uep.platform || ':'::text) || uep.username AS counterparty_name,
    (uep.platform || ':'::text) || uep.username AS counterparty_id,
    uep.platform AS scope,
        CASE
            WHEN uep.verified THEN 'verified'::text
            ELSE 'unverified'::text
        END AS status,
    uep.created_at AS granted_at,
    NULL::timestamp with time zone AS expires_at,
        CASE
            WHEN uep.verified THEN 'ok'::text
            ELSE 'unverified'::text
        END AS health
   FROM public.user_external_profiles uep
  WHERE uep.user_id = (( SELECT auth.uid() AS uid))
UNION ALL
 SELECT oc.user_id,
    'organization'::text AS kind,
    COALESCE(o.business_name, o.name, 'organization '::text || "left"(oc.organization_id::text, 8)) AS counterparty_name,
    oc.organization_id::text AS counterparty_id,
    oc.role AS scope,
    COALESCE(oc.status, 'active'::text) AS status,
    oc.created_at AS granted_at,
    NULL::timestamp with time zone AS expires_at,
        CASE
            WHEN COALESCE(oc.status, 'active'::text) = 'active'::text THEN 'ok'::text
            ELSE COALESCE(oc.status, 'ok'::text)
        END AS health
   FROM public.organization_contributors oc
     LEFT JOIN public.organizations o ON o.id = oc.organization_id
  WHERE oc.user_id = (( SELECT auth.uid() AS uid))
UNION ALL
 SELECT vup.user_id,
    'vehicle'::text AS kind,
    NULLIF(TRIM(BOTH FROM concat_ws(' '::text, v.year::text, v.make, v.model)), ''::text) AS counterparty_name,
    vup.vehicle_id::text AS counterparty_id,
    vup.role AS scope,
        CASE
            WHEN vup.revoked_at IS NOT NULL THEN 'revoked'::text
            WHEN vup.expires_at IS NOT NULL AND vup.expires_at < now() THEN 'expired'::text
            WHEN COALESCE(vup.is_active, true) THEN 'active'::text
            ELSE 'inactive'::text
        END AS status,
    COALESCE(vup.granted_at, vup.created_at) AS granted_at,
    vup.expires_at,
        CASE
            WHEN vup.revoked_at IS NOT NULL THEN 'dead'::text
            WHEN vup.expires_at IS NOT NULL AND vup.expires_at < now() THEN 'dead'::text
            WHEN vup.expires_at IS NOT NULL AND vup.expires_at < (now() + '7 days'::interval) THEN 'expiring'::text
            ELSE 'ok'::text
        END AS health
   FROM public.vehicle_user_permissions vup
     LEFT JOIN public.vehicles v ON v.id = vup.vehicle_id
  WHERE vup.user_id = (( SELECT auth.uid() AS uid))
UNION ALL
 SELECT us.user_id,
    'site'::text AS kind,
    us.name AS counterparty_name,
    us.id::text AS counterparty_id,
    ((((round(us.lat::numeric, 4) || ','::text) || round(us.lon::numeric, 4)) || ' r'::text) || COALESCE(us.radius_m::text, '?'::text)) || 'm'::text AS scope,
        CASE
            WHEN us.confirmed_at IS NOT NULL THEN 'confirmed'::text
            ELSE 'suggested'::text
        END AS status,
    us.created_at AS granted_at,
    NULL::timestamp with time zone AS expires_at,
        CASE
            WHEN us.confirmed_at IS NOT NULL THEN 'ok'::text
            ELSE 'pending_confirm'::text
        END AS health
   FROM public.user_sites us
  WHERE us.user_id = (( SELECT auth.uid() AS uid))
UNION ALL
 SELECT pc.user_id,
    'platform_login'::text AS kind,
    pc.platform AS counterparty_name,
    pc.id::text AS counterparty_id,
    NULL::text AS scope,
    COALESCE(pc.status, 'unknown'::text) AS status,
    pc.created_at AS granted_at,
    pc.session_expires_at AS expires_at,
        CASE
            WHEN COALESCE(pc.status, ''::text) <> ALL (ARRAY[''::text, 'active'::text, 'valid'::text]) THEN COALESCE(pc.status, 'unknown'::text)
            WHEN pc.session_expires_at IS NOT NULL AND pc.session_expires_at < now() THEN 'session_expired'::text
            WHEN pc.validation_error IS NOT NULL THEN 'error'::text
            ELSE 'ok'::text
        END AS health
   FROM public.platform_credentials pc
  WHERE pc.user_id = (( SELECT auth.uid() AS uid));
comment on view public.v_user_connections is
  'The signed-in person''s connections, one row each: API keys, connected AI assistants, registered agents, outside accounts, organizations, vehicle grants, sites, platform logins. Runs as the caller; every branch is the caller''s own rows. A connected assistant is one row however often it signed in (connected_assistants lists each sign-in), not one per hourly token.';
-- Nobody signed out has connections, and nothing writes through this view.
revoke all on public.v_user_connections from anon;
revoke insert, update, delete, truncate, references, trigger on public.v_user_connections from authenticated;

-- ---------------------------------------------------------------- 6. what the profile shows
create or replace function public.my_agent_usage(p_days integer default 30, p_tz text default 'UTC')
returns jsonb language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $fn$
declare
  v_me uuid := auth.uid();
  v_days integer := least(greatest(coalesce(p_days, 30), 1), 366);
  v_tz text := 'UTC';
  v_today date;
  v_from timestamptz;
  v_admin boolean;
  v_agents jsonb;
begin
  if v_me is null then raise exception 'Sign in to see your agents' using errcode = '42501'; end if;
  begin
    if p_tz is not null and (now() at time zone p_tz) is not null then v_tz := p_tz; end if;
  exception when others then v_tz := 'UTC';  -- a zone Postgres does not know is a display choice, not an error
  end;
  v_today := (now() at time zone v_tz)::date;
  v_from := (v_today - (v_days - 1))::timestamp at time zone v_tz;
  select exists (select from public.admin_users a where a.user_id = v_me and a.is_active) into v_admin;

  with conn as (
    select a.agent,
           jsonb_agg(jsonb_build_object('id', a.connection_id, 'client', a.client_name, 'returns_to', a.returns_to, 'connected_at', a.connected_at,
                                        'last_seen_at', a.last_seen_at, 'expires_at', a.expires_at)
                     order by a.last_seen_at desc) filter (where a.status = 'connected') as live,
           max(a.last_seen_at) as last_seen_at
      from public.connected_assistants() a
     group by a.agent
  ), used as (
    -- A read is one photo sent to the agent once; a call is one tool or API request. A row of no units is a step of one.
    select l.agent, l.action, l."timestamp" as at, (l."timestamp" at time zone v_tz)::date as day, l.unit, l.units, l.units_done,
           l.outcome, l.paid_by, l.input_tokens, l.output_tokens, l.list_cost_usd
      from public.api_usage_logs l
     where l.user_id = v_me and l.agent is not null and l."timestamp" >= v_from and l.units > 0
  ), days as (
    select d.agent, jsonb_agg(jsonb_build_object('day', d.day, 'reads_asked', d.reads_asked, 'reads', d.reads,
                                                 'calls', d.calls, 'plan_limit', d.plan_limit) order by d.day) as by_day
      from (select u.agent, u.day,
                   coalesce(sum(u.units) filter (where u.unit = 'photo'), 0) as reads_asked,
                   coalesce(sum(u.units_done) filter (where u.unit = 'photo'), 0) as reads,
                   coalesce(sum(u.units) filter (where u.unit = 'call'), 0) as calls,
                   bool_or(u.outcome = 'plan_limit') as plan_limit
              from used u group by u.agent, u.day) d
     group by d.agent
  ), period as (
    select u.agent,
           coalesce(sum(u.units) filter (where u.unit = 'photo'), 0) as reads_asked,
           coalesce(sum(u.units_done) filter (where u.unit = 'photo'), 0) as reads,
           coalesce(sum(u.units) filter (where u.unit = 'call'), 0) as calls,
           count(distinct u.day) filter (where u.outcome = 'plan_limit') as plan_limit_days,
           max(u.at) filter (where u.outcome = 'plan_limit') as plan_limit_last_at,
           sum(u.input_tokens) as input_tokens, sum(u.output_tokens) as output_tokens,
           sum(u.list_cost_usd) as list_cost_usd,
           -- Photos, not rows: a batch sent with a key is one row of many photos.
           coalesce(sum(u.units) filter (where u.unit = 'photo' and u.list_cost_usd is not null), 0) as priced,
           coalesce(sum(u.units) filter (where u.unit = 'photo' and u.outcome <> 'plan_limit'), 0) as attempts
      from used u group by u.agent
  ), payers as (
    -- As an AI provider shows it: what the plan covered, what ran on demand, what was metered on a key.
    select b.agent, jsonb_agg(jsonb_build_object('paid_by', b.paid_by, 'reads', b.reads, 'calls', b.calls,
                                                 'list_cost_usd', b.list_cost_usd) order by b.reads desc, b.calls desc, b.paid_by) as by_payer
      from (select u.agent, u.paid_by,
                   coalesce(sum(u.units_done) filter (where u.unit = 'photo'), 0) as reads,
                   coalesce(sum(u.units) filter (where u.unit = 'call'), 0) as calls,
                   sum(u.list_cost_usd) as list_cost_usd
              from used u group by u.agent, u.paid_by) b
     group by b.agent
  ), asked as (
    -- What it was asked to do: a photo stage, or the tool it called.
    select b.agent, jsonb_agg(jsonb_build_object('action', b.action, 'reads', b.reads, 'calls', b.calls, 'failed', b.failed, 'last_at', b.last_at)
                              order by b.reads desc, b.calls desc, b.action) as by_action
      from (select u.agent, u.action,
                   coalesce(sum(u.units_done) filter (where u.unit = 'photo'), 0) as reads,
                   coalesce(sum(u.units) filter (where u.unit = 'call'), 0) as calls,
                   coalesce(sum(u.units - coalesce(u.units_done, 0)) filter (where u.outcome in ('done', 'failed')), 0) as failed,
                   max(u.at) as last_at
              from used u group by u.agent, u.action) b
     group by b.agent
  ), ever as (
    -- A photo read twice (first read, deep reading) is two reads and one photo.
    select l.agent, count(distinct r.image_id) filter (where l.outcome = 'done') as photos_read, max(l."timestamp") as last_at
      from public.api_usage_logs l
      left join public.image_stage_receipts r on r.id = l.receipt_id
     where l.user_id = v_me and l.agent is not null group by l.agent
  ), facts as (
    -- Facts on the person's cars: filed under their own account, or with Nuke's service key. Only an administrator runs
    -- agents on that key; on anyone else's cars it was Nuke's own reader.
    select case when f.filed_by is null and not v_admin then 'nuke' else f.agent end as agent,
           sum(f.facts) as facts, count(distinct f.vehicle_id) as cars, max(f.newest_at) as newest_at
      from public.vehicles v
      join public.agent_vehicle_facts f on f.vehicle_id = v.id and (f.filed_by is null or f.filed_by = v_me)
     where v.user_id = v_me and v.deleted_at is null
     group by 1
  ), listed as (
    select p.*, conn.live, conn.last_seen_at, days.by_day, payers.by_payer, asked.by_action, period.*, ever.photos_read as photos_read_ever, facts.facts, facts.cars,
           facts.newest_at as facts_newest_at,
           greatest(conn.last_seen_at, ever.last_at, facts.newest_at) as last_active_at,
           coalesce(jsonb_array_length(conn.live), 0) > 0 as connected
      from public.assistant_platforms p
      left join conn on conn.agent = p.key
      left join days on days.agent = p.key
      left join period on period.agent = p.key
      left join payers on payers.agent = p.key
      left join asked on asked.agent = p.key
      left join ever on ever.agent = p.key
      left join facts on facts.agent = p.key
     where cardinality(p.connect_steps) > 0 or conn.live is not null or ever.agent is not null or facts.agent is not null
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'agent', r.key,
           'name', r.name,
           'connected', r.connected,
           'connections', coalesce(r.live, '[]'::jsonb),
           'last_active_at', r.last_active_at,
           'usage', case when r.by_day is not null then jsonb_build_object(
              'reads_asked', r.reads_asked, 'reads', r.reads, 'calls', r.calls,
              'by_payer', r.by_payer, 'by_action', r.by_action,
              'plan_limit_days', r.plan_limit_days, 'plan_limit_last_at', r.plan_limit_last_at,
              'input_tokens', r.input_tokens, 'output_tokens', r.output_tokens,
              'list_cost_usd', r.list_cost_usd, 'priced', r.priced, 'attempts', r.attempts,
              'by_day', r.by_day) end,
           'outputs', jsonb_build_object('photos_read', coalesce(r.photos_read_ever, 0), 'facts', coalesce(r.facts, 0),
                                         'cars', coalesce(r.cars, 0), 'newest_at', r.facts_newest_at),
           'plan_usage_url', r.usage_url,
           'connect', case when cardinality(r.connect_steps) > 0 then jsonb_build_object(
              'url', r.connect_url, 'prefilled', r.connect_prefilled, 'steps', to_jsonb(r.connect_steps)) end)
         order by r.connected desc, (r.last_active_at is not null) desc,
                  case when r.last_active_at is not null then r.last_active_at end desc nulls last, r.sort), '[]'::jsonb)
    into v_agents
    from listed r;

  return jsonb_build_object(
    'as_of', now(), 'days', v_days, 'tz', v_tz, 'from', v_today - (v_days - 1), 'to', v_today,
    'server_url', 'https://nuke.ag/mcp', 'agents', v_agents);
end $fn$;
comment on function public.my_agent_usage(integer, text) is
  'The signed-in person''s AI agents: which are connected, what each used over the last p_days in their time zone, what each produced, and how to connect the rest. Own rows only. Usage is NULL for an agent whose calls Nuke never saw; an agent''s remaining plan allowance is not readable by Nuke and is not guessed.';
revoke all on function public.my_agent_usage(integer, text) from public, anon;
grant execute on function public.my_agent_usage(integer, text) to authenticated;

create or replace function public.my_agent_outputs(p_agent text, p_before bigint default null, p_limit integer default 40)
returns jsonb language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $fn$
declare
  v_me uuid := auth.uid();
  v_limit integer := least(greatest(coalesce(p_limit, 40), 1), 100);
  v_admin boolean;
  v_photos jsonb; v_next bigint; v_cars jsonb; v_name text;
begin
  if v_me is null then raise exception 'Sign in to see your agents' using errcode = '42501'; end if;
  select p.name into v_name from public.assistant_platforms p where p.key = p_agent;
  if v_name is null then raise exception 'No agent named %', p_agent using errcode = '22023'; end if;
  select exists (select from public.admin_users a where a.user_id = v_me and a.is_active) into v_admin;

  with page as materialized (
    select l.receipt_id, l."timestamp" as at, l.action, l.model
      from public.api_usage_logs l
     where l.user_id = v_me and l.agent = p_agent and l.outcome = 'done' and l.receipt_id is not null
       and (p_before is null or l.receipt_id < p_before)
     order by l.receipt_id desc
     limit v_limit
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', g.receipt_id, 'at', g.at, 'stage', g.action, 'model', g.model,
           'image_id', i.id, 'vehicle_id', v.id,
           'vehicle', nullif(btrim(concat_ws(' ', v.year, v.make, v.model)), ''),
           -- What the first read says is in the photo, without the phone's own labels appended to it.
           'said', case when g.action = 'classifier' then nullif(left(btrim(regexp_replace(
                     coalesce(i.ai_scan_metadata #>> '{classification,description}', ''), '\s*\[Apple ML:.*$', '')), 300), '') end,
           -- What a closed question was answered with. A question it could not answer is left out.
           'answers', case when jsonb_typeof(r.detail -> 'posted') = 'object' then (
                     select jsonb_object_agg(a.key, a.value) from jsonb_each_text(r.detail -> 'posted') a
                      where a.value is not null and a.value not in ('', 'unknown', 'null')) end)
           order by g.receipt_id desc) filter (where i.id is not null and i.is_sensitive is not true), '[]'::jsonb),
         case when count(*) = v_limit then min(g.receipt_id) end
    into v_photos, v_next
    from page g
    join public.image_stage_receipts r on r.id = g.receipt_id
    left join public.vehicle_images i on i.id = r.image_id and i.user_id = v_me
    left join public.vehicles v on v.id = i.vehicle_id and v.deleted_at is null;

  if p_before is null then
    select coalesce(jsonb_agg(jsonb_build_object('vehicle_id', c.id, 'vehicle', c.title, 'facts', c.facts,
                                                 'models', c.models, 'newest_at', c.newest_at) order by c.newest_at desc), '[]'::jsonb)
      into v_cars
      from (select v.id, nullif(btrim(concat_ws(' ', v.year, v.make, v.model)), '') as title, sum(f.facts) as facts,
                   max(f.newest_at) as newest_at, array_agg(distinct f.model) filter (where f.model is not null) as models
              from public.vehicles v
              join public.agent_vehicle_facts f on f.vehicle_id = v.id and (f.filed_by is null or f.filed_by = v_me)
             where v.user_id = v_me and v.deleted_at is null
               and case when f.filed_by is null and not v_admin then 'nuke' else f.agent end = p_agent
             group by v.id, v.year, v.make, v.model
             order by max(f.newest_at) desc
             limit 200) c;
  end if;
  return jsonb_build_object('agent', p_agent, 'name', v_name, 'photos', v_photos, 'next_before', v_next, 'cars', v_cars);
end $fn$;
comment on function public.my_agent_outputs(text, bigint, integer) is
  'What one agent produced for the signed-in person: its photo reads newest first (page with next_before) and, on the first page, the facts it filed per car. Own photos and cars only; photos come as ids, read through vehicle_images.';
revoke all on function public.my_agent_outputs(text, bigint, integer) from public, anon;
grant execute on function public.my_agent_outputs(text, bigint, integer) to authenticated;

commit;

-- ---------------------------------------------------------------- 7. one busy table at a time
-- Each block is its own transaction. An open write can hold its lock off for seconds: wait 2 s, let the queue behind us
-- through, try again.
set lock_timeout = '2s';
do $stages$ begin
  for attempt in 1..10 loop
    begin
      alter table public.image_pipeline_stages add column if not exists uses_model boolean not null default true;
      comment on column public.image_pipeline_stages.uses_model is
        'An AI model does this stage, so each attempt is usage somebody pays for. false: SQL or file headers alone.';
      update public.image_pipeline_stages set uses_model = false where stage in ('keyed_values', 'exif') and uses_model;
      return;
    exception when lock_not_available or deadlock_detected then
      if attempt = 10 then raise; end if;
    end;
    perform pg_sleep(2);
  end loop;
end $stages$;

do $usage$ begin
  for attempt in 1..10 loop
    begin
      alter table public.api_usage_logs
        add column if not exists agent text references public.assistant_platforms (key),
        add column if not exists model text,
        add column if not exists unit text check (unit in ('photo', 'call')),
        add column if not exists units integer check (units >= 0),
        add column if not exists units_done integer check (units_done >= 0),
        add column if not exists outcome text check (outcome in ('done', 'failed', 'plan_limit')),
        add column if not exists paid_by text check (paid_by in ('own_plan', 'nuke_plan', 'on_demand', 'api', 'nuke')),
        add column if not exists input_tokens bigint check (input_tokens >= 0),
        add column if not exists output_tokens bigint check (output_tokens >= 0),
        add column if not exists list_cost_usd numeric(12, 6) check (list_cost_usd >= 0),
        add column if not exists receipt_id bigint references public.image_stage_receipts (id) on delete set null;
      create unique index if not exists api_usage_logs_receipt_uidx on public.api_usage_logs (receipt_id);
      create index if not exists api_usage_logs_user_time_idx on public.api_usage_logs (user_id, "timestamp" desc);
      create index if not exists api_usage_logs_agent_outputs_idx on public.api_usage_logs (user_id, agent, receipt_id desc)
        where receipt_id is not null and outcome = 'done';
      comment on table public.api_usage_logs is
        'What AI agents and API keys did for a person, one row per unit of work (a call, or one photo read). Photo reads: receipt_id names the image_stage_receipts row (writer file_stage_receipt_usage). Calls: the edge function that served them (logApiUsage). Rows from before 2026-12-15 carry no agent, outcome or payer. Readers: my_agent_usage, my_agent_outputs.';
      comment on column public.api_usage_logs.agent is 'assistant_platforms.key of the agent that did the work. NULL: recorded before agents were named.';
      comment on column public.api_usage_logs.model is 'Model as the reader recorded it. NULL: not recorded.';
      comment on column public.api_usage_logs.unit is 'What units counts: photos, or calls.';
      comment on column public.api_usage_logs.units is 'How many units were asked for. 0: a step of a call (a handshake, one Nuke function passing the call to another), not a call; no reader counts it.';
      comment on column public.api_usage_logs.units_done is 'How many came back with an answer.';
      comment on column public.api_usage_logs.outcome is 'done; failed (the model was asked and nothing was filed); plan_limit (the person''s own plan had reached its limit).';
      comment on column public.api_usage_logs.paid_by is 'own_plan: the person''s own account with the AI vendor; Nuke neither pays nor charges. nuke_plan: included in their Nuke plan. on_demand: past it, at listed prices. api: metered on their key. nuke: Nuke paid. NULL: not known.';
      comment on column public.api_usage_logs.input_tokens is 'Tokens the reader reported. NULL: not reported, never zero by default.';
      comment on column public.api_usage_logs.output_tokens is 'Tokens the reader reported. NULL: not reported, never zero by default.';
      comment on column public.api_usage_logs.list_cost_usd is 'What those tokens cost at the vendor''s list price. On own_plan nobody is billed this amount.';
      comment on column public.api_usage_logs.receipt_id is 'The photo read this row stands for. One usage row per receipt.';
      return;
    exception when lock_not_available or deadlock_detected then
      if attempt = 10 then raise; end if;
    end;
    perform pg_sleep(2);
  end loop;
end $usage$;

do $receipts$ begin
  for attempt in 1..10 loop
    begin
      create or replace trigger image_stage_receipts_usage after insert on public.image_stage_receipts
        referencing new table as new_receipts for each statement execute function public.image_stage_receipts_usage();
      return;
    exception when lock_not_available or deadlock_detected then
      if attempt = 10 then raise; end if;
    end;
    perform pg_sleep(2);
  end loop;
end $receipts$;

do $vehicles$ begin
  for attempt in 1..10 loop
    begin
      if not exists (select from pg_constraint where conname = 'agent_vehicle_facts_vehicle_id_fkey') then
        alter table public.agent_vehicle_facts
          add constraint agent_vehicle_facts_vehicle_id_fkey foreign key (vehicle_id) references public.vehicles (id) on delete cascade;
      end if;
      if not exists (select from pg_constraint where conname = 'agent_vehicle_fact_folds_vehicle_id_fkey') then
        alter table public.agent_vehicle_fact_folds
          add constraint agent_vehicle_fact_folds_vehicle_id_fkey foreign key (vehicle_id) references public.vehicles (id) on delete cascade;
      end if;
      return;
    exception when lock_not_available or deadlock_detected then
      if attempt = 10 then raise; end if;
    end;
    perform pg_sleep(2);
  end loop;
end $vehicles$;

do $users$ begin
  for attempt in 1..10 loop
    begin
      if not exists (select from pg_constraint where conname = 'agent_vehicle_facts_filed_by_fkey') then
        alter table public.agent_vehicle_facts
          add constraint agent_vehicle_facts_filed_by_fkey foreign key (filed_by) references auth.users (id) on delete cascade;
      end if;
      return;
    exception when lock_not_available or deadlock_detected then
      if attempt = 10 then raise; end if;
    end;
    perform pg_sleep(2);
  end loop;
end $users$;
reset lock_timeout;

-- ---------------------------------------------------------------- 8. the job, once everything it reads is there
do $job$
begin
  if not exists (select from cron.job where jobname = 'agent-usage-tick') then
    perform cron.schedule('agent-usage-tick', '6-59/10 * * * *',
      $c$SET client_min_messages = error; SET statement_timeout = '25s'; SET lock_timeout = '2s'; SELECT public.agent_usage_tick();$c$);
  end if;
end $job$;
